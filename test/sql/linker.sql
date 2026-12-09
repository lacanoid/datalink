-- Tests with a datalinker: one is started for this database (test/linker.sh),
-- which needs root. Otherwise the test is skipped (expected/linker_1.out).
\pset null _null_
\set VERBOSITY terse

SET client_min_messages = warning;
SET search_path = public,datalink;

\setenv PGDATABASE :DBNAME
\setenv PGPORT :PORT
\setenv PGHOST :HOST
\! sh test/linker.sh start
select count(*) = 1 as linker from datalink.status \gset
\if :linker
\else
\echo 'no datalinker (not root?): test skipped'
\quit
\endif

create extension if not exists dblink;
-- for other sessions: this database, on this server (not the default port)
select format('dbname=%s host=%s port=%s', current_database(), :'HOST', :'PORT') as conn \gset

-- a file as seen from SQL: kind, mode, owner, size
create function f(p text) returns text language sql as $$
select coalesce((
  select format('%s %s%s%s %s %s', typ,
                (mode >> 6) & 7, (mode >> 3) & 7, mode & 7,
                case uid when 0 then 'root'
                         when (select uid from datalink.stat(current_setting('data_directory')))
                         then 'postgres' else 'other' end,
                size)
    from datalink.stat(p) where size is not null), 'missing')
$$;
-- link states of the test's files
create view lf as
select regexp_replace(path,'^.*/','') as file, state, lco, err
  from datalink.dl_linked_files
 where path like '/var/www/datalink/installcheck/lk-%'
 order by 1;
-- files from SQL, not yet seen by the purge
create view nf as
select regexp_replace(path,'^.*/','') as file, kind
  from datalink.dl_new_files
 where path like '/var/www/datalink/installcheck/lk-%'
 order by 1;

\set d '/var/www/datalink/installcheck/'
-- ON UNLINK DELETE needs this, also for a superuser
select not exists (select 1 from datalink.directory where dirpath = :'d') as newdir \gset
insert into datalink.directory (dirpath) select :'d' where :'newdir'::boolean;
insert into datalink.access (dirpath,privilege_type,grantee)
values (:'d','DELETE',current_user);

----------------------------------------------------------------------
-- 1. link and unlink an existing file, READ ACCESS DB
\! echo hello > /var/www/datalink/installcheck/lk-1.txt; chmod 644 /var/www/datalink/installcheck/lk-1.txt
create table t1 (id int, link datalink(52));  -- DB, BLOCKED, RESTORE
insert into t1 values (1, dlvalue(:'d'||'lk-1.txt'));
select * from lf;
call datalink.commit();
select * from lf;
select f(:'d'||'lk-1.txt');     -- owned by postgres, 0440
select read_text(link) from t1; -- readable from SQL
delete from t1;
call datalink.commit();
select * from lf;               -- gone
select f(:'d'||'lk-1.txt');     -- owner and mode restored

----------------------------------------------------------------------
-- 2. files made in SQL: temporary ones are purged, linked ones stay
create table t2 (id int, link datalink(2));
select f(datalink.write_text(:'d'||'lk-2a.txt','temporary'));
select f(datalink.write_text(:'d'||'lk-2b.txt','persistent',1));
insert into t2 values (1, datalink.write_text(dlvalue(:'d'||'lk-2c.txt'),'linked'));
insert into t2 values (2, dlreplacecontent(dlvalue(:'d'||'lk-2d.txt'),dlvalue(:'d'||'lk-2c.txt')));
call datalink.commit();
select f(:'d'||'lk-2a.txt') as temporary, f(:'d'||'lk-2b.txt') as persistent,
       f(:'d'||'lk-2c.txt') as linked, f(:'d'||'lk-2d.txt') as replaced;
select * from nf;                -- all seen by the purge
select * from lf;

-- in an aborted transaction: all are purged
begin;
select f(datalink.write_text(:'d'||'lk-2e.txt','temporary'));
select f(datalink.write_text(:'d'||'lk-2f.txt','persistent',1));
insert into t2 values (3, datalink.write_text(dlvalue(:'d'||'lk-2g.txt'),'linked'));
rollback;
-- linked and unlinked in one transaction: stays (no ON UNLINK DELETE)
begin;
insert into t2 values (4, datalink.write_text(dlvalue(:'d'||'lk-2h.txt'),'linked'));
delete from t2 where id = 4;
commit;
call datalink.commit();
select f(:'d'||'lk-2e.txt') as temporary, f(:'d'||'lk-2f.txt') as persistent,
       f(:'d'||'lk-2g.txt') as linked;
select f(:'d'||'lk-2h.txt');
select * from lf;
truncate t2;
call datalink.commit();
select * from lf;
select f(:'d'||'lk-2c.txt') as linked, f(:'d'||'lk-2d.txt') as replaced;

----------------------------------------------------------------------
-- 3. ON UNLINK DELETE
create table t3 (id int, link datalink(252));  -- DB, BLOCKED, DELETE
insert into t3 values (1, datalink.write_text(dlvalue(:'d'||'lk-3a.txt'),'one'));
call datalink.commit();
select f(:'d'||'lk-3a.txt');
delete from t3;
-- linked and unlinked again in one transaction
begin;
insert into t3 values (2, datalink.write_text(dlvalue(:'d'||'lk-3b.txt'),'two'));
delete from t3;
commit;
call datalink.commit();
select f(:'d'||'lk-3a.txt');     -- deleted
select f(:'d'||'lk-3b.txt');     -- deleted
select * from lf;

----------------------------------------------------------------------
-- 4. many files, unlinked while the datalinker is still linking them
create table t4 (id int, link datalink(2), dlink datalink(252));
insert into t4 (id,link)
select i, datalink.write_text(dlvalue(:'d'||'lk-4a-'||i||'.txt'),'x')
  from generate_series(1,40) i;
insert into t4 (id,dlink)
select i, datalink.write_text(dlvalue(:'d'||'lk-4b-'||i||'.txt'),'x')
  from generate_series(41,80) i;
delete from t4;   -- no waiting
call datalink.commit();
select count(*) filter (where f(:'d'||'lk-4a-'||i||'.txt') <> 'missing') as kept,
       count(*) filter (where f(:'d'||'lk-4b-'||(i+40)||'.txt') <> 'missing') as not_deleted
  from generate_series(1,40) i;
select count(*) from lf;
select count(*) from nf;

----------------------------------------------------------------------
-- 5. new versions: WRITE ACCESS TOKEN, RECOVERY YES
\! echo version 1 > /var/www/datalink/installcheck/lk-5.txt
create table t5 (id int, link datalink(162));  -- DB, TOKEN, YES, RESTORE
insert into t5 values (1, dlvalue(:'d'||'lk-5.txt'));
call datalink.commit();
select f(:'d'||'lk-5.txt');
update t5 set link = datalink.write_text(link,'version 2');
select read_text(link) from t5;  -- the new copy, already
call datalink.commit();
select read_text(link) from t5;
select read_text(:'d'||'lk-5.txt');
select f(:'d'||'lk-5.txt');
select * from lf;
-- a write backed out: the linked file stays as it is
select datalink.write_text(link,'version 3') as nc from t5 \gset
update t5 set link = dlpreviouscopy(:'nc'::datalink);
call datalink.commit();
select read_text(link) from t5;
select count(*) from datalink.updates_in_progress where state not in ('ENDED','ABORTED');
update t5 set link = datalink.write_text(link,'version 4');
call datalink.commit();
select read_text(link) from t5;
-- versions kept: 0 the current one, -1 the previous one...
select rev, read_text(link) from datalink.revisions(:'d'||'lk-5.txt');
-- the previous one back in place: RECOVERY YES, no write token needed
update t5 set link = datalink.revision(link,-1);
call datalink.commit();
select read_text(link) from t5;
update t5 set link = dlpreviouscopy(:'d'||'lk-5.txt#11111111-2222-3333-4444-555555555555');  -- err, no such version
delete from t5;
call datalink.commit();
select rev, read_text(link) from datalink.revisions(:'d'||'lk-5.txt');  -- not linked
select f(:'d'||'lk-5.txt');      -- the original owner
select read_text(:'d'||'lk-5.txt');

-- an older version back in place: WRITE ACCESS ADMIN
\! echo version 1 > /var/www/datalink/installcheck/lk-5b.txt
create table t5b (id int, link datalink(172));  -- DB, ADMIN, YES, RESTORE
insert into t5b values (1, dlvalue(:'d'||'lk-5b.txt'));
call datalink.commit();
update t5b set link = datalink.write_text(link,'version 2');
call datalink.commit();
update t5b set link = datalink.revision(link,-1);
call datalink.commit();
select read_text(link) from t5b;
select read_text(:'d'||'lk-5b.txt');
select rev, read_text(link) from datalink.revisions(:'d'||'lk-5b.txt');
update t5b set link = datalink.revision(link,-3);  -- err, no such revision
drop table t5b;

-- without RECOVERY YES there are no versions to go back to, but a file
-- can be replaced (WRITE ACCESS TOKEN or ADMIN)
\! echo version 1 > /var/www/datalink/installcheck/lk-5c.txt
create table t5c (id int, link datalink(72));  -- DB, ADMIN, NO, RESTORE
insert into t5c values (1, dlvalue(:'d'||'lk-5c.txt'));
call datalink.commit();
select link as v1 from t5c \gset
update t5c set link = datalink.write_text(link,'version 2');
call datalink.commit();
select read_text(link) from t5c;
update t5c set link = dlpreviouscopy(:'v1'::datalink);  -- err, RECOVERY NO
select rev, read_text(link) from datalink.revisions(:'d'||'lk-5c.txt');
drop table t5c;
call datalink.commit();
select read_text(:'d'||'lk-5c.txt');
select * from lf;

----------------------------------------------------------------------
-- 6. two writers of one file: the first to update the datalink wins
create table t6 (id int, link datalink(162));
\! echo version 1 > /var/www/datalink/installcheck/lk-6.txt
insert into t6 values (1, dlvalue(:'d'||'lk-6.txt'));
call datalink.commit();
select dblink_connect('other',:'conn');
select dblink_exec('other','begin');
select x as other from dblink('other',
  'select datalink.write_text(link,''other'')::text from public.t6') as (x text) \gset
update t6 set link = datalink.write_text(link,'mine');
select dblink_exec('other',format('update public.t6 set link = %L::datalink',:'other'),false);
select dblink_error_message('other');  -- invalid write token
select dblink_exec('other','rollback');
select dblink_disconnect('other');
call datalink.commit();
select read_text(link) from t6;
select * from nf;                      -- the other new copy is purged
delete from t6;

----------------------------------------------------------------------
-- 7. one file linked from two transactions at the same time
create table t7 (id int, link datalink(52));
\! echo seven > /var/www/datalink/installcheck/lk-7.txt
select dblink_connect('a',:'conn');
select dblink_connect('b',:'conn');
select dblink_exec('a','begin');
select dblink_exec('a','insert into public.t7 values (1, dlvalue(''/var/www/datalink/installcheck/lk-7.txt''))');
-- waits for a
select dblink_send_query('b','insert into public.t7 values (2, dlvalue(''/var/www/datalink/installcheck/lk-7.txt''))');
select pg_sleep(0.2);
select dblink_exec('a','commit');
select * from dblink_get_result('b',false) as (r text);
select dblink_error_message('b');   -- linked concurrently
select dblink_disconnect('a'), dblink_disconnect('b');
call datalink.commit();
select id from t7;
select * from lf;
delete from t7;
call datalink.commit();
select f(:'d'||'lk-7.txt');

----------------------------------------------------------------------
-- 8. what the datalinker refuses, and what is caught in SQL already
create table t8 (id int, link datalink(52));
\! mkdir -p /var/www/datalink/installcheck/lk-8dir; echo x > /var/www/datalink/installcheck/lk-8dir/a.txt; echo x > /var/www/datalink/installcheck/lk-8dir/b.txt
\! ln -sfn /var/www/datalink/installcheck/lk-8dir /var/www/datalink/installcheck/lk-8sym
\! ln -sf /var/www/datalink/installcheck/lk-8dir/b.txt /var/www/datalink/installcheck/lk-8sym.txt
\! echo x > /var/www/datalink/installcheck/lk-8h.txt; ln -f /var/www/datalink/installcheck/lk-8h.txt /var/www/datalink/installcheck/lk-8h2.txt
\! echo x > /var/www/datalink/installcheck/lk-8s.txt; chmod 4755 /var/www/datalink/installcheck/lk-8s.txt
insert into t8 values (1, dlvalue(:'d'||'lk-8sym/a.txt'));  -- symlink in the path
insert into t8 values (2, dlvalue(:'d'||'lk-8sym.txt'));    -- symlink
insert into t8 values (3, dlvalue(:'d'||'lk-8dir'));        -- directory
insert into t8 values (4, dlvalue(:'d'||'lk-8h.txt'));      -- two hard links
insert into t8 values (5, dlvalue(:'d'||'lk-8s.txt'));      -- setuid
insert into t8 values (6, dlvalue(:'d'||'lk-8h2.txt'));     -- the same file
call datalink.commit();
select * from lf;
select f(:'d'||'lk-8s.txt');
delete from t8;
call datalink.commit();
select * from lf;
select f(:'d'||'lk-8s.txt');     -- setuid not restored

----------------------------------------------------------------------
-- 9. changing link control options, and dropping a table
create table t9 (id int, link datalink(52));
\! echo nine > /var/www/datalink/installcheck/lk-9.txt
insert into t9 values (1, dlvalue(:'d'||'lk-9.txt'));
call datalink.commit();
update datalink.columns set write_access = 'FS'   -- err, values present
 where table_name = 't9' and column_name = 'link';
update datalink.columns set integrity = 'SELECTIVE', read_access = 'FS', write_access = 'FS',
       on_unlink = 'NONE'
 where table_name = 't9' and column_name = 'link';
call datalink.commit();
select * from lf;                -- unlinked
select f(:'d'||'lk-9.txt');
update datalink.columns set integrity = 'ALL', read_access = 'DB'
 where table_name = 't9' and column_name = 'link';  -- err, values present
update datalink.columns set integrity = 'ALL'
 where table_name = 't9' and column_name = 'link';  -- ok, they still have tokens
call datalink.commit();
select * from lf;                -- linked again
select f(:'d'||'lk-9.txt');
drop table t9;
call datalink.commit();
select * from lf;
select f(:'d'||'lk-9.txt');

----------------------------------------------------------------------
-- 10. undone in the same transaction: nothing changes on disk
create table t10 (id int, link datalink(52), link2 datalink(252));
\! echo ten > /var/www/datalink/installcheck/lk-10.txt; chmod 644 /var/www/datalink/installcheck/lk-10.txt
insert into t10 (id,link) values (1, dlvalue(:'d'||'lk-10.txt'));
call datalink.commit();
-- unlinked and linked again
begin;
delete from t10;
insert into t10 (id,link) values (2, dlvalue(:'d'||'lk-10.txt'));
commit;
call datalink.commit();
select * from lf;
select f(:'d'||'lk-10.txt');
-- truncated, rolled back
begin;
truncate t10;
rollback;
-- unlinked in a savepoint, rolled back
begin;
savepoint s1;
delete from t10;
rollback to savepoint s1;
commit;
call datalink.commit();
select id from t10;
select * from lf;
-- moved to a column with other link control options in one update: relinked
update t10 set link2 = link, link = null;
call datalink.commit();
select * from lf;
\! sh test/linker.sh imm lk-10.txt
update t10 set link2 = null;     -- ON UNLINK DELETE
call datalink.commit();
select f(:'d'||'lk-10.txt');
drop table t10;

----------------------------------------------------------------------
-- 11. link control options changed with files linked: they are relinked
create table t11 (id int, link datalink(2));
\! echo eleven > /var/www/datalink/installcheck/lk-11.txt; chmod 644 /var/www/datalink/installcheck/lk-11.txt
insert into t11 values (1, dlvalue(:'d'||'lk-11.txt'));
call datalink.commit();
-- blocked
update datalink.columns set write_access='BLOCKED' where table_name='t11';
call datalink.commit();
select * from lf where file = 'lk-11.txt';
select f(:'d'||'lk-11.txt');
\! sh test/linker.sh imm lk-11.txt
-- READ ACCESS DB, RECOVERY YES: a recovery copy is made, and archived
update datalink.columns set read_access='DB', recovery='YES' where table_name='t11';
call datalink.commit();
select * from lf where file = 'lk-11.txt';
select f(:'d'||'lk-11.txt');
\! sh test/linker.sh imm lk-11.txt
select rev, read_text(link) from datalink.revisions(:'d'||'lk-11.txt');
-- WRITE ACCESS ADMIN: only the database changes, at once, no relink
update datalink.columns set write_access='ADMIN' where table_name='t11';
select * from lf where file = 'lk-11.txt';
-- ON UNLINK DELETE: relinked, the same version: not put in place nor archived again
update datalink.columns set on_unlink='DELETE' where table_name='t11';
call datalink.commit();
select * from lf where file = 'lk-11.txt';
select f(:'d'||'lk-11.txt');
-- back to FS: owner and mode restored, not blocked, not deleted
update datalink.columns set read_access='FS', write_access='FS', recovery='NO', on_unlink='NONE'
 where table_name='t11';
call datalink.commit();
select * from lf where file = 'lk-11.txt';
select f(:'d'||'lk-11.txt');
\! sh test/linker.sh imm lk-11.txt
drop table t11;
call datalink.commit();
select f(:'d'||'lk-11.txt');

----------------------------------------------------------------------
-- the end
drop table t1, t2, t3, t4, t5, t6, t7, t8;
delete from datalink.access where dirpath = :'d';
delete from datalink.dl_directory where dirpath = :'d' and :'newdir'::boolean;
call datalink.commit();
select * from lf;
select * from nf;
select links > 0 as links, unlinks > 0 as unlinks from datalink.status;
\! sh test/linker.sh stop
\! sh test/linker.sh errors
\! sh test/linker.sh archive
\! sh test/linker.sh clean
