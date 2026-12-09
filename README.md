Datalink extension for PostgreSQL
=================================

This attempts to implement some of the [SQL datalink](https://wiki.postgresql.org/wiki/DATALINK) functionality on PostgreSQL. It is very much a prototype and meant for playing around to see if this can be made useful.
It implements a number of SQL/MED specified datalink behaviours.

DATALINK is special SQL type intended to store references to external files in the database.
Only references to external files are stored in the database, not the content of the files themselves.
Files are addressed with Uniform Resource Locators (URLs).

For detailed documentation see [Datalink manual](docs/README.md).
For a short tour, see [Getting started](docs/primer.md).

The standard states: "The purpose of datalinks is to provide a mechanism to synchronize the integrity control, recovery, and access control of the files and the SQL-data associated with them. "

Currently, it implements the following:
- SQL/MED [DATALINK type](docs/type.md), currently defined as a base type (a variant of jsonb)
- SQL/MED DATALINK constructors [DLVALUE](docs/functions.md#user-content-dlvalue-address-text---link_type-text---comment-text-----datalink), [DLPREVIOUSCOPY](docs/functions.md#user-content-dlpreviouscopy-datalink---has_token-integer----datalink) and [DLNEWCOPY](docs/functions.md#user-content-dlnewcopy-datalink---has_token-integer----datalink)
- SQL/MED functions [DLURLCOMPLETE](docs/functions.md#user-content-dlurlcomplete-datalink---time_to_live-interval----text), [DLURLCOMPLETEONLY](docs/functions.md#user-content-dlurlcompleteonly-datalink---text)
- SQL/MED functions [DLURLPATH](docs/functions.md#user-content-dlurlpath-datalink---time_to_live-interval----text), [DLURLPATHONLY](docs/functions.md#user-content-dlurlpathonly-datalink---text)
- SQL/MED functions [DLURLSCHEME](docs/functions.md#user-content-dlurlscheme-datalink---text), [DLURLSERVER](docs/functions.md#user-content-dlurlserver-datalink---text)
- [DLURLPATHWRITE](docs/functions.md#user-content-dlurlpathwrite-datalink---time_to_live-interval----text) function
- [DLREPLACECONTENT](docs/functions.md#user-content-dlreplacecontent-target-datalink-source-datalink---datalink) function, can be used to copy and download files
- [DLLINKTYPE](docs/functions.md#user-content-dllinktype-datalink---text) function
- [DLCOMMENT](docs/functions.md#user-content-dlcomment-datalink---text) function
- Setting of [*link control options*](https://wiki.postgresql.org/wiki/DATALINK#Datalink_attributes_per_SQL_spec) (LCOs) with [`UPDATE DATALINK.COLUMNS`](docs/type.md) or by using type modifier (i.e. `datalink(52)`)
- Event and other triggers to make all of this 'just work'
- Token generator (uses uuid-ossp)
- LCO: [NO LINK CONTROL](docs/type.md#user-content-lco0-no-link-control) - only check for valid URLs and normalize them
- LCO: FILE LINK CONTROL [INTEGRITY SELECTIVE](docs/type.md#user-content-lcoxx1-integrity-selective) - check if file exists with CURL HEAD, this also works for web
- LCO: FILE LINK CONTROL [INTEGRITY ALL](docs/type.md#user-content-lcoxx2-integrity-all) - keep track of linked files in `datalink.dl_linked_files` table
- Simple file manager ([datalinker](docs/pg_datalinker.md)) to provide other LCOs, see below
- Simple file filter ([FUSE filesystem](docs/dlff.md)) to authenticate READ ACCESS DB datalinks

With datalinker:
- LCO: [READ ACCESS DB](docs/type.md#user-content-lcox5x-read-access-db) - make file owned by database (chown, chmod)
- LCO: [WRITE ACCESS BLOCKED](docs/type.md#user-content-lcox1x-write-access-blocked) - make file immutable (chattr +i on extfs), forbid datalink column updates
- LCO: [WRITE ACCESS ADMIN](docs/type.md#user-content-lcox7x-write-access-admin) - make file immutable, allow datalink column updates
- LCO: [WRITE ACCESS TOKEN](docs/type.md#user-content-lcox6x-write-access-token) - make file immutable, allow column updates only with matching write token
- LCO: [RECOVERY YES](docs/type.md#user-content-lco1xx3xx-recovery-yes) - backup and restore of linked file contents, point in time recovery
- LCO: ON UNLINK RESTORE - restore file permissions upon unlink
- LCO: [ON UNLINK DELETE](docs/type.md#user-content-lco2xx3xx-on-unlink-delete) - delete file when no longer referenced

Missing features:
- SQL/MED function DLURLCOMPLETEWRITE

Extra features not in SQL standard:
- [URI handling functions](docs/functions.md#user-content-uri-manipulation) `uri_get()` and `uri_set()`, uses [pguri](https://github.com/lacanoid/pguri)
- PlPerlu interface [`curl_get()`](docs/functions.md#user-content-web-access) to [curl](https://curl.se/) via [WWW::Curl](https://metacpan.org/pod/WWW::Curl)
- Functions for [transactional file reading and writing](docs/functions.md#user-content-reading-files) by [normal (non superuser) users](docs/security.md)
- [Directory and role based permission management](docs/configuration.md) for file system access control
- [Directory to URL mapping](docs/dlff.md)
- [Foreign server support](docs/foreign_server.md) for file:// URLs (for files on other postgres_fdw foreign servers)
- [Compatibility functions](docs/functions.md#user-content-incompatibility-functions) from other databases

This extension uses a number of advanced Postgres features for implementation,
including custom types, transactions, jsonb, triggers, updatable views, uuids, listen/notify, file_fdw, plperlu, dblink, advisory locks...
Postgres extension is currently fully implemented in high-level languages such as sql, plpgsql and plperlu.
C is used for the implementation of FUSE Datalink File Filter.
However it requires [pguri](https://github.com/lacanoid/pguri) extension for URL processing and [curl](https://curl.se/) for
integrity checking. All these together provide a powerful file and web framework within SQL environment.

Installation
------------

You will need to have 
[WWW::Curl](http://search.cpan.org/~szbalint/WWW-Curl-4.17/lib/WWW/Curl.pm#WWW::Curl::Easy) 
Perl package installed, as it is used by the extension.
On Debian, you will need to install `libwww-curl-perl` and also `libdbd-pg-perl` and `libconfig-tiny-perl` packages.

    apt install libwww-curl-perl libdbd-pg-perl libconfig-tiny-perl libpq-dev libfuse3-dev liburiparser-dev rsync

Also required is [pguri](https://github.com/lacanoid/pguri) extension, which must
be installed separately. It is configured as a github submodule, so you can get it by:

    git submodule init
    git submodule update

To build and install this module:

    make
    make install
    make install installcheck

The test `network` needs network access (DNS and the web); without it, it fails.
The test `linker` starts a datalinker of its own for the test database (`test/linker.sh`), which
needs root: run as another user, it is skipped. Errors the datalinker logs show up in its output,
and its log is `results/pg_datalinker.log`.

Or selecting a specific PostgreSQL installation:

    make PG_CONFIG=/some/where/bin/pg_config
    make PG_CONFIG=/some/where/bin/pg_config install

Besides the extension, `make install` installs these programs:

| Program          | Purpose                                                              |
|------------------|----------------------------------------------------------------------|
| [`dlfs`](docs/dlfs.md) | control program for administrators (start here)                      |
| [`pg_datalinker`](docs/pg_datalinker.md) | the datalinker, a daemon which changes the linked files               |
| [`pg_dlfuse`](docs/dlff.md) | the file system `/dlfs`, which gives access to files with tokens      |
| [`dlcat`](docs/dlff.md#user-content-dlcat) | reads a file with a token, where `/dlfs` cannot be used               |
| [`pg_dlreconcile`](docs/recovery.md) | checks that linked files are in step with the database (`dlfs check`) |
| [`pg_dlbackup`](docs/backup.md) | backs up and restores a database together with its linked files       |

It also installs the systemd services `pg_datalinker` and `pg_dlfuse`, the prefix file
`/etc/postgresql-common/pg_datalinker.prefix` and an Apache configuration `datalink.conf`
(the last two only if not there yet). See [Getting started](docs/primer.md) for setting them up.

And finally inside the database:

    CREATE EXTENSION datalink;

This requires superuser privileges.

Using
-----

This extension lives mostly in the `datalink` schema.
SQL/MED standard compliant functions are installed in `pg_catalog` schema, 
so they are accessible regardless of the search_path.

Event trigger `datalink_event_trigger` is installed. 
It takes care of adding and removing datalink triggers on tables, which contain datalink columns.
Datalink triggers take care of referencing and dereferencing datalinks as values are assigned to datalink columns.

DATALINK type
=============

A special type DATALINK is provided. 
It behaves like SQL/MED DATALINK type.
When creating table columns of this type, 
datalink triggers are automatically installed on the table.

    create table sample_datalinks (
           id serial,
           url text,
           link datalink
    );

    insert into sample_datalinks (link)
           values (dlvalue('http://www.debian.org'));

    select dlurlcomplete(link)
      from sample_datalinks;


SQL/MED syntax to set link control options for a column is not supported,
but you can use normal SQL UPDATE on table DATALINK.COLUMNS
to set them instead.

    update datalink.columns
       set integrity='ALL',
           read_access='DB', write_access='BLOCKED',
           recovery='YES', on_unlink='RESTORE'
     where table_name='sample_datalinks' and column_name='link';

Options can be changed also when the column already contains data: where a change concerns the files,
they are relinked with the new options, see [Changing options of a column with values](docs/type.md#user-content-changing-options-of-a-column-with-values).

For further examples see [Datalink manual](docs/README.md).
            
DATALINK functions
==================

All functions are described in [Functions](docs/functions.md).

Constructors for values of type datalink:

- [`DLVALUE(url[,link_type][,comment]) → datalink`](docs/functions.md#user-content-dlvalue-address-text---link_type-text---comment-text-----datalink) (for INSERT)
- [`DLNEWCOPY(datalink,tokenp) → datalink`](docs/functions.md#user-content-dlnewcopy-datalink---has_token-integer----datalink) (for UPDATE)
- [`DLPREVIOUSCOPY(datalink,tokenp) → datalink`](docs/functions.md#user-content-dlpreviouscopy-datalink---has_token-integer----datalink) (for UPDATE)
- [`DLREPLACECONTENT(datalink,datalink) → datalink`](docs/functions.md#user-content-dlreplacecontent-target-datalink-source-datalink---datalink) (for INSERT and UPDATE)

Functions for extracting information from datalink type:

- [`DLURLCOMPLETE(datalink) → url`](docs/functions.md#user-content-dlurlcomplete-datalink---time_to_live-interval----text)
- [`DLURLCOMPLETEONLY(datalink) → url`](docs/functions.md#user-content-dlurlcompleteonly-datalink---text)
- [`DLURLPATH(datalink) → path`](docs/functions.md#user-content-dlurlpath-datalink---time_to_live-interval----text)
- [`DLURLPATHONLY(datalink) → path`](docs/functions.md#user-content-dlurlpathonly-datalink---text)
- [`DLURLPATHWRITE(datalink) → path`](docs/functions.md#user-content-dlurlpathwrite-datalink---time_to_live-interval----text)
- [`DLURLSERVER(datalink) → text`](docs/functions.md#user-content-dlurlserver-datalink---text)
- [`DLURLSCHEME(datalink) → text`](docs/functions.md#user-content-dlurlscheme-datalink---text)
- [`DLCOMMENT(datalink) → text`](docs/functions.md#user-content-dlcomment-datalink---text)
- [`DLLINKTYPE(datalink) → text`](docs/functions.md#user-content-dllinktype-datalink---text)

See also
--------
- [Datalink manual](docs/README.md)
- [Slides on design](docs/datalink.pdf) of datalink for Postgres (old)
- [Tests contain some examples](test/sql)
- https://wiki.postgresql.org/wiki/DATALINK
- [SQL/MED standard](http://www.wiscorp.com/sql20nn.zip)
- [darold/datalink](https://github.com/darold/datalink) - another implementation of datalink for Postgres by Gilles Darold, 
  check out especially [his presentation](https://github.com/darold/datalink/blob/master/SQL-MED-DATALINK-PgConfAsia2019.pdf).
- [IBM Redbook™ about Datalinks](https://www.redbooks.ibm.com/abstracts/sg246280.html)
- [PostgreSQL patch for URL datatype](https://commitfest.postgresql.org/patch/5432/)
  
