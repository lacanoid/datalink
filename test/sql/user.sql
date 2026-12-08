\pset null _null_

SET client_min_messages = notice;
SET search_path = public,datalink;

-- test permissions on web functions

--select datalink.has_web_privilege('http://www.ljudmila.org'); -- yes, root

begin;

create role datalink_test_user;
grant all on schema public to datalink_test_user;
set role datalink_test_user;

create table user_links (
  id serial,
  link datalink,
  link2 datalink
);

--select datalink.has_web_privilege('http://www.ljudmila.org'); -- no

reset role;

--insert into datalink.dl_access_web values ('http://www.ljudmila.org','SELECT','datalink_test_user'::regrole);
set role datalink_test_user;
--select datalink.has_web_privilege('http://www.ljudmila.org'); -- yes
savepoint p0;
select datalink.dl_file_closed('/var/www/datalink/x'); -- err, only for pg_dlfuse
rollback to p0;
reset role;

update datalink.columns
   set link_control='FILE', integrity='ALL',
       read_access='DB', write_access='TOKEN',
       recovery='YES', on_unlink='RESTORE'
 where table_name='user_links' and column_name='link';

update datalink.columns
   set link_control='FILE', integrity='ALL'
 where table_name='user_links' and column_name='link2';

set datalink.relax = 'm';
set role datalink_test_user;

insert into user_links (link)
values (dlvalue('/var/www/datalink/installcheck/test1.txt','FS','Sample file datalink 1'));

update user_links
   set link = dlnewcopy(link);

select * 
  from datalink.linked_files;

update user_links set link = null;

truncate user_links;

savepoint p1;
-- test permissions on file functions
select * from datalink.read_text('/etc/passwd',1,4); -- should fail
rollback to p1;

select * from datalink.read_text('/var/www/datalink/installcheck/test1.txt',1,5);

reset role;
drop table user_links;
revoke all on schema public from datalink_test_user;
drop role datalink_test_user;

abort;

-- more permissions checking

begin;
create role datalink_test_role_1;
create role datalink_test_role_2;

call datalink.grant('DELETE','/var/www/datalink/','datalink_test_role_2');

select datalink.has_file_privilege('datalink_test_role_1'::regrole,'/var/www/datalink/file1.txt','DELETE',false);

grant datalink_test_role_2 to datalink_test_role_1;

select datalink.has_file_privilege('datalink_test_role_1'::regrole,'/var/www/datalink/file1.txt','DELETE',false);

abort;

-- REFERENCES privilege is needed to link files with WRITE ACCESS BLOCKED or higher
begin;
create role datalink_test_role_3;
grant all on schema public to datalink_test_role_3;
delete from datalink.access
 where dirpath='/var/www/datalink/' and privilege_type='REFERENCES';
set datalink.relax = 'm';
set role datalink_test_role_3;
create table ref_links (link datalink(2), link2 datalink(52));
insert into ref_links (link) values (dlvalue('/var/www/datalink/installcheck/test1.txt')); -- ok, WRITE ACCESS FS
savepoint p1;
insert into ref_links (link2) values (dlvalue('/var/www/datalink/installcheck/utf8.txt')); -- err
rollback to p1;
reset role;
call datalink.grant('REFERENCES','/var/www/datalink/','datalink_test_role_3');
set role datalink_test_role_3;
insert into ref_links (link2) values (dlvalue('/var/www/datalink/installcheck/utf8.txt')); -- ok
select path,owner,write_access from datalink.linked_files order by path;
abort;

-- DLURLPATHWRITE() by a normal user: needs UPDATE privilege on the column
create role datalink_test_role_4;
begin;
set datalink.relax = 'm';
create table write_links (link datalink(162));
insert into write_links values (dlvalue('/var/www/datalink/installcheck/test1.txt'));
grant select on write_links to datalink_test_role_4;
set role datalink_test_role_4;
\set VERBOSITY terse
savepoint p1;
select dlurlpathwrite(link) from write_links; -- err, no UPDATE privilege
rollback to p1;
reset role;
grant update (link) on write_links to datalink_test_role_4;
set role datalink_test_role_4;
savepoint p1;
select dlurlpathwrite(jsonb_set(link::jsonb,'{a}','"file:///etc/passwd"')::text::datalink) from write_links; -- err, not linked
rollback to p1;
select regexp_replace(dlurlpathwrite(link),'[a-f0-9\-]{30,}','xxxx','g') as dlurlpathwrite from write_links; -- ok
select owner, state from datalink.updates_in_progress;
\set VERBOSITY default
abort;
drop role datalink_test_role_4;
