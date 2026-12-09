Version 0.26
------------
- `CREATE TABLE AS` and `SELECT INTO` are refused when they would copy datalinks with INTEGRITY ALL, which would not be linked
- a role named in `datalink.directory` (owner, grantee or grantor) cannot be dropped; `DROP OWNED BY` removes it from there
- a file unlinked and linked again before the datalinker got to it, into a column with other link control options (also in the same update), is relinked with the new options, instead of failing with "external file already linked"
- `modlco()` (`update datalink.columns`) makes any change of link control options with values present: changes which concern the files (READ ACCESS, WRITE ACCESS FS to other or back, RECOVERY NO to YES, ON UNLINK to DELETE) relink them with the new options and all their checks (e.g. DELETE privilege); before, some were refused, and ON UNLINK DELETE had no effect. Other changes only update the database, as before
- datalinker: a link whose options were changed meanwhile is retried with the new options
- docs: what waits for the datalinker, in [Transactions](docs/transactions.md)
- datalinker: a relink of the same version with other options does not take its recovery copy for a new version, nor archives it again
- fix: `modlco()` failed with "type of parameter does not match" for a domain over datalink, after another datalink column was changed in the same session
- datalinker: archive command (`archive_command`, `-a`) copies each new version of a file with RECOVERY YES elsewhere, with placeholders `%p %b %f %r %P %d %t %x %o`; `test/archive.sh` logs them for the `linker` test
- `datalink.dl_path_token()`: the tokens in a path, used where paths with tokens were matched with regular expressions
- `write()`, `write_text()` and such refuse file names like paths with a token (`TOKEN~name`)
- datalinker waits for notifications on its connection's socket when idle, so `datalink.commit()` returns in milliseconds instead of a quarter of a second
- putting an earlier version back in place (`datalink.revision(link,-1)`) needs RECOVERY YES, and works with WRITE ACCESS TOKEN (without a write token) as well as ADMIN; replacing a file does not need RECOVERY YES
- `datalink.revisions()`: rev 0 is the current version (while linked), -1 the previous one...; new copies being written and other files are not listed. `datalink.revision()` raises an error for a revision which does not exist
- test `linker` runs with a datalinker of its own (as root), and tests linking, unlinking, purging, versions and races
- datalinker options `-d`, `-h`, `-p`, `-U` work, and one datalinker per database can run
- fix: linking a symbolic link failed with "RAISE statement option cannot be null"
- a symbolic link in the path of a file is refused when linking, in SQL already
- `datalink.stat()` returns fractions of a second, so `revisions()` orders versions written within a second correctly
- datalinker never touches files in the directories of postgres (data directory, `pg_wal`, tablespaces, home of `postgres`); linking them fails in SQL already (HW007), and `dlfs add` refuses them as prefixes
- datalinker option `$opt_O` is now `owner_unlink` in `%config`; new option `owner_create` gives a committed permanent file created from the database to the OS user of the role which created it; never to root
- fix: files made with `write_text()`, `dlreplacecontent()` and such, and linked in the same transaction, were purged after commit
- datalinker never purges a file that is linked
- much improved `uri_get/set` routines with more options and `extract`
- `pg_dlfuse` now works for simple writes
- `dlurlpathwrite` now generates anonymous temporary write access tokens
- add tilde ~ to allowable token~filename separators
- use tilde ~ as a default token~filename separator. So file paths no longer need quotes in shell.
- role `datalink_web` which is granted execute permission on curl functions
- remove (for now) web access control tables and functions
- added `pg_catalog.text(datalink)` function to return datalink content as text
- added `pg_catalog.bytea(datalink)` function to return datalink content as bytea
- added `pg_catalog.xml(datalink)` function to return datalink content as XML
- added `pg_catalog.jsonb(datalink)` functions to return datalink content as JSONB
- teach `datalink.dl_authorize()` to authorize paths created with `DLURLPATHWRITE()`
- added `expires` field to `datalink.dl_new_files`
- added `datalink.pg_vacuum()` procedure to expire old items which datalinker calls often
- added `datalink.require_datalinker()` function
- add `uri_set(datalink)` function which returns datalink
- `dlurlpath` and `dlurlcomplete` changed to specify interval instead of integer
- rename `datalink.dl_new_files.op` to `kind`
- function `set_online` changed to procedure
- `dl_authorize now` returns correct path for DLURLPATHWRITE paths
- `pg_dlfuse` move from libfuse to libfuse3
- `pg_dlfuse` now better manages database connection
- `pg_dlfuse` set `postgres` effective user
- `dlfs` command improvements - integrated dlff start/stop/status
- datalinker is now more often required, bypass with SET datalink.relax = 'm'
- datalinker logs autoflush, relinking imrpovements, internal chmod
- datalinker better transaction handling
- datalinker does not restore SUID sticky bits. This is to prevent db superuser from compromising the system by making SUID files.
- `datalink.modlco()` improvements
- bunch of bugfixes suggested by claude
- `pg_dlfuse` refuses read-only opens with `O_TRUNC`, so a read token cannot be used to truncate a file
- `dl_authorize()` no longer accepts expired read tokens from `datalink.insight`, even before `dl_vacuum()` removes them
- datalinker marks jobs without a token as ERROR instead of retrying them forever
- `datalink.commit()` now waits for a full datalinker round which started after the commit, so it no longer returns before the changes are applied
- `datalink.commit()` raises an exception if the datalinker stopped (or was restarted) while it was waiting
- linking a file with setuid, setgid or sticky bits shows a warning, as the datalinker does not restore them
- `pg_dlfuse` authorizes writes in a transaction which is committed only once the file is open, so a failed open no longer uses up a write token
- datalinker `log_fatal` prints its data with a newline, to STDERR
- datalinker restores file owners by name only, and logs an error when a saved user or group name no longer exists. Owners with no name are no longer recorded as "group" (a `file_stat()` bug), and "user:" no longer means the user's login group with `chown(1)`
- datalinker purges DLURLPATHWRITE files with TTL 0 once their transaction has committed (also ones opened for writing), and leaves the files of a transaction alone until its link jobs are done
- datalinker gives READ ACCESS DB directories mode 0550 (new setting dir_mode), so they stay searchable
- `modlco()` can change a column with values from INTEGRITY NONE to SELECTIVE, checking that all referenced files exist
- `curl_perform()` also allows `ftp:` and `sftp:` URLs (no redirects). SFTP host keys are checked against `datalink.curl_ssh_known_hosts`, by default `~/.ssh/known_hosts` of the server's OS user
- `curl_perform()` also allows `ftps:` URLs
- datalinker checks the prefix file: lines which are not usable prefixes (relative, /, //, . or .., white space, control characters, % or *) are reported and ignored, # starts a comment
- datalinker masks tokens in its log output (all but the first 4 hex digits), also in output of commands it runs and in warnings; debug output (-t) is not masked
- datalinker resolves each path once, without following any symlink below the prefix (also if one is put in place while it works), and then acts on the open file (`fchown`, `fchmod`, the immutable flag with an ioctl instead of `chattr`) or on the name in the checked directory (`unlink`, `rename`, `link` instead of `rm`, `mv`, `ln`). Option -I no longer has an effect
- datalinker puts new copies in place with `rename()` (RECOVERY NO), or with `link()` to a temporary name and `rename()` (RECOVERY YES), so the file is replaced in one step
- with RECOVERY YES, the new copy stays as the recovery copy of the linked file: a second hard link, immutable together with it. The purge now keeps it, and any other immutable (linked) file, logging KEEP with -v, instead of trying to delete it and logging an error
- datalinker option -v (verbose) is now off by default. Without it, only links, unlinks, purges, warnings and errors are logged; -v also logs each step (SYS, CHOWN, CHMOD, CHATTR, DELETE, KEEP...) and stack traces
- datalinker keeps its options when it restarts after a fatal error
- datalinker warns at startup when hard links are not protected (`fs.protected_hardlinks` is not 1). Then a file, or its new copy, with hard links other than each other is not linked (error HARDLINK), as it could be a hard link to a file of someone else, e.g. `/etc/shadow`
- `pg_dlfuse` only writes files which have no other hard links, and truncates (O_TRUNC) only after that check. It opens files with O_NONBLOCK, and only shows regular files and directories, so that a fifo cannot block it. It warns at startup when hard links are not protected
- `pg_dlfuse.service` no longer repeats the `-f -o allow_other` options which `pg_dlfuse` always sets itself
- linking a file with WRITE ACCESS BLOCKED, TOKEN or ADMIN (when the datalinker changes the file) requires the `REFERENCES` privilege on its directory in `datalink.access` for the owner of the table, unless the owner is a superuser (error HW008)
- `dlurlpathwrite()` prevents lost updates: it fails if the datalink is not the current one of the linked file (HW309), or if another write of the file is in progress: a write token from a transaction in progress, one not used yet which has not expired, or one in use (HW308)
- a write token with a time to live must be used (opened for write) before it expires; once in use, it stays valid until `DLNEWCOPY()` or `DLPREVIOUSCOPY()`. `DLNEWCOPY()` and `DLPREVIOUSCOPY()` refuse an unused expired write token
- datalinker restart safety: before it changes a file to be linked, it stores the original owner and mode in `info` and commits, so that after an interruption the next attempt (RETRY) restores them first instead of recording the changed ones as the original ones; unlinking a file whose link was interrupted restores them too. A new copy already put in place (RECOVERY YES) is recognized
- datalinker makes backups from the open file, under a new temporary name (`O_EXCL`) which is renamed when complete, so a backup is never a partial copy, and a symlink cannot be put in its place (directories are still copied with `cp -a`)
- `dlurlpathwrite()` is SECURITY DEFINER: it needs neither the `datalink_web` role nor CREATE on the directory, but UPDATE privilege on the datalink column. It only works with linked files, and copies the linked file by its checked path
- `DLNEWCOPY()` and `DLPREVIOUSCOPY()` with a write token work for normal users (`dl_file_done()` is SECURITY DEFINER)
- `has_file_privilege()` and `has_web_privilege()` check whether the given role is a superuser, not the session
- `dlcat` (setuid postgres) reads files without a read token with the caller's own privileges. Before, any local user could read any file readable by postgres with it, such as the database files
- `dlcat` and `pg_dlfuse` (both installed setuid postgres) start from an empty environment. Before, a local user could make them connect to a database of their own (`PGHOST`, `PGSERVICEFILE`, ...) whose `dl_authorize()` allows any path, and so read any file readable by postgres
- `dlfs save` writes `/etc/postgresql-common/dl_directory` itself, no longer through `/tmp`, where another user could have changed the directory privileges it holds
- `pg_dlfuse` is no longer installed setuid postgres: it is started by root and switches to postgres itself
- `datalink.directory` shows each prefix also when directories below it have entries. Before, such a prefix was missing, so privileges could not be granted on it and files directly in it had no directory
- temporary tables cannot have datalink columns with INTEGRITY ALL: their files stayed linked (and immutable) after the table was gone
- `pg_dlreconcile` checks that linked files are in step with the database, for after a restore of the database (reports only)
- `pg_dlbackup` backs up a datalink database with its linked files (from one snapshot, files with rsync, incremental with `-l`), and restores them
- restore mode for `pg_restore`: with `datalink.restore = on` (superusers), datalinks which the restored `dl_linked_files` says are linked from their column are accepted as they were
- `dlfs check` runs `pg_dlreconcile`; `dlfs` without a command reads commands interactively
- `dlfs enable` and `dlfs disable` enable and disable the services with systemctl
- removed `datalink.set_online()` and `dl_linked_files.online`, replaced by the restore mode. While files were offline, a datalink to one was accepted from any table and column, with the file's token
- removed the unused `wget()` from the datalinker (now in `extras/wget.pl`), and its option `-I`, which had no effect
- fixed the typo in the hint "It is suggested that pg_datalinker is running"
- fixed: a new version finished with `DLNEWCOPY()` in another transaction than the one which called `dlurlpathwrite()` could be purged by the datalinker before it was put in place, losing the new version. `dl_file_done()` now gives the new copy to the transaction which links it
- the datalinker records the address (`{dev,inode}`) of a file as it is after linking, in `address` and `info.addr` (before, `info.addr` was that of the file replaced by a new version)
- `pg_dlfuse` refuses to open a linked file which is not the one which was linked (its `{dev,inode}` differs from `address`)
- `dlurlpathwrite()` with WRITE ACCESS TOKEN: several writes of a file can be in progress, the first to update the datalink wins (the others fail, HW004, as their old token is not the current one). With WRITE ACCESS ADMIN, which allows any update, only one write can be in progress (HW308), as before
- backing out a write token with `DLPREVIOUSCOPY()` works with WRITE ACCESS TOKEN (the old token was missing), and only while the datalink is current
- the unlinks of `TRUNCATE`, `modlco()` and dropped tables and columns are done in path order
- masked tokens in the datalinker's log show the first 4 hex digits followed by `...`
- the datalinker logs each purged and kept file only with `-v`, and otherwise how many files it purged and kept (`PURGE`)
- the datalinker stops gracefully on SIGTERM, SIGINT and SIGQUIT: it finishes the job at hand, releases its locks, logs `END` and exits
- a file opened for writing through `/dlfs` must be closed again before its new version is linked (HW310); `pg_dlfuse` records closing with `datalink.dl_file_closed()` (in `dl_new_files.ops`, not executable by public). `updates_in_progress` shows such files as `WRITTEN`
- `dlfs`: other users than root see and can use only the commands which do not need root; `del` asks before removing a prefix with linked files below it (`-f` does not ask)
- the tests which need network access are in the new test `network`
- directories can no longer be linked (INTEGRITY ALL), only referenced with INTEGRITY SELECTIVE: `dl_file_link()` and the datalinker refuse them. The datalinker's `dir_mode` and its copying of directories (`cp -a`) are gone
- the warning about a `datalink.directory` entry not below a prefix is now `DATALINK WARNING - directory not below a prefix`
- `docs/errors.md` describes all errors and warnings
- - the datalinker's log file (`-l`) is made readable by root only (0600, owned by root); a symbolic link or a file with other hard links is refused, as `/var/log/postgresql` is writable by `postgres`
- all programs (`dlfs`, `pg_dlbackup`, `pg_dlreconcile`, `pg_dlfuse`, `dlcat`) carry the same version as `pg_datalinker`
- view `datalink.updates_in_progress` lists write tokens which are not finished (a role sees its own, superusers all), and function `datalink.cancel_update(path [, token])` cancels them, so that the datalinker deletes their new copies

Version 0.25
------------
- improved handling of `ON UNLINK DELETE` permissions wrt/ table owner
- DATALINK LINK notice shown only after file has been succesfully linked
- new files trigger, file must not already exist when inserting into dl_new_files
- `datalink.getlength(datalink)` now works for web links
- added `pg_catalog.length(datalink)` function to return length of file
- added `datalink.content_type(datalink)` function to return MIME type if available
- `datalink.dl_authorize()` now logs to new table `datalink.insight_access_log`
- insert and then delete of ON UNLINK DELETE datalinks inside one transaction now actually deletes files
- store content type and and source url in datalinks returnd by `DLREPLACECONTENT()`
- transactional file reads, now you can write and read back new file inside transaction
- replacing file contents multiple times inside transaction works now
- no more excessive printing to stderr/stdout in `curl_get()`
- added preliminary `curl_perform()` unified function, `curl_get()` and `curl_save()` are now just wrappers.
- support for `data:` URLs in `curl_perform()`
- added few additional HTTP error codes
- added preliminary FUSE filesystem `pg_dlfuse` with read support
- `pg_datalinker` improved error logging
- `pg_datalinker` faster internal chmod
- `dlfm` command renamed to `dlfs`
- added preliminary `DLURLPATHWRITE()` function from SQL standard

Version 0.24
------------
- added preliminary `curl_save()` function to download web content to a local file.
- added preliminary `dlreplacecontent()` function to replace the content of a linked file.
- `dl_directory` check constraint that dirpath is like '/%/'
- new `is_local()`, `is_valid()` as `is_http_success()` immutable functions, for use in check constraints and such
- add `read()` and `write()` functions to read and write binary files
- add `has_updated(datalink)` to check for file changes
- forbid * in file names
- new `iri()` function to convert IRIs (unicode) to URIs (escaped) 
- `dlvalue()` now supports `IRI` link type, bug fixes
- dump/restore improvements (function `datalink.set_online()`)
- added `datalink.http_response_codes` reference table 
- simplify `file:` URLs to be without host if not needed
- rename `dlurlpathwrite()` to `datalink.filepathwrite()` as it doesn't conform to the standard
- rename `dl_file_admin()` to `dl_file_new()`
- rename `dl_admin_files` to `dl_new_files`
- improve the way options are specified for `curl_get()`
- improved temporary files handling, don't delete them when linked
- added tables `datalink.dl_access_web` and `datalink.access_web` table and view 
- added preliminary `has_web_privilege()` functions
- remove function `instr()`
- improve function `substr()` to return proper substrings
- datalinks can now be domains on domains

Version 0.23
------------
- more documentation
- new `write_text()` functions
- datalinker now better split into `dlfs` (admin tool) and `pg_datalinker` (daemon)
- improved systemd support
- `dlfs` supports `bind` and `unbind` operations
- added preliminary `dlcat` shell command (in C, DLFF for DLURLPATH)
- changing link control options works for non superusers
- changing link control options works in many cases when values are present
- removed implicit from datalink to jsonb cast
- lco number assignment changes in `link_control_options` to be more logical
- some boolean args changed to integer to be more consistent
- new `commit()` procedure
- new `dl_admin_files` table to keep track of *administered* files, this is currently used to keep track of files created with `write_text()`.
- new `dl_file_admin()` function
- datalinker status improvements
- datalinker now automatically deletes temporary files and files created in aborted transactions ($opt_A)
- preliminary `revisions()` and `revision()` functions

Version 0.22
------------
- fixed utf8 decoding in `curl_get`, `read_file` and `read_lines`
- slightly changed order and assignments in link_control_options
- renamed `datalink.dl_url` to `datalink.url`
- improved support for file path to url mapping
- improved support for `READ ACCESS DB`
- functions `dlurlpath` and `dlurlcomplete` now include read access tokens when appropriate
- functions `read_text` and `read_lines` now support read access tokens
- new function `dl_authorize(file_path)` to authorize a file path
- added simple apache2 mod_perl module to authorize access (DLFF for DLURLCOMPLETE)
- new function `dl_lco(datalink)` to get LCO for a (linked) datalink
- load initial contents of `datalink.dl_directory` from file `/etc/postgresql-common/dl_directory` if it exists

Version 0.21
------------
- shortened json keys (url,token,text,old,type) -> (a,b,c,o,t)
- new view `datalink.access` with triggers to update `datalink.directory.diracl`
- new function `datalink.has_file_privilege()` to enquire about file privileges
- initial `datalink.insight` table for future read access management
- stricter checks for file paths in `dlvalue()`
- added `substr`, `instr`, `fileexists`, `filegetname` and `getlength` bfile compatibility functions
- you can specify ranges in `read_text` and `read_lines`
- check for SELECT privilege in `read_text` and `read_lines`
- check for DELETE privilege in `dl_datalink_ref`

Version 0.20
------------
- `dlurlserver()` now returns NULL for no server
- add `basename` to uri_get() and uri_set()
- added `datalink.directory` relation
- preliminary foreign server support for file: URLs in `datalink.curl_get()`
- now you can create domains on datalinks
- `datalink.read` function renamed to `datalink.read_text`
- new `datalink.read_lines` set returning function to stream text files
- `dlurlscheme()` now returns uppercase, as per SQL standard

Version 0.19
------------
- curl_get() function now includes timing, fold retcode return field into rc
- added datalink.read(datalink) function
- pg_datalinker now uses SELECT FOR UPDATE, less verbose
- raise a warning if datalinker is not running but it should
- stupid syntax error fix :-(
- tests++

Version 0.18
------------
- added missing cast in function dl_lco to make this work again with older pg versions
- bug fixes in tokens vs fragments
- install adds `/sbin/pg_datalinker` as a symlink to pg_wrapper 
- install `/etc/systemc/system/pg_datalinker.service` for systemd
- exclude trigger from tables with no link control. much faster.

Version 0.17
------------
- bug fixes to dlurlcomplete, works in more cases with and without tokens
- more work on pg_dump + pg_restore
- reduced and optimized dl_lco numbers to below 512
- added datalink.volume_usage view
- rename some curl_get output fields: result_code -> rc, now include url
- events trigger now checks for illegal lco settings
- one can update datalink.dl_columns now and it will call modlco()

Version 0.16
------------
- datalink is now a real type (based on jsonb), not a domain
- use varchar's typmod in/out functions for storing in atttypmod ; this  makes it work with pg_dump
- mark RI triggers as internal to remove them from pg_dump
- added cast from datalink to uri
- allow changing lco in datalink.dl_columns through trigger

Version 0.15
------------
- pg_datalinker improvements: logging to file
- pg_datalinker improvements: maybe change file owner to relowner when read_access=DB
- rename: dl_fsprefix to dl_prfx
- error message improvements

Version 0.14
------------
- renames: datalink.column_options is now just datalink.columns
- better error reporting when integrity checking datalinks with curl_get()
- prevent updates of datalinks with write_access BLOCKED
- forbid UPDATE on columns where write_access = BLOCKED, set to ADMIN to make them updatable
- implemented write_access = TOKEN, meaning ADMIN REQUIRING TOKEN FOR UPDATE
- made DLURLCOMPLETE and others work on urls in addition to just datalinks
- added tables datalink.dl_linked_files and datalink.sample_datalinks to pg_dump backup
- convert relative to absolute URLs: use `dlvalue(url,dlvalue(base))`
- use `uri_set` part `src` to help turn relative urls into absolute
- `dlvalue` now creates comment only datalinks

Version 0.13
------------
- added list of volumes in /etc/postgresql-common/pg_datalinker.prefix
- added datalink.dl_fsprefix foreign table to this for use inside postgres
- added datalink.is_valid_prefix() function to check for valid volumes
- file_link() now throws an error if path doesn't have a valid volume prefix
- improved datalinker, also reads volumes from /etc/postgresql-common/pg_datalinker.prefix
- datalinker prefixes can be managed with `pg_datalinker ( init, list, add, del )` command
- datalinker can now revert old files from backups when assigning datalinks with tokens
- datalinker can now unlink+link in one operation
- trim trailing / on directory names for FS datalinks for better file name uniqueness
- dlnewcopy() now stores old token in link
- dlpreviouscopy() looks for this old token first
- store curl_head response code in datalink

Version 0.12
------------
- renames: domain datalink.dl_file_path is now just datalink.file_path
- improved checks on domain datalink.file_path
- file_path domain used in args to file functions
- added datalink.dl_lco(regclass,name) function
- got rid of dl_attlco table, lco now stored in dl_lco fdw option for column
- now uses attnum instead of attname in dl_linked_files
- alter table rename column works now
- changed dl_write_access 'ADMIN TOKEN' option to 'TOKEN', meaning ADMIN REQUIRING TOKEN FOR UPDATE
- renames: dl_linked_files.regclass is now attrelid for easier join with pg_attribute
- dlvalue(null) returns null
- autodetect link type in dlvalue()
- enable use of any string as link type. These are returned by dllinktype().
- automatic file path to url encoding

Version 0.11
------------
- use of [pguri](https://github.com/petere/pguri) extension for better url handling

Version 0.7
-----------
- column datalink.column_options.reglass replaced with 'table_name' of type text
- dlurlpath() now includes token when one is present in datalink

Version 0.5
-----------
- renames: dl_link_control_options -> link_control_options, dl_chattr() -> modlco(), dl_column_options -> dl_attlco
- skip changing link control options in datalink.modlco() when options not actually changed
- removed dl_triggers view and renamed dl_sql_advice() -> dl_trigger_advice()
- improved url validity checking with uri_get()
- improved uri_get() function
- dlpreviouscopy() now looks for token embedded in url
- dlpreviouscopy() works for text arguments
- better error reporting, per SQL spec with SQLSTATE
- new tests in url.sql
- bugfixes

Version 0.4
-----------
- added updatable view datalink.column_options to set link options with UPDATE
- added simple datalinker, but you have to run it manually
- reduced verbosity
- dl_column_options and dl_chattr now use regclass instead of (schema_name,table_name)
- changed ld_lco encoding to base 10 so that the options now display nicely as decimal digits in psql
- bugfixes

Version 0.3
-----------
- renames: dl_lco -> dl_link_control_options, dl_options -> dl_lco, dl_optionsdef -> dl_column_options
- better error reporting, per SQL spec with SQLSTATE
- added dl_link_control_options table with valid options
- added implicit casts for control options
- added uri_get() and uri_set() plperlu functions for power uri handling
- added SQL/MED standard functions DLURLSERVER() and DLURLSCHEME()
- added SQL/MED standard functions DLURLPATH() and DLURLPATHONLY()
- added function DLLINKTYPE(). Returns 'FS' for local files, 'URL' otherwise.
- implemented some rudimentary linking for INTEGRITY ALL. Links are kept in table datalink.dl_linked_files.
- event trigger for DROP TABLE now unlinks linked files
- event trigger for DROP COLUMN now unlinks linked files
- trigger for TRUNCATE now unlinks linked files
- removed dependancy on extension uuid-ossp

Version 0.2
-----------
- datalink type moved to pg_catalog
- internally, datalink is now domain over jsonb
- the head parameter to curl_get actually works now

Version 0.1
-----------
- initial github version
- moved SQL/MED standard functions such as dlvalue() to pg_catalog
- removed curl_head() function. use curl_get()
