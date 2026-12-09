[Datalink manual](README.md)

Getting started
===============

A short tour: link a file, read it, write a new version, and unlink it.

These are the parts, and how they work together:

![The parts of the datalink system](architecture_overview.svg)

Setup
-----

After `make install` (see the top [README](../README.md)), as `root`, bind the datalinker to your
database, register a directory for linked files and start the datalinker:

    # dlfs bind mydb 5432
    # dlfs add /var/www/datalink/
    # dlfs start

In the database:

    mydb=# create extension datalink;

A tour
------

A table with a datalink column. Link control options say what the database does with the
files; here it takes them over completely (see [Access control](access.md)):

    mydb=# create table docs (id serial primary key, title text, file datalink);
    mydb=# update datalink.columns
              set integrity='ALL', read_access='DB', write_access='ADMIN',
                  recovery='YES', on_unlink='RESTORE'
            where table_name='docs' and column_name='file';

Link an existing file. `datalink.commit()` waits for the datalinker to apply the changes:

    mydb=# insert into docs (title, file) values ('Greeting', dlvalue('/var/www/datalink/greeting.txt'));
    NOTICE:  DATALINK LINK:/var/www/datalink/greeting.txt
    mydb=# call datalink.commit();

The file is now owned by the database, read only and immutable, so others can no longer
read, change, rename or delete it:

    % ls -l /var/www/datalink/greeting.txt
    -r--r----- 1 postgres www-data 12 Dec  8 00:08 /var/www/datalink/greeting.txt
    % cat /var/www/datalink/greeting.txt
    cat: /var/www/datalink/greeting.txt: Permission denied

Who can select the datalink gets a path with a read token, which can be read through the
file system `/dlfs` (see [Datalink File Filter](dlff.md)):

    mydb=# select dlurlpath(file) from docs;
                                    dlurlpath
    --------------------------------------------------------------------------
     /dlfs/var/www/datalink/8d3ca282-ae0a-4e33-aac1-24f897f5dfe4~greeting.txt
    % cat /dlfs/var/www/datalink/8d3ca282-ae0a-4e33-aac1-24f897f5dfe4~greeting.txt
    Hello world

(Where `/dlfs` is not available, `dlcat` can be used instead of `cat`.)

Read and write the file from SQL. A new version replaces the old one when the
transaction commits; with RECOVERY YES every version is kept next to the file, named with its token:

    mydb=# update docs set file = datalink.write_text(file, 'Hello again') where id = 1;
    mydb=# call datalink.commit();
    mydb=# select datalink.read_text(file) from docs;
      read_text
    -------------
     Hello again
    % ls /var/www/datalink/greeting.txt*
    /var/www/datalink/greeting.txt
    /var/www/datalink/greeting.txt#5f1e0c2a-9b7d-4e61-a3c8-2d4b6e8f0a17
    /var/www/datalink/greeting.txt#8d3ca282-ae0a-4e33-aac1-24f897f5dfe4

Unlink the file by deleting the row. With ON UNLINK RESTORE the file gets its original
owner and permissions back, with the new contents:

    mydb=# delete from docs;
    mydb=# call datalink.commit();
    % ls -l /var/www/datalink/greeting.txt
    -rw-r--r-- 2 root root 11 Dec  8 00:08 /var/www/datalink/greeting.txt

Datalink values
===============


Creating datalink values
------------------------

You can create datalink values from text URLs by using `dlvalue()` function.

    mydb=# select dlvalue('http://www.github.io/');
                  dlvalue              
    ----------------------------------
     {"a": "http://www.github.io/"}
    (1 row)

One can think of datalinks as 'bookmarks' to internet resources.

Note that datalinks are internally represented as JSONB values, but should generally be considered as opaque values.

URLs are checked for syntax and wrong ones throw errors:

    mydb=# select dlvalue('foo bar');
    ERROR:  invalid input syntax for type uri at or near " bar"

URLs are normalized before they are converted to datalinks, so things like . and .. are resolved.

    mydb=# select dlvalue('http://www.github.io/a/b/c/d/../../e');
                    dlvalue                
    ---------------------------------------
     {"a": "http://www.github.io/a/b/e"}
    (1 row)

You can also use `dlvalue()` with absolute paths for file links. 
Weird characters in pathnames are properly URI encoded.

    mydb=# select dlvalue('/var/www/datalink/index.html');
                        dlvalue                     
    ------------------------------------------------
     {"a": "file:/var/www/datalink/index.html"}
    (1 row)

    mydb=# select dlvalue('/var/www/datalink/index?.html','FS');
                        dlvalue                     
    ------------------------------------------------
     {"a": "file:/var/www/datalink/index%3F.html"}
    (1 row)

    mydb=# select dlvalue('file:///var/www/datalink/index.html');
                        dlvalue                     
    ------------------------------------------------
     {"a": "file:/var/www/datalink/index.html"}
    (1 row)

Full form of function `dlvalue()` has a few more optional arguments:

- `DLVALUE(address [ ,link_type [ ,comment ] ] ) → datalink` (for INSERT)

`address`   - data address in text format, typically URL or a file path

`link_type` - either 'URL' or 'FS' (or 'FILE'). If omitted or NULL, it is automatically determined from `address`

`comment`   - optional datalink text comment

Note that it is possible to create comment-only datalinks:

    mydb=# select dlvalue(null,null,'Hello');
          dlvalue      
    -------------------
     {"c": "Hello"}
    (1 row)


You can also use form `dlvalue(relative_address,dlvalue(base_address))` to convert relative to absolute URLs

    mydb=# select dlvalue('robots.txt',dlvalue('http://www.ljudmila.org/index.html'));
                    dlvalue                    
    -----------------------------------------------
     {"a": "http://www.ljudmila.org/robots.txt"}
    (1 row)


More
====
- [Functions](functions.md)
- [Referential integrity](integrity.md)
- [Access control](access.md)
- [Point in time recovery](recovery.md)
- [Configuration](configuration.md)

[Datalink manual](README.md)
