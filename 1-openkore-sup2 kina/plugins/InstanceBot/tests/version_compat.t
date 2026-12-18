use strict; use warnings; use Test::More; use FindBin; use lib "$FindBin::Bin/stubs";
use File::Temp qw(tempdir); use File::Copy qw(copy); use File::Path qw(make_path);
use Plugins; use Commands; use Log;
my $tmp=tempdir(CLEANUP=>1);
my $root="$FindBin::Bin/..";
for my $dir (qw(modules instances)) {
    make_path("$tmp/$dir");
    for my $f (glob "$root/$dir/*") { copy($f,"$tmp/$dir") or die $!; }
}
for my $f (qw(instanceBot.pl config.txt)) { copy("$root/$f","$tmp/$f") or die $!; }
my @log;
{ no warnings qw(redefine once);
 *Plugins::register=sub{}; *Plugins::addHooks=sub{1};
 *Commands::register=sub{1}; *Log::message=sub{push @log,$_[0]};
}
require "$tmp/instanceBot.pl";
is($InstanceBot::VERSION,'6.24-magma-storage','expected release');
is(InstanceBot::ExtraInstances::route_build(),$InstanceBot::VERSION,'main and route build agree');
ok(!grep(/Motor de rotas diferente/,@log),'clean startup no version warning');
my @starts;
{ no warnings qw(redefine once);
 *InstanceBot::InstanceManager::start=sub {push @starts,[$InstanceBot::InstanceManager::SELECTED,$_[1]]};
}
for my $profile (qw(sara poring magma)) {
    for my $cmd (qw(start resume join)) {
        @log=(); @starts=();
        InstanceBot::cmd_instancebot('ib',"$cmd $profile");
        is_deeply(\@starts,[[$profile,$cmd eq 'start'?'create':'resume']],"$cmd $profile reaches manager");
        ok(!grep(/Motor de rotas desatualizado/,@log),"$cmd $profile no false warning");
    }
}
{ no warnings qw(redefine once); local *InstanceBot::ExtraInstances::route_build=sub{'old'};
    @starts=(); @log=(); InstanceBot::cmd_instancebot('ib','start sara');
    is(scalar @starts,0,'genuine mismatch blocks start');
    ok(grep(/Motor de rotas desatualizado/,@log),'genuine mismatch warns');
}
done_testing();
