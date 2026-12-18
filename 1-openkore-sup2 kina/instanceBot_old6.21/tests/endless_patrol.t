use strict; use warnings; use Test::More; use FindBin; use lib "$FindBin::Bin/stubs";
use Globals qw($char $field $taskManager $monstersList %config);
require "$FindBin::Bin/../instances/EndlessSpace.pl";
our ($clock,$idle,$attacking,$mode)=(100,1,0,2);
our (@logs,@attacks);
{ package EPList; sub getItems { $_[0]{items} }
  package EPChar; sub attack {push @main::attacks,$_[1];$main::attacking=1;return 1}
  package EPRoute; sub getStatus { $_[0]{status} } sub stop {$_[0]{status}=3;$_[0]{stops}++} sub getError {undef}
  package EPManager; sub countTasksByName {$_[1] eq 'Route' ? scalar(@{$_[0]{routes}}) : ($_[0]{$_[1]}||0)} sub add {push @{$_[0]{routes}},$_[1]}
  package EPField; sub isWalkable {1}
}
{no warnings qw(redefine prototype once);
 *AI::AUTO=sub(){2};*AI::state=sub{$mode};*AI::inQueue=sub{$attacking};*AI::isIdle=sub{$idle};
 *InstanceBot::EndlessSpace::time=sub(){$clock};
 *InstanceBot::InstanceLogger::log_info=sub {push @logs,$_[0]};*InstanceBot::InstanceLogger::log_warn=sub {push @logs,$_[0]};
 *InstanceBot::InstanceManager::save_state=sub {};
 *Task::Route::new=sub {my ($class,%a)=@_;bless {%a,status=>1},'EPRoute'};
 *Misc::checkMonsterCleanness=sub {$_[0] ne 'other-owner'};
 *Misc::mon_control=sub {{attack_auto=>($_[0] eq 'ignored' ? -1 : 1)}};
 *Misc::getBestTarget=sub {$_[0][0]};
 *Plugins::callHook=sub {$_[1]{return}=0 if $_[1]{monster}{name} eq 'hook-veto'};
}
my $cfg={room_patrol=>1,room_patrol_attack_visible=>1,room_patrol_attack_retry_delay=>3,room_patrol_half_width=>24};
$config{attackAuto}=2;$field=bless {},'EPField';$char=bless {pos_to=>{x=>198,y=>145}},'EPChar';
$taskManager=bless {routes=>[]},'EPManager';$monstersList=bless {items=>[]},'EPList';
my $s={current_room=>'198,137',patrol_points=>[[198,153],[206,153]],patrol_index=>0};
sub tick {$clock+=0.3;InstanceBot::EndlessSpace::_patrol($cfg,$s)}
sub mob {my($id,$name,$x,$y,%a)=@_;return {ID=>$id,name=>$name,nameID=>3407,pos_to=>{x=>$x,y=>$y},%a}}
tick();my $route=$s->{patrol_task};ok($route,'route started');is($route->{attackOnRoute},2,'proactive route kept');
$monstersList->{items}=[mob('wrong-floor','other',198,127),mob('dead','dead',198,146,dead=>1),mob('ignored','ignored',198,146),mob('other-owner','owned',198,146),mob('veto','hook-veto',198,146),mob('chon','Chon Chon Espacial',190,161)];
tick();is($route->{status},3,'own route stopped via stop');ok(!$s->{patrol_task},'own reference detached');is($s->{patrol_index},0,'same waypoint preserved');is(scalar @attacks,0,'does not start attack while route is registered');
tick();is(scalar @attacks,0,'waits for manager removal');$taskManager->{routes}=[];tick();is_deeply(\@attacks,['chon'],'native attack selects valid same-room target');
tick();is(scalar @attacks,1,'does not duplicate queued attack');ok(!$s->{patrol_task},'no patrol during attack');
$attacking=0;$monstersList->{items}=[mob('andre','Andre Espacial',191,165)];tick();is_deeply(\@attacks,['chon','andre'],'next visible monster before resuming patrol');
$attacking=0;$monstersList->{items}=[];tick();ok($s->{patrol_task},'route resumes');is($s->{patrol_index},0,'resumes exact pending waypoint');
$route=$s->{patrol_task};$monstersList->{items}=[mob('third','Andre',190,161)];$idle=0;tick();is($route->{status},1,'does not interfere with another AI action');$idle=1;$mode=1;tick();is($route->{status},1,'respects manual AI');$mode=2;$cfg->{room_patrol_attack_visible}=0;tick();is($route->{status},1,'config can disable fallback');$cfg->{room_patrol_attack_visible}=1;$taskManager->{TalkNPC}=1;tick();is($route->{status},1,'does not interrupt NPC interaction');delete $taskManager->{TalkNPC};tick();is($route->{status},3,'resumes detection after NPC interaction');
$taskManager->{routes}=[];$monstersList->{items}=[mob('third','Andre',190,161)];tick();is($attacks[-1],'third','attack accepted after cancellation');$attacking=0;tick();is(scalar @attacks,3,'per-target retry delay prevents immediate loop');
done_testing();
