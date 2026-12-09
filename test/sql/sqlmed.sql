\pset null _null_

SET client_min_messages = notice;
SET search_path = public,datalink;

create table sample_urls (
  id serial,
  url text
);

select dlurlserver(dlvalue('file:///etc/issue'));
select dlurlserver(dlvalue('file://server1/etc/issue'));

select dlurlscheme(dlvalue('FiLe://SeRvEr1/EtC/IsSuE'));
select dlurlserver(dlvalue('FiLe://SeRvEr1/EtC/IsSuE'));
select dlurlpath(dlvalue('FiLe://SeRvEr1/EtC/IsSuE'));

select dlvalue('/tmp/test-_=!@$^&()[]{}#?','FS');
select dlurlpath(dlvalue('/tmp/test-_=!@$^&()[]{}#?','FS'));
select dlurlcomplete(dlvalue('/tmp/test-_=!@$^&()[]{}#?','FS'));

insert into sample_urls (url)
values 
  ('http://www.mozilla.org');

insert into sample_urls (url)
values 
  ('http://www.ljudmila.org'),
  ('https://www.github.org'),
  ('file:///tmp/a'),
  ('http://www.debian.org/');

select * from sample_urls;

---------------------
create table sample_files (
  id serial,
  filename datalink.file_path
);

insert into sample_files (filename)
values 
  ('/var/www/datalink/installcheck/test1.txt'),
  ('/var/www/datalink/installcheck/utf8.txt'),
  ('/var/www/datalink/installcheck/test3.txt#11111111-2222-3333-4444-abecedabeced'),
  ('/var/www/datalink/installcheck/testX.txt'),
  ('/var/www/datalink/installcheck/CHANGELOG.md');

select *,dlvalue(filename) from sample_files;

---------------------
create table sample_datalinks (
  url text,
  link datalink
);

--select * from dl_triggers;
--select column_name,lco FROM datalink.dl_columns;
--select * from datalink.columns;

insert into sample_datalinks (link)
values (dlvalue('http://www.archive.org','URL','Sample datalink'));

insert into sample_datalinks (link)
values (dlvalue('http://guthub.org','URL','Another sample datalink'));

insert into sample_datalinks (url,link)
select url,dlvalue(url) 
  from sample_urls;

update sample_datalinks
   set link = null
 where url like 'file:%';

update sample_datalinks
   set link = null
 where url like '%debian.org%';

delete from sample_datalinks
 where url like 'https:%';
 
update sample_datalinks
   set link = dlvalue(url)
 where link is null and url is not null;

-- check for some exceptions from the SQL standard
create table med (link datalink(2)); -- INTEGRITY ALL

-- 15.2 Effect of inserting rows into base tables

-- case 1.a.1 referenced file does not exist
insert into med (link) values (dlvalue('file:///var/www/datalink/non_existant_file')); -- err
-- 
-- case 1.b.1 invalid datalink construction
insert into med (link) values (dlpreviouscopy('file:///var/www/datalink/installcheck/test1.txt')); -- err
insert into med (link) values (dlnewcopy('file:///var/www/datalink/installcheck/test1.txt')); -- err
insert into med (link) values (dlvalue('file:///var/www/datalink/installcheck/test1.txt')); -- ok
-- 
-- case 1.b.2 external file already linked
insert into med (link) values (dlvalue('file:///var/www/datalink/installcheck/test1.txt')); -- err

-- 15.3 Effect of replacing rows in base tables

update med set link = dlvalue('file:///var/www/datalink/installcheck/utf8.txt'); -- ok
--
-- case 1.b.i.1 referenced file does not exist
update med set link = dlvalue('file:///var/www/datalink/non_existant_file'); -- err
--
-- case 1.b.ii.1 external file already linked
insert into med (link) values (dlvalue('file:///var/www/datalink/installcheck/test1.txt')); -- ok
update med set link = dlvalue('file:///var/www/datalink/installcheck/test4.txt'); -- err
delete from med;

--
-- case 1.b.ii.2.A.I invalid write token
update datalink.columns set read_access='DB',write_access='TOKEN' where table_name='med';
insert into med (link) values (dlvalue('file:///var/www/datalink/installcheck/test1.txt')); -- ok
set datalink.relax = 'm';
insert into med (link) values (dlvalue('file:///var/www/datalink/installcheck/test1.txt')); -- ok

update med set link = dlnewcopy('file:///var/www/datalink/installcheck/test1.txt'); -- err
update med set link = dlnewcopy(link); -- ok
--
-- case 1.b.ii.2.B invalid write permission for update
update datalink.columns set read_access='DB',write_access='BLOCKED' where table_name='med';
update med set link = dlnewcopy('file:///var/www/datalink/installcheck/utf8.txt'); -- err
--
-- case 1.b.ii.2.C referenced file not valid
update datalink.columns set read_access='DB',write_access='ADMIN' where table_name='med';
update med set link = dlnewcopy('file:///var/www/datalink/installcheck/utf8.txt'); -- err
update med set link = dlvalue('file:///var/www/datalink/installcheck/utf8.txt'); -- ok
update med set link = dlnewcopy('file:///var/www/datalink/installcheck/utf8.txt'); -- ok

reset datalink.relax;
drop table med;

-- test DLURLPATHWRITE
create table l (link datalink(72));
insert into l values (dlvalue('/var/www/datalink/installcheck/utf8.txt'));
set datalink.relax = 'm';
insert into l values (dlvalue('/var/www/datalink/installcheck/utf8.txt'));
select substr(link) from l;
select regexp_replace(dlurlpathwrite(link),'[a-f0-9\-]{30,}','xxxx','g') as dlurlpathwrite1 from l;
-- lost updates, WRITE ACCESS ADMIN: an unfinished write token prevents another one
select dlurlpathwrite(link,'1 hour') as w from l \gset
\set VERBOSITY terse
select dlurlpathwrite(link) from l; -- err, write in progress
select dlurlpathwrite(dlnewcopy(link)) from l; -- err, datalink not current
\set VERBOSITY default
update l set link = dlpreviouscopy(:'w'); -- back out the write
-- lost write tokens: list and cancel
select length(dlurlpathwrite(link,'1 hour')) from l;
select path, owner, state, xact_status from datalink.updates_in_progress where state not in ('ENDED','ABORTED');
select datalink.cancel_update('/var/www/datalink/installcheck/utf8.txt');
select count(*) from datalink.updates_in_progress where state not in ('ENDED','ABORTED');
select regexp_replace(dlurlpathwrite(link),'[a-f0-9\-]{30,}','xxxx','g') as dlurlpathwrite2 from l; -- ok
drop table l;

-- lost updates, WRITE ACCESS TOKEN: several writes can be in progress,
-- the first to update the datalink wins
create table lt (link datalink(62));
insert into lt values (dlvalue('/var/www/datalink/installcheck/utf8.txt'));
select dlurlpathwrite(link,'1 hour') as w1 from lt \gset
select dlurlpathwrite(link,'1 hour') as w2 from lt \gset
\set VERBOSITY terse
update lt set link = dlnewcopy(:'w1'); -- ok
update lt set link = dlnewcopy(:'w2'); -- err, invalid write token
update lt set link = dlpreviouscopy(:'w2'); -- err, invalid write token
\set VERBOSITY default
select datalink.cancel_update('/var/www/datalink/installcheck/utf8.txt'); -- the other write
-- also other ways of writing a new version
select link as old from lt \gset
update lt set link = datalink.write_text(link,'new version'); -- ok
\set VERBOSITY terse
update lt set link = datalink.write_text(:'old'::datalink,'lost update'); -- err, invalid write token
\set VERBOSITY default
select substr(link) from lt;
-- a file opened for write through /dlfs must be closed before it is linked
select dlurlpathwrite(link,'1 hour') as w from lt \gset
select datalink.dl_authorize(:'w','w') is not null as opened;
\set VERBOSITY terse
update lt set link = dlnewcopy(:'w'); -- err, still open for writing
\set VERBOSITY default
select datalink.dl_file_closed(regexp_replace(:'w','^/dlfs','')) is not null as closed;
update lt set link = dlnewcopy(:'w'); -- ok
drop table lt;

-- a file made and linked in the same transaction is permanent: it is
-- not purged when the transaction commits
create table mk (id int, link datalink(2));
select '/var/www/datalink/installcheck/mk-'||gen_random_uuid() as mk \gset
set client_min_messages = error;
begin;
insert into mk values (1, datalink.write_text(dlvalue(:'mk'||'-1.txt'),'one'));
insert into mk values (2, dlreplacecontent(dlvalue(:'mk'||'-2.txt'),dlvalue(:'mk'||'-1.txt')));
select regexp_replace(path,'mk-[a-f0-9-]{36}','mk-xxxx') as path, kind
  from datalink.dl_new_files where path like :'mk'||'%' order by path;
commit;
drop table mk;
set client_min_messages = notice;

-- names with tokens are given by the database
select datalink.dl_path_token('/var/www/datalink/installcheck/11111111-2222-3333-4444-555555555555~x.txt#66666666-2222-3333-4444-555555555555');
\set VERBOSITY terse
select datalink.write_text('/var/www/datalink/installcheck/11111111-2222-3333-4444-555555555555~x.txt','x'); -- err
\set VERBOSITY default

update datalink.directory 
   set dirname='www'
 where dirpath='/var/www/datalink/';

create table l (link datalink(72));
insert into l values (dlvalue('installcheck/utf8.txt','www'));
select substr(link) from l;
select regexp_replace(dlurlpathwrite(link),'[a-f0-9\-]{30,}','xxxx','g') as dlurlpathwrite1 from l;
drop table l;
