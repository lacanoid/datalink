[Datalink manual](README.md)

SQL Datalink constructors
-------------------------

### dlvalue

#### dlvalue( address text [ , link_type text [ , comment text ] ] ) → datalink

Make a datalink by specifying file `address`.

Address depends on `link_type`. Internally, address is always stored as URL.

For link type `URL`, address is specified as URL: 

    mydb=> select dlvalue('http://www.github.org','URL');
                dlvalue             
    --------------------------------
     {"a": "http://www.github.org"}
    (1 row)

Note that address must conform to legal URL syntax (e.g. no spaces, no unicode).

For link type `IRI`, address is specified as IRI where unicode characters are permitted: 

    select dlvalue('http://München.de/resumé.txt','IRI');
                      dlvalue                      
    ---------------------------------------------------
     {"a": "http://xn--mnchen-3ya.de/resum%C3%A9.txt"}
    (1 row)

For server names [Punycode encoding](https://en.wikipedia.org/wiki/Punycode) is used.


For link type `FS`, address is specified as absolute file path (beginning with /):

    mydb=> select dlvalue('/var/www/datalink/my file.txt','FS');
                         dlvalue                   
    -------------------------------------------------
     {"a": "file:/var/www/datalink/my%20file.txt"}
    (1 row)

Please observe that URLs are escaped, while file paths are not.

If link type is NULL or ommitted, then it is auto-detected from `address`:

    mydb=> select dlvalue('http://www.github.org');
                 dlvalue             
    --------------------------------
     {"a": "http://www.github.org"}
    (1 row)

    mydb=> select dlvalue('/var/www/datalink/my file.txt');
                         dlvalue                   
    -------------------------------------------------
     {"a": "file:/var/www/datalink/my%20file.txt"}
    (1 row)

When link type is equal to some `dirname` in table `datalink.directory` 
then `address` is taken to be relative to that directory:

    mydb=> select dlvalue('test1.txt','www');
                            dlvalue                         
    ---------------------------------------------------------
     {"a": "file:/var/www/datalink/test1.txt", "t": "www"}
    (1 row)

#### dlvalue( address text [ , base datalink [ , comment text ] ] ) → datalink

Make a datalink, relative to another datalink.

    mydb=> select dlvalue('style.css',dlvalue('http://www.github.org/index.html'));
                     dlvalue                  
    ------------------------------------------
     {"a": "http://www.github.org/style.css"}
    (1 row)

### versioning

#### dlnewcopy( datalink [ , has_token integer ] ) → datalink

Generate a new token value for a datalink. This is used for indicating that the file contents have changed.

If `has_token` > 0 then the previous token will also be stored in a datalink. This can be used for update
of `WRITE ACCESS TOKEN` columns.

Updating a `RECOVERY YES` datalink column with the new value of the datalink will also cause datalinker to 
create a new backup of file contents.

    mydb=> select link from my_table;
                                              link
    ----------------------------------------------------------------------------------------
     {"a": "file:/var/www/datalink/test1.txt", "b": "4a6f4d05-a8ac-464e-86d0-c1e91c2cf2d6"}
    (1 row)

    mydb=> select dlnewcopy(link) from my_table;
                                                                       dlnewcopy
    -----------------------------------------------------------------------------------------------------------------------------------------------
     {"a": "file:/var/www/datalink/test1.txt", "b": "67a894f4-3c77-4850-a36a-701fcec5f67e", "k": "n", "o": "4a6f4d05-a8ac-464e-86d0-c1e91c2cf2d6"}
    (1 row)

The new token is in `b`, the previous one in `o`. Usually the new copy is written by a function which
returns such a datalink, for example `datalink.write_text(datalink, ...)`, or through a path from
`dlurlpathwrite()`, which is then given to `dlnewcopy()`:

    mydb=> update my_table set link = dlnewcopy('/dlfs/var/www/datalink/3841b151-332c-4933-aa8c-05c4a5e6cb4b~test1.txt');
    NOTICE:  DATALINK UNLINK:/var/www/datalink/test1.txt
    NOTICE:  DATALINK LINK:/var/www/datalink/test1.txt
    UPDATE 1

#### dlpreviouscopy( datalink [ , has_token integer ] ) → datalink

Return previous version of the datalink, if available. 

Updating a `RECOVERY YES` datalink column with the previous value of the datalink will cause datalinker to restore
previous version of file contents.

If `has_token` > 0 (the default) then the function will try to establish token value for a datalink in the following order:
1. previous token value stored in a datalink
2. look for token in datalink filename
3. token value stored in a datalink
4. generate a new token

Restoring an earlier version of a file, kept with `RECOVERY YES` as `file#token`
(see [`datalink.revisions()`](#user-content-datalinkrevisions-file_path---table-rev-ctime-link) and
[Recovery](recovery.md)). This needs a column with `RECOVERY YES` (without it, no versions are kept)
and `WRITE ACCESS TOKEN` or `ADMIN`. No write token is needed: the version is named by its own token.
Replacing a file with a new version (`DLNEWCOPY()`, `write_text()`) works without `RECOVERY YES`:

    mydb=> select datalink.read_text(link) from my_table;
     read_text
    -----------
     Hello    +
     again    +

    (1 row)

    mydb=> update my_table set link = dlpreviouscopy('/var/www/datalink/test1.txt#c3987bb6-c7bf-4c74-bac7-4d78f5599608');
    NOTICE:  DATALINK UNLINK:/var/www/datalink/test1.txt
    NOTICE:  DATALINK LINK:/var/www/datalink/test1.txt
    UPDATE 1

    mydb=> call datalink.commit();
    CALL

    mydb=> select datalink.read_text(link) from my_table;
     read_text
    -----------
     Hello    +
     world    +

    (1 row)

With a write token from `dlurlpathwrite()`, `dlpreviouscopy()` backs out the write: the linked file
stays as it is, and the new copy is deleted.

    mydb=> update my_table set link = dlpreviouscopy('/dlfs/var/www/datalink/3841b151-332c-4933-aa8c-05c4a5e6cb4b~test1.txt');

### copying file contents

#### dlreplacecontent( target datalink, source datalink ) → datalink

This function will replace content of `target` datalink (a local file)
with the contents of `source` (can be on anywhere the web). 

Returns a a datalink value, which can be used in an INSERT or UPDATE of a datalink column.

Web page is first downloaded directly into a temporary local file from within
postgres function `datalink.curl_save()` with CURL GET request.

Updating and commiting a `WRITE ACCESS ADMIN` or `WRITE ACCESS TOKEN` datalink column 
will then cause datalinker to replace contents of a linked file with the downloaded file.

When the transaction concludes, temporary file is deleted.

    mydb=# insert into l values (dlreplacecontent('/var/www/datalink/robots.txt','http://www.google.com/robots.txt'));
    NOTICE:  DATALINK LINK:/var/www/datalink/robots.txt
    INSERT 0 1

    mydb=# update l set link = dlreplacecontent(link,'http://www.google.com/robots.txt');
    NOTICE:  DATALINK UNLINK:/var/www/datalink/robots.txt
    NOTICE:  DATALINK LINK:/var/www/datalink/robots.txt
    UPDATE 1



SQL Datalink scalar functions
-----------------------------

These are specified by the SQL/MED standard.

Most of these have been overloaded to work on text URLs as well as datalinks. If argument is passed as text, it is implicitly converted to datalink first.

![One datalink, and what the functions make of it](url_functions.svg)

#### dlurlcomplete( datalink [ , time_to_live interval ] ) → text

Use `dlurlcomplete()` function to convert datalinks back to URLs. 

    mydb=> select dlurlcomplete(dlvalue('http://www.github.io/a/b/c/d/../../e'));
            dlurlcomplete      
    ----------------------------
     http://www.github.io/a/b/e
    (1 row)

    mydb=> select dlurlcomplete('http://www.github.io/a/b/c/d/../../e');
            dlurlcomplete      
    ----------------------------
     http://www.github.io/a/b/e
    (1 row)

For READ ACCESS DB datalinks URL will contain read access token.
Tokens are generated when INTEGRITY ALL datalinks are stored in tables and are used to authorize read access to the file content.

    mydb=> create table t ( link datalink(52) ); 
    NOTICE:  DATALINK DDL:TRIGGER on t
    CREATE TABLE
    
    mydb=> insert into t values (dlvalue('/var/www/datalink/test1.txt')); 
    NOTICE:  DATALINK LINK:/var/www/datalink/test1.txt
    INSERT 0 1
    
    mydb=> select dlurlcomplete(link) from t;
                                  dlurlcomplete                              
    -------------------------------------------------------------------------
     file:/var/www/datalink/b6fd3d9b-45bb-400b-b2f5-fcd72c380434~test1.txt
    (1 row)

When parameter `time_to_live` is greater than '0' then generated read tokens will be unique.
This can be useful to avoid revealing stored tokens. 
Appropriate records will be inserted into `datalink.insight` table
with expiration set for now + specified interval.

#### dlurlcompleteonly( datalink ) → text

Use `dlurlcompleteonly()` function to convert datalinks back to URLs. URL never contains access token.
The function also omits any `fragment` part of the URL (stuff after #)

    mydb=> select dlurlcompleteonly(dlvalue('http://www.github.io/a/b/c/d/../../e'));
          dlurlcompleteonly      
    ----------------------------
     http://www.github.io/a/b/e
    (1 row)

    mydb=> select dlurlcompleteonly('http://www.github.io/a/b/c/d/../../e');
          dlurlcompleteonly      
    ----------------------------
     http://www.github.io/a/b/e
    (1 row)

    mydb=> select dlurlcompleteonly(link) from t;
             dlurlcompleteonly          
    ------------------------------------
     file:/var/www/datalink/test1.txt
    (1 row)

#### dlurlpath( datalink [ , time_to_live interval ] ) → text

Use `dlurlpath()` function to get file path from datalink. File path may contain access token.

    mydb=> select dlurlpath(dlvalue('https://user:password@www.gitgub.io:1234/foo/bar'));
     dlurlpath 
    -----------
     /foo/bar
    (1 row)
    
    mydb=> select dlurlpath('https://user:password@www.gitgub.io:1234/foo/bar');
     dlurlpath 
    -----------
     /foo/bar
    (1 row)

    mydb=> select dlurlpath(link) from t;
                                  dlurlpath                             
    ----------------------------------------------------------------------
     /dlfs/var/www/datalink/b6fd3d9b-45bb-400b-b2f5-fcd72c380434~test1.txt
    (1 row)

When parameter `time_to_live` is greater than '0' then generated read tokens will be unique.
This can be useful to avoid revealing stored tokens. 
Appropriate records will be inserted into `datalink.insight` table
with expiration set for now + specified interval.

#### dlurlpathonly( datalink ) → text

Use `dlurlpathonly()` function to get file path from datalink. File path never contains access token.

    mydb=> select dlurlpathonly(dlvalue('/var/www/datalink/index.html'));
             dlurlpathonly         
    ------------------------------
     /var/www/datalink/index.html
    (1 row)

    mydb=> select dlurlpathonly(dlvalue('https://user:password@www.gitgub.io:1234/foo/bar'));
     dlurlpathonly 
    ---------------
     /foo/bar
    (1 row)

    mydb=> select dlurlpathonly(link) from t;
            dlurlpathonly        
    -----------------------------
     /var/www/datalink/test1.txt
    (1 row)

#### dlurlpathwrite( datalink [ , time_to_live interval ] ) → text

This can be used with datalinks linked with WRITE ACCESS ADMIN or WRITE ACCESS TOKEN option.
It requires UPDATE privilege on the datalink column, which is needed to link the new version anyway.

Use this function to get a file path containing a write access token, through which
an external application can write a new version of the file via the
[Datalink File Filter](dlff.md).
A copy of the file is created first, so that the application works on a copy, and the
linked file stays unchanged until the new version is linked with `DLNEWCOPY()`.
The write token can be used to open the file for writing once.

`time_to_live` says how long the new copy is kept:

- `'0'` (the default): the new copy belongs to the transaction which called `dlurlpathwrite()`.
  The datalinker deletes it when the transaction ends, unless the transaction has linked it with
  `DLNEWCOPY()`. So call `dlurlpathwrite()`, write the file and update the datalink, all in one
  transaction. Each statement in a transaction of its own will not do: the new copy is deleted
  as soon as the first one commits.
- more than `'0'`: the write token must be used (the file opened for writing) within this time,
  also after the transaction has ended, or else the unused new copy is deleted. Once in use, the
  write token stays valid until the datalink is updated with `DLNEWCOPY()`, or the write is backed
  out with `DLPREVIOUSCOPY()`.

Lost updates (one write silently overwriting another) are prevented. `dlurlpathwrite()` fails
(HW309) with a datalink value which is no longer the current one, as the file has been replaced
since it was read. Further, depending on the column's write access:

- WRITE ACCESS TOKEN: several writes of a file can be in progress, each with its own write token
  and new copy. The first one to update the datalink wins; the update with any other is then
  refused (HW004, its old token is not the current one), and it can be cancelled.
- WRITE ACCESS ADMIN allows any update, so here only one write of a file can be in progress:
  `dlurlpathwrite()` fails (HW308) while there is a write token for the file from a transaction
  in progress, an unused one which has not expired, or one in use.

Write tokens which are not finished are listed in the view `datalink.updates_in_progress`
(a role sees its own, a superuser all of them), with the file `path`, the `owner` (the role which
called `dlurlpathwrite()`), the `state` (`UNUSED`, `IN USE` (open for writing through `/dlfs`), `WRITTEN` (written and closed again), `EXPIRED`, and `ENDED` or `ABORTED`
for ones of a transaction which has ended, which the datalinker purges), `expires`, the `token`
and the `write_path`.
A write token which will not be finished, for example because the application writing the file
failed, can be cancelled with `datalink.cancel_update(path [, token])`, which returns the number
of write tokens cancelled. The datalinker then deletes the new copies.

    mydb=> select path, owner, state, expires from datalink.updates_in_progress;
                 path              | owner | state  |        expires
    -------------------------------+-------+--------+------------------------
     /var/www/datalink/fortune.txt | alice | IN USE | 2026-12-08 00:30:00+00
    (1 row)

    mydb=> select datalink.cancel_update('/var/www/datalink/fortune.txt');
     cancel_update
    ---------------
                 1
    (1 row)

Example:

    mydb=> create table t ( link datalink(272) );
    NOTICE:  DATALINK DDL:TRIGGER on t
    CREATE TABLE
    
    mydb=> insert into t values (dlvalue('fortune.txt','www'));
    NOTICE:  DATALINK LINK:/var/www/datalink/fortune.txt
    INSERT 0 1

    mydb=> begin;
    BEGIN
    
    mydb=*> select dlurlpathwrite(link) from t;
                                 dlurlpathwrite
    -------------------------------------------------------------------------
     /dlfs/var/www/datalink/3841b151-332c-4933-aa8c-05c4a5e6cb4b~fortune.txt
    (1 row)

then in shell (or external app), while the transaction is still open ...

    $ /usr/games/fortune > '/dlfs/var/www/datalink/3841b151-332c-4933-aa8c-05c4a5e6cb4b~fortune.txt'

and finally in postgres, in the same transaction ...

    mydb=*> update t set link=dlnewcopy('/dlfs/var/www/datalink/3841b151-332c-4933-aa8c-05c4a5e6cb4b~fortune.txt');
    NOTICE:  DATALINK UNLINK:/var/www/datalink/fortune.txt
    NOTICE:  DATALINK LINK:/var/www/datalink/fortune.txt
    UPDATE 1
    
    mydb=*> commit;
    COMMIT

When the transaction commits, the datalinker replaces the linked file with the new version.

With a time to live, the steps do not have to be in the same transaction:

    mydb=> select dlurlpathwrite(link, '1 hour') from t;


#### dlurlscheme( datalink ) → text

Use `dlurlscheme()` function to get uppercased URL scheme part of a datalink.

    mydb=> select dlurlscheme(dlvalue('https://user:password@www.gitgub.io:1234/foo/bar'));
     dlurlscheme 
    -------------
     HTTPS
    (1 row)

#### dlurlserver( datalink ) → text

Use `dlurlserver()` function to get lowercased URL server part of a datalink.
This includes host and possibly port.
It does not include username and password if they are present in URL.

    mydb=> select dlurlserver(dlvalue('https://user:password@www.github.io:1234/foo/bar'));
         dlurlserver  
    --------------------
     www.github.io:1234
    (1 row)

    mydb=> select dlurlserver('https://user:password@www.github.io:1234/foo/bar');
         dlurlserver  
    --------------------
     www.github.io:1234
    (1 row)

#### dlcomment( datalink ) → text

Use `dlcomment()` function to get datalink comment.

    mydb=> select dlcomment(dlvalue('https://user:password@www.gitgub.io:1234/foo/bar','URL','A comment...'));
      dlcomment 
    --------------
     A comment...
    (1 row)

This function is not in SQL standard, but is available in other implementations.

#### dllinktype( datalink ) → text

Use `dllinktype()` function to get datalink type, as specified or determined in `dlvalue()`.

    mydb=> select dllinktype(dlvalue('https://user:password@www.gitgub.io:1234/foo/bar'));
    dllinktype 
    ------------
     URL
    (1 row)

    mydb=> select dllinktype(dlvalue('/var/www/datalink/test1.txt'));
    dllinktype 
    ------------
     FS
    (1 row)

    mydb=> select dllinktype(dlvalue('test1.txt','www'));
    dllinktype 
    ------------
    www
    (1 row)

This function is not in SQL standard, but is available in other implementations.


Additional functions
====================

These are not specified by the SQL standard, but are provided for the user's convenience.
Thay are all in the `datalink` schema.

Validation
----------

These are intended to be used with constraints.

#### datalink.is_valid( datalink ) → boolean

Indicates that a datalink URL is valid. An invalid URL raises an error, so in a constraint it is rejected.

    mydb=> select datalink.is_valid(dlvalue('http://www.example.org/index.html'));
     is_valid
    ----------
     t
    (1 row)

    mydb=> create table links (link datalink check (datalink.is_valid(link)));

#### datalink.is_local( datalink ) → boolean

Indicates that a datalink references a local file.

    mydb=> select datalink.is_local(dlvalue('/var/www/datalink/test1.txt')),
                  datalink.is_local(dlvalue('http://www.example.org/'));
     is_local | is_local
    ----------+----------
     t        | f
    (1 row)

    mydb=> create table files (link datalink check (datalink.is_local(link)));

#### datalink.is_http_success( datalink ) → boolean

Indicates that a HTTP request was successfully completed.

URI manipulation
----------------

You can use `extract(part from datalink)` as a shortcut for `datalink.uri_get`.

    mydb=> select extract('host' from dlvalue('http://www.github.com/robots.txt'));
         extract 
    ----------------
     www.github.com
    (1 row)

    mydb=> select extract('basename' from dlvalue('http://www.github.com/robots.txt'));
     extract 
    ---------
     robots
    (1 row)

#### datalink.uri_get( uri text , part ) → text

Get a part of URI, returns text.
Part can be one of  `scheme`, `userinfo`, `server`, `host`, `port`, `path`, `dirname`, `filename`, `basename`, `suffix`, `query`, `fragment`, `token`, `normal` or `only`.

    mydb=> select part, datalink.uri_get('http://user@www.example.org:8080/docs/report.pdf?x=1#top', part)
             from unnest(array['scheme','userinfo','server','host','port','path','dirname',
                               'filename','basename','suffix','query','fragment']) part;
       part   |       uri_get
    ----------+----------------------
     scheme   | http
     userinfo | user
     server   | www.example.org:8080
     host     | www.example.org
     port     | 8080
     path     | /docs/report.pdf
     dirname  | /docs/
     filename | report.pdf
     basename | report
     suffix   | .pdf
     query    | x=1
     fragment | top
    (12 rows)

`normal` is the normalized URI, `only` the URI without the fragment, and `token` a token in the fragment:

    mydb=> select datalink.uri_get('HTTP://WWW.Example.org:80/a/../b/./c.html','normal');
                  uri_get
    ------------------------------------
     http://www.example.org:80/b/c.html
    (1 row)

    mydb=> select datalink.uri_get('file:/var/www/datalink/test1.txt#7c0b8e3a-5d1f-4c3e-9a2b-1e2f3a4b5c6d','token');
                   uri_get
    --------------------------------------
     7c0b8e3a-5d1f-4c3e-9a2b-1e2f3a4b5c6d
    (1 row)

#### datalink.uri_get( datalink , part ) → text

Get a part of a datalink's URI, returns text.
Part can be specified same as above.

    mydb=> select datalink.uri_get(dlvalue('/var/www/datalink/test1.txt'),'filename');
      uri_get
    -----------
     test1.txt
    (1 row)

#### datalink.uri_set( uri text , part , value text ) → text

Set a part of URI to a value, returns new URI.
Part can be one of  `src`, `scheme`,  `authority`, `userinfo`, `server`,  `host`, `port`, `path`, `path_query`, `host_port`, `filename`, `basename`, `suffix`, `query`, `fragment` or `token`.

    mydb=> select datalink.uri_set('http://www.example.org/docs/report.pdf','suffix','html');
                     uri_set
    -----------------------------------------
     http://www.example.org/docs/report.html
    (1 row)

    mydb=> select datalink.uri_set('http://www.example.org/docs/report.pdf','host','example.com');
                  uri_set
    ------------------------------------
     http://example.com/docs/report.pdf
    (1 row)

#### datalink.uri_set( link datalink , part , value text ) → datalink

Set a part of datalinks's URI to a value, returns same datalink with new URI.
Part can be specified same as above.

    mydb=> select datalink.uri_set(dlvalue('/var/www/datalink/test1.txt'),'filename','test2.txt');
                      uri_set
    -------------------------------------------
     {"a": "file:/var/www/datalink/test2.txt"}
    (1 row)

Web access
----------

#### datalink.curl_get( url text [ , mode integer ] ) → record

Use CURL to fetch content from the World Wide Web via GET request.

    mydb=# select * from datalink.curl_get('http://localhost/datalink/test1.txt');
                     url                 | ok | rc  | body  | error | elapsed  
    -------------------------------------+----+-----+-------+-------+----------
     http://localhost/datalink/test1.txt | t  | 200 | Hello+|       | 0.019225
                                         |    |     |       |       | 
    (1 row)


Parameter `mode` specifies what should be returned:

* **0 - headers only.** HEAD request is made instead of GET, returning only HTTP request headers.
This is used to check for the existence of `INTEGRITY SELECTIVE` datalinks.

* **1 - unicode text.** Returned body is assumed to contain unicode text. This is the default.

* **2 - binary.** Returned body will be bytea encoded. You will probably want to explicitly cast it bytea type.

When file: URLs refer to files on other servers, [PostgreSQL foreign servers](foreign_server.md) are used.

Only superuser and members of role `datalink_web` can execute this function.


#### datalink.curl_save( local_file file_path , url text [ , persistent integer ] ) → record

Use CURL to fetch content from the World Wide Web via GET request and save it to a local file.

When parameter `persistent` is 1 (or 2), then created file will be permanent, otherwise it will be temporary and deleted at the end of the transaction.
The file must not exist yet, and the user must have CREATE privilege on the directory.

    mydb=# select * from datalink.curl_save('/var/www/datalink/copy.txt','file:///var/www/datalink/test1.txt',1);
             file_path          |                url                 | ok | rc | size | content_type |  filetime  | elapsed | error
    ----------------------------+------------------------------------+----+----+------+--------------+------------+---------+-------
     /var/www/datalink/copy.txt | file:///var/www/datalink/test1.txt | t  |  0 |   12 |              | 1796637600 | 4.8e-05 |
    (1 row)

Use `select * from datalink.curl_save(...)`, not `select (datalink.curl_save(...)).*`, which would call it once for each column.

Only superuser and members of role `datalink_web` can execute this function.


Reading files
-------------

#### datalink.read_text( file_path [ , position [ , length ] ] ) → text 
Read local file contents as text. 

Returns text.

If the file is linked with `READ ACCESS DB` access is first checked with `dl_authorize()`.
This implements access with filename-embedded read tokens as per SQL standard.
A user can alternatively have SELECT privilege on the directory to read the file.

`position` counts from 1, `length` is in bytes.

    mydb=> select datalink.read_text('/var/www/datalink/test1.txt');
     read_text
    -----------
     Hello    +
     world    +

    (1 row)

    mydb=> select datalink.read_text('/var/www/datalink/test1.txt',7,5);
     read_text
    -----------
     world
    (1 row)

With a read token, as made by `dlurlpath()`:

    mydb=> select datalink.read_text(dlurlpath(link)) from my_table;

#### datalink.read_text( datalink [ , position [ , length ] ] ) → text
Read datalink contents as text. Datalink can be anywhere on the web.

Returns text.

    mydb=> select datalink.read_text(link) from my_table;
     read_text
    -----------
     Hello    +
     world    +

    (1 row)

#### datalink.read( file_path [ , position [ , length ] ] ) → bytea 
Read local file contents as binary. 

Returns bytea.

    mydb=> select datalink.read('/var/www/datalink/test1.txt',1,5);
         read
    --------------
     \x48656c6c6f
    (1 row)

If the file is linked with `READ ACCESS DB` access is first checked with `dl_authorize()`.
This implements access with filename-embedded read tokens as per SQL standard.
A user can alternatively have SELECT privilege on the directory to read the file.

#### datalink.read_lines( file_path [ , position ] ) → table (i,o,line)
Read local file contents as lines of text.

Returns set of lines with line numbers and file offset.

    mydb=> select * from datalink.read_lines('/var/www/datalink/test1.txt');
     i | o | line
    ---+---+-------
     1 | 1 | Hello
     2 | 7 | world
    (2 rows)

    mydb=> select * from datalink.read_lines('/var/www/datalink/test1.txt',7);
     i | o | line
    ---+---+-------
     1 | 7 | world
    (1 row)

#### datalink.read_lines( datalink [ , position ] ) → table (i,o,line)
Read datalink contents as lines of text. Currently works only for local files.

Returns set of lines with line numbers and file offset.

    mydb=> select l.* from my_table, datalink.read_lines(link) l;
     i | o | line
    ---+---+-------
     1 | 1 | Hello
     2 | 7 | world
    (2 rows)


New file creation
------------------

#### datalink.write_text( file_path , content text [ , persistent integer ] ) → text
Write local file contents as text. File must not exist. This is to prevent overwriting existing files.

Returns given file path. This can be passed as argument to DLVALUE() for use in INSERT statement.
    
    mydb=> insert into l values (dlvalue(datalink.write_text('/var/www/datalink/hello.txt','New content')));
    NOTICE:  DATALINK LINK:/var/www/datalink/hello.txt
    INSERT 0 1

When parameter `persistent` is greater than 0, then created file will be permanent, otherwise it will be temporary and deleted at the end of the transaction.

User must have CREATE privilege on the directory.

#### datalink.write_text( datalink , content text [ , persistent integer ] ) → datalink
Write datalink contents as text. New version of file is created and then old file is replaced by the datalinker when transaction is committed.

This is typically used in INSERT or UPDATE statements.

    mydb=> insert into l values (datalink.write_text(dlvalue('/var/www/datalink/hello.txt'),'New content'));
    NOTICE:  DATALINK LINK:/var/www/datalink/hello.txt
    INSERT 0 1
    
    mydb=> update l set link = datalink.write_text(link,'Newer content');
    NOTICE:  DATALINK UNLINK:/var/www/datalink/hello.txt
    NOTICE:  DATALINK LINK:/var/www/datalink/hello.txt
    UPDATE 1

When parameter `persistent` is greater than 0, then created file will be permanent, otherwise it will be temporary and deleted at the end of the transaction.

Returns new datalink, which can be used for update of a datalink column.

#### datalink.write( file_path , content bytea [ , persistent integer ] ) → text
Write local file contents as binary. File must not exist. This is to prevent overwriting existing files.

Returns given file path. This can be passed as argument to DLVALUE() for use in INSERT statement.

When parameter `persistent` is greater than 0, then created file will be permanent, otherwise it will be temporary and deleted at the end of the transaction.

User must have CREATE privilege on the directory.

    mydb=> select datalink.write('/var/www/datalink/hello.bin','\x48656c6c6f'::bytea,1);
                write            
    -----------------------------
     /var/www/datalink/hello.bin
    (1 row)

    mydb=> insert into my_table (link) values (dlvalue('/var/www/datalink/hello.bin'));

#### datalink.write( datalink , content bytea [ , persistent integer ] ) → datalink
Write datalink contents as binary. New version of file is created and then old file is replaced by the datalinker when transaction is committed.

This is typically used in UPDATE statements.

When parameter `persistent` is greater than 0, then created file will be permanent, otherwise it will be temporary and deleted at the end of the transaction.

Returns new datalink, which can be used for update of a datalink column.

    mydb=> update my_table set link = datalink.write(link,'\x48656c6c6f'::bytea) where id = 1;

File information functions
--------------------------

#### datalink.fileexists( datalink ) → integer
Check if file exists.
Returns 1 if it does, 0 if it does not.

    mydb=> select datalink.fileexists(link) from my_table;
     fileexists 
    ------------
              1
    (1 row)

    mydb=> select datalink.fileexists(dlvalue('/nonesuch.txt'));
     fileexists 
    ------------
              0
    (1 row)

#### datalink.getlength( datalink ) → bigint
Return file size in bytes.

    mydb=> select datalink.getlength(link) from my_table;
     getlength 
    -----------
            12
    (1 row)

#### datalink.has_updated( datalink ) → integer
Returns whether linked file has changed since it was linked. This makes sense only for INTEGRITY ALL WRITE ACCESS FS datalinks.
Returns 0 if the file is unchanged, 1 if it has changed, and null with a warning if the file is not linked.

    mydb=> select datalink.has_updated(link) from fs_table;
     has_updated 
    -------------
               0
    (1 row)

    % echo more >> /var/www/datalink/test2.txt

    mydb=> select datalink.has_updated(link) from fs_table;
     has_updated 
    -------------
               1
    (1 row)

#### datalink.stat( file_path ) → record
#### datalink.stat( datalink ) → record
Returns file information from `lstat(2)`: `dev`, `inode`, `mode` (permission bits), `typ` (file type as shown
by `ls -l`: `-` for files, `d` for directories, `l` for symbolic links...), `nlink`, `uid`, `gid`, `rdev`, `size`,
`atime`, `mtime`, `ctime` (in seconds since 1970), `blksize` and `blocks`. Returns null if the file does not exist.
Symbolic links are not followed.

    mydb=> select typ, size, to_timestamp(mtime) from datalink.stat('/var/www/datalink/test1.txt');
     typ | size |      to_timestamp
    -----+------+------------------------
     -   |   12 | 2026-12-07 21:50:00+00
    (1 row)

#### datalink.revisions( file_path ) → table (rev, ctime, link)
#### datalink.revisions( datalink ) → table (rev, ctime, link)
Lists the revisions of a file: `rev` 0 is the current one (only while the file is linked),
-1 the previous one, -2 the one before and so on. The older ones are the versions kept as backups,
recovery copies and new copies (`file#token`, see [Recovery](recovery.md)), newest first.
`ctime` is the time of the version, and `link` a datalink with its token, which can be linked to put
this version back in place. New copies still being written are not listed.
This lists the file's directory, which needs the privileges of `pg_ls_dir()`.

    mydb=> select rev, ctime, link from datalink.revisions('/var/www/datalink/test1.txt');
     rev |         ctime          |                                               link
    -----+------------------------+--------------------------------------------------------------------------------------------------
       0 | 2026-12-08 00:04:41+00 | {"a": "file:/var/www/datalink/test1.txt", "b": "079b91e3-8810-4960-8131-b22567b6b904", "k": "p"}
      -1 | 2026-12-07 10:00:00+00 | {"a": "file:/var/www/datalink/test1.txt", "b": "c3987bb6-c7bf-4c74-bac7-4d78f5599608", "k": "p"}
    (2 rows)

The versions are ordered by the time they were written. So after going back to the previous version,
the one which was current until then is the newest other one, and becomes -1.

#### datalink.revision( datalink [ , revision integer ] ) → datalink
Returns the datalink of one revision from `datalink.revisions()`, by default the previous one (-1).
If there is no such revision, this is an error (HW003).

Put the previous version back in place (this needs RECOVERY YES and WRITE ACCESS TOKEN or ADMIN,
see `DLPREVIOUSCOPY()`):

    mydb=> update my_table set link = datalink.revision(link,-1);

    mydb=> select datalink.revision(link,-1) from my_table;
                                                 revision
    --------------------------------------------------------------------------------------------------
     {"a": "file:/var/www/datalink/test1.txt", "b": "c3987bb6-c7bf-4c74-bac7-4d78f5599608", "k": "p"}
    (1 row)

(In)compatibility functions
---------------------------

These are in `pg_catalog` schema, so generally you don't need to specify a schema.

#### substr( datalink [ , position [ , length ] ] ) → text
Return substring of length from a file starting with offset.

    mydb=> select substr(link,7,5) from my_table;
     substr 
    --------
     world
    (1 row)

#### length( datalink ) → bigint
Return file size in bytes. Shortcut for `datalink.getlength()`.

    mydb=> select length(link) from my_table;
     length 
    --------
         12
    (1 row)

#### extract( part from datalink ) → text
Extract datalink's URI part. Shortcut for `datalink.uri_get()`.

    mydb=> select extract(host from dlvalue('http://www.example.org/docs/report.pdf'));
         extract     
    -----------------
     www.example.org
    (1 row)

#### extract( part from uri ) → text
Extract URI part. Shortcut for `datalink.uri_get()`.

    mydb=> select extract('suffix' from 'http://www.example.org/docs/report.pdf'::uri);
     extract 
    ---------
     .pdf
    (1 row)

[Datalink manual](README.md)
