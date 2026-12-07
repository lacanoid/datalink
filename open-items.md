Open items
==========

Open items from the review of `datalink.sql`, `bin/pg_datalinker` and
`pg_dlfuse.c` (December 2026). What has been fixed is in
[CHANGELOG.md](CHANGELOG.md), version 0.26.

Security
--------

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

- **Numeric uid/gid (`own`) in `info`.** Not used for restoring any more,
  being considered for removal.

Code cleanup
------------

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

Suggestions from a review of `docs/`, none applied yet:

- `docs/functions.md`, `dlurlpathwrite()`: the example runs each statement
  in its own transaction, so with the default TTL `'0'` the new file is
  purged before it is written. Use `BEGIN` ... `COMMIT`, or a TTL.
- `docs/pg_datalinker.md`: wrong service name (`datalinker`, is
  `pg_datalink`); describes `chattr`, `ln`, deletion of new copies; options
  list only `-O`; no logging, prefix file, symlink and hard link rules.
- `docs/recovery.md`: describes `ln` and delete-then-link (now `link()` and
  `rename()`, in one step), RECOVERY NO replace is missing; typos in paths
  (`/var/www/datalink.test3.txt`), `datalink.filepathwrite()` does not exist.
- `docs/security.md`: only database privileges; nothing about the
  datalinker running as root, prefixes, symlinks, hard links
  (`fs.protected_hardlinks`), tokens as credentials, token masking, SUID
  bits, `dlcat`, `pg_dlfuse`.
- `docs/transactions.md`: `datalink.commit()` semantics (waits for a full
  round, raises 57050 if the datalinker stopped); TTL of DLURLPATHWRITE.
- `docs/configuration.md`: view is `datalink.directory`, not `directories`;
  empty "datalinker options" section; prefix file format; GUC
  `datalink.curl_ssh_known_hosts`.
- `docs/errors.md`: no datalinker errors (NO TOKEN, SYMLINK, HARDLINK,
  PREFIX, NO BACKUP, COPY EXISTS, BAD OWNER, ...), no 57050.
- `docs/dlff.md`: FUSE write behaviour (token used once, file made read-only,
  only regular files without other hard links), `pg_dlfuse.service`.
- `docs/datalinker_states.gv`: missing ERROR → UNLINK.
- `docs/access.md`: broken link `(Datalink File Filter)[dlff.md]`.
