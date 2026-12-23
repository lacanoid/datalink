[Datalink manual](README.md)

Transactional semantics
=======================

Note that synchronizing things between transactional environment like SQL 
and external non-transactional environment poses certain challenges. 
Care must be taken when accessing external resources such as web sites from
within the transactional environment of SQL, as such resources normally do not 
behave transactionally and do not provide rollback capabilities.

The datalink system itself is essentially a two stage commit process, where changes 
are first recorded in the database and then applied by the [datalinker](pg_datalinker.md) process.

When files are being written transactionally, a new copy of the file is first written
by postgres (or, with `dlurlpathwrite()`, by an external application).
The datalinker then replaces old files with new ones, which on unix is a fast atomic operation (`rename()`).
This is somewhat analogous to the way MVCC rows are created in postgres itself. This applies to functions
`datalink.write()`, `datalink.write_text()`, `dlreplacecontent()` and `dlurlpathwrite()`.

Examples are below, in [Transactions and files](#transactions-and-files).

The datalinker does not take part in the transaction itself (as in a two-phase commit):
it applies the changes *after* the transaction has committed. So:

- errors found by the datalinker (for example a file which was replaced by a symbolic link meanwhile)
  cannot roll back the transaction. The file then goes into state `ERROR`, shown in the `err`
  column of `datalink.linked_files`. The database checks what it can in advance, to raise
  errors before the commit.
- for a short time after the commit the files are not changed yet. Use `datalink.commit()`
  (see below) to wait for the datalinker.
- if the datalinker is not running, the changes are applied when it runs again.

Concurrency
-----------

A new version of a file is written as a separate file (copy on write), and put in place of
the linked file in one step, after the transaction which links it has committed. So:

- readers are never blocked, and always see a complete version of the file: the old one until
  the datalinker has put the new one in place, and the new one after that. A file opened before
  that keeps reading the old version.
- two transactions which update the same datalink are serialized by the row lock, like any
  other update. The second one sees the datalink of the first one after it has committed
  (or fails with a serialization error with REPEATABLE READ).
- with WRITE ACCESS TOKEN, a new version of a file must be made from the current one: each new
  version records the token of the version it was made from, and an update with one made from an
  older version is refused (HW004). So an update cannot silently overwrite another one (a *lost
  update*). This holds for `dlurlpathwrite()`, `DLNEWCOPY()`, `dlreplacecontent()` and
  `datalink.write_text(datalink, ...)`. Several writes of a file can be in progress: the first one
  to update the datalink wins.

  ![WRITE ACCESS TOKEN: two writers](token_writers.svg)
- WRITE ACCESS ADMIN allows any update. Here `dlurlpathwrite()` allows only one write of a file at
  a time (HW308), and refuses a datalink value read before the file was replaced (HW309).


Postgres and datalinker
-----------------------

[Datalinker](pg_datalinker.md) sees only transactions already committed in postgres. 
Datalink extension will attempt to discover errors early and raise exceptions,
before updates reach the datalinker.

Once the transaction is committed in postgres, the datalinker will attempt to 
modify the files accordingly. This is usually very quick, but not instantaneous.

Use procedure `datalink.commit()` to commit and wait for the datalinker to apply the changes.

    mydb=> call datalink.commit()
    CALL

It commits the current transaction, wakes up the datalinker, and waits until the datalinker
has completed a full round which started after the commit, so all committed changes have been
applied (or have failed, see the `err` column of `datalink.linked_files`) when it returns.

Note that this has to be called outside a transaction block (`BEGIN` ... `COMMIT`).

If the datalinker is not running, `datalink.commit()` raises the exception
`DATALINK EXCEPTION - datalinker required` (SQLSTATE 57050).
If the datalinker stops while `datalink.commit()` waits for it, it raises the exception
`DATALINK EXCEPTION - datalinker stopped` (SQLSTATE 57050). The changes are committed,
and will be applied when the datalinker runs again.

What waits for the datalinker
-----------------------------

The database is changed when the transaction commits: datalink values, `datalink.linked_files`,
and what SQL allows (write tokens, privileges, HW errors) take effect at once. What is done to
the files themselves takes effect only when the datalinker has done it, so use `datalink.commit()`
where the following matter:

| Change | Until the datalinker has done it |
|---|---|
| link with READ ACCESS DB | the file keeps its owner and mode; it is not yet readable for the web server group, nor unreadable for others |
| link with WRITE ACCESS BLOCKED, TOKEN or ADMIN | the file is not yet immutable: it can still be changed or removed in the file system |
| link with RECOVERY YES | there is no recovery copy (`file#token`) yet, and the archive command has not run |
| new version (`write()`, `write_text()`, `dlreplacecontent()`, `DLNEWCOPY()`, putting back an earlier one) | the file still has the old content; state `LINK` |
| unlink (update, delete, truncate, drop table) | the file keeps what linking did to it (immutable, owner and mode), and is not yet deleted with ON UNLINK DELETE; state `UNLINK`. Unlinking it again fails (HW000); linking it again works |
| `modlco()` (`update datalink.columns`), changes of READ ACCESS, WRITE ACCESS FS to other or back, RECOVERY NO to YES, ON UNLINK to DELETE, INTEGRITY ALL to other or back | the files are relinked (or linked, unlinked) with the new options |
| new files from `write()`, `write_text()` and such | they are owned by `postgres`; temporary files and those of an aborted transaction are not yet deleted, and permanent ones not yet given to their role (`owner_create`) |

Other changes of link control options (WRITE ACCESS BLOCKED, TOKEN and ADMIN among themselves,
RECOVERY YES to NO, ON UNLINK DELETE to RESTORE) concern only the database, and need no datalinker.
Errors the datalinker finds afterwards are shown in the `err` column of `datalink.linked_files`.

Transactions and files
----------------------

Function `write_text(file_path, content, persistent integer)` writes new files.
For this, the user must have CREATE privilege on the directory.

If parameter `persistent` > 0 this is a persistent file, otherwise it is a temporary file.
Temporary files are deleted when the transaction commits, unless the transaction
stores them in a datalink column with FILE LINK CONTROL: then they become permanent,
and stay even if they are unlinked again later, in the same transaction or another.

If transaction which creates a file is aborted, the datalinker will delete the file.

Files for writing by external applications, made with `dlurlpathwrite(datalink, time_to_live)`,
belong to the transaction by default (time to live `'0'`): they are deleted when the transaction
ends, unless the transaction links them with `DLNEWCOPY()`. So call `dlurlpathwrite()`, write the
file and update the datalink in one transaction. With a longer time to live, they can also be
written and linked after the transaction has ended: the file must be opened for writing before the
time to live has expired, and then stays valid until the datalink is updated with `DLNEWCOPY()`
(or the write is backed out with `DLPREVIOUSCOPY()`).

To prevent lost updates, `dlurlpathwrite()` refuses a datalink value which is no longer the
current one (HW309). With WRITE ACCESS TOKEN, the first of several writes to update the datalink
wins; with WRITE ACCESS ADMIN, only one write can be in progress (HW308).
Unfinished write tokens are listed in the view `datalink.updates_in_progress`, and can be
cancelled with `datalink.cancel_update()`.
See [`dlurlpathwrite()`](functions.md#user-content-dlurlpathwrite-datalink---time_to_live-interval----text).

Function `write_text(datalink, content, persistent integer)` also updates the content of
linked files transactionally.

To transactionally update the file content, one must first store a corresponding
datalink in a column with `WRITE ACCESS ADMIN` or `WRITE ACCESS TOKEN`:

    mydb=# create table l (link datalink(372));
    NOTICE:  DATALINK DDL:TRIGGER on l
    CREATE TABLE
    
    mydb=# insert into l values (datalink.write_text(dlvalue('hello.txt','www'),'New content'));
    NOTICE:  DATALINK LINK:/var/www/datalink/hello.txt
    INSERT 0 1

Alternatively, one can use `dlreplacecontent()` function to copy content from the web:

    mydb=# insert into l values (dlreplacecontent(dlvalue('robots.txt','www'),'http://www.google.com/robots.txt'));
    NOTICE:  DATALINK LINK:/var/www/datalink/robots.txt
    INSERT 0 1


Updating works by writing content into new file(s) referenced by datalinks:

    mydb=# update l set link = datalink.write_text(link,'Newer content')
           where dlurlpathonly(link) = '/var/www/datalink/hello.txt';
    NOTICE:  DATALINK UNLINK:/var/www/datalink/hello.txt
    NOTICE:  DATALINK LINK:/var/www/datalink/hello.txt
    UPDATE 1

Again, one can use `dlreplacecontent()` function to fetch new content from the web:

    mydb=# update l set link = dlreplacecontent(link,'http://www.google.com/robots.txt')
           where dlurlpathonly(link) = '/var/www/datalink/robots.txt';
    NOTICE:  DATALINK UNLINK:/var/www/datalink/robots.txt
    NOTICE:  DATALINK LINK:/var/www/datalink/robots.txt
    UPDATE 1

When the transaction commits, the datalinker replaces the old files with the new ones,
so `hello.txt` now contains 'Newer content'. This is how such an update goes through:

![How an update of a file goes through](update_flow.svg)

[Datalink manual](README.md)
