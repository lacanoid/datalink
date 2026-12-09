[Datalink manual](README.md)

Security
========

Datalinks let the database take control of files in the file system. This involves
several programs with different privileges, which all have to be set up with care:

- the `datalink` extension in the database, which decides who may do what,
- [the datalinker](pg_datalinker.md), which changes files and runs as UNIX `root`,
- the [Datalink File Filter](dlff.md) programs `pg_dlfuse`, `dlcat` and the Apache module,
  which give access to files with tokens.

![Who runs as whom: privileges and what limits them](privileges.svg)

Database roles
--------------

Database superusers have more privileges than normal users. They can call some functions such as `datalink.curl_get()` (as can the role `datalink_web`, see below).
Also, they bypass some permission checks done for normal users.

Normal users can read existing files if they have `SELECT` privilege on directory or the datalink is linked with `READ ACCESS DB` option.

Normal users can create new files if they have `CREATE` privilege on directory.

Linking files with the `ON UNLINK DELETE` option requires `DELETE` privilege on the directory for the *owner* of the table, even if the owner is a superuser.

Linking a file with `WRITE ACCESS BLOCKED`, `TOKEN` or `ADMIN` makes the datalinker change the file
(owner, permissions, immutable flag, new versions). This requires `REFERENCES` privilege on the
directory for the *owner* of the table containing the datalink column, unless the owner is a superuser.
Otherwise anyone who can create a table could take over files of others.

`dlurlpathwrite()` requires `UPDATE` privilege on the datalink column (needed anyway to link the
new version), but no directory privilege and no `datalink_web` role: it only copies the linked file.
A write token can be used, finished or backed out (with `DLNEWCOPY()` or `DLPREVIOUSCOPY()`)
by anyone who has it.

The role `datalink_web` may run the functions which fetch from the web (`datalink.curl_get()`,
`datalink.curl_save()`, ...). Grant it only to roles which should be able to make the database
server connect to other servers.

Directory privileges
--------------------

Exploded permissions for directories are in updatable view `datalink.access`. 
Database administrator can INSERT/UPDATE/DELETE individual privileges here.

Currently supported directory privileges:
- `SELECT` - read files
- `CREATE` - create new files
- `DELETE` - delete files, this permission is required for *owner* of the table containing the ON UNLINK DELETE datalink column.
- `REFERENCES` - link files with WRITE ACCESS BLOCKED, TOKEN or ADMIN, this permission is required for *owner* of the table containing the datalink column, unless the owner is a superuser.

A privilege on a directory applies to the files in it and in its subdirectories, unless a
subdirectory has its own entry in `datalink.directory`.

Granting a `DELETE` privilege to current user:

    mydb=# insert into datalink.access values ('/var/www/datalink/','delete',user);
    INSERT 0 1

Granting a `REFERENCES` privilege to role `alice`:

    mydb=# call datalink.grant('REFERENCES','/var/www/datalink/','alice');
    CALL

Tokens
------

A token is a random UUID. Tokens are *credentials*: whoever knows one can use it,
so treat paths and URLs containing tokens like passwords.

- A *read token*, in paths and URLs made by `DLURLPATH()` and `DLURLCOMPLETE()`, gives read access to
  a file linked with READ ACCESS DB. One made with a time to live expires after it
  (see `datalink.insight`).
- A *write token*, in a path made by `DLURLPATHWRITE()`, lets one open the new copy of a file for
  writing, once, and finish or back out the write (see [Functions](functions.md)).
- The token of a linked file is also part of its datalink value: anyone who can read the
  datalink column can make read paths for the file.

Tokens are embedded in file names before the name, separated with `~`, as in
`/var/www/datalink/738a74c2-4126-4350-947b-e9f0c0735411~test1.txt`
(`;`, `,`, `_`, `:` and `@` are accepted as separators too).

The datalinker masks tokens in its log (only the first 4 hex digits are shown, followed by `...`), as the log may be readable
by others; only its trace output (`-t`) shows them in full.

The datalinker
--------------

The datalinker runs as `root`, as it changes owners, permissions and the immutable flag of files.
The directories with linked files may be writable by others, such as the owners of the files,
who could try to make it change other files. Therefore:

- It only handles files below the *prefixes* in `/etc/postgresql-common/pg_datalinker.prefix`
  (see [Configuration](configuration.md)). Use prefixes for directories meant for linked files only,
  not for whole home directories or system directories.
- It never follows a symbolic link below a prefix, also not one put in place while it works:
  each path is resolved once, and then the open file, or the name in the checked directory, is used.
- It only handles regular files and directories.
- It does not restore setuid, setgid and sticky bits when it restores permissions, so that a
  database superuser cannot use it to make setuid files. Linking such a file shows a warning.
- It restores owners by user and group *name*, not by numeric id.
- Without protected hard links (`fs.protected_hardlinks` is not 1), anyone can make a hard link
  to a file of someone else, such as `/etc/shadow`, in their own directory, and link it. The datalinker
  warns about this at startup, and then does not link files with other hard links (HARDLINK).
  Make sure hard links are protected:

      % sysctl fs.protected_hardlinks
      fs.protected_hardlinks = 1

See [pg_datalinker](pg_datalinker.md) for details.

File access with tokens
-----------------------

The [Datalink File Filter](dlff.md) programs authorize each access with `datalink.dl_authorize()`:

- `pg_dlfuse` (the file system mounted on `/dlfs`) is started by root and runs as `postgres`. A file can only be opened
  with a valid token in its name; directories can be reached without one, to be able to reach the
  files, but they cannot be listed.
  It does not follow symbolic links, shows only regular files and directories, and only writes files
  which have no other hard links.
- `dlcat` is installed setuid and setgid `postgres`, so that it can read READ ACCESS DB files
  given a valid read token. Other files are read with the caller's own privileges.
- `dlcat` and `pg_dlfuse` ignore the caller's environment, so that the caller cannot make them
  connect to another database (with `PGHOST`, `PGSERVICEFILE` and such) which would authorize anything.
- The Apache module serves files below `/var/www/datalink`, those linked with READ ACCESS DB
  only with a valid read token.

[Datalink manual](README.md)
