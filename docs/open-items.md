Open items
==========

Open items from the review of `datalink.sql`, `bin/pg_datalinker` and
`pg_dlfuse.c` (December 2026). What has been fixed is in
[CHANGELOG.md](../CHANGELOG.md), version 0.26.

Security
--------

- **`datalink.stat()` is executable by everyone.** Paused. It runs as the
  database server's OS user (plperlu), for any path, so any role can find
  out whether a file exists anywhere, its size, owner and times. Revoking
  EXECUTE from public would break functions which call it with the caller's
  privileges: `dlurlpath()` and `fileexists()` (through `filepath()`),
  `length(datalink)` and `getlength()`, `dlpreviouscopy(..., 0)` and
  `revisions()`, and the view `datalink.usage`; these leak the same
  information themselves. Linking (the table trigger), `dl_authorize()`,
  `has_updated()` and `dl_file_new()` run as the extension owner and would
  not be affected. Proposal: a check in `stat()` itself, returning NULL (as
  for a missing file) for non-superusers when the path is not below a
  prefix; it needs a SECURITY DEFINER helper, as `dl_prfx` is not readable
  by public.
- **Renaming directories breaks INTEGRITY ALL.** Linked files are immutable,
  but the directories they are in are not: their owner can rename or move a
  directory, and the linked files with it. A file system filter could refuse
  to rename directories with linked files. The append-only flag (`chattr +a`)
  on such directories is not a good fit: it also prevents deleting files
  (ON UNLINK DELETE, the purge) and replacing them (new versions). Now
  `pg_dlfuse` refuses a file which is not the one linked, and
  `pg_dlreconcile` reports it (REPLACED).
- **FUSE shows directories outside prefixes.** On hold.
- **Read and write tokens the same?** Paused. Against: read tokens are
  handed out widely (URLs, web pages, browser history, server logs) and do
  not expire by default, so anyone who can read a file could also replace
  it; write tokens are one-time, expire, can be cancelled without affecting
  readers, and each write has its own (the lost update checks rely on
  that). For: one token less in URLs. (The `www-data` group can read READ
  ACCESS DB files: decided, as it is.)
- **macOS.** The purge cannot read the immutable flag, so it still tries to
  delete immutable files there, and logs the error.

Robustness
----------

- **Failed deletes.** The result of `unlink()` is logged, but the job or the
  purge row is removed anyway. Proposal: report the failure, keep the row
  (ERROR for jobs, retry for the purge), without `-D` keep the row as well.
- **Dropping a role with directory privileges** (`datalink.access`) is not
  stopped, and leaves a numeric grantee in `dl_directory.diracl`. Later
  changes to `datalink.access` for that directory then fail with "role does
  not exist". A `pg_shdepend` entry, or a check in an event trigger, would help.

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

- **Reconcile.** `bin/pg_dlreconcile` checks and reports (see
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
  Proposal: the number of versions to keep (NULL = unlimited) is copied into
  `dl_linked_files` when a file is linked, from the first of: the column
  (left out for now: `attfdwoptions` is not dumped for tables, but a
  superuser can restore it with `update pg_attribute`, e.g. `pg_dlbackup`;
  `attoptions` is dumped, but restoring it fails), the directory
  (`keep=5` in `diroptions`), the database's `datalink.keep` (only as set
  with `ALTER DATABASE ... SET`, from `pg_db_role_setting`; a session's `SET`
  is ignored), and maybe a default in the datalinker's own configuration.
  Protecting versions which database backups need: a file in
  `/etc/postgresql-common` holding a date; while it is there, the datalinker
  deletes no versions newer than that date (the oldest backup which may
  still be restored).
- **Backups on the same file system.** Our backups are next to the files
  (`path#token`), so a lost disk loses both. To do: an **archive command**,
  a configurable external command which the datalinker runs to copy each
  new version to a backup server, like PostgreSQL's `archive_command`.
  Placeholders substituted on its command line, e.g.: `%p` the full path
  of the version (`path#token`), `%b` the full path without the token,
  `%f` the path of the version relative to its prefix, `%r` the relative
  path without the token, `%P` the prefix, `%d` the directory's name
  (`dirname` in `datalink.directory`, if any), `%t` the token, `%x` the
  transaction id (`txid`), all from `dl_linked_files`, `%o` the owner of
  the table holding the datalink (from `attrelid`), and `%%` a `%`. To
  decide:
  where it is configured (the datalinker's configuration, or
  `diroptions` per directory), when it runs (when a version is made or
  linked), what happens when it fails (retry, keep the version, ERROR),
  and a matching restore command (for `pg_dlbackup` and recovery). Run it
  without a shell, or quote the substituted values, as paths are chosen by
  users.



From ROADMAP.md
---------------

Open bugs and bug-like items moved here from `ROADMAP.md`.

Bugs:

- **`create table as` / `select into`** load the data before the datalink
  triggers exist, so those values are not linked. Forbid for link control > 0?
- **DLPREVIOUSCOPY** with respect to the old token, `has_token` and read
  access; possibly broken for `has_token = 0`. Not checked.
- **Link states.** What should UNLINK → LINK, and ERROR → ? do. Found by the
  `linker` test: a file unlinked and committed, then linked into a column
  with other link control options before the datalinker has unlinked it,
  fails with "external file already linked" (detail "Cannot change link
  control options in update"). It could become a relink with the new
  options instead (the datalinker restores from `info`, then links), or at
  least a clearer error with the hint `call datalink.commit()`.
- **`DLPREVIOUSCOPY(link)` of the current value** returns the current
  version, though the docs say "previous version" (`datalink.revision(link,-1)`
  gives the previous one).
- **History of `datalink.revision(link,-1)`.** Versions are ordered by
  when they were written, so going back twice swaps between two versions.
  Stepping back through what was current needs a record of when each
  version became current: not in `info` (space, many rows), perhaps a
  separate table. To think about.
- **`write_text()` is slow** (about 20 ms a file): `dl_file_new()` opens a
  new dblink connection each time, to register the file in a transaction of
  its own. A named connection kept for the session would be faster, but it
  is opened as postgres, and any role in the session could use it by name.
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

Backup and restore
------------------

Done: `pg_dlbackup` (database and linked files from one snapshot), the
restore mode (`datalink.restore = on`, superusers only, for `pg_restore`),
`pg_dlreconcile` (reports only). Open:

- **Plain `pg_restore` without the restore mode** still leaves tables with
  linked files empty ("external file already linked"), and `pg_restore`
  only reports "errors ignored on restore".
- **Directory privileges are not in the dump** (`dl_directory`). `create
  extension` loads them from `/etc/postgresql-common/dl_directory` (written
  by `dlfs save`); `pg_dlbackup` keeps a copy in the backup, but does not
  restore it. Dump them as a configuration table, or an option to load them
  into the restored database?
- **`pg_dlbackup restore` and symbolic links**: it checks that the
  directories with linked files are not reached through a symbolic link, but
  a user who can write in such a directory could replace a subdirectory with
  one between the check and `rsync`. Restore with the datalinker's own path
  handling (resolve once, then use the open directory) instead?
- **`dropdb` does not unlink.** There are no event triggers for dropping a
  database, so its files stay linked (immutable, owned by postgres).
- **Physical backups and point in time recovery** (`pg_basebackup`, WAL
  archive) do not include the files. Versions are kept as `path#token` (never
  deleted), so the version a restored datalink refers to is normally still
  there; `pg_dlreconcile` reports the differences. A fix mode for it, or a
  `pg_dlbackup` mode for files only (incremental, with `-l`), to go with
  `pg_basebackup`.
- **Retention tied to backups**: delete versions (`path#token`) not linked
  and older than the oldest backup that may still be restored.
- **Backups from another machine**: `pg_dlbackup` runs on the database
  server's host now. Backing up over the network (`pg_dump` from afar,
  `rsync` over ssh), and a mode which copies only the files (with `-l`).
- **Standby and failover.** The files are on the database server's host. A
  standby on another host needs the files on shared or replicated storage,
  and a datalinker there after promotion (then `pg_dlreconcile`).

Without the file system (`/dlfs`)
---------------------------------

- `dlcat` reads files with read tokens where `pg_dlfuse` cannot be used. A
  `dlcp`, working like `cp`, could also write new versions with write tokens
  (from `DLURLPATHWRITE()`), which would give the full functionality without
  `/dlfs`. Both are stopgaps; `/dlfs` is preferred.

Tests and packaging
-------------------

- The test `network` needs network access (DNS and the web). Its expected
  output was written by hand: check it on a machine with network access.
- Upgrade path (maybe by splitting `datalink.sql` into idempotently loadable
  files), once there is a release to upgrade from. Low priority.
- `/usr/sbin/pg_dlfuse` (and `pg_datalinker`) are symlinks to `pg_wrapper`:
  copying a new binary over them overwrites `pg_wrapper` itself. Install into
  `/usr/lib/postgresql/*/bin/` instead.
