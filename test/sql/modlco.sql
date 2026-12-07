\pset null _null_
\set VERBOSITY default
\set CONTEXT never

SET client_min_messages = notice;
SET search_path = public,datalink;

-- changing INTEGRITY NONE to SELECTIVE checks that referenced files exist
create table modlco1 (id int, link datalink);
insert into modlco1 values
  (1, dlvalue('/var/www/datalink/installcheck/test1.txt')),
  (2, null),
  (3, dlvalue('/var/www/datalink/installcheck/no_such_file.txt'));

update datalink.columns set link_control='FILE', integrity='SELECTIVE'
 where table_name='modlco1' and column_name='link'; -- err: file does not exist
select link_control, integrity from datalink.columns where table_name='modlco1';

delete from modlco1 where id = 3;
update datalink.columns set link_control='FILE', integrity='SELECTIVE'
 where table_name='modlco1' and column_name='link'; -- ok
select link_control, integrity from datalink.columns where table_name='modlco1';

insert into modlco1 values
  (4, dlvalue('/var/www/datalink/installcheck/no_such_file.txt')); -- err: file does not exist

-- back to NONE needs no checks
update datalink.columns set link_control='NO', integrity='NONE'
 where table_name='modlco1' and column_name='link';
insert into modlco1 values
  (5, dlvalue('/var/www/datalink/installcheck/no_such_file.txt')); -- ok
select id, dlurlpathonly(link) from modlco1 order by id;

drop table modlco1;
