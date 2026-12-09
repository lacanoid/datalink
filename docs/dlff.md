[Datalink manual](README.md)

Datalink File Filter
====================

Datalink File Filter (DLFF) component authorizes access to files linked with `READ ACCESS DB` 
and/or `WRITE ACCESS ADMIN` or `TOKEN` link control options.

For `READ ACCESS DB` datalinks, SQL functions `DLURLCOMPLETE()` and `DLURLPATH()` will produce addresses with embedded *read access token*.

For `WRITE ACCESS ADMIN` or `TOKEN` datalinks, SQL function `DLURLPATHWRITE()` will produce addresses with embedded *write access token*.

These addresses are in turn used by the SQL function `datalink.dl_authorize()` to authorize access to the file. This function is then used by the various front-ends:

- the file system `pg_dlfuse`, mounted on `/dlfs`, for reading and writing files with any program.
  This is the preferred way.
- the Apache web server module, for reading files over the web.
- `dlcat`, a stopgap for reading files where `/dlfs` is not available.

Firstly, let us make some datalinks:

    mydb=> create table t ( link datalink(52) );
    NOTICE:  DATALINK DDL:TRIGGER on t
    CREATE TABLE

    mydb=> insert into t values (dlvalue('/var/www/datalink/test1.txt'));
    NOTICE:  DATALINK LINK:/var/www/datalink/test1.txt
    INSERT 0 1

Direct file system access (libc)
--------------------------------

This is implemented as a FUSE filesystem and provides read and write support.

    my_db=# select dlurlpath(link) from t;
                                  dlurlpath                             
    ----------------------------------------------------------------------
    /dlfs/var/www/datalink/738a74c2-4126-4350-947b-e9f0c0735411~test1.txt
    (1 row)

    $ cat '/dlfs/var/www/datalink/738a74c2-4126-4350-947b-e9f0c0735411~test1.txt'

The file system is `pg_dlfuse`, mounted on `/dlfs`. It mirrors the root directory: `/dlfs/var/www/datalink/`
is `/var/www/datalink/`. It runs as user `postgres`, and asks the database, with `datalink.dl_authorize()`,
for each file opened:

- a file can only be opened, or its attributes seen, with a valid token in its name. Directories can be
  reached without a token, so that the files in them can be reached, but they cannot be listed.
- only regular files and directories are shown; symbolic links are not followed.
- a linked file must be the file which was linked: if another file has been put in its place (for
  example by renaming its directory), it is refused. The datalinker records the file's device and
  inode (`address` in `datalink.dl_linked_files`) when it links it.

### Writing

Writing works with paths made by `DLURLPATHWRITE()`, which contain a *write token*
(see [`dlurlpathwrite()`](functions.md#user-content-dlurlpathwrite-datalink---time_to_live-interval----text)):

    mydb=> select dlurlpathwrite(link) from t;
                                 dlurlpathwrite
    -------------------------------------------------------------------------
     /dlfs/var/www/datalink/3841b151-332c-4933-aa8c-05c4a5e6cb4b~test1.txt

    $ /usr/games/fortune > /dlfs/var/www/datalink/3841b151-332c-4933-aa8c-05c4a5e6cb4b~test1.txt

![Writing a new version through /dlfs](dlff_write.svg)

- What is written is the new copy of the file, not the linked file, which stays unchanged until
  the new copy is linked with `DLNEWCOPY()`.
- A write token can be used to open the file for writing *once*. While it is open, the file can be
  written through that open file (also with several `write()` calls, `O_APPEND` or `O_TRUNC`).
  To write again, get a new path with `DLURLPATHWRITE()`.
- When the file is opened for writing, its write permissions are removed, so that it cannot be
  opened for writing again by other means.
- Only regular files with no other hard links are written. `O_TRUNC` is applied only after that check.
- The file must be closed again before the new copy is linked with `DLNEWCOPY()` (or backed out
  with `DLPREVIOUSCOPY()`), otherwise these fail (HW310). An open file could still be written after
  it has been linked and made immutable, as the immutable flag is only checked when a file is opened.
- A write token with a time to live must be used before it expires. Once in use, it stays valid
  until `DLNEWCOPY()` or `DLPREVIOUSCOPY()`. Unfinished write tokens are listed in
  `datalink.updates_in_progress`.

### Running pg_dlfuse

`pg_dlfuse` is started as a service, with the unit `pg_dlfuse.service`:

    % systemctl enable --now pg_dlfuse

or with `dlfs`. It is started as `root`, and then runs as `postgres`. It always runs in the
foreground with the option `allow_other`, so that all users can use it; the only argument is
the mount point, by default `/dlfs`, and `-o` options for libfuse. It connects to the database
service `pg_datalink` (see [Configuration](configuration.md)).
It warns at startup when hard links are not protected (`fs.protected_hardlinks` is not 1).

SQL file functions
------------------

Functions `datalink.read_text` and `datalink.read_lines` provide support for read access tokens.

    my_db=# select datalink.read_text('/var/www/datalink/738a74c2-4126-4350-947b-e9f0c0735411~test1.txt');

It will probably be easier still to use them with datalinks directly:

    my_db=# select datalink.read_text(link) from t;

Apache Module
-------------

Provided is Apache 2 mod_perl module `datalink.conf`, which is installed into `/etc/apache2/sites-available`.

Enable it with:

    % a2ensite datalink

This can be used with links provided by `DLURLCOMPLETE()` SQL function. 

Be sure to also set `dirurl` in `datalink.directory` to enable file-to-URL mapping to get HTTP instead of FILE URLs.

    mydb=# update datalink.directory set dirurl='http://localhost/datalink/' where dirpath='/var/www/datalink/';

You will probably want to eventually set `dirurl` to a fully qualified URL for your server.

    mydb=# select dlurlcomplete(link) from t;
                                    dlurlcomplete                                 
    ------------------------------------------------------------------------------
    http://localhost/datalink/738a74c2-4126-4350-947b-e9f0c0735411~test1.txt
    (1 row)


dlcat
-----

`dlcat` is a stopgap for systems where `pg_dlfuse` cannot be used: it only reads, and only
through itself, so other programs cannot open the files. Use `/dlfs` where possible.

It is similar to `cat` UNIX shell command, but it works with filenames with embedded read tokens.
It will print the contents of the file(s) to standard output. 
It is a SUID/SGID command (installed as `postgres:postgres`), so that it can read files linked with
READ ACCESS DB given a valid read token. Other files are read with the caller's own privileges,
just like with `cat`.

This can be used with filenames provided by `DLURLPATH()` SQL function. 

    my_db=# select dlurlpath(link) from t;
                                  dlurlpath                             
    ----------------------------------------------------------------------
    /dlfs/var/www/datalink/738a74c2-4126-4350-947b-e9f0c0735411~test1.txt
    (1 row)

    $ dlcat '/dlfs/var/www/datalink/738a74c2-4126-4350-947b-e9f0c0735411~test1.txt'


[Datalink manual](README.md)


