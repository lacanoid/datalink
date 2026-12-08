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
  directory, and the linked files with it. A file system filter could refuse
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
PgConf Asia 2019 talk) and other implementations:

- **Reconcile.** `bin/dlreconcile` checks and reports (see
  `docs/recovery.md`); it changes nothing yet. Next: a fix mode. Possible
  rules, per linked file: RECOVERY NO: file missing, or (WRITE BLOCKED) size
  or mtime changed since linking: set the datalink to NULL. RECOVERY YES: if
  missing or changed, restore the linked version from `path#token`, keeping a
  changed file under another name. Unreferenced links: unlink (but not
  delete, whatever ON UNLINK says). Not linked immutable files: release them.
- **Retention of versions.** Backups and recovery copies are never deleted.
  darold has `dl_keep_max_copies`. Backups could also be kept as long as a
  retained database backup may need them (retention tied to the database's
  point in time recovery window). Either would keep disks from filling up.
- **Backups on the same file system.** Our backups are next to the files
  (`path#token`), so a lost disk loses both. An optional archive directory
  (on another file system) or archive command?
- **Lost updates, the rest.** `dlurlpathwrite()` now refuses a second write
  of a file and a stale datalink. Other ways of writing a new version
  (`write_text(datalink)`, `dlreplacecontent()`) are not checked, and
  `dl_file_done()` does not check that the base version (`oldlink`) of a new
  copy is still the linked one.


- Statements after `main()` (`$|=1`, `our` initialisations such as `@wget`)
  never run, as `main()` does not return.
- Dead code: `wget()`, commented out blocks.
- Option `-I` has no effect any more and could be removed.

From ROADMAP.md
---------------

Open bugs and bug-like items moved here from `ROADMAP.md`.

Bugs:

- **`create table as` / `select into`** load the data before the datalink
  triggers exist, so those values are not linked. Forbid for link control > 0?
- **DLPREVIOUSCOPY** with respect to the old token, `has_token` and read
  access; possibly broken for `has_token = 0`. Not checked.
- **Link states.** What should UNLINK → LINK, and ERROR → ? do.
- **Not checked:** "/ is incorrectly escaped in subdirectories", "apache
  handler vs unicode urls", "critical states in whole setup (sometimes
  permissions don't get restored ok?)" (see Reconcile above).
- `substr()` and other read functions should warn or fail when the file is
  not found.
- INTEGRITY SELECTIVE `file:` links should check for a valid file path.

Privileges:

- `curl_save()`: check that source and destination are not the same file.
- `write()` and others should consider valid prefixes (now only through
  directory privileges, which superusers bypass).
- Consider the roles `pg_read_server_files` and `pg_write_server_files`.
- The datalinker should not need a database superuser (`root`); use a
  special role instead.
- Verify which role is checked against directory privileges where (current
  role or table owner).
- Pass the Datalink File Filter's client name to `dl_authorize()`.

Datalinker:

- Restore files only with RECOVERY YES.
- Signal handler for a graceful exit.
- The log (`/var/log/postgresql/pg_datalinker.log`) is readable by all.
  Tokens are masked in it, but paths are not.

Backup and restore
------------------

What happens now (tested):

- **`pg_dump` / `pg_restore` lose the linked data.** `dl_linked_files` is in
  the dump (extension configuration table) and is restored first. Then each
  row of a table with link control is linked again by the triggers, which
  fails with "external file already linked" (the restored `dl_linked_files`
  says so), and the whole table is left empty. `pg_restore` only reports
  "errors ignored on restore". Also, linking requires a datalinker connected
  to the new database, which it cannot be before the extension is restored.
  `dl_file_link()` has a half done exception for this (a warning "possibly
  already linked"), but raises the error anyway.
- **Directory privileges are not in the dump** (`dl_directory` is not a
  configuration table; its `pg_extension_config_dump` is commented out).
  `dlfs save` writes them to a file which `create extension` loads.
- **`dropdb` does not unlink.** There are no event triggers for dropping a
  database, so its files stay linked (immutable, owned by postgres).
- **Physical backups and point in time recovery** (`pg_basebackup`, WAL
  archive) restore `dl_linked_files` consistent with the tables, but not the
  files. Versions are kept as `path#token` (never deleted), so the version a
  restored datalink refers to is normally still there. `dlreconcile` reports
  the differences.
- **Standby and failover.** The files are on the database server's host. A
  standby on another host needs the files on shared or replicated storage,
  and a datalinker there after promotion (then `dlreconcile`).

Proposals:

- **Restore mode** for `pg_restore`: a setting, honoured for superusers only
  (`PGOPTIONS='-c datalink.restore=on' pg_restore ...`), in which a datalink
  matching a restored `dl_linked_files` row (same path, token, link control
  options and column) is accepted as it is, without the datalinker. Not in
  general: tokens are readable by anyone who can select the column, and a copy
  of a datalink value in a second row must not be accepted. Keep
  `dl_linked_files` in the dump: it holds the original owners of the files.
  Afterwards, `dlreconcile` finds links no row refers to (UNREFERENCED).
- **Dump the directory privileges** (`dl_directory`), if its restore order
  allows (its `dirlink` column is a datalink).
- **Retention tied to backups**: delete versions (`path#token`) not linked
  and older than the oldest database backup that may still be restored.
- **File backups**: `pg_basebackup` does not copy linked files. Versions are
  immutable files named by token, so copying the prefixes incrementally is
  cheap (`rsync -aH`, hard links matter with RECOVERY YES); flags are not
  copied, `dlreconcile` reports them. A `dlbasebackup` could do this, and
  record the backup time for the retention above.

Without the file system (`/dlfs`)
---------------------------------

- `dlcat` reads files with read tokens where `pg_dlfuse` cannot be used. A
  `dlcp`, working like `cp`, could also write new versions with write tokens
  (from `DLURLPATHWRITE()`), which would give the full functionality without
  `/dlfs`. Both are stopgaps; `/dlfs` is preferred.

Tests and packaging
-------------------

- The `selective` and `link` tests need network access (DNS); without it
  they fail only where web URLs are checked.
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
