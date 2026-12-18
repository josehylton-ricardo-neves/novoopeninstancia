use strict; use warnings; use Test::More; use FindBin; use lib "$FindBin::Bin/stubs";
use Globals qw($char $field $net $messageSender $taskManager $portalsList $npcsList %items);
require "$FindBin::Bin/../instances/EndlessSpace.pl";
require "$FindBin::Bin/../modules/InstanceManager.pl";
our ($clock,$attacking,$map)=(100,0,'1@infi');our (@talks,@takes,@logs,@exits);
{ package ERList; sub getItems {$_[0]{items}}
  package ERChar; sub inventory {$_[0]{inv}}
  package ERNet; sub getState {5}
  package ERSender; sub sendTalk {push @main::talks,$_[1]} sub sendToServer {push @main::takes,$_[1]}
  package ERTasks; sub countTasksByName {0}
}
{ no warnings qw(redefine once prototype);
 *AI::inQueue=sub{$attacking}; *AI::isIdle=sub{!$attacking};
 *InstanceBot::EndlessSpace::time=sub(){$clock};
 *InstanceBot::InstanceManager::time=sub(){$clock};
 *InstanceBot::InstanceManager::current_map=sub{$map};
 *InstanceBot::EndlessSpace::_map_name=sub{$map};
 *InstanceBot::InstanceManager::save_state=sub{};
 *InstanceBot::InstanceLogger::log_info=sub{push @logs,$_[0]};
 *InstanceBot::InstanceLogger::log_warn=sub{push @logs,$_[0]};
 *InstanceBot::InstanceLogger::log_error=sub{push @logs,$_[0]};
 *InstanceBot::InstanceNPC::tick_explorer_talk=sub{};
 *InstanceBot::EndlessSpace::_send_chat=sub{push @exits,$_[0]};
}
my $cfg={enabled=>1,map_name=>'1@infi',mvp_chest=>1,mvp_reward_resume_skip_missing=>1,mvp_reward_timeout=>90,mvp_reward_pickup_initial_wait=>0};
my %rooms=(10=>'30,349',20=>'112,349',30=>'198,341',40=>'280,341',50=>'362,341');
my $itemid=pack('V',12345);my $npcid=pack('V',67890);
sub setup {
 my ($floor)=@_;my $xy=$InstanceBot::EndlessSpace::MVP_CHESTS{$floor};
 $char=bless {hp=>100,pos_to=>{x=>$xy->[0],y=>$xy->[1]},inv=>[{nameID=>6905,amount=>5}]},'ERChar';
 $taskManager=bless {},'ERTasks';$net=bless {},'ERNet';$messageSender=bless {},'ERSender';
 $npcsList=bless {items=>[{name=>"#w${floor}_t",ID=>$npcid,pos=>{%{$char->{pos_to}}}}]},'ERList';
 $portalsList=bless {items=>[]},'ERList'; %items=(); @talks=(); @takes=(); @exits=(); $attacking=0;$map='1@infi';
 return {active=>1,phase=>'ACTIVE',current_room=>$rooms{$floor},explorer_done=>1,safe_received=>1};
}
sub rt {my ($s,$dt)=@_;$clock+=($dt//1);InstanceBot::EndlessSpace::_tick_reward($cfg,$s)}
sub spawn_drop { $npcsList->{items}=[]; $items{$itemid}={ID=>$itemid,nameID=>6905,amount=>2,pos=>{%{$char->{pos_to}}}}; }
for my $floor (10,20,30,40,50) {
 my $s=setup($floor);ok(InstanceBot::EndlessSpace::_chest_pending($cfg,$s),'pending floor '.$floor);
 ok(rt($s),'blocks progression '.$floor);is(scalar @talks,1,'chest clicked '.$floor);
 spawn_drop();ok(rt($s),'blocks during pickup '.$floor);is(scalar @takes,1,'pickup sent '.$floor);
 ok(rt($s),'wait for pickup ack '.$floor);delete $items{$itemid};$char->{inv}[0]{amount}=7;
 ok(rt($s),'empty stabilization '.$floor);ok(rt($s),'still settling '.$floor);ok(!rt($s),'release after confirmed loot '.$floor);
 ok($s->{reward_rooms}{$floor},'reward saved '.$floor);ok(!InstanceBot::EndlessSpace::_chest_pending($cfg,$s),'not pending '.$floor);
}
my $s=setup(20);$s->{highest_floor_reached}=40;$npcsList->{items}=[];
ok(!rt($s),'previously traversed floor skips immediately');ok($s->{reward_rooms}{20},'old reward resolved');ok($s->{reward_unavailable}{20},'old reward not falsely verified');is(scalar @talks,0,'no old chest click');
for my $floor (10,20,30,40,50) {
 $s=setup($floor);$npcsList->{items}=[];$s->{highest_floor_reached}=$floor;
 ok(rt($s,0),'start missing wait '.$floor);ok(rt($s,5),'still waiting five seconds '.$floor);
 ok(!rt($s,1),'missing released at six seconds '.$floor);ok($s->{reward_rooms}{$floor},'missing resolved '.$floor);ok($s->{reward_unavailable}{$floor},'absence recorded '.$floor);isnt($s->{phase},'PAUSED','no pause '.$floor);
}
$s=setup(20);$npcsList->{items}=[];$s->{reward_revisit}=1;
ok(rt($s,0),'current floor revisit waits');ok(rt($s,3),'revisit waits three seconds');ok(!rt($s,1),'revisit absent released after four seconds');
$s=setup(20);$npcsList->{items}=[];rt($s,0);rt($s,5);$npcsList->{items}=[{name=>'#w20_t',ID=>$npcid,pos=>{%{$char->{pos_to}}}}];ok(rt($s,1),'late chest blocks at deadline');is(scalar @talks,1,'late chest clicked');ok(!$s->{reward_rooms}{20},'late chest not skipped');
$s=setup(20);$npcsList->{items}=[];rt($s,0);$attacking=1;rt($s,7);$attacking=0;ok(rt($s,0),'combat resets absence wait');ok(rt($s,5),'still waiting after combat');ok(!rt($s,1),'release after uninterrupted wait');
$s=setup(20);$s->{safe_received}=0;$npcsList->{items}=[];ok(!rt($s),'no boss evidence yet');InstanceBot::EndlessSpace::on_mvp_you($cfg,$s);ok($s->{safe_received},'MVP notification activates reward');ok(rt($s,0),'MVP notification begins wait');ok(!rt($s,6),'MVP missing releases');
$s=setup(20);$s->{safe_received}=0;$npcsList->{items}=[];spawn_drop();ok(!rt($s),'ordinary drop not proof of MVP death');
$s->{safe_received}=1;rt($s);delete $items{$itemid};$char->{inv}[0]{amount}=7;rt($s);rt($s);rt($s);ok(!$s->{reward_rooms}{20},'ordinary MVP drop not proof of chest pickup');
$s=setup(20);rt($s);spawn_drop();rt($s);ok($s->{reward_attempt_observed},'observed loot persisted');delete $items{$itemid};$char->{inv}[0]{amount}=7;InstanceBot::EndlessSpace::_reward_reset($s);rt($s);rt($s);ok(!rt($s),'reconnect resumes recorded collection proof');ok($s->{reward_rooms}{20},'recovered reward confirmed');
$s=setup(50);$s->{safe_received}=0;$npcsList->{items}=[];
$InstanceBot::InstanceManager::STATE=$s;$InstanceBot::InstanceManager::SELECTED='infinito';
InstanceBot::InstanceManager::on_system_message({Msg=>'Moeda de Instancia pela conclusao de Espaco Infinito'},$cfg);
ok($s->{reward_received},'currency recorded');ok(!$s->{completion_pending},'currency alone does not trigger closure');
InstanceBot::InstanceManager::tick($cfg);ok(!$s->{completion_pending},'manager tick blocked');is(scalar @exits,0,'no exit before chest');
$s->{completion_pending}=1;InstanceBot::InstanceManager::tick_completion($cfg);is(scalar @exits,0,'old pending closure still blocked');delete $s->{completion_pending};
$npcsList->{items}=[{name=>'#w50_t',ID=>$npcid,pos=>{%{$char->{pos_to}}}}];$clock++;InstanceBot::InstanceManager::tick($cfg);is(scalar @talks,1,'floor 50 chest opened even after currency');spawn_drop();$clock++;InstanceBot::InstanceManager::tick($cfg);delete $items{$itemid};$char->{inv}[0]{amount}=7;
for(1..3){$clock++;InstanceBot::InstanceManager::tick($cfg)}ok($s->{reward_rooms}{50},'last chest confirmed');ok($s->{completion_pending},'closure delegated after last chest');is(scalar @exits,0,'no premature exit');$clock++;InstanceBot::InstanceManager::tick($cfg);is(scalar @exits,1,'exit after confirmation');
$s=setup(50);$s->{safe_received}=0;$npcsList->{items}=[];$InstanceBot::InstanceManager::STATE=$s;
InstanceBot::InstanceManager::on_system_message({Msg=>'Moeda de Instancia pela conclusao de Espaco Infinito'},$cfg);
InstanceBot::InstanceManager::tick($cfg);$clock+=5;InstanceBot::InstanceManager::tick($cfg);is(scalar @exits,0,'final missing chest still waits at five seconds');ok(!$s->{completion_pending},'closure not pending at five seconds');$clock++;InstanceBot::InstanceManager::tick($cfg);ok($s->{reward_rooms}{50},'last chest absent resolved');ok($s->{reward_unavailable}{50},'last absence recorded');ok($s->{completion_pending},'missing last chest releases closure');$clock++;InstanceBot::InstanceManager::tick($cfg);is(scalar @exits,1,'final missing chest does not prevent exit');
done_testing();
