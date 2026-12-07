Open items
==========

Open items from the review of `datalink.sql`, `bin/pg_datalinker` and
`pg_dlfuse.c` (December 2026). What has been fixed is in
[CHANGELOG.md](../CHANGELOG.md), version 0.26.

Security
--------

- **No privilege needed to link a file.** Any database role that can create
  a table can link any file below a registered directory. Tested: a role
  with no directory privileges linked another user's private (0600) file
  with READ ACCESS DB; the datalinker made it `postgres:www-data 0440`, and
  the role read it with `datalink.read_text()`, as did an unrelated OS user
  through `/dlfs` with the token. With WRITE ACCESS ADMIN or TOKEN the role
  can probably also replace the file's content (not tested). Only ON UNLINK
  DELETE checks a privilege (DELETE). DB2 requires a *link privilege*
  (`dlfm grant link privilege on dir ...`), off for everyone until granted;
  our `datalink.access` lists `REFERENCES` as "not implemented yet". Proposal:
  require REFERENCES on the directory to link a file (superusers excepted?),
  and maybe also that the file's OS owner matches the role (ident) unless
  granted.
- **Renaming directories breaks INTEGRITY ALL.** Linked files are immutable,
  but the directories they are in are not: their owner can rename or move a
  directory, and the linked files with it. DB2's file system filter refuses
  to rename directories with linked files. Options: document it; make the
  datalinker set the append-only flag (`chattr +a`) on directories with
  linked files (entries can be added, not removed or renamed); a check in
  Reconcile.
- **Backups by path.** `file_backup()` checks the backup with `-f` and copies
  with `cp -a`, both by path: the last place where a symlink put in place
  between the check and the copy is followed. An interrupted copy also
  leaves a partial backup, which is trusted later. To be done with
  *atomic backups* below.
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
- **Restart safety of jobs.** If the datalinker dies in the middle of a LINK
  job, the next attempt records the already changed owner and mode as the
  original ones. Proposal: store the original stat in `info` (state still
  LINK) and commit before touching the file, so a rerun takes the RELINK
  path; make the remaining steps idempotent.
- **Atomic backups.** Copy to a temporary name created with `O_EXCL`, then
  rename; an existing complete backup is not an error (now COPY EXISTS).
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
- **Lost updates.** Two sessions can each take a write path from the same
  version; the one that links last wins, silently dropping the other's
  changes. In DB2 a write token in use is a *lock*: until DLNEWCOPY or
  DLPREVIOUSCOPY, nobody else can write to the file, and with REQUIRING TOKEN
  FOR UPDATE the same token must be given to DLNEWCOPY. Here: refuse
  `dlurlpathwrite()` while another write of the same file is in progress,
  or have `dl_file_done()` refuse a new copy whose base version (`oldlink`)
  is no longer the linked one. To check what happens now.
- **Write token expiry.** DB2: a write token must be used (first open for
  write) within `dl_wt_iexpint` (default 60 s); once in use it stays valid
  until the update is finished. Here, with a TTL above `'0'`, the token
  expires after the TTL even while the file is being written and the
  transaction is open.
- **Lost write tokens.** DB2 has `dlfm list upd_in_progress` to show files
  being updated and their write tokens. A view on `dl_new_files` (kinds e, f)
  would do.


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

Suggestions from a review of `docs/`, not applied yet:

- `docs/security.md`: only database privileges; nothing about the
  datalinker running as root, prefixes, symlinks, hard links
  (`fs.protected_hardlinks`), tokens as credentials, token masking, SUID
  bits, `dlcat`, `pg_dlfuse`.
- `docs/configuration.md`: view is `datalink.directory`, not `directories`;
  empty "datalinker options" section; prefix file format; GUC
  `datalink.curl_ssh_known_hosts`.
- `docs/errors.md`: no datalinker errors (NO TOKEN, SYMLINK, HARDLINK,
  PREFIX, NO BACKUP, COPY EXISTS, BAD OWNER, ...), no 57050.
- `docs/dlff.md`: FUSE write behaviour (token used once, file made read-only,
  only regular files without other hard links), `pg_dlfuse.service`.
- `docs/datalinker_states.gv`: missing ERROR → UNLINK.
- `docs/access.md`: broken link `(Datalink File Filter)[dlff.md]`.
- `docs/caveats.md` or `docs/access.md`: a table of the standard's syntax
  (READ PERMISSION FS | DB, WRITE PERMISSION FS | BLOCKED | ADMIN
  [NOT] REQUIRING TOKEN FOR UPDATE) next to ours (READ ACCESS, WRITE ACCESS
  FS | BLOCKED | ADMIN | TOKEN), so DB2 users find their way.
- `docs/caveats.md`: DLREPLACECONTENT takes any URL as the source (also from
  the web); the standard only allows the target's name plus a suffix of up to
  20 characters. Tokens are embedded in paths with `~` (`;`, `,`, `_`, `:`
  and `@` are accepted too), DB2 uses `;`.
- `docs/recovery.md`: point-in-time recovery of the database and the files
  (what to do after restoring the database, see Reconcile).
- `docs/transactions.md`: we apply changes after the commit (two stages);
  DB2's file manager takes part in the transaction itself.
- `docs/transactions.md`: concurrency: copy on write, readers are not
  blocked, what happens with concurrent writers (see Lost updates).
- Typos: "deamon", "potentionally", "certrain", "beeing", "commited",
  "authetication", "inludes".
