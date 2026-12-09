from seq import seq

# dlff.md: writing a new version through /dlfs (the dlurlpathwrite() example)
seq('dlff_write.svg', 'Writing a new version through /dlfs',
  [('sql','psql','app'),('db','PostgreSQL\n+ datalink','db'),('sh','shell','app'),('ff','pg_dlfuse\n/dlfs','ff'),('dl','pg_datalinker','dl')],
  [('m','sql','db','`begin;\n`select dlurlpathwrite(link) from t;'),
   ('note','db','a copy of fortune.txt is made:\nthe new copy, with a write token'),
   ('m','db','sql','`/dlfs/var/www/datalink/TOKEN~fortune.txt','dash'),
   ('m','sh','ff','`fortune > /dlfs/…/TOKEN~fortune.txt'),
   ('m','ff','db','write token valid, not used yet?'),
   ('m','db','ff','yes','dash'),
   ('note','ff','opens the new copy once, and takes away\nits write permissions; fortune.txt is unchanged'),
   ('m','sh','ff','write, close'),
   ('m','sql','db','`update t set link = dlnewcopy(\n`  \'/dlfs/…/TOKEN~fortune.txt\');\n`commit;'),
   ('sep','committed: the datalink refers to the new copy','db'),
   ('m','db','dl','NOTIFY','dl'),
   ('note','dl','puts the new copy in\nplace of fortune.txt'),
  ], gap=210)

# foreign_server.md
seq('foreign_server.svg', 'Reading a file on a foreign server',
  [('sql','psql (alice)','app'),('db','PostgreSQL mydb','db'),('rem','otherdb\nother.example.org','db')],
  [('m','sql','db',"`select body from datalink.curl_get(\n`  'file://otherdb/etc/issue');"),
   ('note','db','server name otherdb: a postgres_fdw\nforeign server? dblink installed?'),
   ('m','db','rem','dblink, as the role of the user mapping:\n`datalink.curl_get() for /etc/issue'),
   ('note','rem','runs with the privileges\nof that role there'),
   ('m','rem','db','body','dash'),
   ('m','db','sql','`Ubuntu 23.10 \\n \\l','dash'),
  ], gap=280)

# integrity.md: what is checked when a datalink is stored
seq('integrity_check.svg', 'What is checked when a datalink is stored',
  [('sql','psql','app'),('db','PostgreSQL\n+ datalink','db'),('web','web server','app'),('dl','pg_datalinker','dl'),('fs','file system','fs')],
  [('sep','INTEGRITY SELECTIVE','db'),
   ('m','sql','db',"`insert … dlvalue('http://www.ljudmila.org')"),
   ('m','db','web','HEAD (curl)'),
   ('m','web','db','200 OK','dash'),
   ('m','db','sql','INSERT 0 1','dash'),
   ('m','sql','db',"`insert … dlvalue('http://www.ljudmila2.org')"),
   ('m','db','web','HEAD (curl)'),
   ('m','web','db',"curl error 6: Couldn't resolve host name",'err'),
   ('m','db','sql','ERROR: referenced file does not exist','err'),
   ('sep','INTEGRITY ALL','db'),
   ('m','sql','db',"`insert … dlvalue('/var/www/datalink/a.txt')"),
   ('note','db','a regular file? not linked yet?\nprivileges on its directory? → a token,\nand a job for the datalinker (state LINK)'),
   ('m','db','sql','INSERT 0 1','dash'),
   ('m','sql','db','`commit;'),
   ('m','db','dl','NOTIFY','dl'),
   ('m','dl','fs','protects the file (as the options say)','dl'),
   ('m','dl','db','state LINKED','dl'),
  ], gap=200)

# recovery.md: RECOVERY YES, versions and restoring one
seq('recovery_versions.svg', 'RECOVERY YES: every linked version has a copy',
  [('sql','psql','app'),('db','PostgreSQL\n+ datalink','db'),('dl','pg_datalinker','dl'),('fs','/var/www/datalink/','fs')],
  [('m','sql','db',"`insert into t values (dlvalue('test3.txt','www'));\n`commit;"),
   ('m','db','dl','link, token T1','dl'),
   ('m','dl','fs','copy test3.txt as test3.txt#T1 (backup)','dl'),
   ('note','fs','test3.txt = version T1\ntest3.txt#T1 (a copy)'),
   ('m','sql','db',"`update t set link = datalink.write_text(link,'new');"),
   ('m','db','fs','new copy test3.txt#T2'),
   ('m','sql','db','`commit;'),
   ('m','db','dl','relink, token T2','dl'),
   ('m','dl','fs','hard link test3.txt#T2 as test3.txt','dl'),
   ('note','fs','test3.txt = test3.txt#T2 (same file)\ntest3.txt#T1 kept'),
   ('sep','later, with test3.txt no longer linked','app'),
   ('m','sql','db',"`insert into t values (dlvalue(\n`  '/var/www/datalink/test3.txt#T1'));\n`commit;"),
   ('m','db','dl','link, token T1','dl'),
   ('m','dl','fs','hard link test3.txt#T1 as test3.txt','dl'),
   ('note','fs','version T1 is back in place'),
  ], gap=245)

