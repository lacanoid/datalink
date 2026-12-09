#!/bin/sh
# An archive command for testing (pg_datalinker -a): it archives nothing,
# but appends its arguments to a log, separated by |, to show what the
# placeholders were substituted with. Usage: archive.sh <log> <args>...
log=$1; shift
( IFS='|'; echo "$*" ) >> "$log"
