[Datalink manual](README.md)

Extending datalink
==================

Datalink provides some basic infrastructure for handling files within SQL environment.
Some ways to build on it:

### Domains

Domains on datalink work like datalink columns, and can carry link control options as a type
modifier and constraints of their own:

    mydb=# create domain pdf_link as datalink check (extract('suffix' from value) = '.pdf');
    mydb=# create table reports (id int, doc pdf_link);
    mydb=# insert into reports values (1, dlvalue('http://www.example.org/report.txt'));
    ERROR:  value for domain pdf_link violates check constraint "pdf_link_check"

    mydb=# create domain bfile as datalink(2);   -- FILE LINK CONTROL INTEGRITY ALL

### Custom data

The datalink type is a variant of jsonb. Keys with one letter are used by the extension
(`a` address, `b` token, `c` comment, ...); other keys can be used for your own data,
and are kept:

    mydb=# insert into reports values (2, '{"a":"http://www.example.org/b.pdf","x":{"pages":3}}');
    mydb=# select doc::jsonb->'x'->>'pages' as pages from reports where id = 2;
     pages 
    -------
     3

![A datalink is a jsonb value](datalink_value.svg)

### URLs

Datalink uses full URLs for file addresses, so `datalink.uri_get()` and `datalink.uri_set()`
(see [Functions](functions.md)) can be used to derive related addresses,
such as thumbnails next to images.

### Defaults

Some functions have arguments with defaults, such as the time to live of read tokens
in `dlurlpath()`. One can change these with `create or replace function` to get different
default behaviours, but such changes are lost when the extension is reinstalled.

[Datalink manual](README.md)
