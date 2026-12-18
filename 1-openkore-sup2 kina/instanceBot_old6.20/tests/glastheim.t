use strict;use warnings;use utf8;use Test::More;use FindBin;use lib "$FindBin::Bin/stubs";
use Globals qw($char $field);
require "$FindBin::Bin/../instances/Glastheim.pl";
require "$FindBin::Bin/../modules/InstanceManager.pl";
our $map='1@gl_k';our $saves=0;
{ no warnings 'redefine'; *InstanceBot::InstanceManager::current_map=sub{$map};*InstanceBot::InstanceManager::save_state=sub{$saves++};*InstanceBot::EndlessSpace::defer_routes=sub{};*InstanceBot::InstanceLogger::log_info=sub{};*InstanceBot::InstanceLogger::log_warn=sub{}; }
my $g='InstanceBot::Glastheim';
sub move_to {my ($m,$x,$y,$s)=@_;$map=$m;$char={hp=>100,pos=>{x=>$x,y=>$y}};InstanceBot::Glastheim::on_map({},$s);}
sub msg {my ($s,$m)=@_;InstanceBot::Glastheim::on_message($m,{},$s);}
my $s={active=>1,phase=>'ENTERING'};
move_to('1@gl_k',150,20,$s);is($s->{gh_stage},'intro','entry');
move_to('1@gl_k',151,232,$s);is($s->{gh_stage},'first_boss','fast cut');
msg($s,'A entrada para o 2º andar foi aberta na direção 12 horas (norte).');is($s->{gh_stage},'first_reward','first boss unlock');ok($s->{gh_first_done},'first floor saved');
move_to('2@gl_k',150,46,$s);is($s->{gh_stage},'west_entry','second floor');
msg($s,'Um portal para o oeste abriu no corredor central.');ok($s->{gh_west_open},'west unlock');
move_to('2@gl_k',126,123,$s);is($s->{gh_stage},'west','west arrival');
msg($s,'Forças malignas estão surgindo nesta área.');is($s->{gh_stage},'west_boss','first miniboss event');
$s->{gh_point}=3;msg($s,'Forças malignas estão surgindo nesta área.');is($s->{gh_point},3,'duplicate does not reset patrol');
move_to('jawaii',249,127,$s);is($s->{phase},'RECOVERY_WAIT','accidental exit recovers');ok($s->{gh_west_boss},'boss state preserved');
move_to('1@gl_k',150,20,$s);is($s->{gh_stage},'intro','reentry first floor');ok($s->{gh_first_done},'first boss stays completed');
move_to('1@gl_k',151,232,$s);is($s->{gh_stage},'first_reward','skip first boss after reentry');
move_to('2@gl_k',150,46,$s);is($s->{gh_stage},'west_entry','reentry corridor');
move_to('2@gl_k',126,123,$s);is($s->{gh_stage},'west_boss','resume miniboss search');
msg($s,'Um portal foi aberto a leste no corredor central.');is($s->{gh_stage},'west_exit','west completion');
msg($s,'Forças malignas estão surgindo nesta área.');is($s->{gh_stage},'west_exit','old west event ignored');
move_to('2@gl_k',150,116,$s);is($s->{gh_stage},'east_entry','corridor after west');
move_to('2@gl_k',174,101,$s);is($s->{gh_stage},'east','east arrival');
msg($s,'Uma presença maligna se teleportou para esta área.');is($s->{gh_stage},'east_boss','east miniboss');
msg($s,'Um novo portal apareceu no final do corredor central.');is($s->{gh_stage},'east_exit','east completion');
move_to('2@gl_k',150,111,$s);is($s->{gh_stage},'final_entry','final portal');
move_to('2@gl_k',150,179,$s);is($s->{gh_stage},'final','final area');
msg($s,'O corpo de Gerhalt está se transformando.');is($s->{gh_stage},'final_boss','Amdarais event');
$s->{death_go_pending}=1;move_to('jawaii',249,127,$s);is($s->{gh_stage},'final_boss','death guard');delete $s->{death_go_pending};
move_to('1@gl_k',150,20,$s);move_to('1@gl_k',151,232,$s);move_to('2@gl_k',150,46,$s);is($s->{gh_stage},'final_entry','skip completed west/east');
move_to('2@gl_k',150,179,$s);is($s->{gh_stage},'final_boss','resume final boss');
msg($s,'[Recompensa de Instância]: Você recebeu 15x Moeda de Instância pela conclusão de Maldicao de Glastheim!');is($s->{gh_stage},'reward','reward');ok($s->{reward_received},'reward flag');ok(!$s->{completion_pending},'treasure before closure');
move_to('1@gl_k',265,267,$s);is($s->{gh_stage},'treasure_entry','fenda');move_to('1@gl_k',149,198,$s);is($s->{gh_stage},'treasure','treasure area');
InstanceBot::Glastheim::finish_treasure($s);ok($s->{completion_pending},'closure delegated');
my $s2={active=>1,phase=>'ACTIVE',gh_stage=>'west'};$map='jawaii';msg($s2,'Um portal foi aberto a leste no corredor central.');is($s2->{gh_stage},'west','outside event ignored');
$map='2@gl_k';msg($s2,'Parabéns ao grupo! Todos os membros presentes receberam 15x Moeda de Instância!');ok(!$s2->{reward_received},'reward ignored before final');
ok(InstanceBot::Glastheim::inside('1@gl_k') && InstanceBot::Glastheim::inside('2@gl_k') && !InstanceBot::Glastheim::inside('jawaii'),'both maps recognized');
my $pattern=$InstanceBot::InstanceManager::PROFILES{glastheim}[3];ok('Maldição de Glastheim'=~/$pattern/i && 'Maldicao de Glastheim'=~/$pattern/i,'instance profile regex');
$pattern =~ s/\./.{1,2}/g;ok('Maldição de Glastheim'=~/$pattern/i,'cooldown regex compiles');
is_deeply(InstanceBot::Glastheim::sector_points('west',0)->[0],[127,83],'west starts at marked patrol');
is_deeply(InstanceBot::Glastheim::sector_points('east',0)->[0],[174,123],'east starts at marked patrol');
is_deeply(InstanceBot::Glastheim::sector_points('west',1)->[0],[120,146],'west observed boss priority');
is_deeply(InstanceBot::Glastheim::sector_points('east',1)->[0],[212,48],'east observed boss priority');
is(scalar @{InstanceBot::Glastheim::sector_points('east',1)},9,'east overlapping points deduplicated');
is(scalar @{InstanceBot::Glastheim::sector_points('west',0)},10,'west fallback includes spawn candidates');
# Visible Varmundt must delegate approach to TalkNPC, not a separate Route.
{ package GHTestList; sub getItems { $_[0]{items} }
  package GHTestManager; sub countTasksByName {0} sub add {push @{$_[0]{added}},$_[1]}
  package GHTestTalk; sub getStatus {0} }
{ no warnings 'redefine';
 *AI::isIdle=sub{1};
 *Task::TalkNPC::new=sub{my ($class,%args)=@_;bless \%args,'GHTestTalk'};
 *Task::Route::new=sub{die 'unexpected separate route'};
}
$Globals::npcsList=bless {items=>[{name=>'Varmundt#0',pos=>{x=>149,y=>41}}]},'GHTestList';
$Globals::taskManager=bless {added=>[]},'GHTestManager';
$char={hp=>100,pos=>{x=>150,y=>20},pos_to=>{x=>150,y=>20}};
my $intro={active=>1,phase=>'ACTIVE',gh_stage=>'intro'};
InstanceBot::Glastheim::talk({},$intro,'Varmundt#0',[149,41],'c r1 n');
ok($intro->{capture_task},'visible Varmundt creates dialogue directly');
is($intro->{capture_task}{sequence},'c r1 n','fast mode sequence preserved');
is(scalar @{$Globals::taskManager->{added}},1,'only dialogue task queued');
$char->{pos_to}={x=>149,y=>37};
is(InstanceBot::Glastheim::player_pos()->{y},37,'position matches existing core pos_to convention');
# First reward: never infer success from a finished NPC click.
my ($talks,$portals)=(0,0);
{
 no warnings 'redefine';
 local *InstanceBot::InstanceManager::is_in_game=sub{1};
 local *InstanceBot::Glastheim::talk=sub{$talks++;1};
 local *InstanceBot::Glastheim::portal=sub{$portals++};
 my $r={active=>1,phase=>'ACTIVE',gh_stage=>'first_reward',gh_first_done=>1};
 $map='1@gl_k';$char={hp=>100,pos=>{x=>156,y=>256}};
 InstanceBot::Glastheim::tick({},$r);
 is($talks,1,'first reward clicks Varmundt');
 ok(!$r->{gh_first_reward},'click alone does not persist reward success');
 ok($r->{gh_reward_probe},'click enables a passage probe');
 InstanceBot::Glastheim::tick({},$r);
 is($portals,1,'only one portal probe issued by tick');
 msg($r,'Parece que você não pegou sua recompensa do 1º andar. Fale com Varmundt para recebê-la.');
 msg($r,'Parece que você não pegou sua recompensa do 1º andar. Fale com Varmundt para recebê-la.');
 move_to('1@gl_k',156,256,$r);
 InstanceBot::Glastheim::tick({},$r);
 is($r->{gh_reward_denials},1,'duplicate rejection after same-map warp counted once');
 ok(!$r->{gh_reward_probe},'portal denial clears probe');
 is($portals,1,'denied portal not immediately retried');
 InstanceBot::Glastheim::tick({},$r);
 is($talks,2,'returns to Varmundt before next probe');
 msg($r,'Parece que você não pegou sua recompensa do 1º andar. Fale com Varmundt para recebê-la.');
 InstanceBot::Glastheim::tick({},$r);
 is($r->{phase},'PAUSED','second refusal pauses instead of looping');
 InstanceBot::Glastheim::reset_reward_runtime($r);
 $r->{phase}='ACTIVE';
 InstanceBot::Glastheim::tick({},$r);
 is($talks,3,'manual resume allows retry');
 msg($r,'Seu inventário está cheio ou muito pesado. Organize seus itens primeiro.');
 InstanceBot::Glastheim::tick({},$r);
 is($r->{phase},'PAUSED','inventory refusal pauses');
 ok(!$r->{gh_first_reward},'inventory refusal leaves reward pending');
 is($portals,1,'no portal movement after inventory refusal');
 InstanceBot::Glastheim::reset_reward_runtime($r);
 $r->{phase}='ACTIVE';
 InstanceBot::Glastheim::tick({},$r);
 move_to('2@gl_k',150,46,$r);
 ok($r->{gh_first_reward},'actual second floor confirms reward');
 ok(!$r->{gh_reward_probe},'success clears transient probe');
 is($r->{gh_stage},'west_entry','normal second-floor flow preserved');
 my $old={active=>1,phase=>'ACTIVE',gh_stage=>'first_reward',gh_first_done=>1,gh_first_reward=>1};
 $map='1@gl_k';
 msg($old,'Parece que você não pegou sua recompensa do 1º andar. Fale com Varmundt para recebê-la.');
 InstanceBot::Glastheim::tick({},$old);
 ok(!$old->{gh_first_reward},'old false saved reward invalidated by server');
 is($old->{phase},'ACTIVE','old saved state can recover without reset');
}
done_testing();
