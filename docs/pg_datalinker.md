[Datalink manual](README.md)

pg_datalinker
=============

*pg_datalinker* is the Datalink File Manager daemon, which normally runs
in the background.

It is not meant to be run directly, but rather managed with the [`dlfs`](dlfs.md) command.

The datalinker uses entries in the `datalink.dl_linked_files` table.
Here it sees the results of transactions already committed in postgres.

It then attempts to modify linked files accordingly.

It also deletes (purges) temporary files and files from aborted transactions,
created from postgres with `datalink.write()`, `datalink.write_text()`,
`dlreplacecontent()`, `dlurlpathwrite()` and similar functions.

It needs to run as UNIX superuser `root`, because it needs to
change file ownership, permissions and the *immutable* flag.

The datalinker connects to the postgres service `pg_datalink`, so make sure it is configured
in the file `/etc/postgresql-common/pg_service.conf` (see [Configuration](configuration.md)).

Responsibilities
----------------

In the following, the *base file* is the file designated by the datalink's path,
for example `/dir1/dir2/file.ext`, and `file.ext#token` is a file next to it with a token
appended, for example `/dir1/dir2/file.ext#ae3cc23d-7a87-419a-b2f8-e6dc9d682d33`.

* Protect files from renaming, modification or deletion (WRITE ACCESS BLOCKED, TOKEN or ADMIN)

  This is done by setting the *immutable* flag on the file (what `chattr +i` does).
  This prevents the file from being renamed, modified or deleted, even by root.
  The flag belongs to the file itself, not to its name, so it protects all
  hard links to the file.

* Make backups of files (RECOVERY YES)

  If the backup file `file.ext#token` does not exist, it is created as a *copy* of the base file
  (under a temporary name, renamed when complete).
  Backups and older versions are never deleted by the datalinker.

* Restore files from backups, and replace files with new versions (RECOVERY YES, WRITE ACCESS TOKEN or ADMIN)

  The new version, or the version to be restored, is `file.ext#token`.
  It replaces the base file in one step (with `rename()`), so that the base file is
  never missing or half written:

  - with RECOVERY NO the new file is *moved* in place of the base file.
  - with RECOVERY YES the new file is *hard linked* in place of the base file.
    It stays as the recovery copy of this version, and as it is the same file, it is
    immutable together with the base file.

  See [Recovery](recovery.md).

* Make files owned by the database (READ ACCESS DB)

  File owner is set to the user `postgres`, making a file effectively owned by the postgres server process.
  File group is set to `www-data`, making the file readable to the apache web server.
  File mode is set to 0440, making the file
  unreadable by normal users.
  The previous owner and mode are stored in the `datalink.dl_linked_files` table.

* Restore file permissions (ON UNLINK RESTORE)

  File owner, group and mode are restored from the values previously stored in the `datalink.dl_linked_files` table.
  Owners are restored by user and group *name*, as numeric ids can differ between machines.
  A name which no longer exists on the machine is logged as an error and not restored.
  Setuid, setgid and sticky bits are not restored, so that a database superuser
  cannot make setuid files. Linking such a file shows a warning.

* Delete files no longer referenced (ON UNLINK DELETE)

* Purge files created from postgres

  This deletes files created by `datalink.write()` and such if the transaction was aborted, or
  if the transaction was committed and the file is temporary. The file must also be owned by the user `postgres`.

  Files made with `dlurlpathwrite()` with time to live `'0'` are purged when their transaction
  ends, unless the transaction linked them. With a longer time to live they are purged once it
  has expired.

  Files a committed transaction linked (FILE LINK CONTROL) are permanent, and are kept even
  if they were unlinked meanwhile. Linked files and immutable files (like a recovery copy)
  are never deleted.

Files in state `LINK` go into state `LINKED` when successfully linked, otherwise they go into state `ERROR`.
The error is shown in the `err` column of `datalink.linked_files`.

Files in state `UNLINK` are unlinked and deleted from table `datalink.dl_linked_files`.
If `ON UNLINK` is `DELETE` then the files are also deleted from the file system.

![Datalinker states](datalinker_states.png)

Use `datalink.commit()` to wait for the datalinker to apply committed changes
(see [Transactions](transactions.md)).

If the datalinker stops in the middle of a job (it is killed, or the machine stops), the job is
done again when it runs again. Before it changes a file to be linked, the datalinker stores the
file's original owner and mode (in the `info` column) and commits. So the next attempt
(`RETRY` in the log) first restores them, and does not take the changed ones for the original ones.
Also unlinking such a file restores them. The other steps can be done again.

Safety
------

The datalinker runs as root, but the directories with linked files may be
writable by others, such as the owners of the files. It therefore takes care not
to be misled into changing other files:

* Only files below a prefix listed in `/etc/postgresql-common/pg_datalinker.prefix` are handled
  (see [Configuration](configuration.md)). Lines which are not usable prefixes
  (relative paths, `/`, `//`, `.` or `..`, white space, `%` or `*`) are reported and ignored,
  `#` starts a comment.
* Symbolic links are never followed below a prefix, also not if one is put in place of a
  file or directory while the datalinker works on it. Each path is resolved once, and then
  the open file, or the name in the checked directory, is used.
  A symbolic link as a linked file, or in its path, is an error (SYMLINK).
* Nothing in the directories of postgres itself is touched, even below a prefix (POSTGRES):
  the data directory, its `pg_wal`, tablespaces, and the home of the `postgres` user (on Debian
  `/var/lib/postgresql`, with the data directories of all clusters). A prefix in one of them is
  ignored. The datalinker does not start if it cannot read `data_directory`.
* Only regular files are linked (not directories, which can be referenced with INTEGRITY SELECTIVE).
* If hard links are not protected by the system (`fs.protected_hardlinks` is not 1, see
  [Security](security.md)), anyone can make a hard link to a file of someone else, such as
  `/etc/shadow`. The datalinker then warns at startup, and does not link files which have hard links
  other than their own backup (HARDLINK).

Usage
-----

    pg_datalinker [options] <command>

Commands:

- `run` - run the datalinker
- `list` - list the prefixes

Options:

- `-l <file>` - append log messages to this file. It is made readable by root only (mode 0600).
  A symbolic link, or a file with other hard links, is refused.
- `-v` - verbose: also log each step (see Logging)
- `-t` - trace: debugging output. Tokens are not masked in it!
- `-a <command>` - archive command, instead of `archive_command` in `%config` (see Archive command)
- `-d <dbname>`, `-h <host>`, `-p <port>`, `-U <user>` - connect to this database, instead of the
  service `pg_datalink`. One datalinker runs per database.

These settings are on, and are set at the top of the program:

- `$opt_D`: delete files with ON UNLINK DELETE. If off, they are not deleted and NO DELETE is logged.
- `$opt_E`: call `datalink.dl_vacuum()` to expire old items before purging.
- `$opt_R`: recover files from backups. If off, an existing base file is not replaced (NO RECOVERY).
- `$opt_r`: after a fatal error, wait this many seconds (10) and restart.

Owners of files created from the database
-----------------------------------------

Files made by `write()`, `write_text()`, `dlreplacecontent()` and such are owned by `postgres`.
The datalinker can give them away to the OS user with the same name as a database role,
if there is one. This is meant for Postgres *ident* authentication (Debian and elsewhere),
where the database user is the same as the OS user. Two settings in `%config`, both on:

- `owner_create`: a permanent file, once its transaction has committed and if it is not linked,
  goes to the role which created it. So a user can create files of their own with `write()`.
- `owner_unlink`: when a file is unlinked and its permissions restored, a file which was owned
  by `postgres` (or had no owner saved) goes to the owner of the table with the datalink column,
  not to the role which unlinked it.

A file is never given to root (logged as `ROOT` with `-v`), nor to `postgres`. Only files
still owned by `postgres` are given away. A file is given away once, at the end: once a file
created from the database is linked, it is no longer the purge's business.

Archive command
---------------

Backups (`path#token`) are kept next to the files, so a lost disk loses both. The archive command,
if set, is run after a file with RECOVERY YES has been linked, to copy the new version elsewhere,
like PostgreSQL's `archive_command`. It is split into words like a shell would (quotes work), but
run without a shell, so no value substituted into it is ever interpreted. Placeholders:

- `%p` the version (`path#token`), `%b` the file's path (without the token)
- `%f`, `%r` the same, relative to the prefix, `%P` the prefix
- `%d` the directory's name (`dirname` in `datalink.directory`, if any)
- `%t` the token, `%x` the transaction id, `%o` the owner of the table, `%%` a `%`

For example: `archive_command => "rsync -R '%P./%f' backup:/srv/datalink/"`.
A version whose relative path begins with `-` is not archived. If the command fails (exit status
not 0, or longer than 10 minutes), `ERROR:ARCHIVE` is logged and the error count goes up, but the
file stays linked; it is not retried. `test/archive.sh` is a command which only logs its
arguments, used by the `linker` test.

Stopping
--------

On SIGTERM (as sent by `dlfs stop` and `systemctl stop`), SIGINT or SIGQUIT the datalinker finishes
the job at hand, releases its locks, logs `END` and exits.

Logging
-------

Each message is a line `WHAT:data`. Always logged are:

- `VERSION`, `START`, `CONFIGURE` - startup and reading of the prefix file
- `LINK`, `RELINK`, `UNLINK` - with time, table owner, link control options and path
- `RETRY` - a link interrupted earlier is done again
- `BACKUP` - a backup copy is made
- `ARCHIVE` - the archive command was run for a version
- `PURGE` - how many files from postgres were purged (deleted) and kept, after each purge
- `WARNING:...` and `ERROR:...` (see [Errors](errors.md#user-content-datalinker-errors))

With `-v`, each step is logged as well: `CHOWN`, `CHMOD`, `CHATTR`, `DELETE`, `REPLACE`, `RECOVER`,
`PURGE` and `KEEP` for each file purged or kept, `SYS` (a command run), and stack traces with some errors.

Tokens give access to files, so they are masked in the log (only the first 4 hex digits are shown, followed by `...`),
also in the output of commands and in warnings. Only the trace output (`-t`) is not masked.

[Datalink manual](README.md)
