[Datalink manual](README.md)

Backup and restore
==================

A datalink database refers to files outside of it, so a backup of the database alone is not
enough: the linked files have to be backed up with it, and restored with it.
`pg_dlbackup` does both.

![pg_dlbackup: the database and its files together](backup_restore.svg)

Backing up
----------

As root:

    # pg_dlbackup backup /backup/mydb-2026-12-08
    Dumping database mydb
    Copying 9 files
    Backup of mydb in /backup/mydb-2026-12-08

This waits for the datalinker to finish what has been committed, and then takes the database dump
and the list of linked files from the same snapshot, so they match. The backup is a directory:

| File            | Contents                                                              |
|-----------------|-----------------------------------------------------------------------|
| `database.dump` | the database (`pg_dump -Fc`)                                           |
| `files/`        | the linked files, copied with `rsync` (owners, modes, hard links)      |
| `files.list`    | the paths copied                                                       |
| `dl_directory`  | directory settings and privileges, for reference                       |
| `manifest.json` | the database name, time, and the directories with linked files         |

For each linked file, the version its datalink refers to (`file#token`) is copied as well.
Options:

- `-a` - also copy the older versions of the linked files (see [Recovery](recovery.md))
- `-l previous_backup` - incremental backup: files which have not changed are hard links to
  the files of the previous backup, so they take no space. Linked files are immutable and
  their versions never change, so most files are shared.

The backup contains tokens and the contents of files linked with READ ACCESS DB:
keep it as private as the database.

Restoring
---------

As root:

    # pg_dlbackup restore /backup/mydb-2026-12-08
    Restoring files
    Restoring database mydb
    Restored mydb from /backup/mydb-2026-12-08
    Checking with pg_dlreconcile
    All linked files are in order

The restore:

1. checks that the directories with linked files are here: below a prefix
   (see [Configuration](configuration.md)), existing, and not reached through a symbolic link.
   Prefixes and directories are not created; add missing ones with `dlfs add` and `mkdir`.
2. copies the files back. It refuses to overwrite existing files, unless `-k` is given,
   which keeps them.
3. creates the database (`-d` gives another name) and restores the dump in it, in *restore mode*
   (below).
4. protects the files again (immutable flag) and records where they are now.
5. checks the result with `pg_dlreconcile`.

Directory privileges are not restored: `create extension` loads them from
`/etc/postgresql-common/dl_directory` of this host (written by `dlfs save`), if there is one.
The backed up ones are in the file `dl_directory` of the backup.

The datalinker serves one database. If the restored database is not the one it is bound to,
bind it with `dlfs bind`.

To copy a database with its files to another host, copy the backup directory there
(`rsync -aH`) and restore it.

pg_dump and pg_restore
----------------------

A dump of the datalink database can be restored with `pg_restore` as well, but only in *restore mode*:
otherwise the restored datalinks are linked again, which fails, as the restored
`datalink.dl_linked_files` says they are linked already, and the tables stay empty.

In restore mode (setting `datalink.restore` to `on`, which only superusers can use), a datalink
is accepted as it was if `datalink.dl_linked_files` says it is linked from that column with that
token. Restore the linked files first, then:

    # PGOPTIONS='-c datalink.restore=on' pg_restore -d mydb mydb.dump

Then check with `pg_dlreconcile`. Restored files are new files, so it reports them as REPLACED
until they are linked again; `pg_dlbackup` takes care of that.

Physical backups
----------------

`pg_basebackup` and point in time recovery restore the database, but not the files.
The datalinker never deletes versions of files (`file#token`), so the version a restored
datalink refers to is normally still there. After such a restore, check the files with
`dlfs check`, see [Recovery](recovery.md).

[Datalink manual](README.md)
