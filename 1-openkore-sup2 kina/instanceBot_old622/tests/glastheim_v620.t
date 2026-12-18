use strict;use warnings;use Test::More;use FindBin;use lib "$FindBin::Bin/stubs";
use Globals qw($char $field $taskManager $npcsList $monstersList $messageSender %config %talk %ai_v);
require "$FindBin::Bin/../instances/Glastheim.pl";
require "$FindBin::Bin/../modules/InstanceRecovery.pl";
our $map='2@gl_k';our $clock=100;our $idle=1;our $current='';our $attack_id='';our @attack;our @routes;our $clicks=0;our @steps;our $deferred=0;
{ package GH620List;sub getItems {$_[0]{items}}
  package GH620Manager;sub countTasksByName {0}sub add {push @main::routes,$_[1]}
  package GH620Route;sub getStatus {0}
  package GH620Char;sub attack {push @main::attack,$_[1];1}sub args {$_[0]{dialog}}
  package GH620Dialog;sub addSteps {push @main::steps,$_[1];1}sub noMoreSteps {1}
  package GH620Sender;sub sendTalk {$main::clicks++} }
{ no warnings 'redefine';
 *InstanceBot::InstanceManager::current_map=sub{$map}; *InstanceBot::InstanceManager::is_in_game=sub{1}; *InstanceBot::InstanceManager::save_state=sub{};
 *InstanceBot::EndlessSpace::defer_routes=sub{delete $_[0]{route_task};$deferred++};
 *InstanceBot::InstanceLogger::log_info=sub{};*InstanceBot::InstanceLogger::log_warn=sub{};
 *InstanceBot::Glastheim::time=sub(){$clock};
 *AI::isIdle=sub{$idle}; *AI::is=sub{$current eq $_[0]}; *AI::args=sub{{ID=>$attack_id}}; *AI::dequeue=sub{$current='';$idle=1};
 *Task::Route::new=sub{my ($class,%args)=@_;bless \%args,'GH620Route'};
 *InstanceBot::InstanceCombat::has_nearby_monsters=sub{1};
}
sub state {+{active=>1,phase=>'ACTIVE',gh_stage=>$_[0]}}
$char=bless {hp=>100,hp_max=>100,pos=>{x=>120,y=>146},pos_to=>{x=>120,y=>146},dialog=>bless({},'GH620Dialog')},'GH620Char';
$field={};$taskManager=bless {},'GH620Manager';$monstersList=bless {items=>[]},'GH620List';$npcsList=bless {items=>[]},'GH620List';$messageSender=bless {},'GH620Sender';
%config=(attackAuto=>2,attackAuto_outOfLock=>1);
my $s=state('west_boss');
InstanceBot::Glastheim::sync_attack({},$s);
is($config{attackAuto},-1,'auto attack suppressed in boss hunt');is($config{attackAuto_outOfLock},-1,'out of lock suppressed');is($config{attackAuto_routeToLock},-1,'route context suppressed');
$monstersList->{items}=[{ID=>'mob1',name=>'Raydric Amaldiçoado'}];$current='attack';$attack_id='mob1';$idle=0;
InstanceBot::Glastheim::patrol({},$s,[[120,146],[58,43]],'Cavaleiro Desmorto');is($current,'','common attack left');
$clock+=2;InstanceBot::Glastheim::patrol({},$s,[[120,146],[58,43]],'Cavaleiro Desmorto');is($s->{gh_point},1,'nearby common monster does not prevent search');
InstanceBot::Glastheim::patrol({},$s,[[120,146],[58,43]],'Cavaleiro Desmorto');is($routes[-1]{attackOnRoute},0,'search route does not stop for mobs');
$monstersList->{items}=[{ID=>'boss',name=>'Cavaleiro Desmorto'}];InstanceBot::Glastheim::patrol({},$s,[[120,146],[58,43]],'Cavaleiro Desmorto');ok(!$s->{route_task},'own search route retired when boss visible');
InstanceBot::Glastheim::patrol({},$s,[[120,146],[58,43]],'Cavaleiro Desmorto');is($attack[-1],'boss','explicit boss attack');
InstanceBot::Glastheim::setstage($s,'west_exit');is($config{attackAuto},2,'normal attack restored');is($config{attackAuto_outOfLock},1,'out of lock restored');ok(!exists $config{attackAuto_routeToLock},'absent config restored');
$s=state('east_boss');InstanceBot::Glastheim::sync_attack({},$s);$char->{hp}=20;InstanceBot::Glastheim::sync_attack({},$s);is($config{attackAuto},2,'low HP restores native defense');$char->{hp}=100;
$monstersList->{items}=[];$s=state('final');$char->{pos_to}={x=>152,y=>198};
InstanceBot::Glastheim::activate_final({},$s);is_deeply([@{$routes[-1]}{qw(x y distFromGoal)}],[158,250,0],'exact Amdarais activation');
delete $s->{route_task};$char->{pos_to}={x=>158,y=>250};InstanceBot::Glastheim::activate_final({},$s);is($s->{gh_final_at},$clock,'wait for automatic event');
$monstersList->{items}=[{ID=>'amda',name=>'Amdarais'}];InstanceBot::Glastheim::activate_final({},$s);is($s->{gh_stage},'final_boss','visible boss confirms activation');
$monstersList->{items}=[];$s=state('reward');$s->{reward_received}=1;$char->{pos_to}={x=>158,y=>241};$npcsList->{items}=[{name=>'Hugin#21',ID=>'hug1',pos=>{x=>158,y=>241}}];
InstanceBot::Glastheim::hugin_tick({},$s);is($clicks,1,'native direct click');ok(!$s->{gh_hugin},'click does not confirm reward');
%talk=(ID=>'hug1');%ai_v=(npc_talk=>{ID=>'hug1',talk=>'next',time=>100});$current='NPC';$idle=0;
InstanceBot::Glastheim::hugin_tick({},$s);is_deeply(\@steps,['c'],'continue only on actual prompt');InstanceBot::Glastheim::hugin_tick({},$s);is(scalar @steps,1,'duplicate prompt not queued');
InstanceBot::Glastheim::hugin_prompt($s,'next',{ID=>'hug1'});InstanceBot::Glastheim::hugin_tick({},$s);is_deeply(\@steps,['c','c'],'new packet with same timestamp allows next step');
InstanceBot::Glastheim::hugin_reward_confirmed($s);ok($s->{gh_hugin},'quest confirms spoils');
%talk=();%ai_v=();$current='';$idle=1;$clock+=6;InstanceBot::Glastheim::hugin_tick({},$s);is($clicks,2,'reopen after first dialogue close');
%talk=(ID=>'hug1',responses=>['Ir para o 1º andar (Sala do Tesouro)','Quero olhar mais um pouco','Por favor, tire-me daqui']);%ai_v=(npc_talk=>{ID=>'hug1',talk=>'select',time=>106});$current='NPC';$idle=0;
InstanceBot::Glastheim::hugin_tick({},$s);is($steps[-1],'r0','choose treasure response by text');ok($s->{gh_hugin_warp_at},'await actual map change');ok(!$s->{completion_pending},'no premature close');
$map='1@gl_k';$char->{pos_to}={x=>265,y=>267};InstanceBot::Glastheim::on_map({},$s);is($s->{gh_stage},'treasure_entry','teleport enters existing treasure flow');
$map='2@gl_k';$s=state('reward');$s->{reward_received}=1;@steps=();%talk=(ID=>'hug1',responses=>['Por favor, tire-me daqui','Cancelar Conversa']);%ai_v=(npc_talk=>{ID=>'hug1',talk=>'select',time=>108});InstanceBot::Glastheim::hugin_tick({},$s);is($s->{phase},'PAUSED','unexpected menu pauses');is(scalar @steps,0,'never guesses menu option');
$s=state('reward');$s->{reward_received}=1;%talk=(ID=>'hug1',responses=>['Quero olhar mais um pouco','Ir para o 1º andar (Sala do Tesouro)','Por favor, tire-me daqui']);%ai_v=(npc_talk=>{ID=>'hug1',talk=>'select',time=>109});InstanceBot::Glastheim::hugin_tick({},$s);is($steps[-1],'r1','menu text works even when option index changes');ok($s->{gh_hugin},'menu confirms old resumed reward');
$s=state('reward');InstanceBot::InstanceRecovery::mark_disconnect($s);is($s->{phase},'RECOVERY_WAIT','active run reconnect pending');InstanceBot::InstanceRecovery::mark_connect($s);is($s->{gh_stage},'reward','reconnect retains stage');$s->{phase}='PAUSED';InstanceBot::InstanceRecovery::mark_disconnect($s);InstanceBot::InstanceRecovery::mark_connect($s);is($s->{phase},'PAUSED','intentional safety pause retained');$s->{active}=0;$s->{phase}='IDLE';InstanceBot::InstanceRecovery::mark_connect($s);is($s->{phase},'IDLE','manual stop retained');
InstanceBot::Glastheim::restore_attack();done_testing();
