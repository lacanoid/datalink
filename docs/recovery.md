[Datalink manual](README.md)

Recovery
--------

When `recovery` is `NO` then point-in-time recovery is not provided.
This option does not require a datalinker.

When `recovery` is `YES` then point-in-time recovery is provided by [the datalinker](pg_datalinker.md).

Backup and recovery uses the token value as a backup identifier:

Let `base_file` be the file path for a datalink,
such as one returned by `DLURLPATHONLY()`,
for example `/var/www/datalink/test3.txt`.

Let `backup_file` be the file path for a datalink including its token,
such as one returned by `datalink.filepathwrite()`,
for example `/var/www/datalink/test3.txt#ae3cc23d-7a87-419a-b2f8-e6dc9d682d33`.

When a datalink is linked, the datalinker does the following:

1. If `base_file` exists and `backup_file` doesn't, then with RECOVERY YES `base_file` is *copied*
   to `backup_file`, with its owner, mode and times: the file is *backed up*.
   The copy is made under a temporary name, which is renamed to `backup_file` when it is
   complete, so `backup_file` is never a partial copy.

   Each time a new token is assigned (and stored) a backup is created corresponding to that token:

       % cp -a /var/www/datalink/test3.txt /var/www/datalink/test3.txt#ae3cc23d-7a87-419a-b2f8-e6dc9d682d33

   This way, one can create a new backup copy simply by saying:

       mydb=# UPDATE my_table SET link=DLNEWCOPY(link);

2. If `backup_file` exists, it is put in place of `base_file`: the file is *restored*.
   If `base_file` exists, this is done with RECOVERY YES or WRITE ACCESS ADMIN or TOKEN only,
   otherwise `base_file` stays as it is.

   This way, one can restore an old file version by assigning a datalink which includes the appropriate token:

       mydb=# INSERT INTO my_table (link) VALUES (DLVALUE('/var/www/datalink/test3.txt#ae3cc23d-7a87-419a-b2f8-e6dc9d682d33'));

   This will make file version `ae3cc23d-7a87-419a-b2f8-e6dc9d682d33` also available under the path
   without a token, `/var/www/datalink/test3.txt`, effectively restoring it.

   This is also how new versions of files, written with `datalink.write_text()`, `dlreplacecontent()`
   or `dlurlpathwrite()`, replace the linked file: they are written as `backup_file` with the new token.

   How `backup_file` is put in place depends on the `recovery` option:

   - with RECOVERY YES, `backup_file` is *hard linked* as `base_file` (a true link, not a symbolic one),
     and stays as the recovery copy of this version. Effectively:

         % ln /var/www/datalink/test3.txt#ae3cc23d-7a87-419a-b2f8-e6dc9d682d33 /var/www/datalink/test3.txt

   - with RECOVERY NO, `backup_file` is *moved* to `base_file`.

   In both cases an existing `base_file` is replaced in one step (with `rename()`),
   so it is never missing or partly written. The datalinker does not need to delete it first.

3. If neither file exists, then it is an error. This is normally checked for in advance in the SQL environment.

With RECOVERY YES, `base_file` and its recovery copy are the same file (two hard links to it).
While the file is linked with WRITE ACCESS BLOCKED, TOKEN or ADMIN, it is immutable, and so is the
recovery copy. But once it is unlinked, a change to `base_file` also changes the recovery copy
of its last version.

The datalinker does not delete backup files and recovery copies, also not when the file is
unlinked.

Backing up and copying the database
-----------------------------------

`pg_dlbackup` (as root) backs up the datalink database together with its linked files,
taken from the same snapshot, and restores both, for example on another host:

    # pg_dlbackup backup /backup/mydb-2026-12-08
    # pg_dlbackup restore /backup/mydb-2026-12-08

The backup is a directory with the database dump (`pg_dump -Fc`), the linked files with their
owners and modes (`files.tar`), and the directory privileges. With `-a`, older versions of the
linked files (`file#token`) are included as well.

The restore needs a new database (`-d` gives another name), and refuses to overwrite existing
files (`-k` keeps them). It restores the files, the database, and the protection of the files,
and then checks the result with `pg_dlreconcile`. The datalinker serves one database: if the
restored one is not it, `dlfs bind` it.

To restore a dump with `pg_restore` yourself, restore the linked files first, and run
`pg_restore` as a superuser with `datalink.restore` set, so that the restored datalinks
are accepted as they were:

    # PGOPTIONS='-c datalink.restore=on' pg_restore -d mydb mydb.dump

Restoring the database
----------------------

When the database is restored from a backup, or recovered to an earlier point in time,
without its files, the files are not restored with it. To bring them in step again:

1. Stop the datalinker before the restore: `dlfs stop`.
2. Restore the database.
3. Run `dlfs reconcile` (or `pg_dlreconcile`, as root). It compares the linked files in the
   database with the files and reports what does not match, with what to do about it:

       # dlfs reconcile
       REPLACED     /var/www/datalink/test3.txt  (another file than the one linked from my_table)
                    - the linked version is in /var/www/datalink/test3.txt#ae3cc23d-...: link it again with its token
       NOT_LINKED   /var/www/datalink/new.txt  (immutable, but not linked)
                    - link it again, or release it: chattr -i, and chown/chmod to its owner
       2 problem(s) found

   A file is usually fixed by linking it again: set the datalink to null, commit, and set it again,
   with its token (`dlvalue('path#token')`) to put back the version the database refers to.
   With ON UNLINK DELETE, set `on_unlink` to `RESTORE` first, or unlinking deletes the file.
4. Start the datalinker again: `dlfs start`.

On unlink
---------

When `on_unlink` is `NONE` then no action is taken.
This option does not require datalinker.

When `on_unlink` is `RESTORE` then original file permissions are restored.

When `on_unlink` is `DELETE` then the file is deleted by the datalinker.

Files created for recovery are not deleted.

[Datalink manual](README.md)
