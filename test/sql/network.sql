\pset null _null_
\set VERBOSITY default
\set CONTEXT never

SET client_min_messages = notice;
SET search_path = public,datalink;

-- These tests need network access (DNS and the web):
-- without it, the web URLs are reported as not existing.

-- INTEGRITY SELECTIVE checks that web URLs exist
create table web_links (
  id serial,
  link datalink
);
update datalink.columns
   set link_control='FILE', integrity='SELECTIVE'
 where table_name='web_links' and column_name='link';

insert into web_links (link)
values (dlvalue('https://www.wikipedia.org/','URL','Sample HTTPS datalink')); -- ok
insert into web_links (link)
values (dlvalue('http://www.archive.org','URL','Sample datalink')); -- ok
insert into web_links (link)
values (dlvalue('http://blah','URL','Broken datalink')); -- err

select dlurlcomplete(link), link::jsonb->>'b' is not null as has_token from web_links;

-- a column with web URLs cannot be changed to INTEGRITY ALL
create table web_files ( file datalink(1) );
insert into web_files values (dlvalue('https://www.wikipedia.org/','URL','Sample HTTPS datalink'));
update datalink.columns set integrity = 'ALL' where table_name = 'web_files'; -- err not local

drop table web_links;
drop table web_files;
