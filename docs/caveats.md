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
  (`;`, `,`, `_`, `:` and `@` are accepted too). DB2 puts the token before the name with `;`
* changes to files are applied by the datalinker after the transaction commits, not as part of it
  (see [Transactions](transactions.md)), and there is no RECONCILE utility (see [Recovery](recovery.md))
* the link control options of a column can be changed (`datalink.modlco()`), also when it has values,
  for some changes

## Operating system

* the datalinker works on Linux; on other systems (macOS) the immutable flag is handled with
  `chflags`, and hard links are not protected (see [Security](security.md))
* renaming or moving a directory with linked files is not prevented: the files are immutable, but
  their directories are not

[Datalink manual](README.md)
