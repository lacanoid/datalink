--------------------------------------------------------------- ---------------
--
--  datalink
--  version 0.26.1125 lacanoid@ljudmila.org
--
--------------------------------------------------------------- ---------------

SET client_min_messages = warning;

COMMENT ON SCHEMA datalink IS 'SQL/MED DATALINK support';
GRANT USAGE ON SCHEMA datalink TO PUBLIC;
do $$
begin
  if not exists
    ( select * from pg_roles where rolname = 'datalink_web' )
  then
    create role datalink_web;
  end if;
end
$$;

--------------------------------------------------------------- ---------------
-- url type
--------------------------------------------------------------- ---------------

ALTER extension uri SET schema pg_catalog;
-- CREATE DOMAIN url AS text;
CREATE DOMAIN url AS uri;

--------------------------------------------------------------- ---------------
-- datalink type
--------------------------------------------------------------- ---------------

CREATE DOMAIN dl_linktype AS text;
CREATE DOMAIN dl_token AS uuid;

CREATE DOMAIN file_path AS text;
COMMENT ON DOMAIN file_path IS 'Absolute file system path';
ALTER  DOMAIN file_path ADD CONSTRAINT file_path_noparent  
       CHECK(value not like all('{../%,%/../%,%/..}'));
ALTER  DOMAIN file_path ADD CONSTRAINT file_path_chars     
       CHECK(not value ~* '[%*]');
ALTER  DOMAIN file_path ADD CONSTRAINT file_path_absolute  
       CHECK(length(value)=0 or value like '/%');
ALTER  DOMAIN file_path ADD CONSTRAINT file_path_noserver  
       CHECK(not value like '%//%');
/* ADD ADDITIONAL CONSTRAINTS FOR FILENAMES HERE */

-- The tokens in a path (or a file: URL): a token before the file name,
-- separated by one of ,;_:@~ (read and write paths, e.g. dir/TOKEN~name),
-- and a version token after it (dir/name#TOKEN). dir ends with a slash,
-- name is the rest (with a version token, if any). All null if there is
-- no slash in the path.
CREATE FUNCTION dl_path_token(text,
  OUT dir text, OUT token dl_token, OUT name text, OUT version dl_token)
LANGUAGE sql IMMUTABLE STRICT AS $$
select m[1], m[3]::datalink.dl_token, m[4],
       (regexp_match(m[4],'#([[:xdigit:]]{8}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{12})$','i'))[1]::datalink.dl_token
  from (select regexp_match($1,'^(.*/)(([[:xdigit:]]{8}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{12})[,;_:@~])?([^/]*)$','i') as m) x
$$;
COMMENT ON FUNCTION dl_path_token(text) IS 'Tokens in a path: before the file name (TOKEN~name), and the version token (name#TOKEN)';

/*
CREATE DOMAIN pg_catalog.datalink AS jsonb;
COMMENT ON DOMAIN pg_catalog.datalink IS 'SQL/MED DATALINK like type for storing URLs';
*/

CREATE TYPE pg_catalog.datalink;

CREATE OR REPLACE FUNCTION dl_datalink_in(cstring)
 RETURNS datalink LANGUAGE internal IMMUTABLE PARALLEL SAFE STRICT
 AS $function$jsonb_in$function$;
 
CREATE OR REPLACE FUNCTION dl_datalink_out(datalink)
 RETURNS cstring LANGUAGE internal IMMUTABLE PARALLEL SAFE STRICT
 AS $function$jsonb_out$function$;
 
CREATE OR REPLACE FUNCTION dl_datalink_recv(internal)
 RETURNS datalink LANGUAGE internal IMMUTABLE PARALLEL SAFE STRICT
 AS $function$jsonb_recv$function$;
 
CREATE OR REPLACE FUNCTION dl_datalink_send(datalink)
 RETURNS bytea LANGUAGE internal IMMUTABLE PARALLEL SAFE STRICT
 AS $function$jsonb_send$function$;
 
CREATE TYPE pg_catalog.datalink (
   INPUT = dl_datalink_in,
   OUTPUT = dl_datalink_out,
   SEND = dl_datalink_send,
   RECEIVE = dl_datalink_recv,
   TYPMOD_IN = varchartypmodin,
   TYPMOD_OUT = varchartypmodout,
   INTERNALLENGTH = VARIABLE,
   ALIGNMENT = int4,
   STORAGE = extended,
   CATEGORY = 'U',
   DELIMITER = ',',
   COLLATABLE = false
);

COMMENT ON TYPE pg_catalog.datalink
     IS 'SQL/MED DATALINK type for external file references';
create cast (datalink as jsonb) without function; 
-- create cast (datalink as jsonb) without function as implicit;
-- create cast (datalink as jsonb) with inout as implicit;
-- create cast (jsonb as datalink) with inout;

/* datalink json keys:
 a   - address, actual url
 b   - token
 c   - comment
 k   - konstruction method
 o   - previous token value
 t   - linktype, if custom
 ct  - content type
 rc  - HTTP response code
 src - original URL
*/

--------------------------------------------------------------- ---------------
-- link control options
--------------------------------------------------------------- ---------------

create type dl_link_control as enum ( 'NO','FILE' );
create type dl_integrity as enum ( 'NONE','SELECTIVE','ALL' );
create type dl_read_access as enum ( 'FS','DB' );
create type dl_write_access as enum ( 'FS','BLOCKED', 'TOKEN', 'ADMIN' );
create type dl_recovery as enum ( 'NO','YES' );
create type dl_on_unlink as enum ( 'NONE','RESTORE','DELETE' );

create cast (text as dl_link_control) with inout as implicit;
create cast (text as dl_integrity) with inout as implicit;
create cast (text as dl_read_access) with inout as implicit;
create cast (text as dl_write_access) with inout as implicit;
create cast (text as dl_recovery) with inout as implicit;
create cast (text as dl_on_unlink) with inout as implicit;

create domain dl_lco as integer;
comment on type dl_lco is 'Datalink Link Control Options as integer';

create domain whoami as name check ( value = current_user );
comment on type whoami is 'Domain which can be set only to current user';

--------------------------------------------------------------- ---------------
-- view of all datalink types

create or replace view types as
with recursive r (regtype, typtype, typmod, depth)
as (
  select oid::regtype,  t.typtype, 
         case when t.typtypmod > 0
              then t.typtypmod-4 end :: datalink.dl_lco, 
         0
    from pg_catalog.pg_type as t 
   where oid = 'pg_catalog.datalink'::regtype
  union all
  select oid::regtype,  t.typtype, 
         coalesce(
           case when t.typtypmod > 0
                then t.typtypmod-4 end :: datalink.dl_lco, 
           r.typmod
         ), 
         depth+1
    from pg_catalog.pg_type as t 
    join r on t.typbasetype = r.regtype
)
select * from r;
grant select on types to public;

--------------------------------------------------------------- ---------------
-- functions intended for constraints

-- does datalink reference a local file?
create or replace function is_local(datalink) returns boolean
language sql immutable strict as $$
  select ($1::jsonb->>'a')::text ~* '^file:(//|//localhost)?/[^/]';$$;
comment on function is_local(datalink)
     is 'The address of this datalink references a local file';

-- does datalink contain a valid URI?
create or replace function is_valid(datalink) returns boolean
language sql immutable strict as $$
 select case when ($1::jsonb->>'a')::text ilike 'file://%'
             then pg_catalog.dlurlpathonly($1)::datalink.file_path is not null
             else ($1::jsonb->>'a')::uri is not null
             end
$$;
comment on function is_valid(datalink)
     is 'The address of this datalink is a valid URI';

-- does datalink contain a succesful HTTP response code (200..299)?
create or replace function is_http_success(datalink) returns boolean
language sql immutable strict as $$
 select cast($1::jsonb->>'rc' as int) between 200 and 299 $$;
comment on function is_http_success(datalink)
     is 'The HTTP return code of this datalink indicates success';

--------------------------------------------------------------- ---------------
-- link control options
--------------------------------------------------------------- ---------------

CREATE TABLE link_control_options (
  lco dl_lco primary key,
  link_control dl_link_control,
  integrity dl_integrity,
  read_access dl_read_access,
  write_access dl_write_access,
  recovery dl_recovery,
  on_unlink dl_on_unlink
);
comment on table link_control_options
     is 'Valid combinations of Datalink Link Control Options';
grant select on link_control_options to public;

--------------------------------------------------------------- ---------------
-- helper functions
--------------------------------------------------------------- ---------------

CREATE FUNCTION dl_lco(
  link_control dl_link_control DEFAULT 'NO'::dl_link_control, 
  integrity dl_integrity DEFAULT 'NONE'::dl_integrity, 
  read_access dl_read_access DEFAULT 'FS'::dl_read_access, 
  write_access dl_write_access DEFAULT 'FS'::dl_write_access, 
  recovery dl_recovery DEFAULT 'NO'::dl_recovery, 
  on_unlink dl_on_unlink DEFAULT 'NONE'::dl_on_unlink) 
RETURNS dl_lco
LANGUAGE sql IMMUTABLE
AS $_$
 select cast (trunc(
   (case $2 when 'ALL' then 2
            when 'SELECTIVE' then 1
            when 'NONE' then 0 else 0 end)
   + 10 * (  
      (case $4
       when 'ADMIN' then 3
       when 'TOKEN' then 2
       when 'BLOCKED' then 1
       when 'FS' then 0
       else 0 end)
      + 4 * (case $3 when 'DB' then 1 when 'FS' then 0 else 0 end)
      + 10 * (
        (case $5 when 'YES' then 1 when 'NO' then 0 else 0 end)
        + (case $6
           when 'DELETE' then 2
           when 'RESTORE' then 0
           when 'NONE' then 0 else 0 end)
      ))
    ) as datalink.dl_lco)
$_$;

COMMENT ON FUNCTION dl_lco(
  dl_link_control,dl_integrity,dl_read_access,dl_write_access,dl_recovery,dl_on_unlink)
IS 'Calculate dl_lco from enumerated options';

--------------------------------------------------------------- ---------------
-- find dl_lco for a column
create or replace function dl_lco(
  regclass regclass,column_name name) returns dl_lco
as $$
 select coalesce(
          dt.typmod,
          case when atttypmod > 0 then atttypmod-4 else 0 end :: datalink.dl_lco
        ) as lco
  from pg_attribute a
  join pg_type t on (t.oid=a.atttypid)
  join datalink.types dt ON (dt.regtype = t.oid)
 where attrelid = $1 and attname = $2
   and attnum > 0 and not attisdropped
$$ language sql;
COMMENT ON FUNCTION dl_lco(regclass, name) 
IS 'Find dl_lco for a table column';

--------------------------------------------------------------- ---------------
-- find dl_lco for a datalink
CREATE OR REPLACE FUNCTION dl_lco(datalink) 
RETURNS dl_lco LANGUAGE sql 
SECURITY DEFINER
AS $function$
select coalesce((select lco
                   from datalink.dl_linked_files f 
                  where f.token = ($1::jsonb->>'b')::datalink.dl_token)
               ,0)::datalink.dl_lco
$function$
set search_path=pg_catalog,pg_temp
;
COMMENT ON FUNCTION dl_lco(datalink) 
IS 'Find dl_lco for a linked datalink';

--------------------------------------------------------------- ---------------
-- expand lco into individual options
CREATE FUNCTION link_control_options(dl_lco) 
RETURNS link_control_options
LANGUAGE sql stable AS $_$
select * from datalink.link_control_options where lco = $1
$_$;

COMMENT ON FUNCTION link_control_options(dl_lco)
IS 'Calculate link_control_options from dl_lco';

--------------------------------------------------------------- ---------------
-- get link_control_options for a linked datalink
CREATE OR REPLACE FUNCTION link_control_options(datalink)
 RETURNS link_control_options
 LANGUAGE sql stable
AS $function$
select lco.*
  from datalink.link_control_options lco
 where lco.lco = datalink.dl_lco($1)
$function$
;

COMMENT ON FUNCTION link_control_options(datalink)
IS 'Get link_control_options for a linked datalink';

--------------------------------------------------------------- ---------------
-- init options table
--------------------------------------------------------------- ---------------

-- initialize valid link control options
insert into link_control_options 
with l as (
select datalink.dl_lco(link_control=>lc,integrity=>itg,
                       read_access=>ra,write_access=>wa,
                       recovery=>rec,on_unlink=>unl
                       ),* 
from
    unnest(array['NO','FILE']) as lc,
    unnest(array['NONE','SELECTIVE','ALL']) as itg,
    unnest(array['FS','DB']) as ra,
    unnest(array['FS','BLOCKED','TOKEN','ADMIN']) as wa,
    unnest(array['NO','YES']) as rec,
    unnest(array['NONE','RESTORE','DELETE']) as unl
)
-- valid option combinations per SQL/MED 2011 
select distinct * from l
 where lc='NO'    and itg='NONE'      and ra='FS' and wa='FS'
                  and unl='NONE'      and rec='NO'
    or lc='FILE'  and itg='SELECTIVE' and ra='FS' and wa='FS'
                  and unl='NONE'      and rec='NO'
    or lc='FILE'  and itg='ALL'       and (
          ra='FS' and wa='FS'      and unl='NONE' and rec='NO'
       or ra='FS' and wa='BLOCKED' and unl='RESTORE'
       or ra='DB' and wa<>'FS'     and unl<>'NONE'
    )
--    and not (rec='NO' and unl='DELETE')
 order by dl_lco
;

-- is class adminable (owned or we are superuser)
CREATE FUNCTION has_class_privilege(my_class regclass) RETURNS boolean
    LANGUAGE sql
    AS $_$
select case
       when current_setting('is_superuser')::boolean then true
       when (select rolsuper
               from pg_roles where oid = current_role::regrole) then true
       else (select relowner = current_role::regrole
               from pg_class where oid = $1)
       end
$_$;

--------------------------------------------------------------- ---------------
-- views
--------------------------------------------------------------- ---------------
-- internal datalink columns view
CREATE VIEW dl_columns AS
 SELECT c.relowner::regrole AS table_owner,
    s.nspname AS schema_name,
    c.relname AS table_name,
    a.attname AS column_name,
    dl_lco(c.oid::regclass,a.attname::name) AS lco,
    a.attnum,
--    a.atttypmod,
    a.attoptions,
    a.attfdwoptions,
    c.oid::regclass AS regclass,
    a.atttypid::regtype as regtype,
    col_description(c.oid, (a.attnum)::integer) AS comment
   FROM pg_class c
   JOIN pg_namespace s ON (s.oid = c.relnamespace)
   JOIN pg_attribute a ON (c.oid = a.attrelid)
   JOIN pg_type t ON (t.oid = a.atttypid)
   JOIN datalink.types dt ON (dt.regtype = t.oid)
   LEFT JOIN pg_attrdef def ON (c.oid = def.adrelid AND a.attnum = def.adnum)
  WHERE (c.relkind = any('{r,p}') AND a.attnum > 0 AND NOT a.attisdropped)
  ORDER BY s.nspname, c.relname, a.attnum;

--------------------------------------------------------------- ---------------
-- user datalink columns view
CREATE VIEW columns AS
SELECT
    cast(regclass as text) as table_name,
    column_name,
    lco.link_control,
    lco.integrity,
    lco.read_access,
    lco.write_access,
    lco.recovery,
    lco.on_unlink
 FROM datalink.dl_columns c
 LEFT JOIN link_control_options lco ON lco.lco=coalesce(c.lco,0)
WHERE datalink.has_class_privilege(regclass);

COMMENT ON VIEW columns
 IS 'Link Control Options for datalink columns, updatable';

grant select on columns to public;
grant update on columns to public;

--------------------------------------------------------------- ---------------
-- triggers we might need to setup
CREATE FUNCTION dl_trigger_advice(
    OUT owner name, OUT regclass regclass, 
    OUT valid boolean, OUT needed boolean,
    OUT identifier name, OUT links bigint, OUT mco int, OUT sql_advice text) 
    RETURNS SETOF record
    LANGUAGE sql
    AS $$
WITH
 triggers AS (
         SELECT c0_1.oid,
                t0.tgname
           FROM pg_trigger t0
           JOIN pg_class c0_1 ON t0.tgrelid = c0_1.oid
          WHERE t0.tgname = '~RI_DatalinkTrigger'::name
      AND datalink.has_class_privilege(c0_1.oid)
 ),
 classes AS (
         SELECT dl_columns.regclass,
                count(*) AS count,
                max(dl_columns.lco) AS mco
           FROM datalink.dl_columns dl_columns
          WHERE datalink.has_class_privilege(dl_columns.regclass)
          GROUP BY dl_columns.regclass
 ),
 dl_triggers AS (
         SELECT c0.relowner::regrole::name AS owner,
                (COALESCE(c.regclass, t.oid))::regclass AS regclass,
                COALESCE(c.count, (0)::bigint) AS links,
                c.mco,
                t.tgname
           FROM triggers t
           FULL JOIN classes c ON (t.oid = c.regclass)
           JOIN pg_class c0 ON (c0.oid = COALESCE(c.regclass, t.oid))
          ORDER BY COALESCE(c.regclass, t.oid)::regclass::text
 )
SELECT 
    owner,
    regclass AS regclass,
--    not (tgname is null or links = 0) as valid,
    (tgname is null and mco=0) or (tgname is not null and mco>0) as valid,
    links>0 and mco>0 as needed,
    tgname AS identifier,
    links,
    mco,
    case when tgname is not null then
      format(e'DROP TRIGGER IF EXISTS %I ON %s; ', tgname, regclass::text) ||
      format(e'DROP TRIGGER IF EXISTS %I ON %s;\n', tgname||'2', regclass::text)
    else '' end ||
    case when links>0 and mco > 0 then
      format(e'CREATE TRIGGER %I BEFORE INSERT OR UPDATE OR DELETE ON %s' || 
             e' FOR EACH ROW EXECUTE PROCEDURE datalink.dl_trigger_table();\n', 
             '~RI_DatalinkTrigger', regclass::text) ||
      format(e'CREATE TRIGGER %I BEFORE TRUNCATE ON %s' || 
             e' FOR EACH STATEMENT EXECUTE PROCEDURE datalink.dl_trigger_table();',
             '~RI_DatalinkTrigger2', regclass::text) 
    else '' end
    AS sql_advice
   FROM dl_triggers
$$
set search_path=pg_catalog,pg_temp
;

--------------------------------------------------------------- ---------------
-- linked files
--------------------------------------------------------------- ---------------
CREATE TYPE file_link_state AS ENUM (
    'LINK','LINKED','ERROR','UNLINK'
);
create table dl_linked_files (
  path file_path primary key,
  state file_link_state not null default 'LINK',
  cons "char",
  size bigint,
  mtime timestamptz,
  txid xid8 not null default pg_current_xact_id(),
  token dl_token not null unique,
  lco dl_lco not null references datalink.link_control_options,
  attrelid regclass not null,
  attnum smallint not null,
  address text[] unique,
  fstat jsonb,
  info jsonb,
  err jsonb
);
/* cons(truction) values:
   null - dlvalue() function
   w    - write() functions
   r    - dlreplacecontent() function
   n    - dlnewcopy() function
   m    - automatically linked by modlco()
*/
-- index for datalinker
create index dl_linked_files_txid on dl_linked_files (txid) 
 where state = ANY ('{LINK,UNLINK}'::file_link_state[]);

create view linked_files as
select path,
       c.relowner::regrole as owner,
       state,
       lco.read_access as read_access,
       lco.write_access as write_access,
       lco.recovery,
       lco.on_unlink,
       a.attrelid::regclass as regclass,
       a.attname,
       jsonb_pretty(lf.err)::json as err
  from datalink.dl_linked_files  lf
  join datalink.link_control_options lco on lco.lco=coalesce(lf.lco,0)
  join pg_class c on c.oid = lf.attrelid
  join pg_attribute a using (attrelid,attnum)
 where datalink.has_class_privilege(attrelid);
comment on view linked_files
     is 'Currently linked files';

grant select on linked_files to public;

--------------------------------------------------------------- ---------------

CREATE OR REPLACE FUNCTION stat(file_path file_path,
   OUT dev bigint, OUT inode bigint, OUT mode integer, 
   OUT typ "char", OUT nlink integer,
   OUT uid integer, OUT gid integer,
   OUT rdev integer, OUT size numeric, 
   OUT atime numeric, OUT mtime numeric, OUT ctime numeric,
   OUT blksize integer, OUT blocks bigint)
   RETURNS record
  LANGUAGE plperlu
   STRICT
   AS $function$
## use Date::Format;

use Time::HiRes ();
my ($filename) = @_;
unless(-e $filename) { return undef; }
# with the fractions of a second of the times, so that versions written
# within the same second still have an order (see revisions())
my (@s) = Time::HiRes::lstat($filename);
my $typs="?pc?d?b?-?l?s???"; # file types as shown by ls(1)
return {
 'dev'=>$s[0],'inode'=>$s[1],
 'mode'=>($s[2] & 07777),
 'typ'=>substr($typs,(($s[2] & 0170000)>>12),1),
 'nlink'=>$s[3],
 'uid'=>$s[4],'gid'=>$s[5],
 'rdev'=>$s[6],'size'=>$s[7],
## 'atime'=>time2str("%C",$s[8]),'mtime'=>time2str("%C",$s[9]),'ctime'=>time2str("%C",$s[10]),
 'atime'=>$s[8],'mtime'=>$s[9],'ctime'=>$s[10],
 'blksize'=>$s[11],'blocks'=>$s[12]
};
$function$;
COMMENT ON FUNCTION stat(file_path) IS 'Return info record from stat(2)';

CREATE OR REPLACE FUNCTION stat(link datalink,
   OUT dev bigint, OUT inode bigint,
   OUT mode integer, OUT typ "char", OUT nlink integer,
   OUT uid integer, OUT gid integer,
   OUT rdev integer, OUT size numeric, 
   OUT atime numeric, OUT mtime numeric, OUT ctime numeric,
   OUT blksize integer, OUT blocks bigint)
   RETURNS record
  LANGUAGE sql
   STRICT
   AS $$
    select * from datalink.stat(pg_catalog.dlurlpathonly($1))
$$;
COMMENT ON FUNCTION stat(datalink) IS 'Return info record from stat(2)';

-- return most appropriate path to a file 
-- return NULL if file does not exist
create or replace function filepath(datalink) returns text as $$
declare p text;
begin
  if datalink.is_local($1) then
    p := datalink.filepathwrite($1);
    if (datalink.stat(p)).size is not null then return p; end if;
    p := pg_catalog.dlurlpathonly($1);
    if (datalink.stat(p)).size is not null then return p; end if;
  end if;
  return null;
end
$$ language plpgsql strict;
comment on function filepath(datalink)
     is 'Returns the read file path from DATALINK value';

--------------------------------------------------------------- ---------------
-- link a file to SQL
-- the directory of postgres itself a path is in (the data directory or a
-- tablespace), if any. Nothing there is ever linked: there are the files
-- of the database. (The datalinker checks resolved paths, and the home of
-- the postgres user, as well.)
create function dl_postgres_dir(file_path)
returns text
language sql stable strict security definer
set search_path=pg_catalog,pg_temp
as $$
select d from (
  select current_setting('data_directory') as d
  union all
  select pg_tablespace_location(oid) from pg_tablespace
) t
 where d <> '' and ($1::text = d or starts_with($1::text, rtrim(d,'/')||'/'))
 limit 1
$$;
revoke execute on function dl_postgres_dir from public;

-- the first symbolic link in a path below its prefix, if any. The
-- datalinker follows no symbolic links below a prefix (the prefix itself
-- may be reached through some).
create function dl_path_symlink(file_path)
returns text
language plperlu stable strict security definer
as $$
my ($path) = @_;
my $q = spi_prepare(q{
  select prefix::text from datalink.dl_prfx
   where starts_with($1,prefix::text) and right(prefix,1) = '/'
   order by length(prefix) desc limit 1 }, 'text');
my $r = spi_exec_prepared($q,$path);
spi_freeplan($q);
return undef unless $r->{processed};
my $p = $r->{rows}[0]{prefix};
my $rest = substr($path,length($p));
$p =~ s|/+$||;
for my $c (split m|/|, $rest) {
  next if $c eq '';
  $p .= "/$c";
  return $p if -l $p;
}
return undef;
$$;
revoke execute on function dl_path_symlink from public;

create function dl_file_link(file_path file_path,
                             my_token dl_token,
                             my_cons "char",
                             my_lco dl_lco,
                             my_regclass regclass,my_attname name)
returns boolean
language plpgsql as
$$
declare
 r record;
 fstat jsonb;
 my_address text[];
 my_attnum smallint;
 my_mtime timestamptz;
 my_size bigint;
 my_owner regrole;
 lco datalink.link_control_options;
begin
-- raise notice 'DATALINK LINK:%:%',format('%s.%I',regclass::text,attname),file_path;
-- raise notice 'DATALINK LINK:%',file_path;

 lco := datalink.link_control_options(my_lco);
   if datalink.dl_postgres_dir(file_path) is not null then
        raise exception 'DATALINK EXCEPTION - referenced file not valid' 
              using errcode = 'HW007',
                    detail = format('"%s" is in "%s", a directory of postgres itself',
                                    file_path,datalink.dl_postgres_dir(file_path)),
                    hint = 'files of the database cannot be linked';
   end if;
-- if (lco.write_access >= 'BLOCKED' then
   if not datalink.has_valid_prefix(file_path) THEN
        raise exception 'DATALINK EXCEPTION - referenced file not valid' 
              using errcode = 'HW007',
                    detail = format('unknown path prefix for "%s"',file_path),
                    hint = 'run "dlfs add" to add prefixes';
   end if;
-- end if;
   if datalink.dl_path_symlink(file_path) is not null then
        raise exception 'DATALINK EXCEPTION - referenced file not valid' 
              using errcode = 'HW007',
                    detail = format('"%s" is a symbolic link, in "%s"',
                                    datalink.dl_path_symlink(file_path),file_path),
                    hint = 'symbolic links are not followed below a prefix';
   end if;
 fstat := row_to_json(datalink.stat(file_path||'#'||my_token))::jsonb;
 if fstat is null then
   fstat := row_to_json(datalink.stat(file_path))::jsonb;
 end if;
 -- check for stat() failure
 if fstat is null then
      raise exception 'DATALINK EXCEPTION - referenced file not valid' 
            using errcode = 'HW007',
                  detail = format('stat failed for "%s"',file_path);
 end if;
 -- only regular files are linked (INTEGRITY ALL); a directory can be
 -- referenced with INTEGRITY SELECTIVE, which does not link
 if fstat->>'typ' = 'd' then
      raise exception 'DATALINK EXCEPTION - referenced file not valid' 
            using errcode = 'HW007',
                  detail = format('"%s" is a directory: only regular files can be linked',file_path),
                  hint = 'use INTEGRITY SELECTIVE to reference directories';
 elsif fstat->>'typ' is distinct from '-' then 
      raise exception 'DATALINK EXCEPTION - referenced file not valid' 
            using errcode = 'HW007',
                  detail = format('"%s" is not a regular file, but "%s"',file_path,fstat->>'typ');
 end if;
 -- warn about setuid, setgid and sticky bits, which the datalinker does not restore
 if ((fstat->>'mode')::integer & 3584) <> 0 then
      raise warning 'DATALINK WARNING - linked file has setuid, setgid or sticky bits' 
            using detail = format('file "%s" has mode %s%s%s%s',file_path,
                                  ((fstat->>'mode')::integer >> 9) & 7,
                                  ((fstat->>'mode')::integer >> 6) & 7,
                                  ((fstat->>'mode')::integer >> 3) & 7,
                                  (fstat->>'mode')::integer & 7),
                  hint = 'the datalinker removes these bits, at the latest when the file is unlinked, and does not restore them';
 end if;
 select relowner into my_owner from pg_class where oid = my_regclass;
 -- check for REFERENCES privilege, needed when the datalinker changes the file
 if lco.write_access >= 'BLOCKED'
    and not (select rolsuper from pg_roles where oid = my_owner)
    and not datalink.has_file_privilege(my_owner,file_path,'references',false)
 then raise exception
                'DATALINK EXCEPTION - REFERENCES permission denied on directory %',
                format(e'\nPATH:  %s\nROLE:  %I',file_path,my_owner)
                using errcode = 'HW008',
                      detail = 'references permission for table owner is required on directory to link files with WRITE ACCESS BLOCKED, TOKEN or ADMIN',
                      hint = 'add appropriate entry in table datalink.access';
 end if;
 -- check for DELETE privilege
 if lco.on_unlink = 'DELETE' then
   if not datalink.has_file_privilege(my_owner,file_path,'delete',false)
   then raise exception
                'DATALINK EXCEPTION - DELETE permission denied on directory %',
                format(e'\nPATH:  %s\nROLE:  %I',file_path,my_owner) 
                using errcode = 'HW005', 
                      detail = 'delete permission for table owner is required on directory',
                      hint = 'add appropriate entry in table datalink.access';
   end if; -- has not privilege
 end if; -- on unlink delete

 my_address := array[fstat->>'dev',fstat->>'inode'];
 my_size := fstat->>'size';
 my_mtime := to_timestamp(cast(fstat->>'mtime' as double precision));

 select attnum
   from pg_attribute where attname=my_attname and attrelid=my_regclass
   into my_attnum;
   
 select * into r
   from datalink.dl_linked_files
   join pg_attribute a using (attrelid,attnum)
  where path = file_path or address = my_address
    for update of dl_linked_files;
 if not found then
  -- not found in dl_linked_files
  insert into datalink.dl_linked_files (token,path,lco,attrelid,attnum,address,size,mtime,cons)
  values (my_token,file_path,my_lco,my_regclass,my_attnum,my_address,my_size,my_mtime,my_cons)
  on conflict do nothing;
  if found then
    notify "datalink.linker_jobs";
  else
    -- LOST RACE: the select above found nothing, but a concurrent transaction
    -- linked this file (or another name for it) before our insert. We waited
    -- for it to commit, so its row is visible now. Report it the same way as
    -- an already linked file is reported below.
    select * into r
      from datalink.dl_linked_files
      join pg_attribute a using (attrelid,attnum)
     where path = file_path or address = my_address;
    raise exception 'DATALINK EXCEPTION - external file already linked' 
      using errcode = 'HW002', 
      detail = format('from %s.%s as ''%s'' (linked concurrently)',
                      r.attrelid::text,coalesce(r.attname::text,'?'),r.path);
  end if;
 else -- found in dl_linked_files
  -- already linked ?
  if r.state in ('LINK','LINKED') then
    raise exception 'DATALINK EXCEPTION - external file already linked' 
      using errcode = 'HW002', 
      detail = format('from %s.%I as ''%s''',r.attrelid::text,r.attname,r.path);
    return false;
  -- scheduled for unlinking by datalinker but not processed yet
  elsif r.state in ('UNLINK') then
     -- unlinked, but the datalinker has not got to it yet: link it again.
     -- The same version with the same options is simply linked again.
     -- A new version or other link control options (another column, or
     -- modlco()) make it a relink: the datalinker restores the file as
     -- it was before it was linked, and links it as asked now.
     if r.token is not distinct from my_token and r.lco is not distinct from my_lco
     then -- same file and protection
        update datalink.dl_linked_files
           set state='LINKED',
               attrelid=my_regclass,
               attnum=my_attnum,
               address=my_address,
               size=my_size,
               mtime=my_mtime,
               cons=my_cons,
               txid=default
         where path = file_path and state='UNLINK';
        notify "datalink.linker_jobs";
     else -- relink
        update datalink.dl_linked_files
           set state='LINK',
               token=my_token,
               lco=my_lco,
               attrelid=my_regclass,
               attnum=my_attnum,
               address=my_address,
               size=my_size,
               mtime=my_mtime,
               cons=my_cons,
               txid=default
         where path = file_path and state='UNLINK';
        notify "datalink.linker_jobs";
     end if; -- token changed

  else -- other link state
      raise exception 'DATALINK EXCEPTION' 
            using errcode = 'HW000', 
                  detail = format('unknown link state %s',r.state);
      return false;
  end if;
 end if; -- if found
 raise notice 'DATALINK LINK:%',file_path;
 return true;
end
$$;
revoke execute on function dl_file_link from public;

--------------------------------------------------------------- ---------------
-- unlink a file from SQL
create function dl_file_unlink(file_path file_path)
returns boolean as
$$
declare
 r record;
 my_owner regrole;
begin
 raise notice 'DATALINK UNLINK:%',file_path;

 select * into r
   from datalink.dl_linked_files
   join datalink.link_control_options using (lco)
  where path = file_path
    for update of dl_linked_files;
 if not found then
        raise exception 'DATALINK EXCEPTION - external file not linked' 
        using errcode = 'HW001', 
              detail = file_path;
 else
  -- check for file delete privilege
  if r.state in ('LINK','LINKED') and r.on_unlink = 'DELETE' then
      select relowner into my_owner from pg_class where oid = r.attrelid;
      if my_owner is not null
         and not datalink.has_file_privilege(my_owner,file_path,'delete',false)
      then raise exception
                 'DATALINK EXCEPTION - DELETE permission denied on directory %',
                 format(e'\nPATH:  %s\nROLE:  %I',file_path,my_owner) 
           using errcode = 'HW005', 
                 detail = 'delete permission for table owner is required on directory',
                 hint = 'add appropriate entry in table datalink.access';
      end if; -- has not privilege
  end if; -- on unlink delete

  if r.state = 'LINK' then
   -- previously linked
   update datalink.dl_linked_files
      set state = 'UNLINK',
          token = cast(info->>'token' as datalink.dl_token),
          lco   = cast(info->>'lco' as datalink.dl_lco),
          txid  = default
    where path  = file_path and info is not null
      and state = 'LINK';
   -- not yet linked, schedule to delete
   update datalink.dl_linked_files
      set state = 'UNLINK',
          txid  = default
    where path  = file_path and info is null
-- FIXME: needed for $opt_O to work in transaction
--        currently breaks many tests
      and r.on_unlink = 'DELETE'
--    and ( r.on_unlink = 'DELETE' or r.read_access = 'DB' )
      and state = 'LINK';
   -- not yet linked, delete
   delete from datalink.dl_linked_files
    where path  = file_path and info is null
      and state = 'LINK';

  elsif r.state = 'LINKED' then
   update datalink.dl_linked_files
      set state = 'UNLINK',
          txid  = default
    where path  = file_path and state = 'LINKED';

  elsif r.state = 'ERROR' then
   delete from datalink.dl_linked_files
    where path  = file_path and state = 'ERROR';

  elsif r.state = 'UNLINK' then
        raise exception 'DATALINK EXCEPTION - waiting for datalinker' 
              using errcode = 'HW000', 
                    detail = format(
                              'file ''%s'' is waiting for unlink by the datalinker process',
                              r.path),
                      hint = 'start datalinker with "dlfs start"';

  else
      raise exception 'DATALINK EXCEPTION' 
            using errcode = 'HW000', 
                  detail = format('unknown link state %s',r.state);
  end if;
 end if;
 notify "datalink.linker_jobs";
 return true;
end
$$ language plpgsql strict;
revoke execute on function dl_file_unlink from public;

--------------------------------------------------------------- ---------------
-- uri functions
--------------------------------------------------------------- ---------------
/*
CREATE OR REPLACE FUNCTION uri_get(url text, part text)
 RETURNS text
  LANGUAGE plperlu
  AS $function$
use URI;
use File::Basename;

my $u=URI->new($_[0]);
my $part=$_[1]; $part=lc($part);

# common
 if($part eq 'path') { return $u->path; }
 if($part eq 'fragment') { return $u->fragment; }
my $scheme=$u->scheme;
 if($part eq 'scheme') { return $u->has_recognized_scheme?$scheme:undef; }

my $v = eval {
 if($part eq 'authority') { return $u->authority; }
 if($part eq 'user') { return $u->user(); }
 if($part eq 'userinfo') {
  if($scheme eq 'file') { my $r=$u->host; $r=~s/@.*$//; return $r?$r:undef; }
  return $u->userinfo();
 }
 if($part eq 'host') { my $r=$u->host; $r=~s/^.*@//; return $r; }
 if($part eq 'server') { return $u->host; }
 if($part eq 'domain') { my $d = $u->host; $d=~s|^[^\.]*\.||; return $d; }
 if($part eq 'port') { return $u->port; }
 if($part eq 'host_port') { return $u->host_port(); }
 if($part eq 'dirname') { return dirname($u->path); }
if(!($scheme eq 'data')) {
 if($part eq 'basename') { return basename($u->path()); }
 if($part eq 'filename') { return (fileparse($u->path()))[0]; }
 if($part eq 'media_type') { return undef; }
 if($part eq 'dirname') { return dirname($u->path); }
} else { # data:
 if($part eq 'basename') { return undef; }
 if($part eq 'filename') { return undef; }
 if($part eq 'media_type') { return $u->media_type; }
 if($part eq 'dirname') { return $u->media_type; }
}
 if($part eq 'dir') { return $u->dir; }
 if($part eq 'file') { return $u->file; }
 if($part eq 'suffix') { return (fileparse($u->path()))[2]; }
 if($part eq 'path_query') { return $u->path_query(); }
 if($part eq 'query') { return $u->query(); }
 if($part eq 'query_form') { return $u->query_form(); }
 if($part eq 'query_keywords') { return $u->query_keywords(); }
 if($part eq 'token') { return $u->fragment(); }
 if($part eq 'canonical') {
  if($u->query() eq '') { $u->query(undef); }
  if($u->fragment() eq '') { $u->fragment(undef); }
  my $c = $u->canonical; return "$c";
 }
 else { elog(ERROR,"Unknown part '$part'."); }
};
if($part eq 'canonical') { return $u->canonical->as_string; }
return $v;

elog(ERROR,"Unknown part '$_[1]'.");
return undef;

$function$
;
*/
CREATE OR REPLACE FUNCTION uri_get(url text, part text)
 RETURNS text LANGUAGE SQL immutable strict AS $$
  select datalink.uri_get($1::uri,$2)
$$;
COMMENT ON FUNCTION uri_get(text,text) IS 'Get (extract) parts of URI';
--------------------------------------------------------------- ---------------

CREATE OR REPLACE FUNCTION uri_get(url uri, part text)
  RETURNS text LANGUAGE sql IMMUTABLE STRICT AS $$
   select case part
          when 'scheme' then uri_scheme($1)
          when 'server' then format('%s%s',uri_host($1),':'||uri_port($1))
          when 'userinfo' then uri_userinfo($1)
          when 'host' then uri_host($1)
          when 'port' then uri_port($1)::text
          when 'path' then uri_unescape(uri_path($1))
          when 'suffix'
          then (regexp_match(uri_unescape(uri_path($1)),'^.*(\.[^/]*)$'))[1]
          when 'basename'
          then regexp_replace(nullif(uri_unescape(
                               to_json(uri_path_array($1))->>-1
                              ),''), '(\.[^/]*)$','')
          when 'filename'
          then nullif(uri_unescape(to_json(uri_path_array($1))->>-1),'')
          when 'dirname'
          then regexp_replace(uri_unescape(uri_path($1)),'^(.*)/.*$','\1/')       
          when 'query' then uri_unescape(uri_query($1))
          when 'fragment' then uri_unescape(uri_fragment($1))
          when 'token' then uri_unescape(uri_fragment($1))
          when 'canonical' then uri_normalize($1)::text -- DEPRECATED
          when 'normal' then uri_normalize($1)::text
          when 'uri' then $1::text
          when 'url' then $1::text
          -- without fragment
          when 'only' then regexp_replace(uri_normalize($1)::text,'#.*','')
          end $$;
COMMENT ON FUNCTION uri_get(uri,text) IS 'Get (extract) parts of URI';

CREATE OR REPLACE FUNCTION uri_get(link datalink, part text)
 RETURNS text LANGUAGE sql IMMUTABLE STRICT AS $$
  select datalink.uri_get(($1::jsonb->>'a')::uri,$2) $$;

COMMENT ON FUNCTION uri_get(datalink,text) IS 'Get (extract) parts of datalink URI';

--------------------------------------------------------------- ---------------

CREATE OR REPLACE FUNCTION uri_set(url text, part text, val text)
 RETURNS text LANGUAGE SQL immutable strict AS $$
  select datalink.uri_set($1::uri,$2,$3)
$$;
COMMENT ON FUNCTION uri_set(text,text,text) IS 'Set (replace) parts of URI';

CREATE OR REPLACE FUNCTION uri_set(url uri, part text, val text)
 RETURNS text
  LANGUAGE plperlu
  AS $function$
  use URI;
  my $u=$_[0];
  my $part=$_[1]; $part=lc($part);
  my $v=$_[2];
  if($part eq 'src') {
   $u = URI->new_abs($v,$u);
   return $u->as_string;
  }
  $u = URI->new($u);
  if($part eq 'uri' || $part eq 'url') {
    $u = URI->new($v); return $u->as_string;
  }
  elsif($part eq 'scheme') { $u->scheme($v); }
  elsif($part eq 'server') {  $u->host($v); }
  elsif($part eq 'authority') {  $u->authority($v); }
  elsif($part eq 'path_query') {  $u->path_query($v); }
  elsif($part eq 'userinfo') {  $u->userinfo($v); }
  elsif($part eq 'host') {  $u->host($v); }
  elsif($part eq 'port') {  $u->port($v); }
  elsif($part eq 'host_port') {  $u->host_port($v); }
  elsif($part eq 'path') {  $u->path($v); }
  elsif($part eq 'suffix') {
    my $p=$u->path();
    $p=~s|(\.[^/\.]*)$||;
    $v=~s|^\.||;
    $p.='.'.$v;
    $u->path($p);
  }
  elsif($part eq 'basename') {  
    my $p=$u->path();
    $p=~s|(\.[^/\.]*)$||; my $ext=$1;
    $p=~s|/[^/]*$||;
    $p.='/'.$v.$ext;
    $u->path($p);
  }
  elsif($part eq 'filename') {  
    my $p=$u->path(); $p=~s|/[^/]*$||;
    $p.='/'.$v;
    $u->path($p);
  }
  elsif($part eq 'query') {  $u->query($v); }
  elsif($part eq 'query_form') {  $u->query_form($v); }
  elsif($part eq 'query_keywords') {  $u->query_keywords($v); }
  elsif($part eq 'fragment') {  $u->fragment($v); }
  elsif($part eq 'token') {  $u->fragment($v); }
  else { elog(ERROR,"Unknown part '$part'."); }
  return $u->as_string;
  $function$
  ;
COMMENT ON FUNCTION uri_set(uri,text,text) IS 'Set (replace) parts of URI';

CREATE OR REPLACE FUNCTION datalink.uri_set(link datalink, part text, val text)
 RETURNS datalink LANGUAGE plpgsql IMMUTABLE
AS $function$
begin
  link := jsonb_set(
    $1::jsonb, array['a'],to_jsonb(
    datalink.uri_set(($1::jsonb->>'a')::uri,$2,$3))
  );
  return link;
end
$function$
;
COMMENT ON FUNCTION uri_set(datalink,text,text) IS 'Set (replace) parts of datalink URI, returns datalink!';

--------------------------------------------------------------- ---------------
CREATE OR REPLACE FUNCTION iri(iri text) RETURNS text language sql strict as $$
 SELECT datalink.uri_set('/','src',$1) $$;
COMMENT ON FUNCTION iri(text)
     IS 'Convert IRI (unicode characters) to URI (escaped)';

--------------------------------------------------------------- ---------------
-- event triggers
--------------------------------------------------------------- ---------------

CREATE FUNCTION dl_trigger_event() 
RETURNS event_trigger LANGUAGE plpgsql 
SECURITY DEFINER 
AS $$
declare
 obj record;
 js json;
 has_values boolean;
 roles oid[];
begin
-- RAISE NOTICE 'DATALINK EVENT [%] TAG [%] ROLE % %', tg_event, tg_tag, current_role, current_setting('is_superuser');

 if tg_event = 'ddl_command_end' then

 if tg_tag in ('CREATE TABLE','CREATE TABLE AS','SELECT INTO','ALTER TABLE') 
 then
  -- create table as and select into copy the values before the triggers exist,
  -- so the files would not be linked from the new table
  if tg_tag in ('CREATE TABLE AS','SELECT INTO') then
   for obj in
     select c.regclass, c.column_name
       from pg_event_trigger_ddl_commands() d
       join datalink.dl_columns c on (c.regclass = d.objid)
       join datalink.link_control_options o on (o.lco = c.lco)
      where d.object_type = 'table' and o.integrity = 'ALL'
   loop
     execute format('select exists (select from %s where %I is not null)',
                    obj.regclass, obj.column_name)
        into has_values;
     if has_values then
       raise exception 'DATALINK EXCEPTION'
             using errcode = 'HW000',
             detail = format('%s cannot copy datalinks with INTEGRITY ALL into %s (%I)',
                             tg_tag, obj.regclass, obj.column_name),
             hint = 'create the table first, then use INSERT ... SELECT, or cast the column to datalink';
     end if;
   end loop;
  end if;

  -- update triggers on tables with datalinks
   for obj in select * from datalink.dl_trigger_advice()
   where not valid
   loop
     RAISE NOTICE 'DATALINK DDL:% on %','TRIGGER',obj.regclass;
     execute obj.sql_advice;
   end loop;
        -- mark datalink triggers as internal
     update pg_trigger 
        set tgisinternal = true  
      where tgisinternal is distinct from true 
        and tgname like '%RI_DatalinkTrigger%';

   if tg_tag = 'ALTER TABLE' then
    with info as (
      select classid::regclass,objid,objsubid,
             command_tag,object_type,schema_name,object_identity,
             in_extension
        from pg_event_trigger_ddl_commands()
    )
    select json_agg(row_to_json(info)) 
       from info 
       into js;
--    RAISE NOTICE 'ALTER TABLE %',js;
   end if; -- alter table
      
   -- check if there are invallid link control options
   if exists(
        select regclass from datalink.dl_columns 
        where lco not in (select lco from datalink.link_control_options)
      ) then
      raise exception 'DATALINK EXCEPTION' 
            using errcode = 'HW000',
            detail = format('Invalid link control options'),
            hint = 'see table datalink.link_control_options for valid link control options';
   end if;

   -- files linked from a temporary table would stay linked when it is gone
   for obj in
     select c.regclass, c.column_name
       from datalink.dl_columns c
       join datalink.link_control_options o on (o.lco = c.lco)
       join pg_catalog.pg_class r on (r.oid = c.regclass)
      where r.relpersistence = 't' and o.integrity = 'ALL'
   loop
      raise exception 'DATALINK EXCEPTION' 
            using errcode = 'HW000',
            detail = format('Temporary table %s cannot have a datalink column with INTEGRITY ALL (%I)',
                            obj.regclass, obj.column_name),
            hint = 'use a regular table';
   end loop;
 end if; -- tg_tag in (...)

 if tg_tag = 'DROP OWNED' then
  -- DROP OWNED BY revoked SELECT on datalink.dl_directory_roles from the roles,
  -- so remove them from datalink.directory too
  roles := array(select datalink.dl_directory_roles_unmarked());
  if cardinality(roles) > 0 then
   update datalink.dl_directory d
      set dirowner = case when dirowner::oid = any(roles) then null else dirowner end,
          diracl = (select array_agg(a)
                      from unnest(d.diracl) a
                     where not exists (select from aclexplode(array[a]) e
                                        where e.grantee = any(roles) or e.grantor = any(roles)))
    where dirowner::oid = any(roles)
       or exists (select from aclexplode(nullif(d.diracl,'{}')) e
                   where e.grantee = any(roles) or e.grantor = any(roles));
  end if;
 end if; -- drop owned

 elsif tg_event = 'sql_drop' then
  -- unlink files referenced by dropped tables
  for obj in
   select *
     from datalink.dl_linked_files f
    where attrelid in 
      (select tdo.objid
         from pg_event_trigger_dropped_objects() tdo
        where object_type = 'table'
       )
    order by txid, path
  loop
    perform datalink.dl_file_unlink(obj.path);
  end loop;

  -- unlink files referenced by dropped dl_columns
  for obj in
    select *
      from
      (select objid::regclass as regclass, objsubid as attnum,
              address_names[3] as attname
         from pg_event_trigger_dropped_objects()
        where object_type = 'table column'
       ) as tdo
      join datalink.dl_linked_files f on f.attrelid=tdo.regclass and f.attnum=tdo.attnum
     order by txid, path
  loop
    perform datalink.dl_file_unlink(obj.path);
  end loop;

end if;
end
$$
set search_path=pg_catalog,pg_temp
;
alter function dl_trigger_event() owner to postgres;

--------------------------------------------------------------- ---------------

create event trigger datalink_event_trigger_end on ddl_command_end
when tag in ('CREATE TABLE','CREATE TABLE AS','SELECT INTO','ALTER TABLE',
             'DROP OWNED') 
execute procedure dl_trigger_event();

create event trigger datalink_event_trigger_drop
on sql_drop execute procedure dl_trigger_event();

--------------------------------------------------------------- ---------------
-- token generator
--------------------------------------------------------------- ---------------

CREATE OR REPLACE FUNCTION uuid_generate_v4() RETURNS uuid
    LANGUAGE c PARALLEL SAFE STRICT
    AS '$libdir/uuid-ossp', $function$uuid_generate_v4$function$;

CREATE FUNCTION dl_newtoken() RETURNS dl_token LANGUAGE sql
    AS $$select cast(datalink.uuid_generate_v4() as datalink.dl_token);$$;

--------------------------------------------------------------- ---------------
-- SQL/MED datalink functions
--------------------------------------------------------------- ---------------

CREATE FUNCTION pg_catalog.dlvalue(
  url text, linktype dl_linktype DEFAULT NULL, comment text DEFAULT NULL) 
RETURNS datalink LANGUAGE plpgsql STABLE AS $$
declare
 my_dl datalink;
 my_uri text;
 my_type text;
begin
 -- convert IRI to URI
 if linktype = 'IRI' THEN
   url := datalink.iri(url); linktype := 'URL';
 end if;
 my_uri := coalesce(my_uri,url);
 my_type := coalesce(linktype, case when url like '/%' then 'FS' else 'URL' end);
 -- try http to file mapping
 if my_type = 'URL' then 
   select dirpath||uri_unescape(substr(url,length(dirurl::text)+1))
     from datalink.directory
    where dirurl is not null and starts_with(url::text,dirurl::text)
    order by length(dirurl::text) desc limit 1
     into my_uri;
   if my_uri is not null then my_type:='FS'; end if;
 end if;
 my_uri := coalesce(my_uri,url);
 -- linktype is a named directory
 if my_type not in ('URL','FS') then 
  select dirpath||coalesce(my_uri,'') from datalink.directory where dirname=my_type into my_uri;
  if not found then 
        raise exception 'DATALINK EXCEPTION - directory does not exist' 
              using errcode = 'HW105',
                    detail = format('directory "%s" does not exist',linktype),
                    hint = 'perhaps you need to add it to datalink.directory and/or set dirname';
  end if;
 end if;
 if my_type is distinct from 'URL' then -- like type is file or directory
   -- a file path
   my_uri := my_uri::datalink.file_path; -- validate path
   my_uri := format('file://%s',replace(replace(uri_escape(''||my_uri),'%2F','/'),'%23','#'));
 end if;
 if my_uri is null or length(my_uri)<=0 then  -- only comment
   return case when comment is not null then jsonb_build_object('c',comment) end;
 end if;
 my_uri := regexp_replace(my_uri,'^file://(localhost)?/','file:/','i'); -- remove localhost
 my_uri := my_uri::datalink.url; -- validate URL
 my_dl  := jsonb_build_object('a',datalink.uri_get(my_uri::datalink.url,'normal'));
 if comment is not null then
   my_dl:=jsonb_set(my_dl::jsonb,array['c'],to_jsonb(comment));
 end if;
 if my_type not in ('URL','FS') then
    my_dl:=jsonb_set(my_dl::jsonb,array['t'],to_jsonb(my_type));
 end if;
 return my_dl;
end;
$$;

COMMENT ON FUNCTION pg_catalog.dlvalue(text,dl_linktype,text) 
IS 'SQL/MED - Construct a DATALINK value';

CREATE FUNCTION pg_catalog.dlvalue(url uri)
RETURNS datalink LANGUAGE sql STABLE AS
$$ SELECT pg_catalog.dlvalue($1::text,'URL'); $$;
COMMENT ON FUNCTION pg_catalog.dlvalue(uri) 
IS 'SQL/MED - Construct a DATALINK value from URI';

CREATE FUNCTION pg_catalog.dlvalue(url text, url_base datalink, comment text DEFAULT NULL) 
RETURNS datalink
    LANGUAGE sql STABLE
    AS $$select dlvalue(datalink.uri_set(($2::jsonb->>'a')::uri,'src',$1)::text,
                        null::datalink.dl_linktype,coalesce($3,dlcomment($2)))$$;

COMMENT ON FUNCTION pg_catalog.dlvalue(text,datalink,text) 
IS 'SQL/MED - Construct a DATALINK value relative to another DATALINK value';

--------------------------------------------------------------- ---------------
-- SQL/MED update functions
--------------------------------------------------------------- ---------------

CREATE FUNCTION pg_catalog.dlpreviouscopy(
  link datalink, has_token integer default 1) 
 RETURNS datalink LANGUAGE plpgsql AS $_$
declare
 token  datalink.dl_token;
 l1     datalink;
 t1     text;
 u1     text;
 mypath text;
 m      text[];
 t      datalink.dl_token;
begin 
 l1 := link;
 u1 := link::jsonb->>'a';
 t1 := link::jsonb->>'o';
 if has_token > 0 then
  -- handle possibly embedded write tokens first
  l1 := datalink.dl_file_done(link,false);
  if l1 is not null then return l1; end if;
  -- no embeded write token, handle as usual
  l1 := link;
  t1 := coalesce(t1,datalink.uri_get(u1,'token'));
  if t1 is not null then
    begin
      token := t1::datalink.dl_token;
    exception
      when sqlstate '22P02' then
        raise exception 'DATALINK EXCEPTION - invalid write token'
        using errcode = 'HW004', 
              detail = SQLERRM;
      when others then
        raise exception 'Error code: % name: %',SQLSTATE,SQLERRM;
    end;
    u1 := datalink.uri_set(u1::datalink.url,'token',null);
    link := jsonb_set(link::jsonb,'{a}',to_jsonb(u1));
  end if;
  if token is null then token := link::jsonb->>'b'; end if;
  if token is null then token := datalink.dl_newtoken() ; end if;
  link := jsonb_set(link::jsonb,'{b}',to_jsonb(token));
  link := link::jsonb - 'o';
 else -- not has_token
   select lead(r.link) over(order by rev desc)
     from datalink.revisions(l1) r
    where r.link::jsonb->>'b' = l1::jsonb->>'b' -- limit 1
     into link;
       if link is null then link := l1; end if;
 end if; -- has_token
   link := jsonb_set(link::jsonb,'{k}',to_jsonb('p'::text));
 return link;
end
$_$;
COMMENT ON FUNCTION pg_catalog.dlpreviouscopy(link datalink, has_token integer) 
IS 'SQL/MED - Returns a DATALINK value indicating that the previous version of the file should be restored';

CREATE FUNCTION pg_catalog.dlpreviouscopy(url text, has_token integer default 1) RETURNS datalink
    LANGUAGE sql
    AS $_$select pg_catalog.dlpreviouscopy(pg_catalog.dlvalue($1),$2)$_$;
COMMENT ON FUNCTION pg_catalog.dlpreviouscopy(url text, has_token integer) 
IS 'SQL/MED - Returns a DATALINK value indicating that the previous version of the file should be restored';

--------------------------------------------------------------- ---------------

CREATE FUNCTION pg_catalog.dlnewcopy(link datalink, has_token integer default 1) 
RETURNS datalink LANGUAGE plpgsql STRICT AS $_$
declare
 token datalink.dl_token;
 t1 text;
 u1 text;
 l1 datalink;
begin 
  u1 := link::jsonb->>'a';
  if has_token > 0 then
    -- handle possibly embedded write tokens first
    l1 := datalink.dl_file_done(link,true);
    if l1 is not null then return l1; end if;
    -- no embeded write token, handle as usual
    t1 := coalesce(link::jsonb->>'b',datalink.uri_get(u1,'token'));
    if t1 is not null then 
      link := jsonb_set(link::jsonb,'{o}',to_jsonb(t1));
    end if;
  end if;
  u1 := datalink.uri_set(u1::datalink.url,'token',null);
  link := jsonb_set(link::jsonb,'{a}',to_jsonb(u1));
    -- generate new token
  token := datalink.dl_newtoken();  
  link := jsonb_set(link::jsonb,'{b}',to_jsonb(token));
  link := jsonb_set(link::jsonb,'{k}',to_jsonb('n'::text));
 return link;
end
$_$;
COMMENT ON FUNCTION pg_catalog.dlnewcopy(link datalink, has_token integer) 
IS 'SQL/MED - Returns a DATALINK value indicating that the referenced file content has changed';

CREATE FUNCTION pg_catalog.dlnewcopy(url text, has_token integer default 1) RETURNS datalink
    LANGUAGE sql
    AS $_$select pg_catalog.dlnewcopy(pg_catalog.dlvalue($1),$2)$_$;
COMMENT ON FUNCTION pg_catalog.dlnewcopy(url text, has_token integer) 
IS 'SQL/MED - Returns a DATALINK value indicating that the referenced file content has changed';

--------------------------------------------------------------- ---------------
-- referential integrity triggers
--------------------------------------------------------------- ---------------

-- does a local file exist? (needs superuser rights, hence SECURITY DEFINER)
-- (callers are responsible for any prefix checks, e.g. dl_file_link)
CREATE FUNCTION dl_file_exists(file_path file_path) RETURNS boolean
LANGUAGE sql STABLE STRICT SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
select (pg_stat_file($1::text, true)).size is not null
$$;
comment on function dl_file_exists(file_path)
     is 'Does a local file exist?';

--------------------------------------------------------------- ---------------
-- does the file or web resource a datalink points to exist?
-- local files are checked with pg_stat_file(), everything else with curl.
-- returns the URL which was actually found (it may differ from the datalink 
-- URL: a '#' in a file name is retried as %23), and for web resources the
-- HTTP response code
CREATE FUNCTION dl_datalink_exists(link datalink,
  OUT ok boolean, OUT rc integer, OUT error text, OUT url text)
RETURNS record LANGUAGE plpgsql STABLE STRICT AS $_$
declare
 r record;
begin
 url := format('%s%s',$1::jsonb->>'a','#'||($1::jsonb->>'b'));
 url := url::datalink.url;

 if datalink.is_local(link) then
    ok := datalink.dl_file_exists(pg_catalog.dlurlpathonly(link));
    if not ok then
      ok := datalink.dl_file_exists(datalink.filepathwrite(link));
    end if;
    if not ok then error := 'file does not exist or is not accessible'; end if;
    return;
 end if;

 r := datalink.curl_get(url,0);
 if not r.ok and dlurlscheme(link) = 'FILE' and url ~ '#' then 
    url := replace(url,'#','%23');
    r := datalink.curl_get(url,0);
 end if;
 ok := r.ok; rc := r.rc; error := r.error;
end$_$;
comment on function dl_datalink_exists(datalink)
     is 'Does the file or web resource a datalink points to exist?';

--------------------------------------------------------------- ---------------
-- reference a datalink
-- restore mode: set datalink.restore = on, as a superuser, for pg_restore
CREATE FUNCTION dl_restoring() RETURNS boolean LANGUAGE sql STABLE AS $_$
select coalesce(current_setting('datalink.restore',true),'') in ('on','true','1')
   and (select rolsuper from pg_catalog.pg_roles where rolname = session_user)
$_$;
COMMENT ON FUNCTION dl_restoring()
     IS 'Is this session restoring a dump (datalink.restore = on, superuser)?';

CREATE FUNCTION dl_datalink_ref(
  link datalink, link_options dl_lco, regclass regclass, column_name name) 
RETURNS datalink LANGUAGE plpgsql AS $_$
declare
 lco datalink.link_control_options;
 r record;
 has_token integer; my_token datalink.dl_token;
 url text; my_path text; cons "char";
begin 
 -- restoring a dump: accept a datalink as it was, if the restored
 -- dl_linked_files says it is linked from this column with this token
 if link_options > 0 and datalink.dl_restoring() then
   if exists (
     select from datalink.dl_linked_files f
       join pg_catalog.pg_attribute a on (a.attrelid = f.attrelid and a.attnum = f.attnum)
      where f.path = pg_catalog.dlurlpathonly(link)
        and f.token = (link::jsonb->>'b')::datalink.dl_token
        and f.lco = link_options and f.state = 'LINKED'
        and f.attrelid = regclass and a.attname = column_name
   ) then
     return link;
   end if;
 end if;

 url := format('%s%s',$1::jsonb->>'a','#'||($1::jsonb->>'b'));
 url := url::datalink.url;
-- raise exception 'DATALINK: dl_datalink_ref(''%'',%,%,%)',url,$2,$3,$4;

 has_token := 0;
 if link_options > 0 then
  lco = datalink.link_control_options(link_options);
  if lco.integrity <> 'NONE' then
    -- check if this is a file not a link
    if lco.integrity = 'ALL' and dlurlscheme(link)<>'FILE' then
       raise exception 'DATALINK EXCEPTION - invalid datalink construction' 
             using errcode = 'HW005',
                   detail = 'INTEGRITY ALL can only be used with file URLs',
                   hint = 'make sure you are using a file: URL scheme';
    end if;
    -- check if datalinker is needed and running
    if lco.integrity = 'ALL' and link_options>10 then
        perform datalink.require_datalinker();
    end if; -- integrity ALL

    if lco.integrity = 'ALL' then has_token := 1; end if;

    -- check if referenced file exists
    r := datalink.dl_datalink_exists(link);
    url := r.url;
    if not r.ok then
      raise exception e'DATALINK EXCEPTION - referenced file does not exist\nURL:  %',url 
            using errcode = 'HW003', 
                  detail = case when r.rc is null then r.error
                           else format('CURL error %s - %s',r.rc,r.error) end,
                  hint = 'make sure URL is correct and referenced file actually exists';
    end if;
    -- store HTTP response code if one was returned
    if r.rc > 0 then
      link := jsonb_set(link::jsonb,'{rc}',to_jsonb(r.rc));
    end if;
  end if; -- file link control,  

  link := link::jsonb - 'o'; cons := link::jsonb ->> 'k';
  link := dlpreviouscopy(link,has_token)::jsonb - 'k'; -- extablish token

  -- a file made in this transaction (write(), write_text(),
  -- dlreplacecontent()) and stored in a FILE LINK CONTROL column is made
  -- permanent: it is not purged when the transaction commits. (By its path:
  -- the datalink has a token by now, which the file's name does not have.)
  if lco.link_control = 'FILE'
  then
      update datalink.dl_new_files set kind = 'w'
       where path = pg_catalog.dlurlpathonly(link) and kind = 't'
         and txid = pg_current_xact_id();
  end if;

  -- link file if needed
  if lco.integrity = 'ALL' and dlurlscheme($1)='FILE' then
      my_path := pg_catalog.dlurlpathonly(link);

      -- check for delete permission
      my_token := (link::jsonb->>'b')::datalink.dl_token;
      perform datalink.dl_file_link(my_path,my_token,cons,link_options,regclass,column_name);
  end if; -- integrity all

 end if; -- link options
 return link;
end$_$;

--------------------------------------------------------------- ---------------
-- unreference a datalink
CREATE FUNCTION dl_datalink_unref(
  link datalink, link_options dl_lco, regclass regclass, column_name name) 
RETURNS datalink LANGUAGE plpgsql AS $_$
declare
 lco datalink.link_control_options;
begin
-- raise notice 'DATALINK: dl_datalink_unref(''%'',%,%,%)',dlurlcomplete($1),$2,$3,$4;

 if link_options > 0 then
  lco = datalink.link_control_options(link_options);

  if lco.integrity = 'ALL' then
    perform datalink.dl_file_unlink(pg_catalog.dlurlpathonly($1));
  end if; -- integrity all
 end if; -- link options
 
 return $1;
end$_$;

--------------------------------------------------------------- ---------------
-- datalink trigger function for tables
CREATE FUNCTION dl_trigger_table() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER AS $_X$
declare
  r record;
  cols json;
  ro jsonb;
  rn jsonb;
  link1 pg_catalog.datalink;
  link2 pg_catalog.datalink;
  opt datalink.link_control_options;
begin
  if tg_op = 'TRUNCATE' then
    perform datalink.dl_file_unlink(path)
       from datalink.dl_linked_files
      where attrelid = tg_relid
      order by path; -- the same order every time
    return new;
  end if;

  if tg_op in ('DELETE','UPDATE') then ro := row_to_json(old)::jsonb; end if;  
  if tg_op in ('INSERT','UPDATE') then rn := row_to_json(new)::jsonb; end if;

  select json_object_agg(column_name,lco)
    from datalink.dl_columns 
   where regclass = tg_relid
    into cols;

  -- unlink old values
  for r in
  select column_name::name, lco::text::datalink.dl_lco
    from json_each(cols) as c(column_name,lco)
  loop
   link1 := null; link2 := null;
   if tg_op in ('DELETE','UPDATE') then link1 := ro->>r.column_name; end if;
   if tg_op in ('INSERT','UPDATE') then link2 := rn->>r.column_name; end if;
   if link1::jsonb->>'a' is distinct from link2::jsonb->>'a'
   or link1::jsonb->>'b' is distinct from link2::jsonb->>'b' then
    if tg_op in ('DELETE','UPDATE') then
       if dlurlcomplete(link1) is not null then
         link1 := datalink.dl_datalink_unref(link1,r.lco,tg_relid,r.column_name);
       end if; -- url is not null
    end if; -- delete or update
   end if; -- distinct
  end loop; -- unlink old values

  -- link new values
  for r in
  select column_name::name, lco::text::datalink.dl_lco
    from json_each(cols) as c(column_name,lco)
  loop
   link1 := null; link2 := null;
   opt := datalink.link_control_options(r.lco);
   if tg_op in ('DELETE','UPDATE') then link1 := ro->>r.column_name; end if;
   if tg_op in ('INSERT','UPDATE') then link2 := rn->>r.column_name; end if;
   if link1::jsonb->>'a' is distinct from link2::jsonb->>'a'
   or link1::jsonb->>'b' is distinct from link2::jsonb->>'b' then
    if tg_op in ('INSERT','UPDATE') then
      if dlurlcomplete(link2) is not null then
         -- check for construction per SQL standard
        if tg_op = 'INSERT' then
          if link2::jsonb->>'k' in ('n','p') then
             raise exception 'DATALINK EXCEPTION - invalid datalink construction' 
                       using errcode = 'HW005',
                              detail =  'DLPREVIOUSCOPY and DLNEWCOPY are not permitted in INSERT';
          end if; -- if construction
        end if; -- if insert
        if tg_op = 'UPDATE' then
          if link2::jsonb->>'k' is not null then
            -- check for write_access = BLOCKED and prevent updates
            if opt.write_access = 'BLOCKED' and link1 is not null then
              raise exception 'DATALINK EXCEPTION - invalid write permission for update' using
                      errcode = 'HW006',
                       detail = format('write access is BLOCKED for column %s.%I',
                                       tg_relid::regclass::text,r.column_name),
                         hint = 'set write_access to ADMIN or TOKEN';
            end if; -- blocked
            -- an earlier version put back in place (DLPREVIOUSCOPY() of a version
            -- from revisions(), without a write token): needs RECOVERY YES, as
            -- only then are versions kept, and it must exist
            if link2::jsonb->>'k' = 'p' and link2::jsonb->>'o' is null
               and opt.integrity = 'ALL' and link1::jsonb->>'b' is not null then
              if opt.recovery is distinct from 'YES' then
                raise exception 'DATALINK EXCEPTION - invalid write permission for update' using
                        errcode = 'HW006',
                         detail = format('restoring an earlier version needs RECOVERY YES for column %s.%I',
                                         tg_relid::regclass::text,r.column_name),
                           hint = 'set recovery to YES';
              end if;
              if (datalink.stat(pg_catalog.dlurlpathonly(link2)||'#'||(link2::jsonb->>'b'))).size is null then
                raise exception 'DATALINK EXCEPTION - referenced file does not exist' using
                        errcode = 'HW003',
                         detail = format('version %s of "%s" does not exist',
                                         link2::jsonb->>'b',pg_catalog.dlurlpathonly(link2)),
                           hint = 'see datalink.revisions() for the versions available';
              end if;
            -- check for write_access = TOKEN and prevent updates if needed
            elsif opt.write_access = 'TOKEN' and link1 is not null then
             if link2::jsonb->>'o' is null or link2::jsonb->>'o' is distinct from link1::jsonb->>'b' then
                raise exception 'DATALINK EXCEPTION - invalid write token' using 
                        errcode = 'HW004',
                         detail = format('New value doesn''t contain a matching write token for update of column %s.%I',
                                         tg_relid::regclass::text,r.column_name),
                           hint = 'Supply value with valid write token (DLNEWCOPY) or set write_access to ADMIN';
              end if; -- tokens not matching
            end if; -- token
            if link1::jsonb->>'a' is distinct from link2::jsonb->>'a' THEN
              raise exception 'DATALINK EXCEPTION - referenced file not valid' using
                      errcode = 'HW007',
                       detail = format('File address is different for update of column %s.%I',
                                        tg_relid::regclass::text,r.column_name);
            end if;
          end if; -- construction 'k'
          if opt.write_access in ('ADMIN','TOKEN') then
            link2 := link2::jsonb - 'o';
          end if; 
--          link2 := link2::jsonb - 'k';
        end if; -- if update
   
        link2 := datalink.dl_datalink_ref(link2,r.lco,tg_relid,r.column_name);
        rn := jsonb_set(rn,array[r.column_name::text],to_jsonb(link2));
      end if; -- have URL
    end if; -- insert or update
   end if; -- distinct
  end loop; -- link new values

  if tg_op = 'DELETE' then return old; end if;
  new := jsonb_populate_record(new,rn);
  return new;   
end
$_X$
set search_path=pg_catalog,pg_temp
;

--------------------------------------------------------------- ---------------

CREATE FUNCTION dl_trigger_columns() RETURNS trigger
    LANGUAGE plpgsql
AS $$
declare
 my_lco datalink.dl_lco;
begin
 if tg_relid = 'datalink.columns'::regclass then
    my_lco := datalink.dl_lco(
      link_control=>cast(case new.integrity when 'NONE' then 'NO' else 'FILE' end as datalink.dl_link_control),
      integrity=>new.integrity,
      read_access=>new.read_access,write_access=>new.write_access,
      recovery=>new.recovery,
      on_unlink=>cast(case when new.write_access >= 'BLOCKED' then
                        case new.on_unlink
                        when 'NONE' then 'RESTORE'
                        else new.on_unlink
                        end
                      else 'NONE'
                      end as datalink.dl_on_unlink)
    );
    if new.integrity is not distinct from old.integrity then
      if new.link_control is distinct from old.link_control then
        if new.link_control = 'NO' then my_lco := 0; end if;
      end if; -- link control changed
    else 
      if new.link_control is not distinct from old.link_control then
        if new.integrity = 'NONE' then my_lco := 0; end if;
      end if; -- link not control changed
    end if; -- integrity changed
    perform datalink.modlco(regclass(old.table_name),old.column_name,my_lco);
    return new;
 end if; -- if datalink.columns
 if tg_relid = 'datalink.dl_columns'::regclass then
    my_lco := new.lco;
    perform datalink.modlco(old.regclass,old.column_name,my_lco);
    return new;
 end if; -- if datalink.dl_columns
 return new;
end
$$;

CREATE TRIGGER "columns_instead"
INSTEAD OF UPDATE ON datalink.columns
FOR EACH ROW
EXECUTE PROCEDURE datalink.dl_trigger_columns();

CREATE TRIGGER "columns_instead"
INSTEAD OF UPDATE ON datalink.dl_columns
FOR EACH ROW
EXECUTE PROCEDURE datalink.dl_trigger_columns();

--------------------------------------------------------------- ---------------
-- web functions
--------------------------------------------------------------- ---------------

CREATE OR REPLACE FUNCTION curl_perform(
  INOUT file_path file_path, 
  INOUT url text, options text[] DEFAULT '{}',
  OUT ok boolean, OUT rc integer, OUT body text, 
  OUT size bigint, OUT content_type text, OUT filetime bigint,
  OUT elapsed float,  OUT error text) 
RETURNS record LANGUAGE plperlu AS $_$
my ($filename,$url,$options)=@_;
# -------- load libraries --------
use strict; use warnings;
use WWW::Curl::Easy;
use MIME::Base64 qw(decode_base64);
use Fcntl qw(O_WRONLY O_CREAT O_EXCL);
use JSON;
# -------- examine options --------
my ($head,$binmode)=(0,0);
my $op='t';
if($options=~m|head|i) { $head=1; }
if($options=~m|bin|i) { $binmode=1; }
if($options=~m|persistent|i) { $op='w'; }
if($options=~m|extern|i) { $op='e'; }
# -------- settings, with defaults --------
my $guc = sub {
  my ($name,$default)=@_;
  my $v = spi_exec_query("select current_setting('$name',true) as v")->{rows}->[0]->{v};
  return (defined($v) && $v ne '') ? $v : $default;
};
# -------- start time  --------
my (%r,$r); # results
my $fh;     # file handle
# -------- check for file write privilege --------
if(defined($filename)) {
  my $q = q{select user, datalink.has_file_privilege($1,$2,true) as ok};
  my $p = spi_prepare($q,'datalink.file_path','text');
  my $fs = spi_exec_prepared($p,$filename,'create')->{rows}->[0];
  unless($fs->{ok} eq 't') { 
    elog(ERROR,
     qq{DATALINK EXCEPTION - CREATE permission denied on directory}.
     qq{\nFILE:  $filename\nROLE:  }.quote_ident($fs->{user})."\n"); 
  }
  if(-e $filename) { 
    elog(ERROR,"DATALINK EXCEPTION - file exists\nFILE:  $filename\n"); 
  }
}
# -------- handle data: URLs --------
if($url=~m|^data:|i) {
  ## elog(ERROR,"DATALINK EXCEPTION - data: URLs not supported in curl_perform\nURL: $url");
  $r=\%r;
  $r{url}=$url;
  $r{ok}='t';
  $r{rc}=200;
  $r{body}=substr($url,5);
  if($r{body}=~s|^([^,]*),||) {
    $r{content_type}=$1 || 'text/plain;charset=US-ASCII';
  } else {
    $r{content_type}='text/plain';
  }
  if($r{content_type}=~s|;base64$||) {
    $r{body} = decode_base64($r{body});
  }
  $r{body} =~ s/%([0-9A-Fa-f]{2})/chr(hex($1))/eg;  
  $r{size}=length($r{body});
  if($head) { $r{body}="Content-Type: ".$r{content_type}.
                       "\r\nContent-Length: ".$r{size}."\r\n"; }
  else {
    if($binmode) {  $r{body} = encode_bytea($r{body}); }   
  }
}
# -------- handle file: URLs on foreign servers --------
elsif($url=~m|^file://[^/]|i && !($url=~m|^file://localhost/|i)) {
  ## execute curl_perform on that foreign server instead
  my $q=q{
    select pg_catalog.dlurlserver($1) as srvname,
      (select s.oid as srvoid from pg_catalog.pg_foreign_server s 
         join pg_catalog.pg_foreign_data_wrapper pfdw on (s.srvfdw=pfdw.oid)
        where srvname = pg_catalog.dlurlserver($1) and pfdw.fdwname = 'postgres_fdw'),
      (select extnamespace::regnamespace from pg_catalog.pg_extension where extname = 'dblink')
  };
  my $p = spi_prepare($q,'TEXT');
  my $fs = spi_exec_prepared($p,$url)->{rows}->[0];
  unless($fs->{extnamespace}) {
    elog(ERROR,"DATALINK EXCEPTION - dblink extension required for files on foreign servers\n");
  }
  unless($fs->{srvoid}) {
    elog(ERROR,"DATALINK EXCEPTION - foreign server ".quote_ident($fs->{srvname})." does not exist\n");
  }
  my $u = $url; $u=~s|^(file://)([^/]+)/|$1/|i; # clear server
  $q='select ok,rc,body,size,content_type,error from datalink.curl_perform(null,'.
      quote_nullable($u).','.quote_nullable($options).')';
  $p = spi_prepare('select ok,rc,body,size,content_type,error from '.quote_ident($fs->{extnamespace}).
                   '.dblink($1,$2) as dl(ok bool, rc int, body text, size bigint, content_type text, error text)',
                   'TEXT','TEXT');
  my $v = spi_exec_prepared($p,$fs->{srvname},$q);
  $r = $v->{rows}->[0];
  if(!$r) { $r=\%r; $r->{ok}='f'; }
  $r->{url}=$url;
}
# -------- handle file: URLs on localhost with embedded tokens
elsif($url=~m|^file:/.*/.+$|i) {
  if( $url ) {
   my $p = spi_prepare(q{select datalink.dl_url_authorize($1) as url},'text');
   my $v = spi_exec_prepared($p,$url);
   $url = $v->{rows}->[0]->{url};
  }
  if(! $url ) { elog(ERROR,"DATALINK EXCEPTION - invalid read token"); }    
}
# -------- open output file --------
if(defined($filename)) {
  my $p = spi_prepare(q{select datalink.dl_file_new($1,$2)},'datalink.file_path','"char"');
  spi_exec_prepared($p,$filename,$op) or
    elog(ERROR,"DATALINK EXCEPTION - dl_file_new() failed");
  sysopen($fh,$filename,O_WRONLY|O_CREAT|O_EXCL,0666) or 
    elog(ERROR,"DATALINK EXCEPTION - cannot open file for writing: $!\nFILE: $filename\n");
  if(defined($r) && $fh) { # we already have the result
    if($binmode) { 
      binmode($fh);
      if(defined($r->{body})) { $r->{body}=decode_bytea($r->{body}); }
    } else {
      if(defined($r->{body})) { utf8::encode($r->{body}); }
    }
    print $fh $r->{body};
    # this happens only if we already have the content
    # if curl is actually used to get content then file is closed below
    close $fh;
    $r->{body}=undef;
  }
}
# -------- pass request to curl --------
unless(defined($r)) { 
  $r=\%r;

  # -------- which protocols may be used? --------
  # data: and foreign file: URLs are handled above without curl, and local
  # file: URLs have been authorized (dl_url_authorize). Whatever else is left
  # must be http, https, ftp, ftps or sftp, even if curl groks gopher, dict,
  # ldap, smb... This is also enforced by curl itself (CURLOPT_PROTOCOLS, bit
  # masks: HTTP=1, HTTPS=2, FTP=4, FTPS=8, SFTP=32, FILE=1024), including
  # after redirects. Web URLs may only be redirected to web URLs; ftp, ftps
  # and sftp not at all.
  my ($protocols,$redir_protocols);
  if($url=~m|^file:|i)        { $protocols=1024; $redir_protocols=0; }
  elsif($url=~m|^https?://|i) { $protocols=1|2;  $redir_protocols=1|2; }
  elsif($url=~m|^ftp://|i)    { $protocols=4;    $redir_protocols=0; }
  elsif($url=~m|^ftps://|i)   { $protocols=8;    $redir_protocols=0; }
  elsif($url=~m|^sftp://|i)   { $protocols=32;   $redir_protocols=0; }
  else { elog(ERROR,"DATALINK EXCEPTION - unsupported URL scheme\nURL: $url\n"); }
  my $is_web = ($protocols & (1|2)) ? 1 : 0;

  # optional allow list for web URLs: a regular expression in the setting
  # datalink.curl_allow, e.g. '^https://(www\.)?example\.org/'
  if($protocols!=1024) {
    my $allow = $guc->('datalink.curl_allow','');
    if($allow ne '' && $url !~ /$allow/i) {
      elog(ERROR,"DATALINK EXCEPTION - URL not allowed by datalink.curl_allow\nURL: $url\n");
    }
  }

  # -------- limits --------
  # in memory: datalink.max_read_size, to a file: datalink.curl_max_download
  # (0 = no limit), time: datalink.curl_timeout seconds for GET (HEAD is 5)
  my $limit   = defined($filename) ? $guc->('datalink.curl_max_download',0)
                                   : $guc->('datalink.max_read_size',134217728);
  my $timeout = $guc->('datalink.curl_timeout',60);
  my $got = 0;  # bytes received

  my $curl = WWW::Curl::Easy->new;
  $r{url} = $url;  
  $curl->setopt(CURLOPT_USERAGENT,
                "Mozilla/5.0 (Windows; U; Windows NT 5.1; en-US; rv:1.8.1.1) Gecko/20061204 Firefox/2.0.0.1");
  $curl->setopt(CURLOPT_URL, $url);
  $curl->setopt(CURLOPT_HEADER,$head?1:0);
  $curl->setopt(CURLOPT_PROTOCOLS, $protocols);
  $curl->setopt(CURLOPT_REDIR_PROTOCOLS, $redir_protocols);
  if($protocols==32) {
    # check the server's host key: without a known_hosts file libcurl
    # accepts any host key. Setting datalink.curl_ssh_known_hosts, default
    # ~/.ssh/known_hosts of the server's OS user. Unknown hosts are refused.
    my $kh = $guc->('datalink.curl_ssh_known_hosts',
                    (getpwuid($>))[7].'/.ssh/known_hosts');
    $curl->setopt(CURLOPT_SSH_KNOWNHOSTS, $kh);
  }
  $curl->setopt(CURLOPT_FOLLOWLOCATION, 1);
  $curl->setopt(CURLOPT_MAXREDIRS, 5);
  $curl->setopt(CURLOPT_CONNECTTIMEOUT, 5);
  $curl->setopt(CURLOPT_NOSIGNAL, 1);  # postgres uses signals (SIGALRM) itself
  $curl->setopt(CURLOPT_VERBOSE, 0);
  ## $curl->setopt(CURLOPT_RANGE, '100-200');

  ## A filehandle, reference to a scalar or reference to a typeglob can be used here.
  my $response_header;
  my $response_body;
  $curl->setopt(CURLOPT_WRITEHEADER, \$response_header);
  $curl->setopt(CURLOPT_WRITEDATA, \$response_body);
  if($head) { $curl->setopt(CURLOPT_NOBODY, 1); 
              $curl->setopt(CURLOPT_TIMEOUT, 5);}
  else      { $curl->setopt(CURLOPT_TIMEOUT, $timeout);
              # refused early when the server tells the size ...
              if($limit>0) { $curl->setopt(CURLOPT_MAXFILESIZE, $limit); } }
  if(defined($filename) && $fh) { 
    if($head)  { $curl->setopt(CURLOPT_WRITEHEADER,$fh); }
    else  { $curl->setopt(CURLOPT_WRITEDATA,$fh); }
  }
  unless($head) {
    # ... and stopped while receiving when it does not: returning 0 makes
    # curl fail with a write error
    $curl->setopt(CURLOPT_WRITEFUNCTION, sub {
      my ($chunk)=@_;
      $got += length($chunk);
      return 0 if $limit>0 && $got>$limit;
      if($fh) { print $fh $chunk or return 0; } else { $response_body .= $chunk; }
      return length($chunk);
    });
  }
  my $retcode = $curl->perform;
  if(defined($filename) && $fh) { close $fh; }

  ## Looking at the results...
  $r{ok} = ($retcode==0)?'t':'f';
  $r{rc} = $retcode;
  if(!$r{rc}) { 
    # HTTP status, or the last FTP reply (226, 213...), or SFTP status (0):
    # only an HTTP status tells success apart, ftp(s) and sftp rely on retcode
    $r{rc} = $curl->getinfo(CURLINFO_HTTP_CODE); 
    if($is_web && !($r{rc} ==  0 || ( $r{rc} >= 200 && $r{rc} <= 299 ))) { $r{ok} = 'f'; }
  }
  if(!defined($filename)) {
    if($head) { $r{body} = $response_header; }
    else      { $r{body} = $response_body; }
    if($binmode) { $r{body} = encode_bytea($r{body}); }
    else { if(defined($r{body})) { utf8::decode($r{body}); } } 
  }
  if($head) { $r{size} = $curl->getinfo(CURLINFO_CONTENT_LENGTH_DOWNLOAD); }
  else      { $r{size} = $curl->getinfo(CURLINFO_SIZE_DOWNLOAD); }
  $r{elapsed} = $curl->getinfo(CURLINFO_TOTAL_TIME);
  if(!($retcode==0)) { 
    $r{error} = ($limit>0 && $got>$limit) ? "response is larger than $limit bytes"
                                          : $curl->strerror($retcode); 
  }
  $r{content_type} = $curl->getinfo(CURLINFO_CONTENT_TYPE);
  $r{filetime} = $curl->getinfo(CURLINFO_FILETIME);
  $r{url} = $curl->getinfo(CURLINFO_EFFECTIVE_URL);
}
if(defined($filename)) {
  if($r{ok} eq 'f' && -e $filename) { unlink($filename); }
  $r{file_path} = $filename;
} 
return $r;
$_$;
revoke execute on function curl_perform(file_path,text,text[]) from public;
grant execute on function curl_perform(file_path,text,text[]) to datalink_web;
comment on function curl_perform(file_path,text,text[])
        is 'Access WWW with CURL. CURL groks URLs.';


--------------------------------------------------------------- ---------------
-- get URL contents as text using GET or HEAD request
--------------------------------------------------------------- ---------------

CREATE OR REPLACE FUNCTION curl_get(
  INOUT url text, mode integer DEFAULT 1,
  OUT ok boolean, OUT rc integer, OUT body text, 
  OUT size bigint, OUT content_type text, OUT filetime bigint,
  OUT elapsed float,  OUT error text) 
RETURNS record LANGUAGE sql STRICT AS $_$
select url, ok, rc, body, size, content_type, filetime, elapsed, error
  from datalink.curl_perform(null,url,case mode 
                             when 0 then '{head}'
                             when 1 then '{}'
                             when 2 then '{bin}' 
                             else '{}' end :: text[]);
$_$;
revoke execute on function curl_get(text,integer) from public;
grant execute on function curl_get(text,integer) to datalink_web;
comment on function curl_get(text,integer)
     is 'Get content of remote URL with CURL. CURL groks URLs.';

--------------------------------------------------------------- ---------------
-- save URL contents as text to a local file
--------------------------------------------------------------- ---------------

CREATE FUNCTION curl_save(
  INOUT file_path file_path, INOUT url text, IN persistent int default 0,
  OUT ok boolean, OUT rc integer,  
  OUT size bigint, OUT content_type text, OUT filetime bigint,
  OUT elapsed float, OUT error text) 
RETURNS record LANGUAGE sql STRICT AS $_$
select file_path, url, ok, rc, size, content_type, filetime, elapsed, error
  from datalink.curl_perform(file_path,url,case persistent
                             when 1 then '{persistent}'
                             when 2 then '{extern}'
                             else '{}' end :: text[] || '{bin}');
$_$;
revoke execute on function curl_save(file_path,text,int) from public;
grant execute on function curl_save(file_path,text,int) to datalink_web;
comment on function curl_save(file_path,text,int)
     is 'Save content of remote URL to a local file with CURL.';

--------------------------------------------------------------- ---------------
-- http response codes
--------------------------------------------------------------- ---------------

CREATE TABLE http_response_codes (
    rc integer primary key,
    label text,
    ref text
);
grant select on http_response_codes to public;
comment on table http_response_codes is 'Web HTTP response codes table';

INSERT INTO http_response_codes VALUES 
 (100, 'Continue', '[RFC2616]'),
 (101, 'Switching Protocols', '[RFC2616]'),
 (102, 'Processing', '[RFC2518]'),
 (103, 'Early Hints', '[RFC8297]'),
 (200, 'OK', '[RFC2616]'),
 (201, 'Created', '[RFC2616]'),
 (202, 'Accepted', '[RFC2616]'),
 (203, 'Non-Authoritative Information', '[RFC2616]'),
 (204, 'No Content', '[RFC2616]'),
 (205, 'Reset Content', '[RFC2616]'),
 (206, 'Partial Content', '[RFC2616]'),
 (207, 'Multi-Status', '[RFC4918]'),
 (208, 'Already Reported', '[RFC5842]'),
 (218, 'This is fine', 'Apache HTTP Server'),
 (226, 'IM Used', '[RFC3229]'),
 (300, 'Multiple Choices', '[RFC2616]'),
 (301, 'Moved Permanently', '[RFC2616]'),
 (302, 'Found', '[RFC2616]'),
 (303, 'See Other', '[RFC2616]'),
 (304, 'Not Modified', '[RFC2616]'),
 (305, 'Use Proxy', '[RFC2616]'),
 (306, 'Reserved', '[RFC2616]'),
 (307, 'Temporary Redirect', '[RFC2616]'),
 (308, 'Permanent Redirect', '[RFC-reschke-http-status-308-07]'),
 (400, 'Bad Request', '[RFC2616]'),
 (401, 'Unauthorized', '[RFC2616]'),
 (402, 'Payment Required', '[RFC2616]'),
 (403, 'Forbidden', '[RFC2616]'),
 (404, 'Not Found', '[RFC2616]'),
 (405, 'Method Not Allowed', '[RFC2616]'),
 (406, 'Not Acceptable', '[RFC2616]'),
 (407, 'Proxy Authentication Required', '[RFC2616]'),
 (408, 'Request Timeout', '[RFC2616]'),
 (409, 'Conflict', '[RFC2616]'),
 (410, 'Gone', '[RFC2616]'),
 (411, 'Length Required', '[RFC2616]'),
 (412, 'Precondition Failed', '[RFC2616]'),
 (413, 'Request Entity Too Large', '[RFC2616]'),
 (414, 'Request-URI Too Long', '[RFC2616]'),
 (415, 'Unsupported Media Type', '[RFC2616]'),
 (416, 'Requested Range Not Satisfiable', '[RFC2616]'),
 (417, 'Expectation Failed', '[RFC2616]'),
 (418, 'I''m a teapot', '[RFC7168]'),
 (421, 'Misdirected Request', null),
 (422, 'Unprocessable Entity', '[RFC4918]'),
 (423, 'Locked', '[RFC4918]'),
 (424, 'Failed Dependency', '[RFC4918]'),
 (426, 'Upgrade Required', '[RFC2817]'),
 (428, 'Precondition Required', '[RFC6585]'),
 (429, 'Too Many Requests', '[RFC6585]'),
 (431, 'Request Header Fields Too Large', '[RFC6585]'),
 (451, 'Unavailable For Legal Reasons', '[RFC7725]'),
 (498, 'Invalid Token', 'Esri'),
 (499, 'Token Required', 'Esri'),
 (500, 'Internal Server Error', '[RFC2616]'),
 (501, 'Not Implemented', '[RFC2616]'),
 (502, 'Bad Gateway', '[RFC2616]'),
 (503, 'Service Unavailable', '[RFC2616]'),
 (504, 'Gateway Timeout', '[RFC2616]'),
 (505, 'HTTP Version Not Supported', '[RFC2616]'),
 (506, 'Variant Also Negotiates (Experimental)', '[RFC2295]'),
 (507, 'Insufficient Storage', '[RFC4918]'),
 (508, 'Loop Detected', '[RFC5842]'),
 (509, 'Bandwidth Limit Exceeded', 'Apache HTTP Server'),
 (510, 'Not Extended', '[RFC2774]'),
 (511, 'Network Authentication Required', '[RFC6585]'),
 (520, 'Web Server Returned an Unknown Error', 'Cloudflare'),
 (521, 'Web Server Is Down', 'Cloudflare'),
 (522, 'Connection Timed Out', 'Cloudflare'),
 (523, 'Origin Is Unreachable', 'Cloudflare'),
 (524, 'A Timeout Occurred', 'Cloudflare'),
 (525, 'SSL handshake failed', 'Cloudflare'),
 (526, 'Invalid SSL Certificate', 'Cloudflare'),
 (527, 'Railgun Error', 'Cloudflare'),
 (999, 'Non-standard', null);
--------------------------------------------------------------- ---------------
-- datalink admin functions
--------------------------------------------------------------- ---------------

-- modify link control options for a datalink table column
CREATE FUNCTION modlco(
  my_regclass regclass,
  my_column_name name, 
  new_lco dl_lco)
RETURNS link_control_options LANGUAGE plpgsql SECURITY DEFINER AS $_$
declare
 co record;
 obj record;
 e text;
 n bigint;
 old_options datalink.link_control_options;
 new_options datalink.link_control_options;
 complicated boolean;
 rb1 boolean;
 fn1 datalink.file_path;
 tok1 datalink.dl_token;
 ex record;
begin
 select into co * from datalink.dl_columns
  where regclass = my_regclass and column_name = my_column_name; 

 if not found then
      raise exception 'DATALINK EXCEPTION' 
            using errcode = 'HW000',
            detail = 'Not a DATALINK column';
 end if; 

 if not datalink.has_class_privilege(my_regclass) then
      raise exception 'DATALINK EXCEPTION' 
            using errcode = 'HW000',
            detail = format('Must be owner of class ''%s'' to change link control options',
                            my_regclass);
 end if;

 select * into old_options from datalink.link_control_options where lco = co.lco;
 select * into new_options from datalink.link_control_options where lco = new_lco;

 if not found then
      raise exception 'DATALINK EXCEPTION' 
            using errcode = 'HW000',
                  detail = format('Invalid link control options (%s)',new_lco),
                  hint = 'see table datalink.link_control_options for valid link control options';
 end if; 

 -- files linked from a temporary table would stay linked when it is gone
 if new_options.integrity = 'ALL' and
    (select relpersistence from pg_catalog.pg_class where oid = my_regclass) = 't' then
      raise exception 'DATALINK EXCEPTION' 
            using errcode = 'HW000',
                  detail = format('Temporary table %s cannot have a datalink column with INTEGRITY ALL',
                                  my_regclass),
                  hint = 'use a regular table';
 end if;

 if new_lco is distinct from co.lco then
   complicated := (old_options.integrity<'ALL' and new_options.integrity='ALL')
               or (old_options.integrity='ALL' and new_options.integrity<'ALL')
               or (old_options.integrity='NONE' and new_options.integrity>'NONE')
               or (old_options.read_access='FS' and new_options.read_access>'FS')
               or (old_options.read_access>'FS' and new_options.read_access='FS')
               or (old_options.write_access='FS' and new_options.write_access>'FS')
               or (old_options.write_access>'FS' and new_options.write_access='FS')
               or (old_options.recovery='NO' and new_options.recovery='YES')
               or (old_options.on_unlink<>'DELETE' and new_options.on_unlink='DELETE');
   -- Complicated changes change the files (owner and mode, immutable flag,
   -- recovery copy) or what is done with them on unlink (ON UNLINK DELETE
   -- is recorded when a file is linked, and needs the DELETE privilege):
   -- with INTEGRITY ALL, the files are relinked with the new options.
   -- The others (WRITE ACCESS BLOCKED, TOKEN and ADMIN among themselves,
   -- RECOVERY YES to NO, ON UNLINK DELETE to RESTORE) only change what
   -- the database allows, and just update dl_linked_files.lco below.
   if complicated then
    e := format('select count(%I) from %s where %I is not null limit 1',
      my_column_name,cast(my_regclass as text),my_column_name);
    execute e into n;
    if n > 0 then
      if old_options.integrity = 'ALL' or new_options.integrity = 'ALL' then
        perform datalink.require_datalinker(0);
      end if;
      perform atttypmod from pg_attribute
        where attrelid=my_regclass and attname=my_column_name
          for update of pg_attribute;
        if old_options.integrity = 'ALL' and new_options.integrity < 'ALL' then
          -- unlink files
          perform datalink.dl_file_unlink(path)
             from datalink.dl_linked_files
            where attrelid = my_regclass and attnum = co.attnum
            order by path;
        elsif new_options.integrity = 'ALL' then
          if old_options.integrity = 'ALL' then
            -- relink files: unlink them here, so that linking them again
            -- below with the new options (and all its checks) makes it a
            -- relink, which the datalinker does in one step
            perform datalink.dl_file_unlink(path)
               from datalink.dl_linked_files
              where attrelid = my_regclass and attnum = co.attnum
                and state <> 'UNLINK'
              order by path;
          end if;
          -- link files
          e := format('select %I::datalink as link from %s where %I is not null',
                      my_column_name,cast(my_regclass as text),my_column_name);
          for obj in execute e
          loop
            if datalink.is_local(obj.link) then
              tok1 := cast(obj.link::jsonb->>'b' as datalink.dl_token);
              if tok1 is null then
                raise exception 'DATALINK EXCEPTION - invalid datalink construction' 
                using errcode = 'HW005',
                       detail = format(
                                  'column %s.%I contains datalinks which are missing tokens',
                                  cast(my_regclass as text),my_column_name),
                         hint = 'update them with DLPREVIOUSCOPY() to assign tokens';
              else
                fn1 := pg_catalog.dlurlpathonly(obj.link)::datalink.file_path;
                rb1 := datalink.dl_file_link(fn1,tok1,'m',new_lco,my_regclass,my_column_name);
              end if;
            else
              if obj.link::jsonb->>'a' is not null then
                raise exception 'DATALINK EXCEPTION - invalid datalink construction' 
                using errcode = 'HW005',
                       detail = format('column %s.%I contains datalinks which reference non local files',
                                       cast(my_regclass as text),my_column_name),
                         hint = 'make sure you are using a file: URL scheme';
              end if; -- has url
            end if; -- local file
          end loop;
        elsif old_options.integrity = 'NONE' and new_options.integrity = 'SELECTIVE' then
          -- check that referenced files and web resources exist
          e := format('select %I::datalink as link from %s where %I is not null',
                      my_column_name,cast(my_regclass as text),my_column_name);
          for obj in execute e
          loop
            if dlurlcomplete(obj.link) is not null then
              ex := datalink.dl_datalink_exists(obj.link);
              if not ex.ok then
                raise exception e'DATALINK EXCEPTION - referenced file does not exist\nURL:  %',ex.url 
                      using errcode = 'HW003', 
                            detail = case when ex.rc is null then ex.error
                                     else format('CURL error %s - %s',ex.rc,ex.error) end,
                            hint = format('column %s.%I contains datalinks which reference files that do not exist',
                                          cast(my_regclass as text),my_column_name);
              end if;
            end if;
          end loop;
        else 
          raise exception 'DATALINK EXCEPTION' 
                using errcode = 'HW000',
                detail = format(
                          'Cannot change link control options; %s non-null values present in column "%s"',
                          n,my_column_name),
                  hint = format('Perhaps you can "truncate %s"',my_regclass);
        end if; -- old.integrity = 'ALL'
    end if; -- values present
   end if; -- complicated

   -- update column options with new lco
   update pg_attribute 
      set -- attfdwoptions=array['dl_lco='||my_lco],
          atttypmod=case when new_lco > 0 then new_lco+4 else -1 end
    where attrelid=my_regclass and attname=my_column_name;

   -- update linked files where needed
   update datalink.dl_linked_files
      set lco = new_lco
    where attrelid = my_regclass and attnum = co.attnum
      and lco is distinct from new_lco;

   -- update triggers
   for obj in select * from datalink.dl_trigger_advice()
   where not valid and regclass = my_regclass
   loop
     RAISE NOTICE 'DATALINK DDL:% on %','TRIGGER',obj.regclass;
     execute obj.sql_advice;
   end loop;

end if; -- lco has changed

 return new_options;
end;
$_$
set search_path=pg_catalog,pg_temp
;
COMMENT ON FUNCTION modlco(my_regclass regclass, my_column_name name, my_lco dl_lco) 
IS 'Modify link control options for a datalink column';

--------------------------------------------------------------- ---------------
-- SQL/MED functions
--------------------------------------------------------------- ---------------

CREATE FUNCTION pg_catalog.dlcomment(datalink) RETURNS text
    LANGUAGE sql STRICT IMMUTABLE
AS $$ select $1::jsonb->>'c' $$;
COMMENT ON FUNCTION pg_catalog.dlcomment(datalink) 
IS 'SQL/MED - Returns the comment value, if it exists, from a DATALINK value';

--------------------------------------------------------------- ---------------

CREATE FUNCTION pg_catalog.dlurlcomplete(datalink, time_to_live interval default '0') 
RETURNS text LANGUAGE sql STRICT stable
AS $_$ 
   select case 
          when $1::jsonb->>'b' is not null 
           and (datalink.link_control_options($1)).read_access = 'DB'
          then datalink.dl_url_makeinsight(pg_catalog.dlurlcompleteonly($1),
                        ($1::jsonb->>'b')::datalink.dl_token, $2)
          else format('%s%s',pg_catalog.dlurlcompleteonly($1),'#'||datalink.uri_get($1::jsonb->>'a','fragment'))
          end
$_$;
COMMENT ON FUNCTION pg_catalog.dlurlcomplete(datalink, interval) 
IS 'SQL/MED - Returns the data location attribute (URL) from a DATALINK value';

CREATE FUNCTION pg_catalog.dlurlcomplete(text, interval default '0') RETURNS text LANGUAGE sql STRICT stable
AS $_$ select pg_catalog.dlurlcomplete(dlvalue($1),$2) $_$;
COMMENT ON FUNCTION pg_catalog.dlurlcomplete(text, interval) 
IS 'SQL/MED - Returns normalized URL value';

--------------------------------------------------------------- ---------------

CREATE FUNCTION pg_catalog.dlurlcompleteonly(datalink) RETURNS text
    LANGUAGE sql STRICT stable
AS $_$ select datalink.uri_get(
  case when datalink.is_local($1)
       then coalesce((
               select dirurl||substr(pg_catalog.dlurlpathonly($1),length(dirpath)+1)
                 from datalink.directory
                where dirurl is not null
                  and starts_with(pg_catalog.dlurlpathonly($1)::text,dirpath::text)
                order by length(dirpath) desc limit 1
            ),$1::jsonb->>'a')
       else $1::jsonb->>'a'
  end,'only')
$_$;
COMMENT ON FUNCTION pg_catalog.dlurlcompleteonly(datalink) 
IS 'SQL/MED - Returns the data location attribute (URL) from a DATALINK value';

CREATE FUNCTION pg_catalog.dlurlcompleteonly(text) RETURNS text
    LANGUAGE sql STRICT stable
AS $_$ select dlurlcompleteonly(dlvalue($1)) $_$;
COMMENT ON FUNCTION pg_catalog.dlurlcompleteonly(text) 
IS 'SQL/MED - Returns normalized URL value';

--------------------------------------------------------------- ---------------

CREATE FUNCTION pg_catalog.dlurlserver(datalink)
 RETURNS text LANGUAGE sql IMMUTABLE STRICT
   AS $function$select nullif(datalink.uri_get($1::jsonb->>'a','server'),'')$function$;
COMMENT ON FUNCTION pg_catalog.dlurlserver(datalink)
     IS 'SQL/MED - Returns the file server from DATALINK value';

CREATE FUNCTION pg_catalog.dlurlserver(text) RETURNS text
    LANGUAGE sql STRICT STABLE
AS $_$ select dlurlserver(dlvalue($1)) $_$;
COMMENT ON FUNCTION pg_catalog.dlurlserver(text) 
IS 'SQL/MED - Returns the file server from URL';

--------------------------------------------------------------- ---------------

CREATE FUNCTION pg_catalog.dlurlscheme(datalink)
RETURNS text LANGUAGE sql IMMUTABLE STRICT
   AS $function$select upper(datalink.uri_get($1::jsonb->>'a','scheme'))$function$;

COMMENT ON FUNCTION pg_catalog.dlurlscheme(datalink)
     IS 'SQL/MED - Returns the scheme from DATALINK value';

CREATE FUNCTION pg_catalog.dlurlscheme(text) RETURNS text
    LANGUAGE sql STRICT STABLE
AS $_$ select dlurlscheme(dlvalue($1)) $_$;
COMMENT ON FUNCTION pg_catalog.dlurlscheme(text) 
IS 'SQL/MED - Returns the scheme from URL';

--------------------------------------------------------------- ---------------

CREATE FUNCTION pg_catalog.dlurlpath(datalink, time_to_live interval default '0')
 RETURNS text LANGUAGE sql STRICT AS $function$
   select case 
          when datalink.is_local($1) and $1::jsonb->>'b' is not null 
           and (datalink.link_control_options($1)).read_access = 'DB'
          then '/dlfs'||datalink.uri_get(
            datalink.dl_url_makeinsight($1::jsonb->>'a',
                     ($1::jsonb->>'b')::datalink.dl_token,$2),'path')
          else coalesce(datalink.filepath($1),
                  format('%s%s',datalink.uri_get($1::jsonb->>'a','path'),
                         '#'||coalesce($1::jsonb->>'b',
                         datalink.uri_get($1::jsonb->>'a','token'))))
          end
$function$;

COMMENT ON FUNCTION pg_catalog.dlurlpath(datalink, interval)
     IS 'SQL/MED - Returns the file path from DATALINK value';

CREATE FUNCTION pg_catalog.dlurlpath(text, time_to_live interval default '0')
 RETURNS text LANGUAGE sql STRICT STABLE
AS $_$ select dlurlpath(dlvalue($1),$2) $_$;
COMMENT ON FUNCTION pg_catalog.dlurlpath(text, interval) 
IS 'SQL/MED - Returns the file path from URL';

--------------------------------------------------------------- ---------------

-- SECURITY DEFINER: it only copies the linked file, so it needs no privilege
-- for curl_save() (role datalink_web), nor CREATE on the directory. Instead
-- the caller must have UPDATE privilege on the datalink column, which is also
-- needed to link the new copy (see dl_file_write_check())
CREATE FUNCTION pg_catalog.dlurlpathwrite(link datalink, ttl interval default '0',
  caller datalink.whoami default current_user)
 RETURNS text LANGUAGE plpgsql STRICT SECURITY DEFINER AS $function$
DECLARE
  base datalink.file_path;
  path datalink.file_path;
  wtoken datalink.dl_token;
  url text;
  r record;
  l1 datalink;
BEGIN
  if not datalink.is_local(link) then
    raise exception 'DATALINK EXCEPTION - invalid datalink' 
              using errcode = 'HW305',
                    detail = 'DLURLPATHWRITE can only be used with local file URLs',
                    hint = 'make sure you are using a file: URL scheme';
  end if;
  -- prevent lost updates: the datalink must be the current one, and with
  -- WRITE ACCESS ADMIN no other write of the file may be in progress
  perform datalink.dl_file_write_check(link,caller);
  if not (datalink.link_control_options($1)).write_access > 'BLOCKED' then
    raise exception 'DATALINK EXCEPTION - invalid datalink' 
              using errcode = 'HW306',
                    detail = 'DLURLPATHWRITE can only be used with files linked with WRITE ACCESS ADMIN or WRITE ACCESS TOKEN option',
                    hint = 'make sure you are using correct link control options';

  end if;
  if link::jsonb->>'b' is null then 
    raise exception 'DATALINK EXCEPTION - invalid datalink' 
              using errcode = 'HW307',
                    detail = 'no token in datalink';
  end if;  
  -- the paths are made from the path which was checked above (the URL
  -- could be written differently), as the copy is made with our privileges
  base   := pg_catalog.dlurlpathonly(link);
  l1     := pg_catalog.dlnewcopy(link);
  path   := base||'#'||(l1::jsonb->>'b');
  wtoken := datalink.dl_newtoken();
  url    := datalink.uri_set('file:/'::text,'path',base);
  -- ttl > 0: the write token expires after ttl; otherwise it is valid until
  -- the end of this transaction (the datalinker then purges the copy)
  perform datalink.dl_file_new(path,'e',link,wtoken,
                               expires=>case when ttl > '0' then now()+ttl end,
                               caller=>caller);
  r := datalink.curl_save(path,url,2);
  if not r.ok then
    raise exception e'DATALINK EXCEPTION - failed to copy resource\nURL: %',url
    using errcode = 'HW303',
          detail = format('CURL error %s%s',r.rc,' - '||r.error);
  end if;
  path := '/dlfs'||datalink.uri_get(           
             datalink.dl_url_makeinsight(l1::jsonb->>'a',wtoken),
          'path');
  return path;
END
$function$
set search_path=pg_catalog,pg_temp;

COMMENT ON FUNCTION pg_catalog.dlurlpathwrite(datalink,interval,datalink.whoami)
     IS 'SQL/MED - Returns the writeable file path from DATALINK value';

--------------------------------------------------------------- ---------------
-- check that a linked file can be written with DLURLPATHWRITE()
create or replace function dl_file_write_check(link datalink,
  caller datalink.whoami default current_user)
returns void language plpgsql SECURITY DEFINER as $$
declare
  base text;
  linked datalink.dl_token;
  lf record;
  f record;
begin
  base := pg_catalog.dlurlpathonly(link);
  -- the datalink must have the token of the linked file,
  -- otherwise someone else has replaced the file in the meantime
  select token, lco, attrelid, attnum into lf from datalink.dl_linked_files where path = base;
  linked := lf.token;
  -- only a linked file can be written (its token alone is not enough:
  -- the URL could be changed to that of any other file)
  if not found then
    raise exception e'DATALINK EXCEPTION - external file not linked\nFILE:  %',base
    using errcode = 'HW001',
          detail = 'DLURLPATHWRITE can only be used with linked files';
  end if;
  if linked is distinct from (link::jsonb->>'b')::datalink.dl_token then
    raise exception e'DATALINK EXCEPTION - datalink not current\nFILE:  %',base
    using errcode = 'HW309',
          detail = 'the file has been replaced since this datalink value was read',
          hint = 'read the datalink again';
  end if;
  -- the new copy can only be linked by updating the datalink column
  if not pg_catalog.has_column_privilege(caller,lf.attrelid,lf.attnum,'UPDATE') then
    raise exception e'DATALINK EXCEPTION - UPDATE permission denied\nFILE:  %\nROLE:  %',
                    base,quote_ident(caller)
    using errcode = '42501',
          detail = format('UPDATE privilege on column %I of table %s is required',
                          (select attname from pg_catalog.pg_attribute
                            where attrelid = lf.attrelid and attnum = lf.attnum),
                          lf.attrelid::regclass),
          hint = 'DLURLPATHWRITE() is for writing a new version of the file, to be linked with UPDATE';
  end if;
  -- WRITE ACCESS TOKEN: several writes can be in progress. The first one to
  -- update the datalink wins: the others are refused then, as their old
  -- token ('o') is not the current one. WRITE ACCESS ADMIN does not check
  -- the old token in the update, so only one write can be in progress:
  if (select write_access from datalink.link_control_options where lco = lf.lco) = 'TOKEN' then
    return;
  end if;
  -- serialize checks for the same file until the end of the transaction,
  -- when the write token of a concurrent call is visible
  if not pg_try_advisory_xact_lock(1145853778,hashtext(base)) then -- 'DLWR'
    raise exception e'DATALINK EXCEPTION - write in progress\nFILE:  %',base
    using errcode = 'HW308',
          detail = 'another transaction is getting a write token for this file',
          hint = 'try again later';
  end if;
  -- an unfinished write token for the file prevents another one:
  -- one from a transaction in progress, an unused one which has not
  -- expired yet, or one in use (opened for write)
  select nf.path, nf.kind, nf.expires, pg_xact_status(nf.txid) as xact_status,
         nf.txid = pg_current_xact_id_if_assigned() as mine
    into f
    from datalink.dl_new_files nf
   where nf.kind in ('e','f')
     and left(nf.path,length(base)+1) = base||'#'
     and pg_xact_status(nf.txid) is distinct from 'aborted'
     and ( pg_xact_status(nf.txid) = 'in progress'
           or ( nf.expires is not null
                and (nf.kind = 'f' or nf.expires > now()) ) )
   limit 1;
  if found then
    raise exception e'DATALINK EXCEPTION - write in progress\nFILE:  %',base
    using errcode = 'HW308',
          detail = case
                   when f.mine
                   then 'the file is already being written in this transaction'
                   when f.xact_status = 'in progress'
                   then 'the file is being written in another transaction'
                   when f.kind = 'f'
                   then 'the file is being written with a write token'
                   else format('a write token for the file is valid until %s',f.expires)
                   end,
          hint = 'finish the write with DLNEWCOPY() or DLPREVIOUSCOPY() and the write token, cancel it with datalink.cancel_update(), or wait for it to expire';
  end if;
end
$$
set search_path=pg_catalog,pg_temp
;
comment on function dl_file_write_check(datalink,datalink.whoami)
     is 'Check that a file can be written with DLURLPATHWRITE() without losing updates';

--------------------------------------------------------------- ---------------

CREATE FUNCTION filepathwrite(datalink)
 RETURNS text
  LANGUAGE sql
   IMMUTABLE STRICT
   AS $function$
   select format('%s%s',
                  datalink.uri_get($1::jsonb->>'a','path'),
                  '#'||coalesce($1::jsonb->>'b',
                                datalink.uri_get($1::jsonb->>'a','token'))
          )
$function$;

COMMENT ON FUNCTION filepathwrite(datalink)
     IS 'Returns the write file path from DATALINK value';

CREATE FUNCTION filepathwrite(text) RETURNS text
    LANGUAGE sql STRICT STABLE
AS $_$ select datalink.filepathwrite(dlvalue($1)) $_$;
COMMENT ON FUNCTION filepathwrite(text) 
IS 'Returns the write file path from URL';

--------------------------------------------------------------- ---------------

CREATE FUNCTION pg_catalog.dlurlpathonly(datalink)
 RETURNS text
  LANGUAGE sql
   IMMUTABLE STRICT
   AS $$ select datalink.uri_get($1::jsonb->>'a','path') $$;

COMMENT ON FUNCTION pg_catalog.dlurlpathonly(datalink)
     IS 'SQL/MED - Returns the file path from DATALINK value';

CREATE FUNCTION pg_catalog.dlurlpathonly(text) RETURNS text
    LANGUAGE sql STRICT STABLE
AS $_$ select dlurlpathonly(dlvalue($1)) $_$;
COMMENT ON FUNCTION pg_catalog.dlurlpathonly(text) 
IS 'SQL/MED - Returns the file path from URL';

--------------------------------------------------------------- ---------------

CREATE FUNCTION pg_catalog.dllinktype(datalink)
 RETURNS text
  LANGUAGE sql
   IMMUTABLE STRICT
   AS $$ select coalesce($1::jsonb->>'t',case when datalink.is_local($1) 
                                              then 'FS' else 'URL' end ) $$;

COMMENT ON FUNCTION pg_catalog.dllinktype(datalink)
     IS 'SQL/MED - Returns the link type (URL, FS or custom) of DATALINK value';

CREATE FUNCTION pg_catalog.dllinktype(text) RETURNS text
    LANGUAGE sql STRICT STABLE
AS $_$ select dllinktype(dlvalue($1)) $_$;
COMMENT ON FUNCTION pg_catalog.dllinktype(text) 
IS 'SQL/MED - Returns the link type (URL or FS) from URL';

--------------------------------------------------------------- ---------------

create or replace function pg_catalog.dlreplacecontent(link datalink, new_content datalink) returns datalink
language plpgsql strict as $$
DECLARE
  loid oid;
  path datalink.file_path;
  url text;
  r record;
BEGIN
  if link::jsonb->>'b' is not null then link := pg_catalog.dlnewcopy(link); end if;
  path := datalink.filepathwrite(link);
  url  := pg_catalog.dlurlcompleteonly(new_content);

  r := datalink.curl_save(path,url);
  if not r.ok then
    raise exception e'DATALINK EXCEPTION - failed to copy resource\nURL: %',url
    using errcode = 'HW303',
          detail = format('CURL error %s%s',r.rc,' - '||r.error),
          hint = 'make sure URL is correct and referenced file actually exists';
  end if;
  link := jsonb_set(link::jsonb,'{k}' ,to_jsonb('r'::text));
  link := jsonb_set(link::jsonb,'{src}',to_jsonb(url));
  if r.content_type is not null then
    link := jsonb_set(link::jsonb,'{ct}',to_jsonb(r.content_type));
  end if;
  return link;
end
$$;
COMMENT ON FUNCTION pg_catalog.dlreplacecontent(datalink, datalink) 
IS 'SQL/MED - Replace contents of a DATALINK with contents of another DATALINK';

create or replace function pg_catalog.dlreplacecontent(
  link datalink, new_content text) returns datalink 
language sql as 
$$ select pg_catalog.dlreplacecontent($1,dlvalue($2)) $$;
COMMENT ON FUNCTION pg_catalog.dlreplacecontent(datalink, text) 
IS 'SQL/MED - Replace contents of a DATALINK with contents of another DATALINK';

create or replace function pg_catalog.dlreplacecontent(
  link text, new_content datalink) returns datalink
language sql as $$ select pg_catalog.dlreplacecontent(dlvalue($1),$2) $$;
COMMENT ON FUNCTION pg_catalog.dlreplacecontent(text, datalink) 
IS 'SQL/MED - Replace contents of a DATALINK with contents of another DATALINK';

create or replace function pg_catalog.dlreplacecontent(
  link text, new_content text) returns datalink
language sql as $$ select pg_catalog.dlreplacecontent(dlvalue($1),dlvalue($2)) $$;
COMMENT ON FUNCTION pg_catalog.dlreplacecontent(text, text) 
IS 'SQL/MED - Replace contents of a DATALINK with contents of another DATALINK';

--------------------------------------------------------------- ---------------
alter domain url add check (datalink.uri_get(value,'scheme') is not null);
-- alter domain url add check (value ~* '^(https?|s?ftp|file):///?[^\s/$.?#].[^\s]*$');

create function dl_url(datalink) returns uri 
  language sql strict stable 
as $$ select dlurlcomplete($1)::uri $$;

create cast (datalink as uri) with function datalink.dl_url;

--------------------------------------------------------------- ---------------

CREATE SERVER IF NOT EXISTS datalink_file_server FOREIGN DATA WRAPPER file_fdw;

CREATE FOREIGN TABLE dl_prfx (
  prefix text NULL
)
SERVER datalink_file_server
OPTIONS (filename '/etc/postgresql-common/pg_datalinker.prefix');

CREATE FUNCTION has_valid_prefix(file_path)
 RETURNS boolean LANGUAGE sql STABLE STRICT
AS $function$
select exists (
 select prefix from datalink.dl_prfx
  where starts_with($1::text,prefix::text)
    and right(prefix,1) = '/'
)
$function$
;
COMMENT ON FUNCTION has_valid_prefix(datalink.file_path)
     IS 'Is file path prefixed with a valid prefix?';

--------------------------------------------------------------- ---------------
-- authorize access to a file when filename contains a token
-- op: 'r' - read, 'w' - write, 'g' - HTTP GET (default),
--     'f' - file system (FUSE): access only with a valid token in the file
--           name, except for directories, which are needed to reach files
create or replace function dl_authorize(
  file_path, op "char" default 'g', myrole regrole default user::regrole) 
returns file_path language plpgsql SECURITY DEFINER as $$
declare
  mypath text;
  t text;
  f record;
  pt record;
begin
 -- check for embedded token
 pt := datalink.dl_path_token($1);
 mypath := coalesce(pt.dir||pt.name,$1);
 t := pt.token;
 if op <> 'f' then  -- FUSE paths are relative to the mount point
   mypath := regexp_replace(mypath,'^/dlfs/','/');
 end if;
-- check for write access for file created with dlurlpathwrite()
 if op = 'w' then
   update datalink.dl_new_files nf
      set kind = 'f'
    where token=t::datalink.dl_token and nf.kind = 'e'
      and (nf.expires is null or nf.expires > now())
       -- and mypath like nf.path || '%'
       -- and nf.regrole = myrole
    returning path into f;
   if found then return f.path; end if;
   return null;
 end if;
-- check read access
 select token,state,read_access,write_access,
        pg_xact_status(txid) as xact_status
   from datalink.dl_linked_files
   join datalink.link_control_options lco using(lco)
  where path=mypath
   into f;
 if f.read_access = 'DB' then
  if f.write_access > 'BLOCKED' 
     and (f.state = 'LINK' or f.xact_status = 'in progress')
     and (datalink.stat(format('%s#%s',mypath,f.token))).size is not null
  then
     mypath := format('%s#%s',mypath,f.token);
  end if; -- writeable file in transaction 
  if f.token::text = t then
    return mypath;
  end if; 
   select mypath from datalink.insight
    where read_token=t::datalink.dl_token
      and link_token=f.token
      and (expires is null or expires > now())
    union select path from datalink.dl_new_files
    where token=t::datalink.dl_token
      and (oldlink::jsonb->>'b')::datalink.dl_token=f.token
     into mypath;
  if found then
    /*
    insert into datalink.insight_access_log 
           (read_token, link_token, atime, "role", pid, inet, app, data)
    values (t::datalink.dl_token, f.token, now(), myrole, pg_backend_pid(), 
           inet_client_addr(), current_setting('application_name'), null::jsonb);
    */
    return mypath;
  end if;
  if op in ('g','f') then return null; end if;
 end if; -- read access db (token found)
 mypath := $1;
 if op='g' then
   return mypath;
 elsif op='f' then
   -- no valid token: only directories are visible, to be able to reach files
   if (datalink.stat(mypath)).typ = 'd' then return mypath; end if;
   return null;
 else 
   if datalink.has_file_privilege(myrole,mypath,'SELECT',true) then return mypath; end if;
   raise exception
          'DATALINK EXCEPTION - SELECT permission denied on directory %',
          format(e'\nFILE:  %s\nROLE:  %s\n',mypath,myrole) 
   using errcode = 'HW007',
         detail  = format('no SELECT permission for directory'),
         hint    = format('add SELECT privilege for role %s to table DATALINK.ACCESS',myrole);
 end if; -- for web
 return null;
end$$
set search_path=pg_catalog,pg_temp
;
comment on function dl_authorize(file_path, "char", regrole)
     is 'Authorize access to READ ACCESS DB file via embedded read token';
--------------------------------------------------------------- ---------------
create or replace function dl_url_authorize(url text) returns text
language sql strict as $$
select datalink.uri_set('file:/'::uri,'path',
         datalink.dl_authorize(datalink.uri_get($1,'path'),'r')
       );
$$;
--------------------------------------------------------------- ---------------
CREATE FUNCTION read_text(datalink, pos bigint default 1, len bigint default null)
 RETURNS text LANGUAGE plpgsql
AS $$
begin
  if datalink.is_local($1) then
    return datalink.read_text(dlurlpath($1),$2,$3);
  end if;
  return case
         when $2 > 1 or $3 is not null
         then substr((datalink.curl_get(dlurlcomplete($1),1)).body,
                     $2::integer,coalesce($3::integer,1000000))
         else (datalink.curl_get(dlurlcomplete($1),1)).body end;
end
$$;
COMMENT ON FUNCTION read_text(datalink,bigint,bigint) IS 
  'Read datalink contents as text';

CREATE OR REPLACE FUNCTION read_text(
  filename file_path, pos bigint default 1, len bigint default null)
RETURNS text LANGUAGE plperlu AS $$
  use strict vars; 
  my ($filename,$pos,$len)=@_;

  my $q=q{select datalink.dl_authorize($1,'r') as path};
  my $p = spi_prepare($q,'datalink.file_path');
  my $fs = spi_exec_prepared($p,$filename)->{rows}->[0];
  if(defined($fs->{path})) { $filename=$fs->{path}; }

  my $max  = spi_exec_query(q{select coalesce(nullif(
              current_setting('datalink.max_read_size',true),'')::bigint,
              134217728) as n})->{rows}->[0]->{n};
  my $avail = (-s $filename) - ($pos-1);  $avail = 0 if $avail < 0;
  my $want  = defined($len) ? $len : $avail;
  $want = $avail if $want > $avail;      # never allocate more than the file has
  die "DATALINK EXCEPTION - file too large to read at once: $want bytes\n"
    . "HINT: read it in parts with read_text(file,pos,len), or raise datalink.max_read_size\n"
    if $want > $max;

  my $fh;
  open($fh,"<",$filename) or 
   die "DATALINK EXCEPTION -  cannot open file for reading: $!\nFILE: $filename\n";
  if($pos>1) { seek($fh,$pos-1,0); }
  my $i=1; my $o=$pos; my $bufr;
  read $fh,$bufr,$want;
  close $fh;
  if(defined($bufr)) { utf8::decode($bufr); }
  return $bufr;
$$;
COMMENT ON FUNCTION read_text(file_path,bigint,bigint) IS 
  'Read local file contents as text';

--------------------------------------------------------------- ---------------
CREATE FUNCTION read(datalink, pos bigint default 1, len bigint default null)
 RETURNS bytea LANGUAGE plpgsql
AS $$
begin
  if datalink.is_local($1) then
    return datalink.read(dlurlpath($1),$2,$3);
  end if;
  return case
         when $2 > 1 or $3 is not null
         then substr((datalink.curl_get(dlurlcomplete($1),2)).body::bytea,
                      $2::integer,coalesce($3::integer,1000000))::bytea
         else (datalink.curl_get(dlurlcomplete($1),2)).body::bytea end;
end
$$;
COMMENT ON FUNCTION read(datalink,bigint,bigint) IS 
  'Read datalink contents as binary';

CREATE OR REPLACE FUNCTION read(
  filename file_path, pos bigint default 1, len bigint default null)
RETURNS bytea LANGUAGE plperlu AS $$
  use strict vars; 
  my ($filename,$pos,$len)=@_;

  my $q=q{select datalink.dl_authorize($1,'r') as path};
  my $p = spi_prepare($q,'datalink.file_path');
  my $fs = spi_exec_prepared($p,$filename)->{rows}->[0];
  if(defined($fs->{path})) { $filename=$fs->{path}; }

  my $max  = spi_exec_query(q{select coalesce(nullif(
              current_setting('datalink.max_read_size',true),'')::bigint,
              134217728) as n})->{rows}->[0]->{n};
  my $avail = (-s $filename) - ($pos-1);  $avail = 0 if $avail < 0;
  my $want  = defined($len) ? $len : $avail;
  $want = $avail if $want > $avail;      # never allocate more than the file has
  die "DATALINK EXCEPTION - file too large to read at once: $want bytes\n"
    . "HINT: read it in parts with read(file,pos,len), or raise datalink.max_read_size\n"
    if $want > $max;

  my $fh;
  open($fh,"<",$filename) or 
   die "DATALINK EXCEPTION -  cannot open file for reading: $!\nFILE: $filename\n";
  binmode $fh;
  if($pos>1) { seek($fh,$pos-1,0); }
  my $i=1; my $o=$pos; my $bufr;
  read $fh,$bufr,$want;
  close $fh;
  return encode_bytea($bufr);
$$;
COMMENT ON FUNCTION read(file_path,bigint,bigint) IS 
  'Read local file contents as binary';

--------------------------------------------------------------- ---------------
CREATE OR REPLACE FUNCTION read_lines(filename file_path, pos bigint default 1)
 RETURNS TABLE(i integer, o bigint, line text)
 LANGUAGE plperlu STRICT AS $$
  use strict vars; 
  my ($filename,$pos)=@_;

  my $q=q{select datalink.dl_authorize($1,'r') as path};
  my $p = spi_prepare($q,'datalink.file_path');
  my $fs = spi_exec_prepared($p,$filename)->{rows}->[0];
  if(defined($fs->{path})) { $filename=$fs->{path}; }

  my $fh;
  open($fh,"<",$filename) or 
   die "DATALINK EXCEPTION -  cannot open file for reading: $!\nFILE: $filename\n";
  if($pos>1) { seek($fh,$pos-1,0); }
  my $i=1; my $o=$pos;
  while(my $line = <$fh>) {
    chomp($line);
    if(defined($line)) { utf8::decode($line); }
    return_next {i=>$i,o=>$o,line=>$line};
    $i++; $o+=length($line)+1;
  }
  close $fh;
  return undef;
$$;
COMMENT ON FUNCTION read_lines(file_path,bigint)
     IS 'Stream local file as lines of text';

CREATE OR REPLACE FUNCTION read_lines(link datalink, pos bigint default 1)
 RETURNS TABLE(i integer, o bigint, line text)
 LANGUAGE sql STRICT AS $$ 
select * from datalink.read_lines(dlurlpath($1),pos)
$$;
COMMENT ON FUNCTION read_lines(datalink, bigint)
     IS 'Stream local file referenced by a datalink as lines of text';

--------------------------------------------------------------- ---------------

CREATE OR REPLACE FUNCTION write_text(
  filename file_path, content text, persistent integer default 0)
 RETURNS text
 LANGUAGE plperlu
AS $function$
  use strict vars; 
  use Fcntl qw(O_WRONLY O_CREAT O_EXCL);
  my ($filename,$bufr,$persistent)=@_;
  my $fh;
  my $op = ($persistent>0)?'w':'t';

  my $q = q{select datalink.has_file_privilege($1,$2,true) as ok, user};
  my $p = spi_prepare($q,'datalink.file_path','text');
  my $fs = spi_exec_prepared($p,$filename,'create')->{rows}->[0];
  unless($fs->{ok} eq 't') { 
    die qq{DATALINK EXCEPTION - CREATE permission denied on directory}.
        qq{\nFILE:  $filename\nROLE:  }.quote_ident($fs->{user})."\n"; 
  }

  if(-e $filename) { die "DATALINK EXCEPTION - file exists\nFILE:  $filename\n"; }

  $p = spi_prepare(q{select datalink.dl_file_new($1,$2)},'datalink.file_path','"char"');
  unless(spi_exec_prepared($p,$filename,$op))
   { die "DATALINK EXCEPTION - dl_file_new() failed"; }

  sysopen($fh,$filename,O_WRONLY|O_CREAT|O_EXCL,0666) or 
   die "DATALINK EXCEPTION - cannot open file for writing: $!\nFILE: $filename\n";
  if(defined($bufr)) { utf8::encode($bufr); }
  print $fh $bufr;
  close $fh;
  return $filename;
$function$;
COMMENT ON FUNCTION write_text(file_path,text,integer) IS 
  'Write new local file contents as text';

CREATE OR REPLACE FUNCTION write(
  filename file_path, content bytea, persistent integer default 0)
 RETURNS text
 LANGUAGE plperlu
AS $function$
  use strict vars; 
  use Fcntl qw(O_WRONLY O_CREAT O_EXCL);
  my ($filename,$bufr,$persistent)=@_;
  my $fh;
  my $op = ($persistent>0)?'w':'t';

  my $q = q{select datalink.has_file_privilege($1,$2,true) as ok, user};
  my $p = spi_prepare($q,'datalink.file_path','text');
  my $fs = spi_exec_prepared($p,$filename,'create')->{rows}->[0];
  unless($fs->{ok} eq 't') { 
    die qq{DATALINK EXCEPTION - CREATE permission denied on directory}.
        qq{\nFILE:  $filename\nROLE:  }.quote_ident($fs->{user})."\n"; 
  }

  if(-e $filename) { die "DATALINK EXCEPTION - file exists\nFILE:  $filename\n"; }

  $p = spi_prepare(q{select datalink.dl_file_new($1,$2)},'datalink.file_path','"char"');
  unless(spi_exec_prepared($p,$filename,$op)) 
   { die "DATALINK EXCEPTION - dl_file_new() failed"; }

  sysopen($fh,$filename,O_WRONLY|O_CREAT|O_EXCL,0666) or 
   die "DATALINK EXCEPTION - cannot open file for writing: $!\nFILE: $filename\n";
  binmode($fh);
  print $fh decode_bytea($bufr);
  close $fh;
  return $filename;
$function$;
COMMENT ON FUNCTION write(file_path,bytea,integer) IS 
  'Write new local file contents as binary';

--------------------------------------------------------------- ---------------

CREATE OR REPLACE FUNCTION write_text(
  link datalink, content text, persistent integer default 0)
 RETURNS datalink
 LANGUAGE plpgsql
AS $function$
begin
 if not datalink.is_local(link) THEN
    raise exception 'DATALINK EXCEPTION - invalid datalink construction' 
              using errcode = 'HW005',
                    detail = 'write_text can only be used with local file URLs',
                    hint = 'make sure you are using a file: URL scheme';
 end if;
 if link::jsonb->>'b' is not null then link := pg_catalog.dlnewcopy(link); end if;
 link := jsonb_set(link::jsonb,'{k}',to_jsonb('w'::text));
 -- link := jsonb_set(link::jsonb,'{ct}',to_jsonb('text/plain'::text));
 link := link::jsonb - '{src,ct}';
 perform datalink.write_text(datalink.filepathwrite(link),content,persistent);
 return link;
end
$function$;
COMMENT ON FUNCTION write_text(datalink,text,integer) IS 
  'Write datalink contents as text';

CREATE OR REPLACE FUNCTION write(
  link datalink, content bytea, persistent integer default 0)
 RETURNS datalink
 LANGUAGE plpgsql
AS $function$
begin
 if not datalink.is_local(link) THEN
    raise exception 'DATALINK EXCEPTION - invalid datalink construction' 
              using errcode = 'HW005',
                    detail = 'write can only be used with local file URLs',
                    hint = 'make sure you are using a file: URL scheme';
 end if;
 if link::jsonb->>'b' is not null then link := dlnewcopy(link); end if;
 link := jsonb_set(link::jsonb,'{k}',to_jsonb('w'::text));
 -- link := jsonb_set(link::jsonb,'{ct}',to_jsonb('application/octet-stream'::text));
 link := link::jsonb - '{src,ct}';
 perform datalink.write(datalink.filepathwrite(link),content,persistent);
 return link;
end
$function$;
COMMENT ON FUNCTION write(datalink,bytea,integer) IS 
  'Write datalink contents as binary';

--------------------------------------------------------------- ---------------
-- bfile compatibility functions
--------------------------------------------------------------- ---------------

create or replace function fileexists(datalink) returns integer as $$
select case 
       when datalink.is_local($1)
       then datalink.filepath($1) is not null
       else (datalink.curl_get(dlurlcomplete($1),0)).rc between 200 and 299
       end :: integer
$$ language sql;
comment on function fileexists(datalink) is 
  'BFILE - Returns whether datalink file exists';
create or replace function fileexists(file_path) returns integer as $$
select datalink.fileexists(dlvalue($1,'FS'))
$$ language sql;
comment on function fileexists(file_path) is 
  'BFILE - Returns whether file exists';

create or replace function filegetname(
  datalink, OUT dirname text, OUT filename text, OUT dirpath text)
returns record as $$
  select dirname, substr(dlurlpathonly($1),length(dirpath)+1), dirpath
    from datalink.directory 
   where starts_with(dlurlpathonly($1)::text,dirpath::text)
   order by length(dirpath) desc
   limit 1
$$ strict language sql;
comment on function filegetname(datalink) is 
  'BFILE - Returns directory name and filename for a datalink';
create or replace function filegetname(
  file_path, OUT dirname text, OUT filename text, OUT dirpath text)
returns record as 
$$ select * from datalink.filegetname(dlvalue($1,'FS')) $$ strict language sql;
comment on function filegetname(file_path) is 
  'BFILE - Returns directory name and filename for a file';

create or replace function getlength(datalink) returns bigint as 
$$ select case 
          when datalink.is_local($1)
          then (datalink.stat(datalink.filepath($1))).size::bigint 
          else ( with a as
          (select rc,size from datalink.curl_get(dlurlcomplete($1),0))
               select case 
                      when rc between 200 and 299 then size
                      end from a ) end
$$ language sql;
comment on function getlength(datalink) is 
  'BFILE - Returns datalink file size';
create or replace function getlength(file_path) returns bigint as 
$$ select datalink.getlength(dlvalue($1,'FS')) $$ language sql;
comment on function getlength(file_path) is 
  'BFILE - Returns file size';

create or replace function content_type(datalink)
  returns text language sql volatile strict as $$
  select case when $1::jsonb->>'ct' is not null
              then $1::jsonb->>'ct'
	      else (select content_type from datalink.curl_get(dlurlcomplete($1),0))
	 end;
$$;

--------------------------------------------------------------- ---------------
-- (in)compatibility functions
--------------------------------------------------------------- ---------------

create or replace function pg_catalog.length(datalink) 
 RETURNS bigint LANGUAGE sql AS $$ select datalink.getlength($1) $$;
comment on function pg_catalog.length(datalink) 
     is 'Returns size of a file pointed to by datalink';

create or replace function pg_catalog.extract(text,datalink) 
 RETURNS text LANGUAGE sql AS $$ select datalink.uri_get($2,$1) $$;
comment on function pg_catalog.extract(text,datalink) 
     is 'Extract datalink URI part';

create or replace function pg_catalog.extract(text,uri) 
 RETURNS text LANGUAGE sql AS $$ select datalink.uri_get($2,$1) $$;
comment on function pg_catalog.extract(text,uri) 
     is 'Extract URI part';

create or replace function pg_catalog.substr(
  datalink, pos integer default null, len integer default null) 
 RETURNS text LANGUAGE plpgsql AS $$
begin
  pos := coalesce(pos,1);
  if len is not null then 
    return substr(datalink.read_text($1), pos, len);
  else
    if pos > 1 then
      return substr(datalink.read_text($1), pos);
    end if;
  end if;
  return datalink.read_text($1);
end
$$;
comment on function pg_catalog.substr(datalink, integer, integer) 
     is 'Returns contents of file pointed to by datalink as a text string';

create or replace function pg_catalog.text(datalink)
 RETURNS text LANGUAGE sql AS $$
select datalink.read_text($1);
$$;
comment on function pg_catalog.text(datalink) 
     is 'Returns contents of file pointed to by datalink as text';

create or replace function pg_catalog.bytea(
  datalink, pos integer default null, len integer default null) 
 RETURNS bytea LANGUAGE plpgsql AS $$
begin
  pos := coalesce(pos,1);
  if len is not null then 
    return substr(datalink.read($1), pos, len);
  else
    if pos > 1 then
      return substr(datalink.read($1), pos);
    end if;
  end if;
  return datalink.read($1);
end
$$;
comment on function pg_catalog.bytea(datalink, integer, integer) 
     is 'Returns contents of file pointed to by datalink as bytea';

create or replace function pg_catalog.xml(datalink)
 RETURNS xml LANGUAGE sql AS $$
select xmlparse(content substr($1))
$$;
comment on function pg_catalog.xml(datalink) 
     is 'Returns contents of file pointed to by datalink as XML';

create or replace function pg_catalog.jsonb(datalink)
 RETURNS jsonb LANGUAGE sql AS $$
select substr($1)::jsonb
$$;
comment on function pg_catalog.jsonb(datalink) 
     is 'Returns contents of file pointed to by datalink as JSONB';

/*
create or replace function pg_catalog.json(datalink)
 RETURNS json LANGUAGE sql AS $$
select substr($1)::json
$$;
comment on function pg_catalog.json(datalink) 
     is 'Returns contents of file pointed to by datalink as JSON';
*/

--------------------------------------------------------------- ---------------
-- directories
--------------------------------------------------------------- ---------------
create table dl_directory (
       dirname    text collate "C" unique 
                  check(dirname not in ('URL','FS','IRI')),
       dirpath    file_path not null check(dirpath like '/%/'),
       dirowner   regrole,
       diracl     aclitem[],
       dirlco     dl_lco,
       dirurl     uri unique,
       diroptions text[] collate "C",
       dirlink    datalink(1) not null
);

-- each prefix (with its own entry, if any), and the entries below prefixes
create view directory as
select coalesce(dir.dirpath::text,dp.prefix) as dirpath,
       dirname,        
       dirowner,
       diracl,
       dirlco,
       dirurl,
       diroptions
  from dl_prfx dp
  left join dl_directory dir on (dir.dirpath::text = dp.prefix)
 where dp.prefix like '/%/'
union all
select dirpath::text,
       dirname,        
       dirowner,
       diracl,
       dirlco,
       dirurl,
       diroptions
  from dl_directory dir
 where exists (select from dl_prfx dp
                where dp.prefix like '/%/' and starts_with(dir.dirpath::text,dp.prefix))
   and not exists (select from dl_prfx dp where dp.prefix = dir.dirpath::text)
;
COMMENT ON VIEW directory 
     IS 'Configured datalink file system directories, updatable';
GRANT SELECT ON datalink.directory TO PUBLIC;

CREATE FUNCTION dl_trigger_directory() RETURNS trigger
    LANGUAGE plpgsql
AS $$
declare
begin
  if tg_relid = 'datalink.directory'::regclass then
    update datalink.dl_directory
       set (dirname,dirowner,diracl,dirlco,dirurl,diroptions) =
           (new.dirname,new.dirowner,new.diracl,
            new.dirlco,new.dirurl,new.diroptions)
     where dirpath = new.dirpath;
    if not found then
      insert into datalink.dl_directory 
        (dirname,dirpath,dirowner,diracl,dirlco,dirurl,diroptions)
      values 
        (new.dirname,new.dirpath,new.dirowner,new.diracl,
         new.dirlco,new.dirurl,new.diroptions);
    end if;
  end if;  -- if datalink.directory

  if tg_relid = 'datalink.dl_directory'::regclass then
    new.dirpath := trim(trailing '/' from new.dirpath) || '/';
    if not datalink.has_valid_prefix(new.dirpath) then 
        raise warning 'DATALINK WARNING - directory not below a prefix' 
        using errcode = 'HW007',
               detail = format('unknown path prefix for %s',new.dirpath),
                 hint = 'run "dlfs add" to add prefixes';
    end if;

  if tg_op = 'INSERT' or 
     (tg_op = 'UPDATE' and dlurlpathonly(old.dirlink) is distinct from new.dirpath) then
    new.dirlink := dlvalue(new.dirpath,'FS');
  end if; -- must update datalink
 end if;  -- if datalink.dl_directory

 if tg_relid = 'datalink.dl_new_files'::regclass then
  if tg_op = 'UPDATE' then
    if new.path is distinct from old.path then
      raise exception 'DATALINK EXCEPTION - cannot rename %',
                          format(e'\nFILE:  %s', old.path)
      using  detail = 'Cannot change path of existing file';
    end if;
  end if;
  if (datalink.stat(new.path)).size is not null THEN
    raise exception 'DATALINK EXCEPTION - file exists %',
                          format(e'\nFILE:  %s',new.path)
    using  detail = 'Existing file cannot be made new';
  end if; -- if file exists

  perform datalink.require_datalinker(0,
    'Datalinker is needed to purge files created from aborted transactions'
  );
 end if; -- if datalink.dl_new_files

 return new;
end
$$;

CREATE TRIGGER "dl_directory_touch"
BEFORE INSERT OR UPDATE ON datalink.dl_directory FOR EACH ROW
EXECUTE PROCEDURE datalink.dl_trigger_directory();

CREATE TRIGGER "directory_touch"
INSTEAD OF UPDATE OR INSERT ON datalink.directory FOR EACH ROW
EXECUTE PROCEDURE datalink.dl_trigger_directory();

create or replace function filegetdirectory(file_path)
returns directory as $$
  select * from datalink.directory 
   where starts_with($1::text,dirpath::text)
   order by length(dirpath) desc limit 1
$$ strict language sql;
comment on function filegetdirectory(file_path) 
     is 'Get datalink.directory entry for a file';

--------------------------------------------------------------- ---------------
-- file access permitions
--------------------------------------------------------------- ---------------

CREATE OR REPLACE VIEW access
AS SELECT d.dirpath,
    e.privilege_type,
        CASE e.grantee
            WHEN 0 THEN 'PUBLIC'::text
            ELSE e.grantee::regrole::text
        END AS grantee,
        CASE e.grantor
            WHEN 0 THEN 'PUBLIC'::text
            ELSE e.grantor::regrole::text
        END AS grantor,
    e.is_grantable
   FROM datalink.directory d
     JOIN LATERAL aclexplode(nullif(d.diracl,'{}')) 
                  e(grantor, grantee, privilege_type, is_grantable) ON true;

COMMENT ON VIEW access 
     IS 'Permissions for file system directories, updatable';
GRANT SELECT ON access TO PUBLIC;

CREATE FUNCTION dl_trigger_access() RETURNS trigger
    LANGUAGE plpgsql
AS $$
declare
  dir text;
  acl aclitem;
  acls aclitem[];
BEGIN
 if tg_relid = 'datalink.access'::regclass then

  if tg_op in ('UPDATE','DELETE') 
    then dir := old.dirpath;
    else dir := new.dirpath; 
  end if;

  select diracl from datalink.directory where dirpath = dir into acls;
  if not found THEN
    raise exception e'DATALINK EXCEPTION - directory does not exist\nPATH:  %',dir 
    using errcode = 'HW103', 
           detail = 'directory not found while modifying datalink.access',
             hint = 'add appropriate entry in table datalink.directory';
  end if;
  if tg_op in ('UPDATE','DELETE') THEN
    acl := makeaclitem(coalesce(coalesce(nullif(lower(old.grantee),'public'),'0'), old.grantee)::regrole,
                       coalesce(old.grantor::regrole,current_role::regrole),
                       upper(old.privilege_type),coalesce(old.is_grantable,false)); 
    acls := array_remove(acls,acl);
  end if; -- update or delete
  if tg_op in ('INSERT','UPDATE') THEN
    acl := makeaclitem(coalesce(coalesce(nullif(lower(new.grantee),'public'),'0'), new.grantee)::regrole,
                       coalesce(new.grantor::regrole,current_role::regrole),
                       upper(new.privilege_type),coalesce(new.is_grantable,false)); 
    acls := case 
            when acls = '{}' then array[acl]
            when acls @> acl then acls
            else coalesce(acls,'{}'::aclitem[]) || array[acl] end;
  end if; -- insert or update
     update datalink.directory
        set diracl = acls
      where dirpath = dir; 
  if tg_op = 'DELETE' then return old; end if;
  return new;
 end if; -- if datalink.access

/*
 if tg_relid = 'datalink.access_web'::regclass then
  if tg_op = 'INSERT' THEN
    insert into datalink.dl_access_web (url,privilege_type,grantor,grantee)
    values (
           new.url,coalesce(new.privilege_type,'SELECT'),
           coalesce(coalesce(nullif(lower(new.grantee),'public'),'0'), new.grantee)::regrole,
           coalesce(coalesce(nullif(lower(new.grantor),'public'),'0'), new.grantor)::regrole,
           );
  end if;  -- insert
  if tg_op = 'UPDATE' THEN
    update datalink.dl_access_web set (url,privilege_type,grantor,grantee)
         = (
           new.url,new.privilege_type,
           coalesce(coalesce(nullif(lower(new.grantee),'public'),'0'), new.grantee)::regrole,
           coalesce(coalesce(nullif(lower(new.grantor),'public'),'0'), new.grantor)::regrole,
           )
     where url=old.url and privilege_type=old.privilege_type 
       and grantee=coalesce(coalesce(nullif(lower(old.grantee),'public'),'0'), old.grantee)::regrole;
  end if;  -- update
  if tg_op = 'DELETE' then 
    delete from datalink.dl_access_web
     where url=old.url and privilege_type=old.privilege_type 
       and grantee=coalesce(coalesce(nullif(lower(old.grantee),'public'),'0'), old.grantee)::regrole;
    return old; 
  end if; -- delete
  return new;
 end if; -- if datalink.access_web
*/
END
$$;

CREATE TRIGGER "access_touch"
INSTEAD OF UPDATE OR INSERT OR DELETE ON datalink.access FOR EACH ROW
EXECUTE PROCEDURE datalink.dl_trigger_access();

create or replace procedure datalink.grant(
  privilege_type text,dirpath datalink.file_path,grantee name)
language plpgsql as $$
begin
  insert into datalink.access (dirpath,privilege_type,grantee,grantor)
  values (dirpath,privilege_type,grantee,user);
end
$$;

create or replace procedure datalink.revoke(
  privilege_type text,dirpath datalink.file_path,grantee name default null)
language plpgsql as $$
begin
  delete from datalink.access a
   where a.privilege_type = upper($1)
     and a.dirpath = $2
     and ( a.grantee = $3 or $3 is null );
end
$$;

--------------------------------------------------------------- ---------------
-- roles named in datalink.directory cannot be dropped
--------------------------------------------------------------- ---------------

-- PostgreSQL does not know that roles are named in datalink.directory.
-- Each such role gets SELECT on this table, which PostgreSQL does know about,
-- so DROP ROLE fails while a role is named. DROP OWNED BY revokes it, and then
-- dl_trigger_event() removes the role from datalink.directory.
create table dl_directory_roles ();
comment on table dl_directory_roles
     is 'Roles named in datalink.directory have SELECT here, so that they cannot be dropped';

-- roles named in datalink.directory (not PUBLIC, nor roles which do not exist)
create function dl_directory_roles_named() returns setof oid
language sql stable as $$
  select r.oid from pg_catalog.pg_roles r
   where r.oid in (select dirowner::oid from datalink.dl_directory
                   union all
                   select e.grantee from datalink.dl_directory d, aclexplode(nullif(d.diracl,'{}')) e
                   union all
                   select e.grantor from datalink.dl_directory d, aclexplode(nullif(d.diracl,'{}')) e)
$$ set search_path=pg_catalog,pg_temp;

-- roles with SELECT on datalink.dl_directory_roles, and its owner
create function dl_directory_roles_marked() returns setof oid
language sql stable as $$
  select c.relowner from pg_catalog.pg_class c
   where c.oid = 'datalink.dl_directory_roles'::regclass
  union
  select e.grantee from pg_catalog.pg_class c, aclexplode(nullif(c.relacl,'{}')) e
   where c.oid = 'datalink.dl_directory_roles'::regclass
     and e.privilege_type = 'SELECT'
$$ set search_path=pg_catalog,pg_temp;

-- roles named in datalink.directory, but without SELECT on datalink.dl_directory_roles
create function dl_directory_roles_unmarked() returns setof oid
language sql stable as $$
  select datalink.dl_directory_roles_named()
  except
  select datalink.dl_directory_roles_marked()
$$ set search_path=pg_catalog,pg_temp;

-- grant SELECT on datalink.dl_directory_roles to the roles named in datalink.directory,
-- and revoke it from the others
create function dl_trigger_directory_roles() returns trigger
language plpgsql security definer as $$
declare
  r oid;
begin
  for r in select datalink.dl_directory_roles_unmarked() loop
    execute format('grant select on datalink.dl_directory_roles to %I',
                   (select rolname from pg_roles where oid = r));
  end loop;
  for r in select datalink.dl_directory_roles_marked()
           except
           select datalink.dl_directory_roles_named()
  loop
    if r <> (select relowner from pg_class where oid = 'datalink.dl_directory_roles'::regclass) then
      execute format('revoke select on datalink.dl_directory_roles from %I',
                     (select rolname from pg_roles where oid = r));
    end if;
  end loop;
  return null;
end
$$ set search_path=pg_catalog,pg_temp;
alter function dl_trigger_directory_roles() owner to postgres;

create trigger dl_directory_roles
after insert or update or delete or truncate on dl_directory
for each statement execute procedure dl_trigger_directory_roles();

--------------------------------------------------------------- ---------------
-- inquire file access permitions
--------------------------------------------------------------- ---------------

CREATE OR REPLACE FUNCTION has_file_privilege(
  role regrole,file_path datalink.file_path,privilege text, 
  allowsuper boolean default true) RETURNS boolean as $$
select (coalesce((select rolsuper from pg_catalog.pg_roles where oid = $1),false) and $4) or exists (
  select dirpath from datalink.access 
   where privilege_type=upper($3)
     and dirpath = (datalink.filegetdirectory ($2)).dirpath
     and (grantee = 'PUBLIC' 
          or coalesce(pg_catalog.pg_has_role($1::oid,
                                             pg_catalog.to_regrole(grantee)::oid,
                                             'USAGE'),false))
)
$$ LANGUAGE sql;

CREATE OR REPLACE FUNCTION has_file_privilege(
  file_path datalink.file_path, privilege text, 
  allowsuper boolean default true) RETURNS boolean
 LANGUAGE sql AS 
 $$select datalink.has_file_privilege(current_role::regrole,$1,$2,$3)$$;

/*
--------------------------------------------------------------- ---------------
-- web access permisions
--------------------------------------------------------------- ---------------

create table dl_access_web (
  url text not null,
  privilege_type text not null default 'SELECT',
  grantee regrole not null default current_role::regrole,
  grantor regrole not null default current_role::regrole
);
alter table dl_access_web add PRIMARY KEY (url,privilege_type,grantee);

create view access_web as
select url,
       privilege_type,
       grantee::text,
       grantor::text
  from datalink.dl_access_web;
grant select on access_web to public;

CREATE TRIGGER "access_web_touch"
INSTEAD OF UPDATE OR INSERT OR DELETE ON datalink.access_web FOR EACH ROW
EXECUTE PROCEDURE datalink.dl_trigger_access();

--------------------------------------------------------------- ---------------
-- inquire web access permisions
--------------------------------------------------------------- ---------------
CREATE OR REPLACE FUNCTION has_web_privilege(
  role regrole, url text, privilege text default 'SELECT', 
  allowsuper boolean default true) 
RETURNS boolean LANGUAGE sql AS $$
  select (coalesce((select rolsuper from pg_catalog.pg_roles where oid = $1),false) and $4) or exists (
  select url from datalink.access_web aw
   where privilege_type=upper($3)
     and $2 like aw.url||'%'
     and (grantee = 'PUBLIC' or grantee = $1::text)
  )
$$;

CREATE OR REPLACE FUNCTION has_web_privilege(
  url text, privilege text default 'SELECT', allowsuper boolean default true) 
RETURNS boolean LANGUAGE sql AS 
$$select datalink.has_web_privilege(current_role::regrole,$1,$2,$3)$$;
*/

--------------------------------------------------------------- ---------------
-- datalinker status
--------------------------------------------------------------- ---------------

CREATE TABLE dl_status (
  pid integer default pg_backend_pid(),
  cpid integer,
  version text,
  ctime timestamptz,
  mtime timestamptz,
  atime timestamptz,
  links bigint default 0,
  unlinks bigint default 0,
  errs bigint default 0
);
insert into dl_status (version) values ('init');
grant select on dl_status to public;

--------------------------------------------------------------- ---------------
CREATE PROCEDURE commit() language plpgsql as $$
declare
  linker_pid integer;
begin
  perform datalink.require_datalinker(-1);
  select pid from datalink.status into linker_pid;
  notify "datalink.linker_jobs"; 
  commit;
  -- The datalinker holds lock 1 during a round, and lock 2 between rounds
  -- (also while idle, until a NOTIFY like ours wakes it up). The round we
  -- first get lock 1 after may have looked for jobs before our commit, so
  -- wait for the next full round as well:
  -- end of the current round
  perform pg_advisory_lock(x'41444154494c4b4e'::bigint);
  perform pg_advisory_unlock(x'41444154494c4b4e'::bigint);
  -- the datalinker has lock 1 again (it releases lock 2 only then)
  perform pg_advisory_lock(x'41444154494c4b4f'::bigint);
  perform pg_advisory_unlock(x'41444154494c4b4f'::bigint);
  -- end of a full round, which started after our commit
  perform pg_advisory_lock(x'41444154494c4b4e'::bigint);
  perform pg_advisory_unlock(x'41444154494c4b4e'::bigint);
  -- A datalinker which exits releases its locks, so check that the same
  -- datalinker is still running: if it stopped (or was restarted) while
  -- we waited, the changes may not have been applied yet.
  if not exists (select 1 from datalink.status where pid = linker_pid) then
    raise exception 'DATALINK EXCEPTION - datalinker stopped' 
          using errcode = '57050',
                detail = 'The datalinker process stopped while waiting for it to apply changes. They are committed and will be applied when it runs again.',
                hint = 'Make sure that pg_datalinker is running. Perhaps "dlfs start"?';
  end if;
end
$$;
COMMENT ON PROCEDURE commit() 
     IS 'Wait for datalinker to apply changes';

--------------------------------------------------------------- ---------------
CREATE PROCEDURE dl_vacuum() language plpgsql as $$
begin
  -- write tokens not used before they expire; once in use (kind 'f')
  -- a write token stays valid until DLNEWCOPY() or DLPREVIOUSCOPY()
  update datalink.dl_new_files set kind='v'
   where kind = 'e'
     and now() > expires;
  delete from datalink.insight
   where now() > expires;
end
$$;
COMMENT ON PROCEDURE dl_vacuum() 
     IS 'Handle expired items';


--------------------------------------------------------------- ---------------

CREATE FUNCTION has_datalinker()
 RETURNS boolean
 LANGUAGE sql
 STABLE
AS $function$
select exists (
 select usename
   from pg_stat_activity
   join datalink.dl_status using (pid)
  where datname = current_database() 
    and application_name='pg_datalinker'
)
$function$
;
COMMENT ON FUNCTION has_datalinker()
     IS 'Is datalinker process currently running?';

create or replace function require_datalinker(
  retries integer default 1, detail text default null) returns boolean
language plpgsql as $$
begin
  if datalink.has_datalinker() then return true; end if;
  detail := coalesce(detail,'Datalinker process should be running to finalize your commits.');
  if retries = 0  or
     (retries > 0 and current_setting('datalink.relax',true) like any('{%m%,%*%}'))
  then raise warning 'DATALINK WARNING - datalinker recommended' 
       using errcode = '57050', detail = detail,
                hint = 'It is suggested that pg_datalinker is running. Perhaps "dlfs start"?';
  else raise exception 'DATALINK EXCEPTION - datalinker required' 
       using errcode = '57050', detail = detail,
                hint = 'Make sure that pg_datalinker is running. Perhaps "dlfs start"?';
  end if;
  return false;
end
$$;

--------------------------------------------------------------- ---------------

create view status as
select pid,cpid,application_name as app,version,
       now()-ctime as start,now()-mtime modify,
       links, unlinks, errs
   from pg_stat_activity
   join datalink.dl_status using (pid)
  where datname = current_database()
;
grant select on status to public;
comment on view status is 'Datalinker status';

--------------------------------------------------------------- ---------------

CREATE FUNCTION has_updated(datalink) 
returns int language plpgsql SECURITY DEFINER STRICT
as $$
DECLARE
 u boolean;
begin
  if datalink.is_local($1) THEN
    select to_timestamp(s.mtime::double precision) > f.mtime
        or s.size <> f.size
      from datalink.dl_linked_files f, datalink.stat($1) s
     where f.path = pg_catalog.dlurlpathonly($1)
      into u;
      if not found THEN
         raise warning 'DATALINK WARNING - external file not linked' 
         using errcode = 'HW001',
                detail = 'function has_updated() only works with linked files',
                  hint = 'store a datalink referencing this file in a column with INTEGRITY ALL option';
      end if;
  else
    raise exception 'DATALINK EXCEPTION - invalid datalink construction' 
    using errcode = 'HW005',
           detail = 'function has_updated() can only be used with local file URLs',
             hint = 'make sure you are using a file: URL scheme';
  end if;
  return u::int;
end
$$
set search_path=pg_catalog,pg_temp
;
COMMENT ON FUNCTION has_updated(datalink) 
     IS 'Check if linked file has been updated since it was linked';

CREATE FUNCTION has_updated(file_path) 
returns int language sql STRICT
as $$ select datalink.has_updated(pg_catalog.dlvalue($1::text,'FS')) $$;
COMMENT ON FUNCTION has_updated(file_path) 
     IS 'Check if linked file has been updated since it was linked';

--------------------------------------------------------------- ---------------
-- insight (file lookup) table
--------------------------------------------------------------- ---------------

create table insight (
  link_token dl_token not null,
  read_token dl_token default datalink.dl_newtoken() primary key,
  grantor regrole not null default user::regrole,
  expires timestamptz default now() + interval '5 minutes',
  data jsonb
);
alter table insight add foreign key (link_token) references 
  datalink.dl_linked_files(token) on update cascade on delete cascade;
create index insight_link_token_idx on insight (link_token);
comment on table insight is 'Unique read tokens for READ ACCESS DB datalinks';

create table insight_access_log (
  link_token dl_token,
  read_token dl_token not null,
  atime timestamptz not null default now(),
  role regrole not null default user::regrole,
  pid int,
  inet inet,
  app text,
  data jsonb
);
comment on table insight_access_log is 'Insight access log for dl_authorize()';

CREATE FUNCTION dl_url_makeinsight(
  url text, link_token dl_token, time_to_live interval default '0') 
RETURNS text LANGUAGE plpgsql
AS $$
declare
  pt record;
begin
 if $1 is null or $2 is null then return null; end if;
 -- check for read token
 pt := datalink.dl_path_token(url);
 if time_to_live > '0' then
  insert into datalink.insight (link_token,expires)
  values (link_token,now()+time_to_live) 
  returning read_token into link_token;
 end if;
 return coalesce(pt.dir||link_token||'~'||pt.name,$1);
end
$$;

--------------------------------------------------------------- ---------------
-- temporary files
--------------------------------------------------------------- ---------------

-- administered (copied, moved, deleted) files
create table dl_new_files (
  txid xid8 not null default pg_current_xact_id(),
  ctime timestamptz not null default now(),
  regrole regrole not null default current_role::regrole,
  expires timestamptz default now() + interval '10 minutes',
  path file_path primary key,
  kind "char" not null,
  /* kind values:
   t = temporary
   w = persistent
   e = external (created by dlurlpathwrite)
   f = finished external, which has been opened for write
   v = vacuum, to be deleted
   */
  ops char[] default '{}',
  /* ops values:
   c = closed: written through /dlfs, and the file closed again
   */
  oldlink datalink,
  options jsonb,
  token dl_token unique
);
CREATE TRIGGER "dl_new_files_touch"
BEFORE INSERT ON datalink.dl_new_files FOR EACH ROW
EXECUTE PROCEDURE datalink.dl_trigger_directory();

-- mark file as temporary to be deleted if the transaction aborts
create or replace function dl_file_new(file_path, op "char" default 't', 
  oldlink datalink default null, token datalink.dl_token default null,
  expires timestamptz default null, options jsonb default null, 
  caller datalink.whoami default current_user)
returns text language plpgsql SECURITY DEFINER as $$
declare 
  my_txid xid8;
  dsn text;
  sql text;
  ns regnamespace;
begin 
  if (datalink.stat($1)).size is not null THEN
    raise exception
            'DATALINK EXCEPTION - file exists %',
            format(e'\nFILE:  %s',$1)
    using detail = 'Existing file cannot be made new';
  end if;
  -- a name like a path with a token (TOKEN~name) could be taken for one
  if (datalink.dl_path_token($1)).token is not null then
    raise exception 'DATALINK EXCEPTION - referenced file not valid'
          using errcode = 'HW007',
                detail = format('"%s" has a name like a path with a token',$1),
                hint = 'tokens in file names are given by the database';
  end if;
  IF NOT EXISTS (select 1 from datalink.dl_new_files where path = $1) THEN
    my_txid := pg_current_xact_id();
    sql := format('insert into datalink.dl_new_files (kind,path,txid,regrole,oldlink,token,expires,options)'||
                  ' values (%L,%L,%L,%L,%L,%L,%L,%L) '||
                  ' on conflict (path) do nothing',$2,$1,my_txid,caller,oldlink,token,expires,options);
    select extnamespace::regnamespace from pg_catalog.pg_extension where extname = 'dblink' into ns;
    if not found THEN
      raise warning 'DATALINK WARNING - dblink extension recommended' 
      using detail = 'Extension dblink is needed for automatic delete of files from aborted transactions',
            hint   = 'Install dblink extension';
      execute sql;
    else 
      dsn := format('dbname=%s port=%s',current_database(),current_setting('port'));
    --  perform dblink_exec(dsn,sql,true);
      execute format('select %I.dblink_exec(%L,%L,true)',ns,dsn,sql);
      notify "datalink.linker_jobs"; 
    end if;
  END IF; -- not exists
  return $1;
end
$$
set search_path=pg_catalog,pg_temp
;
alter function dl_file_new(
  file_path,"char",datalink,datalink.dl_token,timestamptz,jsonb,datalink.whoami)
 owner to postgres;

--------------------------------------------------------------- ---------------
-- wrap up external DLURLPATHWRITE generated files for purge
-- SECURITY DEFINER: anyone holding a write token may finish it
-- (the datalink returned is then linked with UPDATE, which needs privileges)
create or replace function dl_file_done(
  link datalink, newcopy boolean default false,
  caller datalink.whoami default current_user) 
returns datalink language plpgsql strict SECURITY DEFINER as $$
DECLARE
 mypath text;
 m text[];
 t datalink.dl_token;
 t1 text;
 r record;
BEGIN
  -- handle embedded write tokens
  mypath := datalink.uri_get(link::jsonb->>'a','path');
  t := (datalink.dl_path_token(mypath)).token;
  mypath := coalesce((datalink.dl_path_token(mypath)).dir||(datalink.dl_path_token(mypath)).name,mypath);
  mypath := regexp_replace(mypath,'^/dlfs/','/');
  if t is not null then
   -- an unused write token is valid until it expires, one in use
   -- (opened for write) until it is finished here
   -- the file now belongs to this transaction: the purge leaves it alone
   -- until the link job of this transaction has moved it into place
   -- a file opened for write through /dlfs must have been closed again:
   -- a file descriptor still open could write after the file is linked
   -- and made immutable (Linux checks the flag only when opening)
   if exists (select 1 from datalink.dl_new_files
               where token = t and kind = 'f' and not 'c' = any(ops)) then
     raise exception 'DATALINK EXCEPTION - file is still open for writing'
     using errcode = 'HW310',
            detail = 'the new version of the file is still open for writing through /dlfs',
              hint = 'close the file first';
   end if;
   update datalink.dl_new_files
      set kind='t', txid=pg_current_xact_id()
    where token = t
      and (kind = 'f' or (kind = 'e' and (expires is null or expires > now())))
   returning oldlink,path into r;
   link := r.oldlink;
   if found and link is not null and t is not null then 
     t := datalink.uri_get(pg_catalog.dlvalue(r.path),'token');
     if newcopy then
      t1 := coalesce(link::jsonb->>'b',datalink.uri_get(link,'token'));
      if t1 is not null then 
        link := jsonb_set(link::jsonb,'{o}',to_jsonb(t1));
      end if;
      link := jsonb_set(link::jsonb,'{b}',to_jsonb(t));
      link := jsonb_set(link::jsonb,'{k}',to_jsonb('n'::text));
     else
      -- back out: the datalink stays as it was, if it is still current
      t1 := coalesce(link::jsonb->>'b',datalink.uri_get(link,'token'));
      if t1 is not null then
        link := jsonb_set(link::jsonb,'{o}',to_jsonb(t1));
      end if;
      link := jsonb_set(link::jsonb,'{k}',to_jsonb('p'::text));
     end if;
     return link; 
   end if;
   raise exception 'DATALINK EXCEPTION - invalid write token'
   using errcode = 'HW004', 
          detail = 'file corresponding to a write token was not found',
            hint = 'write tokens are embedded in filenames generated by DLURLPATHWRITE() function';
  end if;
  return null; -- not a filename with write token
END
$$
set search_path=pg_catalog,pg_temp;

--------------------------------------------------------------- ---------------
-- pg_dlfuse: a file opened for write with a write token has been closed
-- again. Not for public: a writer who could call it could keep the file
-- open, and write to it after it has been linked.
create or replace function dl_file_closed(file_path)
returns file_path language plpgsql strict as $$
declare
  t datalink.dl_token := (datalink.dl_path_token($1)).token;
  r record;
begin
  if t is null then return null; end if;
  update datalink.dl_new_files
     set ops = array_append(ops,'c')
   where token = t and kind = 'f'
     and not 'c' = any(ops)
  returning path into r;
  return r.path;
end
$$
set search_path=pg_catalog,pg_temp;
revoke execute on function dl_file_closed(file_path) from public;
comment on function dl_file_closed(file_path)
     is 'pg_dlfuse: a file opened for write with a write token has been closed';

--------------------------------------------------------------- ---------------
-- write tokens made with DLURLPATHWRITE() which are not finished
create view updates_in_progress as
select regexp_replace(nf.path,'#[^#/]*$','')::datalink.file_path as path,
       nf.regrole as owner,
       case when pg_xact_status(nf.txid) = 'aborted' then 'ABORTED'
            when nf.kind = 'f' and (nf.expires is not null
                                    or pg_xact_status(nf.txid) = 'in progress')
            then case when 'c' = any(nf.ops) then 'WRITTEN' else 'IN USE' end
            when pg_xact_status(nf.txid) = 'in progress' then 'UNUSED'
            when nf.expires is null then 'ENDED'
            when nf.expires <= now() then 'EXPIRED'
            else 'UNUSED' end as state,
       pg_xact_status(nf.txid) as xact_status,
       nf.ctime,
       nf.expires,
       nf.token,
       '/dlfs'||regexp_replace(regexp_replace(nf.path,'#[^#/]*$',''),
                               '([^/]*)$',nf.token::text||'~\1') as write_path
  from datalink.dl_new_files nf
 where nf.kind in ('e','f')
   and nf.token is not null
   and pg_has_role(nf.regrole,'MEMBER');
comment on view updates_in_progress
     is 'Write tokens made with DLURLPATHWRITE() which are not finished with DLNEWCOPY() or DLPREVIOUSCOPY()';
grant select on updates_in_progress to public;

--------------------------------------------------------------- ---------------
-- cancel unfinished write tokens of a file
create or replace function cancel_update(
  file_path, token datalink.dl_token default null,
  caller datalink.whoami default current_user)
returns integer language plpgsql SECURITY DEFINER as $$
declare
  n integer;
begin
  -- the new copies are purged by the datalinker
  update datalink.dl_new_files nf
     set kind = 'v'
   where nf.kind in ('e','f')
     and nf.token is not null
     and left(nf.path,length($1)+1) = $1||'#'
     and (nf.token = $2 or $2 is null)
     -- not ones already ended, which the datalinker purges anyway
     and pg_xact_status(nf.txid) is distinct from 'aborted'
     and not (pg_xact_status(nf.txid) = 'committed' and nf.expires is null)
     and pg_has_role(caller,nf.regrole,'MEMBER');
  get diagnostics n = row_count;
  if n > 0 then notify "datalink.linker_jobs"; end if;
  return n;
end
$$
set search_path=pg_catalog,pg_temp
;
comment on function cancel_update(file_path, datalink.dl_token, datalink.whoami)
     is 'Cancel unfinished write tokens of a file, made with DLURLPATHWRITE(); returns their number';

--------------------------------------------------------------- ---------------
-- list versions
--------------------------------------------------------------- ---------------

-- list availanle file revisions
-- Revisions of a file: rev 0 is the current version (only while the file
-- is linked), -1 the one before it, and so on. They are the versions kept
-- as path#token (RECOVERY YES, new copies), newest first.
create or replace function revisions(file_path) 
returns table(rev bigint,ctime timestamptz,link datalink)
strict LANGUAGE plpgsql as $$
DECLARE
  dir text := regexp_replace($1,'[^/]*$','');
  cur text;
BEGIN
  -- the current version: the token of the linked file
  select lf.token::text into cur
    from datalink.dl_linked_files lf
   where lf.path = $1 and lf.state in ('LINK','LINKED');
  return query
  with v as (
    select dir||f as path, (datalink.dl_path_token(dir||f)).version::text as token
      from pg_ls_dir(dir) f
     where starts_with(dir||f, $1||'#')
       and (datalink.dl_path_token(dir||f)).version is not null
  ), older as (
    select v.path, s.mtime
      from v, datalink.stat(v.path) s
     where v.token is distinct from cur
       and s.typ = '-'
       -- not a new copy still being written
       and not exists (select 1 from datalink.dl_new_files nf
                        where nf.path = v.path
                          and (pg_xact_status(nf.txid) is distinct from 'committed'
                               or nf.kind in ('e','f')))
  )
  select 0::bigint, to_timestamp(s.mtime),
         dlpreviouscopy(dlvalue($1||'#'||cur,'FS'),1)
    from datalink.stat($1) s
   where cur is not null and s.typ = '-'
  union all
  select -row_number() over (order by o.mtime desc),
         to_timestamp(o.mtime),
         dlpreviouscopy(dlvalue(o.path,'FS'),1)
    from older o
   order by 1 desc;
end
$$;
comment on function revisions(file_path)
is 'Revisions of a file: 0 the current one (if linked), -1 the previous one, ...';

create or replace function revisions(datalink) 
returns table(rev bigint,ctime timestamptz,link datalink)
strict LANGUAGE sql as $$
select rev,ctime,link
  from datalink.revisions(pg_catalog.dlurlpathonly($1))
$$;
comment on function revisions(datalink)
is 'Revisions of the file of a datalink: 0 the current one (if linked), -1 the previous one, ...';

-- return a particular revision, e.g. the previous one:
--   update t set link = datalink.revision(link,-1)
create or replace function revision(datalink, revision int default -1) returns datalink 
language plpgsql strict as $$
declare
  r datalink;
begin
  select link into r from datalink.revisions($1) where rev = $2;
  if not found then
    raise exception 'DATALINK EXCEPTION - referenced file does not exist'
          using errcode = 'HW003',
                detail = format('revision %s of "%s" does not exist',
                                $2, pg_catalog.dlurlpathonly($1)),
                hint = 'see datalink.revisions() for the revisions available';
  end if;
  return r;
end
$$;
comment on function revision(datalink,int)
is 'Return a particular datalink revision: 0 the current one, -1 the previous one, ...';

--------------------------------------------------------------- ---------------
-- volume usage statistics
--------------------------------------------------------------- ---------------

create or replace view usage as
WITH a AS (
         SELECT d.dirname AS dirname,
                d.filename AS filename,
                d.dirpath AS dirpath,
                (datalink.stat(linked_files.path)).size AS size,
                linked_files.path,
                linked_files.state,
                linked_files.read_access,
                linked_files.write_access,
                linked_files.recovery,
                linked_files.on_unlink,
                linked_files.regclass,
                linked_files.attname,
                linked_files.owner,
                linked_files.err
           FROM datalink.linked_files,
                datalink.filegetname(dlvalue(linked_files.path::text)) as d
        )
 SELECT a.dirpath,
        sum(a.size) FILTER (WHERE length(a.filename) > 0) AS size,
        sum(1) FILTER (WHERE length(a.filename) > 0) AS count,
        sum(case when a.state='LINKED' then 1 end) 
        FILTER (WHERE length(a.filename) > 0) AS linked,
        sum(case when a.err is not null then 1 end) 
        FILTER (WHERE length(a.filename) > 0) AS error,
        sum(case when a.state = ANY ('{LINK,UNLINK}'::file_link_state[]) then 1 end) 
        FILTER (WHERE length(a.filename) > 0) AS waiting
   FROM a
  GROUP BY GROUPING SETS ((a.dirpath), ())
  ORDER BY a.dirpath;
COMMENT ON VIEW usage
     IS 'Disk directory usage statistics';
grant select on usage to public;

--------------------------------------------------------------- ---------------
-- play tables
--------------------------------------------------------------- ---------------

create table sample_datalinks ( link datalink(1) );
alter table sample_datalinks add check (datalink.is_http_success(link));
grant select on sample_datalinks to public;
comment on table sample_datalinks
     is 'Sample datalinks with selective integrity';

--------------------------------------------------------------- ---------------
-- add stuff to pg_dump 
--------------------------------------------------------------- ---------------
SELECT pg_catalog.pg_extension_config_dump('datalink.dl_linked_files', '');
SELECT pg_catalog.pg_extension_config_dump('datalink.sample_datalinks', '');
-- SELECT pg_catalog.pg_extension_config_dump('datalink.dl_directory', '');

--------------------------------------------------------------- ---------------
do $$ 
declare file text = '/etc/postgresql-common/dl_directory';
begin 
  if datalink.fileexists(dlvalue(file))
  then execute 'copy datalink.dl_directory from '||quote_literal(file);
  end if;
end 
$$;
