[Datalink manual](README.md)

Security
========

Database roles
--------------

Database superuser have more privileges than normal users. They can call some functions such as `datalink.curl_get()`.
Also, they bypass some permission checks done for normal users.

Normal users can read existing files if they have `SELECT` privilege on directory or the datalink is linked with `READ ACCESS DB` option.

Normal users can create new files if they have `CREATE` privilege on directory.

All users, even superusers require `DELETE` privilege on appropriate directory to be able to delete files with `ON UNLINK DELETE` option.

Linking a file with `WRITE ACCESS BLOCKED`, `TOKEN` or `ADMIN` makes the datalinker change the file
(owner, permissions, immutable flag, new versions). This requires `REFERENCES` privilege on the
directory for the *owner* of the table containing the datalink column, unless the owner is a superuser.
Otherwise anyone who can create a table could take over files of others.

`dlurlpathwrite()` requires `UPDATE` privilege on the datalink column (needed anyway to link the
new version), but no directory privilege and no `datalink_web` role: it only copies the linked file.
A write token can be used, finished or backed out (with `DLNEWCOPY()` or `DLPREVIOUSCOPY()`)
by anyone who has it.

Directory privileges
--------------------

Exploded permissions for directories are in updatable view `datalink.access`. 
Database administrator can INSERT/UPDATE/DELETE individual privileges here.

Currently supported directory privileges:
- `SELECT` - read files
- `CREATE` - create new files
- `DELETE` - delete files, this permission is required for *owner* of the table containing the ON UNLINK DELETE datalink column.
- `REFERENCES` - link files with WRITE ACCESS BLOCKED, TOKEN or ADMIN, this permission is required for *owner* of the table containing the datalink column, unless the owner is a superuser.

Granting a `DELETE` privilege to current user:

    mydb=# insert into datalink.access values ('/var/www/datalink/','delete',user);
    INSERT 0 1

Granting a `REFERENCES` privilege to role `alice`:

    mydb=# call datalink.grant('REFERENCES','/var/www/datalink/','alice');
    CALL


[Datalink manual](README.md)
