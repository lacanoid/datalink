\pset null _null_

SET client_min_messages = notice;
SET search_path = public,datalink;

-- test dirurl mapping
select dlvalue('http://localhost/datalink/test1.txt');
select dlvalue(datalink.uri_set((dlvalue('http://localhost/datalink/test1.txt')::jsonb->>'a')::uri,'src','index.rtf'),null,'hello');
select dlvalue('index.html',dlvalue('http://localhost/datalink/test1.txt'));
select dlvalue('',dlvalue('http://localhost/datalink/test1.txt'));
select dlvalue(null,dlvalue('http://localhost/datalink/test1.txt'));

alter table sample_urls alter url type datalink.url;

insert into sample_urls (url)
values 
  ('file://user@fs1.arch.net/file1.jpg'),
  ('file://user@file-server/a/b/c/../../fileX.jpg'),
  ('file://user@fs2.arch.net/file1.jpg#bb519e69-6bf1-4214-9b7a-4280702c6321'),
  ('file://user:pass@host/fileA.txt'),
  ('ftp://user:pass@host/fileB.txt'),
  ('sftp://user:pass@host/fileC.txt#80653c50-908b-4f74-a7ca-398a6035a2d1'),
  ('mailto:lacanoid@ljudmila.org?subject=feedback'),
  ('https://video.kulturnik.si/?qwhat=galerije&q=piran'),
  ('https://video.kulturnik.si:1234/?qwhat=galerije&q=piran'),
  ('file:///var/www/datalink/'),
  ('file:///var/www/datalink'),
  ('file:/var/www/datalink'),
  ('file://localhost/var/www/datalink'),
  ('http://http//http://@http://http://?http://#http://'),
  ('http://debian.org:80/?q=news'),
  ('https://debian.org:443/?q=news'),
  ('http://www.debian.org/'),
  ('http://www.debian.org')
;

insert into sample_urls (url) values ('data:image/gif;base64,R0lGODlhyAAiALM...DfD0QAADs=');

select url,
       uri_get(url,'scheme') as scheme,
       uri_get(url,'userinfo') as userinfo,
       uri_get(url,'host') as host,
       uri_get(url,'port') as port,
       uri_get(url,'path') as path,
       uri_get(url,'query') as query,
       uri_get(url,'fragment') as fragment,
       uri_get(url,'only') as only
  from sample_urls
;

select url,
       uri_get(url,'scheme') as scheme,
       uri_get(url,'server') as server,
       dlurlserver(dlvalue(url::text)),
       uri_get(url,'filename') as filename,
       uri_get(url,'basename') as basename,
       uri_get(url,'suffix') as ext
  from sample_urls
;

select url,
       uri_set(url,'filename','foo.bar') as set_filename,
       uri_set(url,'basename','foo.bar') as set_basename,
       uri_set(url,'suffix','json') as set_ext
  from sample_urls
;

select url,dlpreviouscopy(url::text,0) from sample_urls;

select 'foo/bar'::datalink.file_path;
select '/foo/bar'::datalink.file_path;
select '/foo/bar/..'::datalink.file_path;
select '/foo/../bar'::datalink.file_path;

select dlvalue('https://www.github.org');
select dlvalue('https://www.github.org')::uri;

\x
with d as (
 select 'file:///var/www/datalink/installcheck/test4.txt#krneki' as link
)
select link,
       dlurlcomplete(link),
       dlurlcompleteonly(link),
       dlurlpath(link),
       dlurlpathonly(link)
  from d;

with d as (
 select dlvalue('file:///var/www/datalink/installcheck/test4.txt#krneki') as link
)
select link,
       dlurlcomplete(link),
       dlurlcompleteonly(link),
       dlurlpath(link),
       dlurlpathonly(link)
  from d;

with d as (
 select 'file:///var/www/datalink/installcheck/test3.txt#11111111-2222-3333-4444-abecedabeced' as link
)
select link,
       dlurlcomplete(link),
       dlurlcompleteonly(link),
       dlurlpath(link),
       dlurlpathonly(link)
  from d;

with d as (
 select dlvalue('file:///var/www/datalink/installcheck/test3.txt#11111111-2222-3333-4444-abecedabeced') as link
)
select link,
       dlurlcomplete(link),
       dlurlcompleteonly(link),
       dlurlpath(link),
       dlurlpathonly(link)
  from d;

with d as (
 select dlpreviouscopy(dlvalue('file:///var/www/datalink/installcheck/test3.txt#11111111-2222-3333-4444-abecedabeced')) as link
)
select link,
       dlurlcomplete(link),
       dlurlcompleteonly(link),
       datalink.uri_get(link,'filename') as filename,
       datalink.uri_get(link,'basename') as basename,
       datalink.uri_get(link,'suffix') as ext
  from d;

;
\x

-- IRI

select datalink.iri('http://odž.com/hellošč?foo=barž&š=đ');
select dlvalue(datalink.iri('http://odž.com/hellošč?foo=barž&š=đ'));
select dlurlserver(dlvalue(datalink.iri('http://odž.com/hellošč?foo=barž&š=đ')));

-- 
create table u (url text);
insert into u (url)
values
  ('file:///tmp/file1.txt'),
  ('file:/tmp/file1.txt'),
  ('file://localhost/tmp/file1.txt'),
  ('file://server2/tmp/file1.txt'),
  ('http://www.ljudmila.org/robots.txt'),
  ('http://www.ljudmila.org/robots2.txt')
;

create table t (link datalink check(datalink.is_valid(link)));
insert into t select (dlvalue(url)) from u;
insert into t values ('{"a": "foo bar"}'::datalink);
select link::uri,datalink.is_local(link) from t;
drop table t;
drop table u;

select length(dlvalue('data:application/octet-stream;base64,AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8gISIjJCUmJygpKissLS4vMDEyMzQ1Njc4OTo7PD0+P0BBQkNERUZHSElKS0xNTk9QUVJTVFVWV1hZWltcXV5fYGFiY2RlZmdoaWprbG1ub3BxcnN0dXZ3eHl6e3x9fn+AgYKDhIWGh4iJiouMjY6PkJGSk5SVlpeYmZqbnJ2en6ChoqOkpaanqKmqq6ytrq+wsbKztLW2t7i5uru8vb6/wMHCw8TFxsfIycrLzM3Oz9DR0tPU1dbX2Nna29zd3t/g4eLj5OXm5+jp6uvs7e7v8PHy8/T19vf4+fr7/P3+/w=='));

-- extract() functions
select extract('dirname' from dlvalue('/tmp/file name.txt'));
select extract('basename' from dlvalue('/tmp/file name.txt'));
select extract('filename' from dlvalue('/tmp/file name.txt'));
select extract('scheme' from dlvalue('/tmp/file name.txt'));
select extract('suffix' from dlvalue('/tmp/file name.txt'));
select extract('suffix' from dlvalue('/tmp/file name'));
select extract('suffix' from dlvalue('/tmp/foo.bar/file name.txt'));


