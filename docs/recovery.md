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

Restoring the database
----------------------

The datalinker keeps the files in step with the database as it goes. When the database is
restored from a backup, or recovered to an earlier point in time, the files are not restored with it:
they stay as they were when the database was lost. There is no utility to bring them in step again
(such as RECONCILE in DB2), so check them as follows.

Before restoring the database, stop the datalinker (`dlfs stop`), so that it does not act on the
restored state before you have checked it. Then, after the restore:

* Files linked after the restore point are not in `datalink.dl_linked_files`, but are still
  owned by `postgres` and immutable. Find them with `lsattr -R` (an `i` in the flags) below the prefixes.
  Link them again, or release them with `chattr -i` and `chown` (their original owners are
  recorded only in the lost part of the database).

* Files unlinked after the restore point are in `datalink.dl_linked_files`, but are no longer
  protected (or, with ON UNLINK DELETE, deleted). Unlink and link them again. With ON UNLINK DELETE,
  unlinking deletes the file, so first set `on_unlink` of the column to `RESTORE` in `datalink.columns`.

* Files replaced by a new version after the restore point have another version than the one
  the database refers to. They can be found by their address (device and inode), which is recorded
  when the file is linked:

      mydb=# select lf.path, lf.state
               from datalink.dl_linked_files lf
               left join lateral datalink.stat(lf.path) s on true
              where s.inode is null
                 or lf.address <> array[s.dev::text, s.inode::text];

  With RECOVERY YES, the version the database refers to is still there as `path#token`
  (backups and recovery copies are not deleted), and can be put back by linking the datalink with
  its token again: set the datalink to null, commit, and set it to `dlvalue('path#token')`, as
  described above (with ON UNLINK DELETE, change `on_unlink` first, as above).

Then start the datalinker again (`dlfs start`).

On unlink
---------

When `on_unlink` is `NONE` then no action is taken.
This option does not require datalinker.

When `on_unlink` is `RESTORE` then original file permissions are restored.

When `on_unlink` is `DELETE` then the file is deleted by the datalinker.

Files created for recovery are not deleted.

[Datalink manual](README.md)
