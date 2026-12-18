package InstanceBot::InstanceLogger;
use strict;
use warnings;
use File::Path qw(make_path);
use File::Basename qw(dirname);
use Log;

our $LOG_FILE;

sub init {
    my ($root) = @_;
    $LOG_FILE = "$root/logs/InstanceBot.log";
    make_path(dirname($LOG_FILE)) unless -d dirname($LOG_FILE);
}

sub _write {
    my ($level, $message) = @_;
    $message = '' unless defined $message;
    my $stamp = scalar localtime();
    if ($LOG_FILE && open my $fh, '>>', $LOG_FILE) {
        print {$fh} "[$stamp][$level] $message\n";
        close $fh;
    }
    eval { Log::message("[InstanceBot][$level] $message\n", 'info'); };
}

sub log_info  { _write('INFO',  $_[0]); }
sub log_warn  { _write('WARN',  $_[0]); }
sub log_error { _write('ERROR', $_[0]); }
sub log_debug { _write('DEBUG', $_[0]); }

1;
