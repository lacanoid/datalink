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

PostgreSQL datalink file manager control program. Run it as `root`.
Give a command as its argument, as in `dlfs status`, or start `dlfs` without one to type
commands interactively (`help` lists them, `quit` or Ctrl-D leaves):

    # dlfs
    dlfs 0.26.1104 - type help for commands, quit to leave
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
        del <path>           - unregister a file system (directory)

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
(see [Configuration](configuration.md)). A typical setup:

    # dlfs bind mydb 5432
    # dlfs add /var/www/datalink/
    # dlfs start
    # dlfs enable
    # dlfs status

`start`, `stop`, `enable` and `disable` act on both services, `pg_datalinker` and `pg_dlfuse`
(with `systemctl` where there is systemd). `check` runs `pg_dlreconcile`, see [Recovery](recovery.md).
`dirs`, `files` and `usage` show the views `datalink.directory`, `datalink.linked_files`
and `datalink.usage`. `log` follows the datalinker's log, `/var/log/postgresql/pg_datalinker.log`.

Show version and system configuration
    
    # dlfs show
               server_version           | datname  | user | port | cluster_name 
    ------------------------------------+----------+------+------+--------------
     15.10 (Ubuntu 15.10-1.pgdg24.04+1) | postgres | root | 5432 | 15/main
    (1 row)

     extname  | extowner | extversion | columns | files | dirs 
    ----------+----------+------------+---------+-------+------
     datalink | root     | 0.24       |       3 |     0 |    7
    (1 row)

     pid  | cpid |  version  |         start         |         modify          | links | unlinks | errs 
    ------+------+-----------+-----------------------+-------------------------+-------+---------+------
     3215 | 3213 | 0.24.1012 | 1 day 08:55:11.893332 | 40 days 19:50:36.246282 |     3 |       4 |    0
    (1 row)

[Datalink manual](README.md)
