[Datalink manual](README.md)

Datalink File Manager
=====================

Datalink File Manager (dlfs) component. Also known as *the datalinker*.
A process, external to PostgreSQL, which manages file permissions, backup, restore, replacement and deletion of files.

It consists of two parts:
- `dlfs` command for system administrators to configure and monitor the file manager
- [`pg_datalinker`](pg_datalinker.md) daemon, which is an actual file manager program which runs in the background


dlfs
-----

PostgreSQL datalink file manager control program. Most commands need `root`; other users can use
`show`, `list`, `dirs`, `files`, `usage`, `status` and `ps` (`help` shows only these to them).
Give a command as its argument, as in `dlfs status`, or start `dlfs` without one to type
commands interactively (`help` lists them, `quit` or Ctrl-D leaves):

    # dlfs
    dlfs 0.26.1208 - type help for commands, quit to leave
    dlfs> list
    /var/www/datalink/
    dlfs> check
    All linked files are in order
    dlfs> quit

Commands:

        show                 - show version and system configuration
        bind [dbname] [port] - bind file manager to a database
        unbind               - unbind file manager from a database

        list                 - list all registered file systems (directories)
        add <path>           - register a file system (directory)
        del [-f] <path>      - unregister a file system (directory)

        dirs                 - show managed directories
        files                - show linked files
        usage                - show directory usage
        save                 - save directory settings from database to /etc
        check [-v]           - check that linked files are in step with the database

        start                - starts the file manager
        stop                 - stop the file manager
        restart              - restart file manager
        enable               - start the file manager at boot (systemctl enable)
        disable              - do not start the file manager at boot (systemctl disable)
        status               - show file manager status
        ps                   - show the file manager processes running on the system
        log                  - monitor file manager log

`bind` writes the service `pg_datalink` to `/etc/postgresql-common/pg_service.conf`, and
`add` and `del` change the prefix file `/etc/postgresql-common/pg_datalinker.prefix`
(see [Configuration](configuration.md)). If files are linked below a prefix, `del` asks before
removing it, as the datalinker will no longer handle those files; `-f` removes it without asking.
`add` refuses a directory of postgres itself (the data directory, a tablespace, or the home of
`postgres`, e.g. `/var/lib/postgresql`).

A typical setup:

    # dlfs bind mydb 5432
    # dlfs add /var/www/datalink/
    # dlfs start
    # dlfs enable
    # dlfs status

![Setting up with dlfs](dlfs_setup.svg)

`start`, `stop`, `enable` and `disable` act on both services, `pg_datalinker` and `pg_dlfuse`
(with `systemctl` where there is systemd). `check` runs `pg_dlreconcile`, see [Recovery](recovery.md).
`dirs`, `files` and `usage` show the views `datalink.directory`, `datalink.linked_files`
and `datalink.usage`. `log` follows the datalinker's log, `/var/log/postgresql/pg_datalinker.log`.

`show` shows the server, the extension and the datalinker:

    # dlfs show
                server_version             | datname | user | port | cluster_name
    ---------------------------------------+---------+------+------+--------------
     16.15 (Ubuntu 16.15-0ubuntu0.24.04.1) | mydb    | root | 5432 | 16/main

     extname  | extowner | extversion | columns | files | dirs
    ----------+----------+------------+---------+-------+------
     datalink | root     | 0.26       |       7 |     3 |    1

     pid | cpid |  version  |      start      | modify | links | unlinks | errs
    -----+------+-----------+-----------------+--------+-------+---------+------
     356 |  319 | 0.26.1208 | 00:00:00.825835 |        |     0 |       0 |    0

Commands can also be read from standard input, one per line, as in `echo status | dlfs`.

To back up a database with its linked files, use `pg_dlbackup`, see [Backup and restore](backup.md).

[Datalink manual](README.md)
