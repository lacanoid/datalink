[Datalink manual](README.md)

Errors
======

Errors are raised in SQL before the commit where possible; some can only be found by the
datalinker afterwards:

![Where errors come from](error_sources.svg)

Curl
----

Functions `datalink.curl_get()` and `datalink.curl_save()` can return many errors in the `rc` field.

For Curl internal errors see [libcurl error codes](https://curl.se/libcurl/c/libcurl-errors.html).
For HTTP Errors see [List of HTTP status codes](https://en.wikipedia.org/wiki/List_of_HTTP_status_codes).

Datalink warnings
-----------------

### 57050 DATALINK WARNING - datalinker recommended

Something you did needs the [datalinker](pg_datalinker.md) to be completed (for example linking or
unlinking a file, or purging files of an aborted transaction), but it is not running. With
`SET datalink.relax = 'm'` this is a warning instead of the error *datalinker required*. The changes
are applied when the datalinker runs again.

### HW001 DATALINK WARNING - external file not linked

`datalink.has_updated()` only works with linked files: the file is not linked (INTEGRITY ALL).

### DATALINK WARNING - dblink extension recommended

The extension `dblink` is not installed. Without it, files made by `datalink.write()`,
`dlurlpathwrite()` and similar functions in a transaction which is aborted are not deleted.
Install it with `create extension dblink`.

### DATALINK WARNING - linked file has setuid, setgid or sticky bits

The file being linked has setuid, setgid or sticky bits. The datalinker removes them, and does not
restore them when the file is unlinked.

### HW007 DATALINK WARNING - directory not below a prefix

An entry added to `datalink.directory` is not below a prefix (see [Configuration](configuration.md)),
so files in it cannot be linked. Add the prefix with `dlfs add`.

Datalink exceptions
-------------------

Most errors have a DETAIL saying what exactly is wrong, and often a HINT.

### HW000 DATALINK EXCEPTION

General errors:

- `Not a DATALINK column`, `Must be owner of class` - changing the link control options of a column
  (`datalink.columns`, `modlco()`) which is not a datalink column, or of a table you do not own.
- `Invalid link control options` - a combination of options which is not in
  `datalink.link_control_options`.
- `Cannot change link control options; N non-null values present` - this change of link control
  options needs an empty column. Should not happen any more: all changes are now made with values.
- `Temporary table ... cannot have a datalink column with INTEGRITY ALL` - files linked from a
  temporary table would stay linked when it is gone. Use a regular table.
- `CREATE TABLE AS cannot copy datalinks with INTEGRITY ALL` (or `SELECT INTO`) - the values would
  be copied before the datalink triggers exist, so the files would not be linked. Create the table
  first and use `INSERT ... SELECT`, or cast the column to `datalink` (no link control).
  `WITH NO DATA` works.
- `unknown link state` - an internal error.

### HW000 DATALINK EXCEPTION - waiting for datalinker

You are unlinking a file which is already waiting to be unlinked by the datalinker. Make sure the
datalinker is running (`dlfs start`), and wait for it with `datalink.commit()`.

### HW001 DATALINK EXCEPTION - external file not linked

You are using `dlurlpathwrite()` with a datalink of a file which is not linked.

### HW002 DATALINK EXCEPTION - external file already linked

The file is already linked, from another row, table or column (DETAIL says which), or under another
name (a hard link). A file can be linked only once. A file which is waiting to be unlinked
can be linked again, also with other link control options: it is then relinked.

### HW003 DATALINK EXCEPTION - referenced file does not exist

With INTEGRITY ALL or SELECTIVE, the file or web resource must exist when it is stored.
DETAIL gives the reason (for web URLs the curl error or HTTP status). Also when the link control
options of a column with such values are changed to INTEGRITY ALL or SELECTIVE.
Also from `datalink.revision()`, for a revision which does not exist, and when an earlier version
which does not exist is to be put back in place.

### HW004 DATALINK EXCEPTION - invalid write token

- with WRITE ACCESS TOKEN, a new version (`DLNEWCOPY()`, `dlreplacecontent()`, `write_text()`) must
  be made from the current datalink: the old token in it is not the current one. Another update has
  replaced the file meanwhile; read the datalink again.
- the write token in a path made by `DLURLPATHWRITE()` is not valid: it has expired, been used or
  cancelled, or is malformed.

### HW005 DATALINK EXCEPTION - invalid datalink construction

- `DLNEWCOPY()` and `DLPREVIOUSCOPY()` cannot be used in INSERT (SQL standard), only in UPDATE.
- INTEGRITY ALL, `write()`, `write_text()` and `has_updated()` only work with local files
  (`file:` URLs).
- changing a column to INTEGRITY ALL: it contains web URLs, or datalinks without tokens
  (update them with `DLPREVIOUSCOPY()` first).

### HW005 DATALINK EXCEPTION - DELETE permission denied on directory

Linking or unlinking a file with ON UNLINK DELETE needs `DELETE` privilege on its directory for the
owner of the table, also for superusers (see [Security](security.md)).

### HW006 DATALINK EXCEPTION - invalid write permission for update

- the column has WRITE ACCESS BLOCKED. Use WRITE ACCESS ADMIN or TOKEN to replace files.
- an earlier version is to be put back in place (`DLPREVIOUSCOPY()` of a version from
  `datalink.revisions()`), and the column does not have RECOVERY YES, so no versions are kept.

### HW007 DATALINK EXCEPTION - referenced file not valid

- the file is in a directory of postgres itself (the data directory or a tablespace).
- there is a symbolic link in the path below the prefix (they are not followed there).
- the file is not below a prefix (`dlfs add`, see [Configuration](configuration.md)).
- the file cannot be examined (stat failed).
- the file is not a regular file. Directories cannot be linked; they can be referenced with
  INTEGRITY SELECTIVE.
- a datalink made with `DLNEWCOPY()` or `DLPREVIOUSCOPY()` refers to another file than the current
  value: the URL cannot be changed this way (SQL standard).

### HW007 DATALINK EXCEPTION - SELECT permission denied on directory

Reading a file (`datalink.read_text()` and similar, or through the web with a token) needs `SELECT`
privilege on its directory in `datalink.access`.

### HW008 DATALINK EXCEPTION - REFERENCES permission denied on directory

You are trying to link a file with WRITE ACCESS BLOCKED, TOKEN or ADMIN,
but the owner of the table has no `REFERENCES` privilege on the file's directory
in `datalink.access`. See [Security](security.md).

### HW103, HW105 DATALINK EXCEPTION - directory does not exist

You are using `dlvalue(address, dirname)`, but there is no directory `dirname` in
`datalink.directory` (HW105). Or you are changing `datalink.access`, but `dirpath` is not a
directory in `datalink.directory` (HW103).

### HW303 DATALINK EXCEPTION - failed to copy resource

`dlreplacecontent()` or `dlurlpathwrite()` could not copy the source to the new file: the source does
not exist or cannot be read (DETAIL gives the curl error).

### HW305, HW306, HW307 DATALINK EXCEPTION - invalid datalink

`DLURLPATHWRITE()` only works with local files (HW305), linked with WRITE ACCESS ADMIN or TOKEN
(HW306), and with a token in the datalink (HW307).

### HW308 DATALINK EXCEPTION - write in progress

You are using `dlurlpathwrite()` on a file linked with WRITE ACCESS ADMIN, but the file is already
being written: another transaction is getting a write token for it, or there is a write token for
it which has not been finished with `DLNEWCOPY()` or `DLPREVIOUSCOPY()` (from a transaction in
progress, not used yet and not expired, or in use). It can be cancelled with
`datalink.cancel_update()`. This prevents lost updates, as WRITE ACCESS ADMIN allows any update.

### HW309 DATALINK EXCEPTION - datalink not current

You are using `dlurlpathwrite()` with a datalink value which is not the current one
of the linked file: the file has been replaced since the value was read.
Read the datalink again.

### HW310 DATALINK EXCEPTION - file is still open for writing

The new copy of the file, made with `dlurlpathwrite()`, is still open for writing through `/dlfs`.
Close it, then link it with `DLNEWCOPY()` (or back it out with `DLPREVIOUSCOPY()`).

### 42501 DATALINK EXCEPTION - UPDATE permission denied

`DLURLPATHWRITE()` needs UPDATE privilege on the datalink column, as the new version can only be
linked by updating it.

### 57050 DATALINK EXCEPTION - datalinker required

You are doing something which needs the [datalinker](pg_datalinker.md), such as linking a file
with WRITE ACCESS BLOCKED or higher, or calling `datalink.commit()`, but it is not running.
Start it with `dlfs start`. In some cases `SET datalink.relax = 'm'` makes this a warning
(DATALINK WARNING - datalinker recommended); the changes are then applied when the datalinker runs.

### 57050 DATALINK EXCEPTION - datalinker stopped

The datalinker stopped while `datalink.commit()` was waiting for it. The changes are committed,
and will be applied when the datalinker runs again.

### Errors without a code

From the functions which read and write files and fetch URLs:

- `CREATE permission denied on directory` - creating a file (`datalink.write()`, `write_text()`)
  needs `CREATE` privilege on its directory in `datalink.access`.
- `file exists` - `write()` and `write_text()` do not overwrite files; the file exists already.
- `cannot open file for reading`, `cannot open file for writing` - with the system's reason
  (for example permissions of the database server's OS user).
- `file too large to read at once` - the file is larger than `datalink.max_read_size`. Read it in
  parts (`substr()` with offsets), or raise the setting.
- `invalid read token` - a `file:` URL with a token, read with the curl functions: the token is
  not valid, or has expired.
- `unsupported URL scheme` - the curl functions support `file`, `data`, `http`, `https`, `ftp`,
  `ftps` and `sftp` URLs.
- `URL not allowed by datalink.curl_allow` - the URL does not match the regular expression in
  `datalink.curl_allow` (see [Configuration](configuration.md)).
- `dblink extension required for files on foreign servers`, `foreign server ... does not exist` -
  see [Foreign servers](foreign_server.md).
- `dl_file_new() failed`, `cannot rename` - internal errors around new files.

Datalinker errors
-----------------

The [datalinker](pg_datalinker.md) logs errors as `ERROR:CODE:message`.
An error while handling a file makes the job fail: the file goes into state `ERROR`, and the
errors are shown in the `err` column of `datalink.linked_files`. Unlinking such a file
(setting the datalink to null, or deleting the row) removes it from `datalink.linked_files`.
Errors marked *(logged only)* do not make the job fail.

Paths:

- `PREFIX` - the path is not below a prefix in `pg_datalinker.prefix`, or the prefix directory
  cannot be reached. At startup: a line of the prefix file is not a usable prefix (also one in a
  directory of postgres), or no prefix is usable *(logged only)*.
- `SYMLINK` - the path is a symbolic link, or there is one in it below the prefix
  (also if one was put in place while the datalinker worked on it).
- `POSTGRES` - the path is in a directory of postgres itself (data directory, `pg_wal`,
  tablespaces, the home of the `postgres` user). Nothing there is touched.
- `TYPE` - the file is neither a regular file nor a directory, or a part of the path is not a directory.
- `DIRECTORY` - a directory is to be linked or backed up: only regular files are linked.
- `CHARS` (`%` or `*` in the path), `RELATIVE` (not absolute, or `//`), `PARENT` (`..` in the path) -
  the path is not acceptable.
- `CHDIR`, `OPEN` - a directory in the path, or the file, cannot be entered or opened.
- `HARDLINK` - hard links are not protected (`fs.protected_hardlinks` is not 1), and the file or its
  new copy has hard links other than each other. It could be a hard link to a file of someone else.
  `HARDLINKS` at startup says that hard links are not protected *(logged only)*.

Files:

- `NO FILE`, `NO STAT` - the file (or its new copy) does not exist.
- `NO BACKUP` - the new copy or backup `file#token` to be put in place does not exist.
- `BACKUP` - a backup copy could not be made.
- `ARCHIVE` - the archive command failed, or the version to archive does not exist.
- `COPY EXISTS` - the backup copy to be made exists already.
- `REPLACE`, `RECOVER` - the new copy could not be put in place (RECOVERY NO and YES).
- `NO RECOVERY` - recovery is disabled (`$opt_R`), the file was not replaced.
- `CHATTR` - the immutable flag could not be read, set or cleared.
- `BAD OWNER` - a file listed in `dl_new_files` is not owned by `postgres`, so it was not created
  from SQL: it is left alone. Or a saved owner cannot be parsed.
- `NO USER`, `NO GROUP` - the saved owner or group of a file no longer exists on the machine,
  so it is not restored *(logged only)*. `NO USER NAME`, `NO GROUP NAME` - when linking, the owner
  or group of a file has no name, so it will not be restored *(logged only)*.
- `NO DELETE` - deleting is disabled (`$opt_D`), or the file is not linked with ON UNLINK DELETE.
- `CANT READ` - a file could not be read.
- `SYSERR` - a command run by the datalinker failed.
- `PERROR` - a system call failed, with the system's error message *(logged only)*.

Jobs:

- `INPUT` (`NO TOKEN` in `err`) - a job has no token. It goes into state `ERROR`.
- `STATE` - a job has an unknown state.

[Datalink manual](README.md)


