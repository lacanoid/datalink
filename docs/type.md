[Datalink manual](README.md)

Datalink type
==============

One can create datalink values from text URLs by using [`dlvalue()`](functions.md#user-content-sql-datalink-constructors) function.

    mydb=> select dlvalue('http://www.github.io/');
                  dlvalue              
    ----------------------------------
     {"a": "http://www.github.io/"}
    (1 row)

One can think of datalinks as 'bookmarks' to internet resources.
Note that datalinks are internally represented as JSONB, but should generally be considered as opaque values. 
There is a number of [scalar functions](functions.md#user-content-sql-datalink-scalar-functions) 
provided to extract information from datalinks.

One will normally want to store datalinks in tables:

    mydb=> create table t ( link datalink );
    CREATE TABLE
    mydb=> insert into t values (dlvalue('http://www.github.com'));
    INSERT 0 1
    mydb=> select dlurlcomplete(link) from t;
        dlurlcomplete     
    -----------------------
    http://www.github.com
    (1 row)

One can see datalink columns for the whole database in view `datalink.columns`.

    mydb=> table datalink.columns ;
     table_name | column_name | link_control | integrity | read_access | write_access | recovery | on_unlink 
    ------------+-------------+--------------+-----------+-------------+--------------+----------+-----------
     t          | link        | NO           | NONE      | FS          | FS           | NO       | NONE
    (1 row)

Superusers will see all datalink columns whereas normal users will see only columns for owned tables.

The above example does not specify any control options for a datalink column, defaulting to NO LINK CONTROL.
This will only store the datalink value, but not do any further semantics.
This is simplest and fastest. 

For more advanced functionallity you will need to set some link control options.

Link Control Options
--------------------

Datalink *link control options* are specified per datalink column 
and apply to all datalinks stored in that column. They specify datalink behaviour.

Valid link control option combinations (per SQL standard) 
are listed in the `datalink.link_control_options` table:

    mydb=# table datalink.link_control_options ;
     lco | link_control | integrity | read_access | write_access | recovery | on_unlink 
    -----+--------------+-----------+-------------+--------------+----------+-----------
       0 | NO           | NONE      | FS          | FS           | NO       | NONE
       1 | FILE         | SELECTIVE | FS          | FS           | NO       | NONE
       2 | FILE         | ALL       | FS          | FS           | NO       | NONE
      12 | FILE         | ALL       | FS          | BLOCKED      | NO       | RESTORE
      52 | FILE         | ALL       | DB          | BLOCKED      | NO       | RESTORE
      62 | FILE         | ALL       | DB          | TOKEN        | NO       | RESTORE
      72 | FILE         | ALL       | DB          | ADMIN        | NO       | RESTORE
     112 | FILE         | ALL       | FS          | BLOCKED      | YES      | RESTORE
     152 | FILE         | ALL       | DB          | BLOCKED      | YES      | RESTORE
     162 | FILE         | ALL       | DB          | TOKEN        | YES      | RESTORE
     172 | FILE         | ALL       | DB          | ADMIN        | YES      | RESTORE
     252 | FILE         | ALL       | DB          | BLOCKED      | NO       | DELETE
     262 | FILE         | ALL       | DB          | TOKEN        | NO       | DELETE
     272 | FILE         | ALL       | DB          | ADMIN        | NO       | DELETE
     352 | FILE         | ALL       | DB          | BLOCKED      | YES      | DELETE
     362 | FILE         | ALL       | DB          | TOKEN        | YES      | DELETE
     372 | FILE         | ALL       | DB          | ADMIN        | YES      | DELETE
    (17 rows)

Each digit of `lco` stands for some of the options:

![Link control options as a number](lco_code.svg)

Value `lco` from the table can be used in `CREATE TABLE` statements with datalinks
to set the control options at table creation time. One can specify control options as a type
modifier for the `datalink` type:

    mydb=# create table t (link datalink(52));
    NOTICE:  DATALINK DDL:TRIGGER on t
    CREATE TABLE
    mydb=# select * from datalink.columns where table_name='t';
    table_name | column_name | link_control | integrity | read_access | write_access | recovery | on_unlink 
    ------------+-------------+--------------+-----------+-------------+--------------+----------+-----------
    t          | link        | FILE         | ALL       | DB          | BLOCKED      | NO       | RESTORE

When link control is `FILE` (type modifier is distinct from 0) then datalink triggers are added to the table. 
These take care of managing datalinks as they are stored.

Once the datalink columns are created, one can change control options by updating `datalink.columns` with
the SQL UPDATE statement (or with the function `datalink.modlco(table, column, lco)`).

    mydb=# update datalink.columns set write_access='ADMIN' where table_name='t';
    UPDATE 1
    mydb=# \d t
                        Table "public.t"
    Column |     Type      | Collation | Nullable | Default 
    --------+---------------+-----------+----------+---------
    link   | datalink(72)  |           |          | 

    mydb=# select * from datalink.columns where table_name='t';
    table_name | column_name | link_control | integrity | read_access | write_access | recovery | on_unlink 
    ------------+-------------+--------------+-----------+-------------+--------------+----------+-----------
    t          | link        | FILE         | ALL       | DB          | ADMIN        | NO       | RESTORE


Note that updating `datalink.columns` has changed the type modifier on the column.

### Changing options of a column with values

Options can be changed also when the column has values. What happens depends on the change:

| Change | With values present |
|---|---|
| WRITE ACCESS between BLOCKED, TOKEN and ADMIN; RECOVERY YES to NO; ON UNLINK DELETE to RESTORE | only the database is changed, at once. Nothing is done to the files |
| READ ACCESS FS ↔ DB; WRITE ACCESS FS ↔ BLOCKED, TOKEN, ADMIN; RECOVERY NO to YES; ON UNLINK to DELETE | the files are **relinked** |
| INTEGRITY ALL to SELECTIVE or NONE | the files are unlinked: restored as they were before they were linked, never deleted |
| INTEGRITY NONE or SELECTIVE to ALL | the files are linked; each value must be a local file with a token (`DLPREVIOUSCOPY()` assigns them) |
| INTEGRITY NONE to SELECTIVE | each file or web resource must exist |

![What modlco() does with values in the column](modlco.svg)

Relinking is for changes which concern the files themselves: their owner and mode (READ ACCESS),
the immutable flag (WRITE ACCESS FS or not), a recovery copy (RECOVERY YES), or whether they are
deleted on unlink (recorded when a file is linked). Each file is unlinked and linked again with the
new options, with all the checks of linking a file (e.g. DELETE privilege for ON UNLINK DELETE),
so an error rolls back the whole change. After the commit, the datalinker first restores each file
as it was before it was linked (owner, mode, not immutable), and then links it with the new
options. The file itself, its version and its token stay the same: its recovery copy is kept, and
not archived again. Until the datalinker has done it, the files keep the old options; use
`datalink.commit()` to wait for it (see [Transactions](transactions.md#what-waits-for-the-datalinker)).

The same happens when a file is moved to a column with other options, e.g.
`update t set link2 = link, link = null`, or unlinked and linked again before the datalinker
got to it.

Changes which relink or link files need the datalinker (a warning is shown if it is not running),
and the table owner's privileges on the directories, as for linking a file.

Option description and use cases
--------------------------------

### LCO=0 NO LINK CONTROL

Only store datalinks.

Pro: Much faster than other settings because there are no triggers to run

Con: URL syntax is not checked when assigning, but it is checked by `dlvalue()`.

One can add check for valid URL by using constraints at the cost of slight performance penalty:

    mydb=> alter table my_table add check (datalink.is_valid(link));


### LCO=xx1 INTEGRITY SELECTIVE

Check if file exists.

Pro: Provides better referential [integrity](integrity.md) because referenced files have to actually exist.

Con: Files can still mysteriously disappear later.

Pro: Works for web as well as local files

Con: Differs from SQL standard (standard requires 'linking' and rename+delete protection if available, we only check if file exists)

### LCO=xx2 INTEGRITY ALL

Linked files are tracked in table `datalink.dl_linked_files`

Linked files are unique, each file can only be linked once.

Files must be below a prefix (see [Configuration](configuration.md#prefixes)).

Files can still be modified based of the file system permissions.

Pro: Does not modify files in any way.

Con: Only for local files.

Con: Differs from SQL standard (standard requires rename+delete (but not write) protection)

### LCO=x1x WRITE ACCESS BLOCKED

Files are made immutable, so that they cannot be changed, renamed nor deleted, not even by the UNIX superuser.

Pro: Provides better referential integrity because files don't suddenly disappear while referenced from a database.

### LCO=x5x READ ACCESS DB

File is made to be "owned by the database", access control to file contents is to be controlled by the database environment.

File owner is changed to `postgres`. This makes the file readable by the PostgreSQL server process, and thus by database superusers.

File group is changed to `www-data`. This makes the file readable by the Apache server and `dlcat`.

Read permissions on the file are set for owner and group, other permissions are removed, so that normal users can't read the file anymore.
(Owner, group and mode are datalinker options, see [Configuration](configuration.md#datalinker-options).)

Note that this requires at least WRITE ACCESS BLOCKED option, so file will not be writable anyway.

Pro: Access file contents from the database environment

### LCO=x6x WRITE ACCESS TOKEN

Modify file contents from the database environment. Matching write token must be present.

This requires access to the (previous) datalink value to be able to update it.

Note that this requires at least READ ACCESS DB option.

Pro: Provides transactional write access for files

Con: Potentionally destructive to files

### LCO=x7x WRITE ACCESS ADMIN

Modify file contents from the database environment. Write token is not required.

This is somewhat less strict version of WRITE ACCESS TOKEN, which allow updating a datalink to any value.

Note that this requires at least READ ACCESS DB option.

Pro: Provides transactional write access for files

Con: Potentionally destructive to files

### LCO=1xx,3xx RECOVERY YES

Provides point-in-time recovery of file contents. See [recovery](recovery.md)

Con: More space usage. 

Con: Slower

### LCO=2xx,3xx ON UNLINK DELETE

Delete the file from the filesystem after it is unlinked.

Note that this requires at least READ ACCESS DB (and thus also at least WRITE ACCESS BLOCKED) option.

This requires the `DELETE` directory privilege in `datalink.access` for the table owner, even if superuser.

Pro: Provides better referential integrity (like ON DELETE CASCADE)

Pro: Automatic cleanup of file no longer needed

Con: Potentionally destructive to files


[Datalink manual](README.md)
