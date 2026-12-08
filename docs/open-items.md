Open items
==========

Open items from the review of `datalink.sql`, `bin/pg_datalinker` and
`pg_dlfuse.c` (December 2026). What has been fixed is in
[CHANGELOG.md](../CHANGELOG.md), version 0.26.

Security
--------

- **Link privilege, the rest.** REFERENCES on the directory is now required to
  link with WRITE ACCESS BLOCKED or higher (table owner, superusers excepted).
  Linking with WRITE ACCESS FS still needs no privilege; the datalinker does
  not change those files. Maybe also require that the file's OS owner
  matches the role (ident) unless granted.
- **`datalink.stat()` is executable by everyone.** It runs as the database
  server's OS user (plperlu), for any path, so any role can find out whether
  a file exists anywhere, its size, owner and times. Restrict it (e.g. to
  prefixes, or to SELECT privilege on the directory)?
- **Renaming directories breaks INTEGRITY ALL.** Linked files are immutable,
  but the directories they are in are not: their owner can rename or move a
  directory, and the linked files with it. DB2's file system filter refuses
  to rename directories with linked files. Options: document it; make the
  datalinker set the append-only flag (`chattr +a`) on directories with
  linked files (entries can be added, not removed or renamed); a check in
  Reconcile.
- **Backups of directories.** Files are now backed up from the open file to
  a new temporary name (`O_EXCL`), which is renamed when complete. A linked
  directory with RECOVERY YES is still copied with `cp -a` by path (and
  recursively), where a symlink put in place between the check and the copy
  is followed, and an interrupted copy leaves a partial backup.
- **FUSE writers open across a commit.** A file descriptor opened for writing
  through `pg_dlfuse` before the file is linked can still write after the
  file has been made immutable, as Linux checks the flag only at open time.
- **FUSE: check that the file is the linked one.** Compare the opened file
  with the `{dev,inode}` stored in `info.addr` when it was linked, and refuse
  it if they differ. Needs `dl_authorize()` to return the address.
- **FUSE shows directories outside prefixes.** On hold.
- **Decisions:** should the `www-data` group be able to read READ ACCESS DB
  files; should read and write tokens be the same.
- **macOS.** The purge cannot read the immutable flag, so it still tries to
  delete immutable files there, and logs the error.

Robustness
----------

- **Failed deletes.** The result of `unlink()` is logged, but the job or the
  purge row is removed anyway. Directories (ON UNLINK DELETE) fail with
  "Is a directory". Proposal: report the failure, keep the row (ERROR for
  jobs, retry for the purge), `rmdir` for directories, without `-D` keep the
  row as well.
- **Socket-based wait for notifications** in the datalinker. Deferred.

Function
--------

- **RECOVERY YES after unlink.** The base file and the recovery copy of its
  last version are hard links to the same file. Once unlinked (no longer
  immutable), a change to the base file also changes the recovery copy.
  Is this intended? (Now documented in `docs/recovery.md`.)
- **Numeric uid/gid (`own`) in `info`.** Not used for restoring any more,
  being considered for removal.

Compared with other implementations
-----------------------------------

From [darold/datalink](https://github.com/darold/datalink) (README and its
PgConf Asia 2019 talk) and the IBM *DB2 Data Links Manager Administration
Guide and Reference* (version 8, 2002):

- **Reconcile.** DB2 has RECONCILE (and `db2_recon_aid`), and darold plans a
  "Datalink reconciler": after the database (or the file system) is restored
  to an earlier point in time, datalinks refer to older tokens, while
  `dl_linked_files` and the files (owner, mode, immutable flag, which version
  is in place) may not match. DB2 rules, per linked file:
  RECOVERY NO: file missing, or (WRITE BLOCKED) size or mtime changed since
  linking: the datalink is set to NULL. RECOVERY YES: if missing or changed,
  the linked version is restored from the backup, a changed file is kept as
  `.MOD`. Unlinked files are not checked. Everything is written to an
  exception report. A `datalink.reconcile()` (or `dlfs reconcile`) could do
  the same: we keep all versions as `path#token`, and store size and mtime.
- **Retention of versions.** Backups and recovery copies are never deleted.
  darold has `dl_keep_max_copies`. DB2 keeps backups of linked files as long
  as one of the retained database backups (`num_db_backups`) may need them,
  and for `dl_time_drop` days after DROP DATABASE: retention tied to the
  database's point in time recovery window. Either would keep disks from
  filling up.
- **Backups on the same file system.** Our backups are next to the files
  (`path#token`), so a lost disk loses both. DB2 archives to a separate
  archive area (another disk, or an archive server), and recommends keeping
  it on a different file system. An optional archive directory or command?
- **Lost updates, the rest.** `dlurlpathwrite()` now refuses a second write
  of a file and a stale datalink. Other ways of writing a new version
  (`write_text(datalink)`, `dlreplacecontent()`) are not checked, and
  `dl_file_done()` does not check that the base version (`oldlink`) of a new
  copy is still the linked one.


- Statements after `main()` (`$|=1`, `our` initialisations such as `@wget`)
  never run, as `main()` does not return.
- Dead code: `wget()`, commented out blocks.
- Option `-I` has no effect any more and could be removed.

Tests and packaging
-------------------

- `test/expected/selective.out` must be regenerated with network access;
  the `link` test fails without network only as a consequence.
- Upgrade path (maybe by splitting `datalink.sql` into idempotently loadable
  files). Low priority.
- `/usr/sbin/pg_dlfuse` (and `pg_datalinker`) are symlinks to `pg_wrapper`:
  copying a new binary over them overwrites `pg_wrapper` itself. Install into
  `/usr/lib/postgresql/*/bin/` instead.

Documentation
-------------

- The hint "Is is suggested that pg_datalinker is running" (DATALINK WARNING -
  datalinker recommended) has a typo; fixing it changes many expected test
  outputs.
