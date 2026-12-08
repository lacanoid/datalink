#!/usr/bin/perl
#
# wget - archive web pages with wget
#
# Removed from pg_datalinker, where it was not used, and kept here as it might
# be needed later (for example to archive web pages referred to by datalinks).
# It is not complete: it needs IPC::Run (run), Time::HiRes, and a directory
# to archive into ($config{url_archive}).
#

use strict;
use warnings;
use IPC::Run qw(run);
use Time::HiRes;

our %config = (url_archive => '/var/www/datalink/archive');
our @wget = qw{wget --verbose --adjust-extension --span-hosts --convert-links --backup-converted --page-requisites};

########################################
# run wget to archive a web page and what it needs, returns time taken and response codes

sub wget {
    my ($u)=@_;
    my @c = @wget;
    push @c,$u;

    my $start_time = [Time::HiRes::gettimeofday()];

    chdir($config{url_archive});
    run [ @c ], '2>', \my $res;

    my %rc;
    while($res=~s/response\.\.\.\s*(\d+)//) {
    $rc{$1}++;
    }

    my $diff = Time::HiRes::tv_interval($start_time);

    return {'t'=>$diff, 'rc'=>\%rc };
}

1;
