[Datalink manual](README.md)

Integrity
=========

Valid URIs
----------

The system tries to keep involved URLs valid. Function `dlvalue()` will explicity check for valid URLs.

Sometimes URLs contain unicode characters;  these are known as IRIs.
They can be handled by passing `linktype` value of `IRI` to `dlvalue()` or by escaping them with the `datalink.iri()` function.

Datalink triggers on `FILE LINK CONTROL` columns will also explicitly check for valid URLs.

Extra syntax checks for `NO LINK CONTROL` columns can be enabled by using constraints:

    mydb=> alter table t add check ( datalink.is_valid(link) );


Selective referential integrity
-------------------------------

One can use datalinks to check whether resources pointed to by URLs exist.

For this, one must first create a table with a column of type datalink.

    mydb=> create table my_table (link datalink);
    CREATE TABLE
    mydb=> select * from datalink.columns where table_name='my_table';
     table_name | column_name | link_control | integrity | read_access | write_access | recovery | on_unlink 
    ------------+-------------+--------------+-----------+-------------+--------------+----------+-----------
     my_table   | link        | NO           | NONE      | FS          | FS           | NO       | NONE
    (1 row)

Datalink columns are created by default without *link control* with *integrity* option set to `NONE`.
Datalinks are only checked for valid URL syntax but not processed further.

To enable integrity checks set integrity to `SELECTIVE` for this column.
One can change link control options for a column with an SQL UPDATE DATALINK.COLUMNS statement.

    mydb=> update datalink.columns set integrity='SELECTIVE' where table_name='my_table';
    UPDATE 1
    mydb=> select * from datalink.columns where table_name='my_table';
     table_name | column_name | link_control | integrity | read_access | write_access | recovery | on_unlink 
    ------------+-------------+--------------+-----------+-------------+--------------+----------+-----------
     my_table   | link        | FILE         | SELECTIVE | FS          | FS           | NO       | NONE
    (1 row)

Now one can proceed to insert some datalinks.

    mydb=> insert into my_table values (dlvalue('http://www.ljudmila.org'));
    INSERT 0 1
    
    mydb=> insert into my_table values (dlvalue('http://www.ljudmila.org/foo'));
    INSERT 0 1
    
Web datalinks are checked via [CURL](https://curl.se/) with HEAD request as they are inserted or updated.
Note that CURL [supports a wide range of protocols](https://curl.se/docs/comparison-table.html).
If the check fails, an exception is raised and the transaction is aborted.

    mydb=> insert into my_table values (dlvalue('http://www.ljudmila2.org'));
    ERROR:  DATALINK EXCEPTION - referenced file does not exist
    URL:  http://www.ljudmila2.org
    DETAIL:  CURL error 6 - Couldn't resolve host name
    HINT:  make sure URL is correct and referenced file actually exists

Note that this works equally well for local files, which are checked in the file system.

    mydb=> insert into my_table values (dlvalue('/etc/issue'));
    INSERT 0 1

    mydb=> insert into my_table values (dlvalue('/etc/issue2'));
    ERROR:  DATALINK EXCEPTION - referenced file does not exist
    URL:  file:/etc/issue2
    DETAIL:  file does not exist or is not accessible
    HINT:  make sure URL is correct and referenced file actually exists

    mydb=> table my_table;
                           link                        
    ---------------------------------------------------
     {"rc": 200, "a": "http://www.ljudmila.org"}
     {"rc": 404, "a": "http://www.ljudmila.org/foo"}
     {"a": "file:/etc/issue"}
     
Note that successful checks for web datalinks do not mean that the the web page actually exists.
[HTTP response code](https://en.wikipedia.org/wiki/List_of_HTTP_status_codes) is stored in the resulting datalink so that one can check further.
`404 NOT FOUND` errors were successfully inserted in the above example, because HTTP server returned a valid response.

To additionally check for successful web pages, one can use a check constraint:

    mydb=> alter table my_table add check (datalink.is_http_success(link));


After values are stored, no further checks are done.

One can also explicitly check for file existence with the `datalink.fileexists()` function.

![What is checked when a datalink is stored](integrity_check.svg)

Full referential integrity
--------------------------

Full referential integrity provides a base for tighter coupling of files and SQL environment. 
It can optionally prevent files from being changed, renamed or deleted, even by root.
It works only with local files with datalinks with URL scheme `file`.

To enable full referential integrity set integrity to `ALL` for this column. The web URLs
stored above cannot be linked, so they are deleted first:

    mydb=# delete from my_table;
    DELETE 4
    mydb=# update datalink.columns set integrity='ALL' where table_name='my_table';
    UPDATE 1
    mydb=# select * from datalink.columns where table_name='my_table';
     table_name | column_name | link_control | integrity | read_access | write_access | recovery | on_unlink 
    ------------+-------------+--------------+-----------+-------------+--------------+----------+-----------
     my_table   | link        | FILE         | ALL       | FS          | FS           | NO       | NONE
    (1 row)

With full referential integrity each link can be stored (linked) only once, ensuring uniqueness among links across the whole database.
Once a datalink to a file is stored somewhere, the file is said to be *linked* and cannot be linked again elsewhere until unlinked first.

Temporary tables cannot have datalink columns with INTEGRITY ALL, as their files would stay linked
when the table is gone at the end of the session:

    mydb=# create temp table tmp (link datalink(2));
    ERROR:  DATALINK EXCEPTION
    DETAIL:  Temporary table tmp cannot have a datalink column with INTEGRITY ALL (link)
    HINT:  use a regular table

For security reasons files are restricted to a set of directories or *prefixes*. 
These are configured externally to postgres, using the `dlfs add` and `dlfs del` commands.
When installed, prefix `/var/www/datalink/` is created.

    mydb=# insert into my_table values (dlvalue('http://www.ljudmila.org'));
    ERROR:  DATALINK EXCEPTION - invalid datalink construction
    DETAIL:  INTEGRITY ALL can only be used with file URLs
    HINT:  make sure you are using a file: URL scheme

    mydb=# insert into my_table values (dlvalue('/etc/issue'));
    ERROR:  DATALINK EXCEPTION - referenced file not valid
    DETAIL:  unknown path prefix for "/etc/issue"
    HINT:  run "dlfs add" to add prefixes

    mydb=# insert into my_table values (dlvalue('/var/www/datalink/test1.txt'));
    NOTICE:  DATALINK LINK:/var/www/datalink/test1.txt
    INSERT 0 1

Datalinks are assigned unique tokens as they are stored.

    mydb=# select * from my_table ;
                                                  link                                              
    ------------------------------------------------------------------------------------------------
     {"a": "file:/var/www/datalink/test1.txt", "b": "e56b96cb-6e15-4ed5-83cd-611e06877826"}
    (1 row)
    
Users can see the files linked from their tables in the `datalink.linked_files` view.
State `LINK` changes to `LINKED` once the datalinker has done its part.

    mydb=# select * from datalink.linked_files ;
                path             |  owner   | state | read_access | write_access | recovery | on_unlink | regclass | attname | err 
    -----------------------------+----------+-------+-------------+--------------+----------+-----------+----------+---------+-----
     /var/www/datalink/test1.txt | postgres | LINK  | FS          | FS           | NO       | NONE      | my_table | link    | 
    (1 row)

Full referential integrity is meant to be supported by [pg_datalinker](pg_datalinker.md), a separate process coupled with postgres
to perform file operations on datalinks. Postgres server process by itself does not have high enough privileges to change file permissions nor does 
extension perform any file changes by itself. 

Together with datalinker, further control of [access](access.md) control and [recovery](recovery.md) is possible.

[Datalink manual](README.md)
