use strict; use warnings; use Test::More; use FindBin; use lib "$FindBin::Bin/stubs";
use Globals qw($char $field $taskManager $npcsList $portalsList);
require "$FindBin::Bin/../instances/CapturedRoutes.pl";
require "$FindBin::Bin/../instances/ExtraInstances.pl";
require "$FindBin::Bin/../instances/SaraCapture.pl";
our $map='1@sara'; our $now=100; our @logs;
{package SaraNPCList; sub getItems {$_[0]{items}}}
{package SaraNPCManager; sub countTasksByName {0} sub add {push @{$_[0]{added}},$_[1]}}
{no warnings qw(redefine once prototype);
 *InstanceBot::InstanceManager::current_map=sub {$map};
 *InstanceBot::InstanceManager::save_state=sub {};
 *InstanceBot::InstanceLogger::log_info=sub {push @logs,$_[0]};
 *InstanceBot::InstanceLogger::log_warn=sub {push @logs,$_[0]};
 *InstanceBot::ExtraInstances::time=sub () {$now};
 *InstanceBot::EndlessSpace::defer_routes=sub {};
 *Task::TalkNPC::new=sub {my ($class,%args)=@_;bless \%args,$class};
}
$char={pos=>{x=>250,y=>155}};$field={name=>$map};
$taskManager=bless {added=>[]},'SaraNPCManager';
$npcsList=bless {items=>[]},'SaraNPCList';$portalsList=bless {items=>[]},'SaraNPCList';
my $cfg={route_debug=>1,dialog_timeout=>30};
sub state { {active=>1,phase=>'ACTIVE',capture_index=>1,sara_route_schema=>66,sara_area=>0} }
sub npc {my ($name,$x,$y,%extra)=@_;{name=>$name,pos=>{x=>$x,y=>$y},%extra}}
sub tick {InstanceBot::ExtraInstances::tick_capture($cfg,$_[0],'sara')}
my $route=$InstanceBot::CapturedRoutes::ROUTES{sara}[1];
is_deeply($route->[4],[260,156],'confirmed coordinates');is(InstanceBot::SaraCapture::dialog_bit($route->[1]),1,'stable original dialogue key');
for my $name ('Sarah Irene','A Girl#01','Desconhecido #123') {
 my $s=state();$npcsList->{items}=[npc('A Girl#01',251,155),npc($name,260,156)];tick($s);
 ok($s->{capture_task},"accept $name by coordinate");is_deeply([@{$s->{capture_task}}{qw(x y)}],[260,156],'exact location');is($s->{capture_task}{sequence},$route->[2],'dialogue sequence unchanged');is($s->{capture_index},1,'dialogue not prematurely completed');
}
for my $items ([npc('A Girl#01',259,156)],[npc('Sarah Irene',260,156,dead=>1)],[npc('Sarah Irene',260,156,disappeared=>1)],[npc('Sarah Irene',260,156),npc('Other',260,156)]) {
 my $s=state();$npcsList->{items}=$items;tick($s);ok(!$s->{capture_task},'wrong, stale or ambiguous target rejected');is($s->{capture_index},1,'checkpoint preserved');
}
my $s=state();$npcsList->{items}=[npc('Sarah Irene',260,156)];$map='jawaii';tick($s);ok(!$s->{capture_task},'not allowed outside Sara map');$map='1@sara';
$s=state();$npcsList->{items}=[];tick($s);$now+=31;tick($s);is($s->{phase},'PAUSED','timeout retains safe pause');is($s->{capture_index},1,'timeout preserves checkpoint');
$s=state();$s->{sara_dialogs}=1;tick($s);is($s->{capture_index},2,'confirmed first dialogue not repeated on resume');
$s=state();$s->{capture_index}=7;$s->{sara_area}=1;$char->{pos}={x=>98,y=>320};$npcsList->{items}=[npc('Sarah Irene',99,320)];tick($s);ok(!$s->{capture_task},'unverified later dialogue still requires name');$npcsList->{items}=[npc('Sara Irene#01',99,320)];tick($s);ok($s->{capture_task},'later dialogue retains original name selection');
done_testing();
