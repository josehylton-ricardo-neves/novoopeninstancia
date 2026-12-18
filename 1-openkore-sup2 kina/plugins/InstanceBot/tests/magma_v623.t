use strict; use warnings; use Test::More; use FindBin; use lib "$FindBin::Bin/stubs";
use Globals qw($char $field $monstersList $taskManager %config $messageSender);
require "$FindBin::Bin/../modules/InstanceManager.pl";
require "$FindBin::Bin/../instances/MagmaRoutes.pl";
require "$FindBin::Bin/../instances/Magma.pm";
require "$FindBin::Bin/../instances/Poring.pm";
our ($map,$clock,$idle)=('mag_dun03',100,1);our (@attacks,@routes,@exits,@raw,@logs);
{package ML;sub getItems {$_[0]{items}}
 package MC;sub attack {push @main::attacks,$_[1]}
 package MF;sub isWalkable {1}sub width {30}sub height {30}
 package MT;sub countTasksByName {0}sub add {push @main::routes,$_[1]}
 package MS;sub sendRaw {push @main::raw,$_[1]}
}
{no warnings qw(redefine once);
 *InstanceBot::InstanceManager::current_map=sub {$map};*InstanceBot::InstanceManager::is_in_game=sub {1};*InstanceBot::InstanceManager::save_state=sub {};
 *InstanceBot::InstanceManager::_sequence_schedule_next=sub {};
 *InstanceBot::Magma::time=sub () {$clock};*InstanceBot::Profiles::Poring::time=sub () {$clock};*InstanceBot::InstanceManager::time=sub () {$clock};
 *InstanceBot::InstanceLogger::log_info=sub {push @logs,$_[0]};*InstanceBot::InstanceLogger::log_warn=sub {push @logs,$_[0]};
 *InstanceBot::EndlessSpace::defer_routes=sub {delete $_[0]{route_task}};*InstanceBot::EndlessSpace::_send_chat=sub {push @exits,$_[0]};
 *AI::isIdle=sub {$idle};*Task::Route::new=sub {my ($c,%a)=@_;bless {%a,st=>1},$c};*Task::Route::getStatus=sub {$_[0]{st}};
}
$char=bless {hp=>100,pos=>{x=>120,y=>120}},'MC';$field=bless {},'MF';$monstersList=bless {items=>[]},'ML';$taskManager=bless {},'MT';$messageSender=bless {},'MS';
my $cfg={enabled=>1,map_name=>'mag_dun03',exit_command=>'@go 17',instance_close_map=>'jawaii',instance_close_delay=>0.5};
my $s={active=>1,phase=>'ACTIVE',magma_stage=>'wait1'};
sub tick {InstanceBot::Magma::tick($cfg,$s)}
sub msg {InstanceBot::Magma::on_message('[Caverna de Magma]: '.$_[0],$cfg,$s)}
sub mob {my ($id,$class,$x,$y)=@_;return {ID=>pack('V',$id),nameID=>$class,pos=>{x=>$x,y=>$y}}}
%config=(attackAuto=>2,attackAuto_outOfLock=>1);
msg('[1'.chr(170).' Onda] 200 Criaturas do Magma emergiram! Destruam-nas!');is($s->{magma_wave},1,'wave 1 announcement');is($s->{magma_remaining},200,'initial count');
tick();tick();is(scalar @routes,1,'starts long native route');ok($s->{route_task},'route owned');my $goal=$s->{magma_goal};is($s->{route_task}{attackOnRoute},0,'explicit target control');is($config{attackAuto},-1,'native random target selection suspended');
tick();is(scalar @routes,1,'running route not restarted');
my $m=mob(101,1367,125,119);my $m2=mob(102,1379,128,119);$monstersList->{items}=[$m,$m2];tick();ok(!$s->{route_task},'new visible monster suspends route');is($s->{magma_goal},$goal,'same route destination preserved');
tick();is($attacks[-1],$m->{ID},'nearest monster attacked');is($s->{magma_point},1,'checkpoint not advanced during combat');
my $death=sub {InstanceBot::Magma::on_death_packet($s,{RAW_MSG=>pack('vV C',0x0080,$_[0],$_[1])})};
$death->(101,0);ok($s->{magma_seen}{unpack('H*',$m->{ID})},'disappearance not death');$death->(101,1);ok(!$s->{magma_seen}{unpack('H*',$m->{ID})},'death removes remembered target');
$monstersList->{items}=[$m2];$clock+=3;tick();is($attacks[-1],$m2->{ID},'second visible target attacked before movement');$death->(102,1);$monstersList->{items}=[];tick();is(scalar @routes,2,'resumes route after combat');is_deeply([$routes[-1]{x},$routes[-1]{y}],$goal->{xy},'resumes same forward destination');
msg('Restam 5 monstros na Onda 1!');is($s->{magma_remaining},5,'server remaining count');ok(!$s->{completion_pending},'no premature exit');
msg('A 1'.chr(170).' Onda foi totalmente aniquilada!');is($s->{magma_stage},'wait2','wait for actual wave2');ok(!$s->{route_task},'route stopped on wave change');my $n=@routes;tick();is(scalar @routes,$n,'no patrol during wave interval');
msg('[2'.chr(170).' Onda] 200 Feras Incandescentes atacam com furia!');is($s->{magma_wave},2,'wave 2 starts');is($s->{magma_point},0,'fresh route');
$monstersList->{items}=[mob(103,9999,120,119),mob(104,20372,124,119)];tick();is($attacks[-1],pack('V',104),'known wave2 target only; unknown MVP excluded');
$monstersList->{items}=[];msg('Restam 5 monstros na Onda 2!');ok(!$s->{completion_pending},'count alone never exits');
msg('A 2'.chr(170).' Onda foi expurgada com sucesso!');ok($s->{completion_pending} && $s->{magma_wave2_done},'wave2 completion sets partial objective');ok(!$s->{reward_received},'no fabricated reward');
my $last=@attacks;msg('[3'.chr(170).' Onda] O temivel Muspellskoll despertou em (120, 119)!');is(scalar @attacks,$last,'MVP not targeted');
$InstanceBot::InstanceManager::SELECTED='magma';$InstanceBot::InstanceManager::STATE=$s;
InstanceBot::InstanceManager::tick_completion($cfg);is_deeply(\@exits,['@go 17'],'exit after wave2 even without reward');InstanceBot::InstanceManager::tick_completion($cfg);is(scalar @exits,1,'no duplicate exit command');
$map='jawaii';InstanceBot::Magma::sync_attack($cfg,$s);is($config{attackAuto},2,'original attack config restored');ok(!exists $config{attackAuto_routeToLock},'original absence restored');
InstanceBot::InstanceManager::tick_completion($cfg);$clock++;InstanceBot::InstanceManager::tick_completion($cfg);is_deeply(\@raw,['CF 02 03 00 00 00'],'request instance removal after exit');ok($s->{completion_pending},'wait for ack');InstanceBot::InstanceManager::on_instance_window_leave({flag=>3},$cfg);is($s->{completed_runs},1,'partial run counted after server ack');ok(!$s->{active},'run stopped');
# Wave fallback and patrol grid; no messages means no success.
$map='mag_dun03';$s={active=>1,phase=>'ACTIVE',magma_stage=>'wait1'};$monstersList->{items}=[mob(201,20373,125,125)];tick();is($s->{magma_wave},2,'re-entry identifies wave2 by class');ok(!$s->{completion_pending},'re-entry cannot falsely complete');
$s->{magma_round}=2;my $g=InstanceBot::Magma::search_points($cfg,$s,2);ok(@$g>0,'walkable fallback grid');
# Poring gate: only clear movement, not dialogue; checkpoint stays put.
$map='1@begi';$s={active=>1,phase=>'ACTIVE',capture_index=>7,route_task=>{},capture_goal=>{x=>130,y=>140}};$monstersList->{items}=[mob(300,1002,122,120)];
ok(InstanceBot::Profiles::Poring::combat_before_move({},$s,$char->{pos}),'Poring blocks movement with live target');ok(!$s->{route_task},'Poring owned route retired');is($s->{capture_index},7,'Poring checkpoint stays');ok($s->{capture_goal},'Poring goal preserved');InstanceBot::Profiles::Poring::combat_before_move({},$s,$char->{pos});is($attacks[-1],pack('V',300),'Poring explicit attack');$monstersList->{items}=[];ok(!InstanceBot::Profiles::Poring::combat_before_move({},$s,$char->{pos}),'Poring can resume when clear');
InstanceBot::Magma::restore_attack();done_testing();
