#!/bin/sh
# Start and stop a datalinker for the regression test database, for the
# test 'linker'. The database comes from the environment (PGDATABASE etc.,
# set by the test with \setenv). The datalinker needs root: if we are not
# root, or it is not installed, nothing is started and the test is skipped.
# Its log is results/pg_datalinker.log.

dir=results
pidf=$dir/pg_datalinker.pid
log=$dir/pg_datalinker.log
arc=$dir/archive.log

case "$1" in
start)
    [ "$(id -u)" = 0 ] || exit 0
    bin=$(${PG_CONFIG:-pg_config} --bindir)/pg_datalinker
    [ -x "$bin" ] || exit 0
    rm -f $log $arc
    # files of an earlier run, which may still be immutable
    chattr -R -i /var/www/datalink/installcheck/lk-* 2>/dev/null
    rm -rf /var/www/datalink/installcheck/lk-*
    "$bin" -d "$PGDATABASE" ${PGHOST:+-h "$PGHOST"} ${PGPORT:+-p "$PGPORT"} \
           -a "sh '$PWD/test/archive.sh' '$PWD/$arc' %p %b %f %r %P %d %t %x %o %%" \
           -l $log run </dev/null >/dev/null 2>&1 &
    echo $! > $pidf
    # wait (up to 10 seconds) until it is connected
    i=0
    while [ $i -lt 50 ]; do
        psql -X -At -c "select count(*) from datalink.status" 2>/dev/null | grep -q '^1$' && exit 0
        sleep 0.2; i=$((i+1))
    done
    ;;
stop)
    [ -f $pidf ] || exit 0
    kill $(cat $pidf) 2>/dev/null
    i=0
    while [ $i -lt 50 ] && kill -0 $(cat $pidf) 2>/dev/null; do
        sleep 0.2; i=$((i+1))
    done
    rm -f $pidf
    ;;
clean)
    chattr -R -i /var/www/datalink/installcheck/lk-* 2>/dev/null
    rm -rf /var/www/datalink/installcheck/lk-*
    ;;
archive)
    # what the archive command was run with, without the varying parts
    [ -f $arc ] && sed -e 's/[0-9a-f]\{8\}-[0-9a-f]\{4\}-[0-9a-f]\{4\}-[0-9a-f]\{4\}-[0-9a-f]\{12\}/xxxx/g' \
                       -e 's/^\(\([^|]*|\)\{7\}\)[0-9]*|/\1txid|/' $arc
    ;;
imm)
    # is a test file immutable (blocked)?
    a=$(lsattr -d "/var/www/datalink/installcheck/$2" 2>/dev/null | cut -d' ' -f1)
    case "$a" in '') echo "$2 missing";; *i*) echo "$2 immutable";; *) echo "$2 mutable";; esac
    ;;
errors)
    # errors the datalinker logged, without the varying parts
    [ -f $log ] && grep '^ERROR:' $log | sed -e 's/#[0-9a-f-]\{36\}/#xxxx/g' | sort | uniq -c
    ;;
esac
exit 0
