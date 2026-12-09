[Datalink manual](README.md)

Configuration Parameters
========================

A lot of things must be configured right for everything to work.

![Who configures what](configuration_who.svg)

Only one active datalink database and one active datalink file manager process on one host should be used.

### datalink database
Datalink database to be used, containing the datalink extension.
This should be configured in `/etc/postgresql-common/pg_service.conf` as a service `pg_datalink` with
specified `port` and `dbname` parameters. As ident authentication is used, appropriate database users should be created.

    [pg_datalink]
    port=5432
    dbname=mydb

Datalink database can be configured by using `dlfs bind` and `dlfs unbind` shell commands.

The datalinker, `pg_dlfuse`, `dlcat` and the Apache module all connect to this service.

### datalink database users
Database superuser `root` is needed to install `datalink` extension in the datalink database and run `pg_datalinker`.
Database user `www-data` is needed for apache to connect to the datalink database.
`pg_dlfuse` and `dlcat` connect as database user `postgres`.

![From the host down to a column](configuration_layers.svg)

### prefixes
A list of directories where linked files are allowed.
Normally found in `/etc/postgresql-common/pg_datalinker.prefix`.
These are managed by the *system administrator* (root).

The file has one prefix per line, an absolute path to a directory ending with `/`:

    # directories with linked files
    /var/www/datalink/
    /srv/archive/

Empty lines and lines starting with `#` are ignored. Lines which are not usable prefixes
(relative paths, `/`, empty or `.` or `..` path components, white space at the start or end,
control characters, `%` or `*`) are reported by the datalinker (PREFIX) and ignored.
A prefix which does not end with `/`, or is not an existing directory, gives a warning.

The datalinker only changes files below these prefixes, and never follows a symbolic link below one
(a prefix itself may be reached through symbolic links). The datalinker reads the file when it starts,
and again when it changes.
Use prefixes for directories meant for linked files only, see [Security](security.md).

Prefixes can be viewed by using `dlfs list` shell command.

Prefixes can be managed by using `dlfs add` and `dlfs del` shell commands.

### directories
Updatable view `datalink.directory` is a set of directories, 
where datalinks are to be located. 
They typically mirror (and are limited to) prefixes: each prefix is shown, also without an entry
of its own, and directories below a prefix can be added.
They are managed by the *database administrator*.

Columns:

- `dirpath` - the directory, ending with `/`
- `dirname` - a short name, to be used in `dlvalue(file, dirname)`, for example `dlvalue('test1.txt','www')`
- `dirowner` - owner of the directory entry
- `diracl` - privileges, as shown in `datalink.access`
- `dirlco` - link control options
- `dirurl` - URL of the directory on a web server, to make HTTP URLs of files with `DLURLCOMPLETE()`
  (see [Datalink File Filter](dlff.md))
- `diroptions` - other options, as `name=value` (reserved: `keep`, the number of old versions
  of files to keep, is planned, see [Open items](open-items.md))

For example:

    mydb=# update datalink.directory set dirname='www', dirurl='http://localhost/datalink/'
           where dirpath='/var/www/datalink/';

Directories can be viewed by using `dlfs dirs` shell command.
`dlfs save` writes them, with their privileges, to `/etc/postgresql-common/dl_directory`,
from where `create extension datalink` loads them (for example in a restored database).

### directory access privileges
Exploded permissions for directories are available
in updatable view `datalink.access`. 
Database administrator can INSERT/UPDATE/DELETE individual privileges here,
or use procedures `datalink.grant(privilege, dirpath, role)` and `datalink.revoke(privilege, dirpath [, role])`.

Currently supported directory privileges:
- `SELECT` - read files
- `CREATE` - create new files
- `DELETE` - delete files with ON UNLINK DELETE
- `REFERENCES` - link files with WRITE ACCESS BLOCKED, TOKEN or ADMIN

See [Security](security.md).

A role named in `datalink.directory` (as `dirowner`, grantee or grantor) cannot be dropped:
it gets `SELECT` on the table `datalink.dl_directory_roles`, so `DROP ROLE` fails with
`privileges for table dl_directory_roles`. Run `DROP OWNED BY role` in the datalink database
first; this also removes the role from `datalink.directory` and `datalink.access`. Do not grant
or revoke privileges on `datalink.dl_directory_roles` by hand.

### datalinker options

These specify details on how [datalinker](pg_datalinker.md) should work.
They are set in `%config` at the top of the `pg_datalinker` program:

- `dsn` - database to connect to, by default the service `pg_datalink`
- `owner`, `group` - owner and group of files linked with READ ACCESS DB, by default `postgres` and `www-data`
- `db_mode` - mode of files linked with READ ACCESS DB, by default `0440`
- `prefix_file` - the prefix file, by default `/etc/postgresql-common/pg_datalinker.prefix`
- `disable_locks` - do not take advisory locks, which `datalink.commit()` needs to wait for the datalinker
- `disable_purge` - do not purge files created from the database
- `owner_create`, `owner_unlink` - give files created from the database to the OS user of the
  role which created them, or of the table owner when they are unlinked
  (see [pg_datalinker](pg_datalinker.md#owners-of-files-created-from-the-database))
- `archive_command` - command which copies each new version of a file with RECOVERY YES elsewhere,
  empty by default (see [pg_datalinker](pg_datalinker.md#archive-command))

Command line options are described in [pg_datalinker](pg_datalinker.md).

### database parameters (GUCs)
These can be set with `SET`, per role, per database or in `postgresql.conf`.

- `datalink.relax` - raise warnings instead of errors in some cases; `m` - missing file manager
  (the datalinker is not running)
- `datalink.restore` - `on` when restoring a dump with `pg_restore` (superusers only): datalinks
  which the restored `dl_linked_files` says are linked from their column are accepted as they were
  (see [Backup and restore](backup.md))
- `datalink.max_read_size` - maximum size read into memory by the read functions and by
  `datalink.curl_get()`, default 128MB
- `datalink.curl_max_download` - maximum size downloaded to a file (`datalink.curl_save()`,
  `dlreplacecontent()`), default 0 (no limit)
- `datalink.curl_timeout` - timeout of downloads in seconds, default 60
- `datalink.curl_allow` - if set, a regular expression which URLs fetched from the web must match,
  for example `'^https://(www\.)?example\.org/'`
- `datalink.curl_ssh_known_hosts` - known hosts file for `sftp:` URLs, by default
  `~/.ssh/known_hosts` of the database server's OS user. Servers not in it are refused.

[Datalink manual](README.md)
