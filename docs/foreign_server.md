[Datalink manual](README.md)

Foreign servers
===============

For URLs of scheme `file` with a server name, as in `file://otherdb/etc/issue`, the server name is
taken to be the name of a `postgres_fdw` foreign server. If one is found and the extension `dblink`
is installed, the request is passed on to the foreign server, where the datalink extension needs
to be installed as well.

    mydb=# create extension postgres_fdw;
    CREATE EXTENSION
    mydb=# create extension dblink;
    CREATE EXTENSION
    mydb=# create server otherdb foreign data wrapper postgres_fdw options (host 'other.example.org', dbname 'mydb');
    CREATE SERVER
    mydb=# create user mapping for current_role server otherdb options (user 'alice');
    CREATE USER MAPPING
    mydb=# select body from datalink.curl_get('file://otherdb/etc/issue');
             body        
     --------------------
      Ubuntu 23.10 \n \l

    (1 row)

![Reading a file on a foreign server](foreign_server.svg)

What works this way is what goes through `datalink.curl_get()`: reading files with it,
checking that files exist (INTEGRITY SELECTIVE), and using such a file as the source of
`dlreplacecontent()`. Other functions, such as `datalink.read_text()`, `datalink.stat()`
and linking with INTEGRITY ALL, work only with local files.

On the foreign server the request runs as the role of the user mapping, with its privileges.

[Datalink manual](README.md)
