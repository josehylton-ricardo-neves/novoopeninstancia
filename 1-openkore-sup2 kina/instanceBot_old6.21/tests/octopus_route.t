use strict; use warnings; use Test::More; use FindBin; use lib "$FindBin::Bin/stubs";
use Globals qw($char $field $taskManager);
BEGIN { $INC{"AI.pm"}=1; *AI::isIdle=sub () {$main::idle}; }
require "$FindBin::Bin/../instances/ExtraInstances.pl";
require "$FindBin::Bin/../modules/InstanceManager.pl";
our ($clock,$map,$idle,$stuck,$calc)=(100,'1@cash',1,0,undef);
our (@logs,@chat); our $saves=0;
{ package OCTManager; sub countTasksByName { 0 } sub add { push @{$_[0]{added}},$_[1] } }
{ package OCTTask; sub getStatus { $_[0]{status}//0 } sub getError { $_[0]{error} } }
{ no warnings qw(redefine prototype once);
 *InstanceBot::ExtraInstances::time=sub () {$clock};
 *InstanceBot::InstanceManager::is_in_game=sub {1};
 *InstanceBot::InstanceManager::current_map=sub {$map};
 *InstanceBot::InstanceManager::save_state=sub {$saves++};
 *InstanceBot::InstanceLogger::log_info=sub {push @logs,$_[0]};
 *InstanceBot::InstanceLogger::log_warn=sub {push @logs,$_[0]};
 *InstanceBot::EndlessSpace::defer_routes=sub {delete $_[0]{route_task}};
 *InstanceBot::EndlessSpace::_send_chat=sub {push @chat,$_[0]};
 *Task::Route::new=sub {my ($class,%args)=@_; bless \%args,'OCTTask'};
 *Utils::calcPosition=sub {$calc}; $INC{'Utils.pm'}=1;
}
$field={name=>'1@cash'}; $taskManager=bless {added=>[]},'OCTManager';
my $cfg={map_name=>'1@cash',octopus_route_settle_delay=>0.7,octopus_route_retry_delay=>2,octopus_route_max_retries=>3,octopus_route_reentry_max=>1};
sub tick {InstanceBot::ExtraInstances::tick($cfg,$_[0],'polvo')}
sub set_pos {my($x,$y)=@_;$calc={x=>$x,y=>$y};$char={hp=>100,pos=>{x=>252,y=>46},pos_to=>$calc,statuses=>{}};}
sub state {return {active=>1,phase=>'ACTIVE',octopus_leg=>0,octopus_stage=>'walk',octopus_step=>0}}
my @legs=@InstanceBot::ExtraInstances::LEGS;
is_deeply([map {$_->{n}} @legs],[4,1,3,2,0],'same tentacle order');
is_deeply([map {$_->{portal}} @legs],[[210,82],[194,82],[208,100],[188,100],[198,115]],'portals preserved');
is(scalar(map {@{$_->{points}}} @legs),112,'112 captured approach anchors');
for my $l (@legs) {is(scalar @{$l->{points}},scalar @{$l->{via}},'intermediate segments align');is_deeply($l->{points}[-1],$l->{target},'target retained');}
my $s=state();set_pos(252,46);tick($s);my $t=$s->{route_task};is_deeply([$t->{x},$t->{y}],[262,39],'first anchor');is($t->{attackOnRoute},1,'combat configuration unchanged');
$t->{status}=Task::DONE();tick($s);ok(exists $s->{octopus_route_settle_at},'settle starts on task completion');is($s->{octopus_step},0,'no premature advance');set_pos(262,39);$clock+=0.5;tick($s);is($s->{octopus_step},0,'wait until settle deadline');$clock+=0.3;tick($s);is($s->{octopus_step},1,'calculated position confirms arrival despite stale origin');
# Failure on segment that has captured intermediate points.
tick($s);$t=$s->{route_task};is_deeply([$t->{x},$t->{y}],[272,34],'next anchor');$t->{status}=Task::STOPPED();$t->{error}={code=>42,message=>'path failed'};tick($s);$clock+=1;tick($s);like($s->{octopus_route_reason},qr/code=42.*path failed/,'actual route error retained');is($s->{octopus_step},1,'failure preserves anchor');
$clock+=3;$idle=0;tick($s);ok(!$s->{route_task} && !$s->{octopus_route_retries},'combat does not consume retry');$idle=1;$char->{statuses}{EFST_STOP}=1;tick($s);ok(!$s->{route_task} && !$s->{octopus_route_retries},'immobilization does not consume retry');delete $char->{statuses}{EFST_STOP};tick($s);$t=$s->{route_task};is_deeply([$t->{x},$t->{y}],[264,38],'retry uses captured intermediate');is($s->{octopus_route_retries},1,'retry counted');set_pos(264,38);$t->{status}=Task::DONE();tick($s);$clock+=1;tick($s);is($s->{octopus_step},1,'intermediate does not advance main anchor');is($s->{octopus_route_retries},1,'intermediate does not reset retry budget');tick($s);$t=$s->{route_task};is_deeply([$t->{x},$t->{y}],[267,37],'next intermediate');set_pos(267,37);$t->{status}=Task::DONE();tick($s);$clock+=1;tick($s);tick($s);$t=$s->{route_task};is_deeply([$t->{x},$t->{y}],[272,34],'then original goal');set_pos(272,34);$t->{status}=Task::DONE();tick($s);$clock+=1;tick($s);is($s->{octopus_step},2,'advance after actual goal');ok(!$s->{octopus_route_retries},'retry reset only at confirmed goal');
# Exhaustion reenters same instance, at most once per tentacle.
$s->{octopus_leg}=2;$s->{octopus_step}=4;$s->{octopus_route_retries}=3;$s->{octopus_route_retry_at}=1;set_pos(299,104);tick($s);is($s->{octopus_leg},2,'recovery preserves prior kills');is($s->{octopus_route_reentries},1,'one reentry recorded');is($chat[-1],'@go 17','recovery exits to Jawaii');ok($s->{octopus_returning},'return pending');
$map='jawaii';InstanceBot::ExtraInstances::on_map($cfg,$s,'polvo');is($s->{phase},'RECOVERY_WAIT','normal recovery handles reentry');is($s->{octopus_leg},2,'same tentacle after leaving');$map='1@cash';set_pos(199,99);$char->{pos}=$calc;InstanceBot::ExtraInstances::on_map($cfg,$s,'polvo');is($s->{octopus_step},0,'new path begins at center');is($s->{octopus_route_reentries},1,'reentry budget survives map change');
$s->{octopus_route_retry_at}=1;$s->{octopus_route_retries}=3;my $n=@chat;set_pos(199,99);tick($s);is($s->{phase},'PAUSED','second exhaustion safely pauses');is(scalar @chat,$n,'no loop of reentries');is($s->{octopus_leg},2,'pause still preserves kills');
# Confirmed tentacle death resets per-leg recovery budget, never routes alone.
$s->{phase}='ACTIVE';$s->{octopus_route_reentries}=1;InstanceBot::ExtraInstances::mark_tentacle($cfg,$s,1);is($s->{octopus_leg},3,'verified death advances leg');ok(!exists $s->{octopus_route_reentries},'new tentacle has its own budget');
done_testing();
