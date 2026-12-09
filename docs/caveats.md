[Datalink manual](README.md)

Caveats
=======

## SQL compliance

This extension differs from the SQL standard in following:

* SQL syntax for specifying link control options is not supported, use type modifiers and UPDATE datalink.columns instead
* No URL syntax checking for NO LINK CONTROL datalinks, one can add constraint with is_valid() function
* INTEGRITY SELECTIVE works somewhat differently, no linking, just checks if file exists and also works for web URLs
* DLURLSERVER() returns lowercase instead of uppercase server name
* linked files for INTEGRITY ALL and WRITE ACCESS FS are not protected from renaming or deletion, use WRITE ACCESS BLOCKED
* `DLREPLACECONTENT(target, source)` takes any URL as the source, also one on the web (with the role `datalink_web`).
  The standard only allows a source named like the target plus a suffix of up to 20 characters
* tokens are embedded in file names before the name, separated with `~`, as in `/dir/TOKEN~file.txt`
  (`;`, `,`, `_`, `:` and `@` are accepted too)
* changes to files are applied by the datalinker after the transaction commits, not as part of it
  (see [Transactions](transactions.md)). `pg_dlreconcile` (`dlfs check`) reports where files and
  database differ, but does not fix anything yet (see [Recovery](recovery.md))
* the link control options of a column can be changed (`datalink.modlco()`), also when it has values.
  With INTEGRITY ALL, changes which concern the files (see [Transactions](transactions.md#what-waits-for-the-datalinker))
  relink them: the datalinker restores each file as it was before it was linked, and links it again
  with the new options. The other changes only update the database
* `CREATE TABLE AS` and `SELECT INTO` copy the values before the datalink triggers exist, so they
  are refused when they would copy datalinks with INTEGRITY ALL. Create the table first and use
  `INSERT ... SELECT`, or cast the column to `datalink`. With INTEGRITY SELECTIVE the copied
  values are not checked

![Where tokens go in file names](token_names.svg)

## Backup and disk space

* a dump of the database does not contain the linked files; restore it with `pg_dlbackup`, or with
  `pg_restore` in restore mode, see [Backup and restore](backup.md)
* the datalinker never deletes old versions of files (`file#token`, kept with RECOVERY YES),
  so they keep taking up disk space until deleted by hand
* directory privileges (`datalink.directory`, `datalink.access`) are not in the dump; they are
  loaded from `/etc/postgresql-common/dl_directory` (written by `dlfs save`) when the extension is created

## Operating system

* the datalinker works on Linux; on other systems (macOS) the immutable flag is handled with
  `chflags`, and hard links are not protected (see [Security](security.md))
* renaming or moving a directory with linked files is not prevented: the files are immutable, but
  their directories are not

[Datalink manual](README.md)
