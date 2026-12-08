[Datalink manual](README.md)

Errors
======

Curl
----

Functions `datalink.curl_get()` and `datalink.curl_save()` can return many errors in the `rc` field.

For Curl internal errors see [libcurl error codes](https://curl.se/libcurl/c/libcurl-errors.html).
For HTTP Errors see [List of HTTP status codes](https://en.wikipedia.org/wiki/List_of_HTTP_status_codes).

Datalink warnings
-----------------

### DATALINK WARNING - external file possibly already linked

You are trying to link a file which although not linked now 
it seems to might have been linked previously 
but not properly unlinked thereafter.

### DATALINK WARNING - datalinker recommended

You are trying to perform an operation which really needs [datalinker](dlfs.md)
to completely complete.

### DATALINK WARNING - external file not linked

You are trying to use `datalink.has_updated(datalink)` on a datalink 
which is currently not linked. Datalink needs to be linked with
INTEGRITY ALL and WRITE ACCESS FS options which stores file timestamp
for this function to make sense.

### DATALINK WARNING - dblink extension recommended

Datalink exceptions
-------------------

### HW000 DATALINK EXCEPTION

General exception for when others won't do.

### HW001 DATALINK EXCEPTION - external file not linked

You are using `dlurlpathwrite()` with a datalink of a file which is not linked.

### HW002 DATALINK EXCEPTION - external file already linked

You are trying to link a file which has already been linked from another table.

### HW003 DATALINK EXCEPTION - referenced file does not exist

You are trying to link a file which does not exist.

### HW004 DATALINK EXCEPTION - invalid write token

### HW005 DATALINK EXCEPTION - invalid datalink construction

You are trying to INSERT a datalink constructed with
`dlpreviouscopy()` or `dlnewcopy()`. 
This is not allowed by the SQL standard.

### HW006 DATALINK EXCEPTION - invalid write permission for update

You are trying to update a datalink column with WRITE ACCESS BLOCKED option.

### HW008 DATALINK EXCEPTION - REFERENCES permission denied on directory

You are trying to link a file with WRITE ACCESS BLOCKED, TOKEN or ADMIN,
but the owner of the table has no `REFERENCES` privilege on the file's directory
in `datalink.access`. See [Security](security.md).

### HW007 DATALINK EXCEPTION - referenced file not valid

You are trying to change a datalink URL in a `dlnewcopy()` or `dlpreviouscopy()`.
This is not allowed by the SQL standard.

You are trying to link a file which is not in one of the allowed directories in `datalink.directory`.

You are trying to link a file which is neither a file nor a directory.

You are trying to link a file but file information (stat) could not be obtained.

You are trying to modify `datalink.directory` but `dirname` does not begin with a valid prefix from `datalink.dl_prfx`.

### DATALINK EXCEPTION - datalinker required

You are trying to perform an operation which really needs [datalinker](dlfs.md)
to completely complete.

### DATALINK EXCEPTION - cannot open file for reading

### DATALINK EXCEPTION - cannot open file for writing

### DATALINK EXCEPTION - file exists

You are using `datalink.write()` or `datalink.write_text()` 
but the file you are trying to create already exists.

### DATALINK EXCEPTION - failed to copy resource

You are using `dlreplacecontent()` but the operation failed. 
This can also occur if the source does not exist or cannot be read. (HW303)

### DATALINK EXCEPTION - SELECT permission denied on directory 

### DATALINK EXCEPTION - CREATE permission denied on directory

### DATALINK EXCEPTION - DELETE permission denied on directory (HW005)

### DATALINK EXCEPTION - directory does not exist

You are using `dlvalue(address, dirname)` function 
but directory `dirname` does not exist. (HW105)

You are are trying to modify `datalink.access` 
but `dirpath` does not contain a valid directory name. (HW103)

### DATALINK EXCEPTION - dl_file_new() failed

### DATALINK EXCEPTION - dblink extension required for files on foreign servers

### DATALINK EXCEPTION - foreign server does not exist

### DATALINK EXCEPTION - foreign servers not supported in curl_save

### DATALINK EXCEPTION - waiting for datalinker

You are trying to unlink a file which is already waiting to be unlinked by the datalinker.
Make sure the datalinker is running.

### 57050 DATALINK EXCEPTION - datalinker required

You are doing something which needs the [datalinker](pg_datalinker.md), such as linking a file
with WRITE ACCESS BLOCKED or higher, or calling `datalink.commit()`, but it is not running.
Start it with `dlfs start`. In some cases `SET datalink.relax = 'm'` makes this a warning
(DATALINK WARNING - datalinker recommended); the changes are then applied when the datalinker runs.

### 57050 DATALINK EXCEPTION - datalinker stopped

The datalinker stopped while `datalink.commit()` was waiting for it. The changes are committed,
and will be applied when the datalinker runs again.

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


Datalinker errors
-----------------

The [datalinker](pg_datalinker.md) logs errors as `ERROR:CODE:message`.
An error while handling a file makes the job fail: the file goes into state `ERROR`, and the
errors are shown in the `err` column of `datalink.linked_files`. Unlinking such a file
(setting the datalink to null, or deleting the row) removes it from `datalink.linked_files`.
Errors marked *(logged only)* do not make the job fail.

Paths:

- `PREFIX` - the path is not below a prefix in `pg_datalinker.prefix`, or the prefix directory
  cannot be reached. At startup: a line of the prefix file is not a usable prefix, or no prefix is
  usable *(logged only)*.
- `SYMLINK` - the path is a symbolic link, or there is one in it below the prefix
  (also if one was put in place while the datalinker worked on it).
- `TYPE` - the file is neither a regular file nor a directory, or a part of the path is not a directory.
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
- `COPY EXISTS` - the backup copy to be made exists already.
- `REPLACE`, `RECOVER` - the new copy could not be put in place (RECOVERY NO and YES).
- `NO RECOVERY` - recovery is disabled (`$opt_R`), the file was not replaced.
- `CHATTR` - the immutable flag could not be read, set or cleared.
- `BAD OWNER` - a file to be deleted is not owned by `postgres` (it was not made by the database
  or linked with READ ACCESS DB), or a saved owner cannot be parsed.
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


