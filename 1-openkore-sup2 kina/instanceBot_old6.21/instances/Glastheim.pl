package InstanceBot::Glastheim;
use strict;
use warnings;
use Time::HiRes qw(time);
use Globals qw($char $field $taskManager $npcsList $monstersList $portalsList $messageSender %config %talk %ai_v);
use Task;
use Task::Route;
use Task::TalkNPC;
use AI ();

# V6.12: explicit chat markers and matching server movement acknowledgments.
# Marked character positions are search areas, not proven exact monster spawn tiles.
our @WEST = ([127,83],[93,50],[61,78],[41,141],[66,118],[119,144]);
our @EAST = ([174,123],[230,138],[262,146],[241,74],[180,34]);
our @WEST_BOSS = ([120,146],[58,43],[42,140],[129,51]);
our @EAST_BOSS = ([212,48],[174,120],[236,134],[241,74],[213,43]);
# Fallback patrol also visits possible spawn areas, avoiding exact duplicates.
sub unique_points { my %seen; return grep {!$seen{join(',', @$_)}++} @_; }
sub sector_points {
 my ($side,$boss)=@_;
 my @p=$side eq 'west'?@WEST:@EAST;
 my @b=$side eq 'west'?@WEST_BOSS:@EAST_BOSS;
 return [unique_points($boss?(@b,@p):(@p,@b))];
}
our @FINAL = ([152,198],[151,193],[153,231],[168,239],[156,246],[161,248],[155,247],[160,241]);
our @TREASURE = ([165,136],[159,136],[153,136],[147,136],[141,136],[135,136],[129,136]);
sub inside { my $m=shift//''; return $m eq '1@gl_k' || $m eq '2@gl_k'; }
sub map_now { return InstanceBot::InstanceManager::current_map(); }
sub save { InstanceBot::InstanceManager::save_state(); }
sub logmsg { InstanceBot::InstanceLogger::log_info('[glastheim] '.$_[0]); }
sub near { my ($p,$q,$d)=@_; return $p && $q && abs($p->{x}-$q->[0])<=$d && abs($p->{y}-$q->[1])<=$d; }
sub player_pos { return $char && ($char->{pos_to}||$char->{pos}); }
sub error_text { my ($e)=@_; return ref($e) eq 'HASH' ? ($e->{message} || $e->{code} || 'erro sem descricao') : ($e || 'sem erro informado'); }
# Runtime-only combat policy. Do not rewrite control/config.txt or mon_control.
our %attack_saved;
sub restore_attack {
 for my $k (keys %attack_saved) {
  next unless defined $config{$k} && $config{$k} eq '-1';
  if ($attack_saved{$k}[0]) {$config{$k}=$attack_saved{$k}[1];} else {delete $config{$k};}
 }
 %attack_saved=();
}
sub priority_stage {
 my ($s)=@_; return ($s->{gh_stage}||'') =~ /^(west_boss|east_boss|final|final_boss|reward)$/;
}
sub priority_mode {
 my ($cfg,$s)=@_;
 my $hp=$char && $char->{hp_max} ? 100*($char->{hp}||0)/$char->{hp_max} : 100;
 return $char && ($char->{hp}//1)>0 && $s->{active} && ($s->{phase}||'') eq 'ACTIVE' && map_now() eq '2@gl_k' && !$s->{dead} && !$s->{death_go_pending} && priority_stage($s) && $hp>=($cfg->{gh_priority_min_hp}//35);
}
sub sync_attack {
 my ($cfg,$s)=@_;
 unless (priority_mode($cfg,$s)) {restore_attack();return 0;}
 for my $k (qw(attackAuto attackAuto_outOfLock attackAuto_routeToLock)) {
  # Preserve external edits/reloads, and restore absent keys as absent.
  $attack_saved{$k}=[exists($config{$k}),$config{$k}] unless exists $attack_saved{$k} && defined($config{$k}) && $config{$k} eq '-1';
  $config{$k}=-1;
 }
 return 1;
}
sub boss_target {
 my ($boss)=@_; return unless $boss;
 my @m=grep {$_ && !$_->{dead} && !$_->{disappeared} && !$_->{ignore} && !$_->{avoid} && defined $_->{ID} && ($_->{name}||'') =~ /$boss/i} @{(eval{$monstersList->getItems()}||[])};
 return $m[0];
}
# Let a skill / combat movement already in progress finish; only dequeue a
# plain current attack on a known non-boss. Never clear the global AI queue.
sub leave_common_attack {
 my ($boss)=@_;
 return unless eval {AI::is('attack')};
 my $a=eval {AI::args()};return unless $a && defined $a->{ID};
 my ($m)=grep {$_ && defined $_->{ID} && $_->{ID} eq $a->{ID}} @{(eval{$monstersList->getItems()}||[])};
 return unless $m && (!$boss || ($m->{name}||'') !~ /$boss/i);
 AI::dequeue();
 logmsg('Prioridade de etapa: abandonando alvo comum '.$m->{name});
}
sub prefer_boss {
 my ($cfg,$s,$boss)=@_;return 0 unless priority_mode($cfg,$s);
 leave_common_attack($boss);
 my $m=boss_target($boss);return 0 unless $m;
 if (my $t=$s->{route_task}) {
  InstanceBot::EndlessSpace::defer_routes($s);
  delete @{$s}{qw(gh_goal gh_retries gh_route_done_at gh_next_at)};return 1;
 }
 return 1 unless idle();
 if (time()>=($s->{gh_target_retry_at}||0)) {
  $s->{gh_target_retry_at}=time()+2;
  logmsg('Alvo prioritario: '.$m->{name});
  eval {$char->attack($m->{ID});};
 }
 return 1;
}
sub setstage {
 my ($s,$stage)=@_; return if ($s->{gh_stage}||'') eq $stage;
 restore_attack();
 $s->{gh_stage}=$stage; $s->{gh_point}=0; $s->{gh_round}=0; $s->{gh_progress_at}=time();
 delete @{$s}{qw(gh_goal gh_retries gh_route_done_at gh_wait_at gh_next_at gh_patrol_at gh_click_at gh_click_name gh_boss_wait_at gh_cut_wait gh_hugin_warp_at gh_fenda_wait gh_final_at gh_final_retry gh_final_back gh_hugin_click_at gh_hugin_prompt_key gh_hugin_prompt_serial gh_hugin_prompt_kind gh_hugin_attempts gh_target_retry_at)};
 InstanceBot::EndlessSpace::defer_routes($s); save(); logmsg('Etapa: '.$stage);
}
sub pause_run {
 my ($s,$msg)=@_; restore_attack(); InstanceBot::EndlessSpace::defer_routes($s);
 $s->{phase}='PAUSED'; delete @{$s}{qw(gh_goal gh_retries gh_route_done_at gh_wait_at gh_next_at gh_patrol_at gh_dialog gh_click_at gh_click_name gh_boss_wait_at gh_cut_wait gh_hugin_warp_at gh_fenda_wait gh_final_at gh_final_retry gh_final_back gh_hugin_click_at gh_hugin_prompt_key gh_hugin_prompt_serial gh_hugin_prompt_kind gh_hugin_attempts gh_target_retry_at)};
 save(); InstanceBot::InstanceLogger::log_warn('[glastheim] '.$msg.' Progresso salvo; use ib resume glastheim.');
}
# A click is not proof that the first-floor reward was accepted.
# NPC messages may arrive while the route/task manager is iterating; defer
# cancellation and phase changes to tick, outside the receive callback.
sub reward_dialog {
 my ($m,$s)=@_; return 0 unless $s->{active} && map_now() eq '1@gl_k' && !$s->{death_go_pending};
 return 0 unless ($s->{gh_stage}||'') eq 'first_reward' && ($s->{phase}||'') ne 'PAUSED';
 $m=~s/\^[0-9A-Fa-f]{6}//g;
 my $reason;
 if ($m =~ /invent.{1,2}rio\s+est.{1,2}\s+cheio\s+ou\s+muito\s+pesado/i) {$reason='inventory';}
 elsif ($m =~ /n.{1,2}o\s+pegou\s+sua\s+recompensa\s+do\s+1.*andar/i) {$reason='portal';}
 return 0 unless $reason;
 # Duplicate packet and console hooks must not count twice. Inventory refusal
 # takes precedence over a portal refusal.
 $s->{gh_reward_error}=$reason unless ($s->{gh_reward_error}||'') eq 'inventory';
 delete $s->{gh_first_reward};
 return 1;
}
sub reset_reward_runtime {
 my ($s)=@_; delete @{$s}{qw(gh_reward_error gh_reward_probe gh_reward_denials gh_hugin_inventory_error gh_hugin_click_at gh_hugin_prompt_key gh_hugin_prompt_serial gh_hugin_prompt_kind gh_hugin_attempts gh_hugin_warp_at gh_final_at gh_final_retry gh_final_back)};
}
sub handle_reward_error {
 my ($cfg,$s)=@_; my $reason=delete $s->{gh_reward_error}; return 0 unless $reason;
 delete @{$s}{qw(gh_first_reward gh_reward_probe gh_goal gh_retries gh_route_done_at gh_wait_at gh_next_at gh_click_at gh_click_name)};
 if ($reason eq 'inventory') {pause_run($s,'Varmundt recusou a recompensa: inventario cheio ou pesado. Libere espaco/peso e retome.');return 1;}
 InstanceBot::EndlessSpace::defer_routes($s);
 if (++$s->{gh_reward_denials}>=2) {pause_run($s,'Portal recusou a recompensa novamente. Fale com Varmundt e retome.');return 1;}
 $s->{gh_progress_at}=time(); save(); logmsg('Portal recusou a recompensa; voltando a Varmundt antes de tentar subir.');return 1;
}
sub on_message {
 my ($m,$cfg,$s)=@_; return unless $s->{active} && inside(map_now()) && !$s->{death_go_pending};
 return if reward_dialog($m,$s);
 if (map_now() eq '2@gl_k' && ($s->{gh_stage}||'') eq 'reward') {
  if ($m =~ /Space Distortion.*(?:12322).*adicionad/i) {hugin_reward_confirmed($s);return;}
  if ($m =~ /invent.{1,2}rio\s+est.{1,2}\s+cheio\s+ou\s+muito\s+pesado/i) {$s->{gh_hugin_inventory_error}=1;return;}
 }
 $m=~s/\^[0-9A-Fa-f]{6}//g;
 my ($flag,$stage);
 if (map_now() eq '1@gl_k' && $m =~ /entrada para o 2.*andar foi aberta/i) {($flag,$stage)=('gh_first_done','first_reward');}
 elsif (map_now() eq '2@gl_k') {
  if ($m =~ /portal para o oeste abriu/i) {($flag,$stage)=('gh_west_open','west_entry');}
  elsif ($m =~ /for.as malignas est.{1,2}o surgindo/i) {($flag,$stage)=('gh_west_boss','west_boss');}
  elsif ($m =~ /portal foi aberto a leste/i) {($flag,$stage)=('gh_west_done','west_exit');}
  elsif ($m =~ /presen.a maligna se teleportou/i) {($flag,$stage)=('gh_east_boss','east_boss');}
  elsif ($m =~ /novo portal apareceu no final do corredor central/i) {($flag,$stage)=('gh_east_done','east_exit');}
  elsif ($m =~ /corpo de Gerhalt est.{1,2} se transformando/i) {($flag,$stage)=('gh_final_started','final_boss');}
  elsif ($m =~ /Moeda de Inst.*pela conclus.*Maldic.{1,3}o de Glastheim|Parab.ns ao grupo.*15x Moeda de Inst/i) {($flag,$stage)=('reward_received','reward');}
 }
 return unless $flag;
 return if $flag eq 'reward_received' && ($s->{gh_stage}||'') !~ /^(final|final_boss|reward)$/;
 return if $flag eq 'gh_west_open' && ($s->{gh_stage}||'') !~ /^(west_entry|west)$/;
 return if $flag eq 'gh_west_boss' && ($s->{gh_stage}||'') !~ /^(west|west_boss)$/;
 return if $flag eq 'gh_east_boss' && ($s->{gh_stage}||'') !~ /^(east|east_boss)$/;
 return if $s->{$flag};
 # Delayed duplicate announcements must not move a completed sector backwards.
 return if ($flag eq 'gh_west_open' || $flag eq 'gh_west_boss') && $s->{gh_west_done};
 return if $flag eq 'gh_east_boss' && $s->{gh_east_done};
 return if $flag ne 'reward_received' && $s->{reward_received};
 $s->{$flag}=1; setstage($s,$stage); save();
}
sub on_map {
 my ($cfg,$s)=@_; restore_attack(); return unless $s->{active}; return if $s->{death_go_pending} || ($s->{phase}||'') eq 'PAUSED';
 my $m=map_now(); return unless $m;
 InstanceBot::EndlessSpace::defer_routes($s); delete @{$s}{qw(gh_goal gh_route_done_at gh_retries gh_wait_at gh_next_at gh_patrol_at gh_dialog gh_click_at gh_click_name gh_boss_wait_at gh_cut_wait gh_hugin_warp_at gh_fenda_wait gh_final_at gh_final_retry gh_final_back gh_hugin_click_at gh_hugin_prompt_key gh_hugin_prompt_serial gh_hugin_prompt_kind gh_hugin_attempts gh_target_retry_at)};
 if (!inside($m)) {
  if (($s->{phase}||'') eq 'ACTIVE') {
   $s->{phase}='RECOVERY_WAIT'; $s->{recovery_since}=time(); $s->{resume_mode}=1;
   delete @{$s}{qw(join_attempts manager_confirmed manager_prompt_seen)}; save();
  } return;
 }
 $s->{phase}='ACTIVE'; $s->{dead}=0;$s->{gh_progress_at}=time();
 delete @{$s}{qw(recovery_disconnected manager_confirmed manager_prompt_seen)};
 my $p=player_pos(); return unless $p;
 if ($m eq '1@gl_k') {
  if ($s->{reward_received} && near($p,[265,267],5)) {setstage($s,'treasure_entry');}
  elsif ($s->{reward_received} && $p->{y}>=120 && $p->{y}<=210 && $p->{x}>=100 && $p->{x}<=200) {setstage($s,'treasure');}
  elsif ($p->{y}>210) {setstage($s,$s->{gh_first_done}?'first_reward':'first_boss');}
  elsif ($p->{y}<120) {setstage($s,'intro');}
 } else {
  $s->{gh_first_done}=1; $s->{gh_first_reward}=1; reset_reward_runtime($s);
  if ($p->{y}>=176) {setstage($s,$s->{reward_received}?'reward':($s->{gh_final_started}?'final_boss':'final'));}
  elsif ($p->{x}<140) {setstage($s,$s->{gh_west_done}?'west_exit':$s->{gh_west_boss}?'west_boss':'west');}
  elsif ($p->{x}>160) {setstage($s,$s->{gh_east_done}?'east_exit':$s->{gh_east_boss}?'east_boss':'east');}
  else {setstage($s,$s->{gh_east_done}?'final_entry':$s->{gh_west_done}?'east_entry':'west_entry');}
 }
 save();
}
sub idle {
 return 0 unless $taskManager && AI::isIdle();
 return !grep {$taskManager->countTasksByName($_)} qw(TalkNPC Route MapRoute);
}
# Return 1 only for arrival; never advance on task DONE by itself.
sub route {
 my ($cfg,$s,$xy,$dist,$portal)=@_; my $p=player_pos(); return 0 unless $p && $field;
 my $key=join(',',@$xy,$dist,$portal||0);
 if (($s->{gh_goal}||'') ne $key) {delete @{$s}{qw(gh_route_done_at gh_retries gh_next_at)}; $s->{gh_goal}=$key;}
 if (my $t=$s->{route_task}) {
  my $st=eval{$t->getStatus()}; return 0 unless defined $st && ($st==Task::DONE || $st==Task::STOPPED);
  my $err=eval{$t->getError()};
  delete $s->{route_task}; $s->{gh_route_done_at}=time()+0.6;
  logmsg('Rota terminou: status='.$st.' pos='.($p->{x}//'?').','.($p->{y}//'?').' alvo='.$key.' erro='.error_text($err));
 }
 return 0 if time()<($s->{gh_route_done_at}||0);
 if (near($p,$xy,$dist)) {
  delete @{$s}{qw(gh_goal gh_route_done_at gh_retries)} unless $portal;
  return 1;
 }
 return 0 unless idle(); return 0 if time()<($s->{gh_next_at}||0);
 if (($s->{gh_retries}||0)>=($cfg->{gh_route_retries}||4)) {pause_run($s,'Destino nao alcancado '.$key); return 0;}
 $s->{gh_retries}++; $s->{gh_next_at}=time()+1;
 my $t=eval{Task::Route->new(field=>$field,x=>$xy->[0],y=>$xy->[1],actor=>$char,distFromGoal=>$dist,notifyUponArrival=>1,attackOnRoute=>(priority_mode($cfg,$s)?0:1),maxTime=>($cfg->{capture_route_timeout}||25))};
 if (!$t) { logmsg('Falha ao criar Route: '.error_text($@)); }
 if ($t) {$t->{stopWhenMapChanged}=1;$t->{disableOnMapTeleport}=1;$taskManager->add($t);$s->{route_task}=$t;}
 logmsg('Rota '.$key.' tentativa '.$s->{gh_retries}); return 0;
}
sub portal {
 my ($cfg,$s,$xy)=@_; my $p=player_pos(); return unless $p;
 # Prefer a live portal close to the captured approach; do not pick arbitrary portal.
 my @live=grep {$_ && !$_->{disappeared} && near($_->{pos}||$_->{pos_to},$xy,5)} @{(eval{$portalsList->getItems()}||[])};
 my $q=$xy;
 if (@live==1) {my $r=$live[0]{pos}||$live[0]{pos_to};$q=[$r->{x},$r->{y}];}
 return unless route($cfg,$s,$q,0,1);
 return unless idle();
 $s->{gh_wait_at}||=time();
 if (time()-$s->{gh_wait_at}>($cfg->{gh_portal_timeout}||20)) {pause_run($s,'Teleporte nao confirmado perto de '.join(',',@$xy));return;}
 if (time()>=($s->{gh_next_at}||0)) {eval{$char->sendMove(@$q)};$s->{gh_next_at}=time()+2;}
}
# NPC action uses live name AND captured location. Completion of a Task is
# not an instance reward; irreversible progress is driven by server announcements.
sub talk {
 my ($cfg,$s,$name,$xy,$seq)=@_;
 if ($seq eq 'x' && ($s->{gh_click_name}||'') eq $name) {
  return 0 if time()-($s->{gh_click_at}||0)<1.5;
  delete @{$s}{qw(gh_click_at gh_click_name)}; return 1;
 }
 if (my $t=$s->{capture_task}) {
  my $st=eval{$t->getStatus()}; return 0 unless defined $st && ($st==Task::DONE || $st==Task::STOPPED);
  delete $s->{capture_task}; my $err=eval{$t->getError()};
  if ($st==Task::STOPPED || $err) {pause_run($s,'Dialogo falhou: '.$name);return 0;}
  delete @{$s}{qw(gh_dialog gh_wait_at)};return 1;
 }
 my @n=grep {$_ && ($_->{name}||'') eq $name && near($_->{pos}||$_->{pos_to},$xy,3)} @{(eval{$npcsList->getItems()}||[])};
 # For normal dialogue, TalkNPC owns the approach once the exact NPC is visible.
 # A separate Route to the NPC tile can fail on blocked terrain or stop early.
 if (@n!=1) {
  return 0 unless route($cfg,$s,$xy,6,0) && idle();
  $s->{gh_wait_at}||=time();pause_run($s,'NPC nao identificado: '.$name) if time()-$s->{gh_wait_at}>($cfg->{dialog_timeout}||30);return 0;
 }
 if (my $rt=$s->{route_task}) {
  my $st=eval{$rt->getStatus()};
  return 0 unless defined $st && ($st==Task::DONE || $st==Task::STOPPED);
  delete @{$s}{qw(route_task gh_goal gh_retries gh_route_done_at gh_next_at)};
 }
 return 0 unless idle();
 my $r=$n[0]{pos}||$n[0]{pos_to};
 if ($seq eq 'x') {
  return 0 unless route($cfg,$s,[$r->{x},$r->{y}],4,0) && idle();
  return 0 unless $messageSender && defined $n[0]{ID} && length($n[0]{ID})==4;
  $s->{gh_click_name}=$name;$s->{gh_click_at}=time();
  my $ok=eval{$messageSender->sendTalk($n[0]{ID});1};
  unless ($ok) {pause_run($s,'Falha ao clicar '.$name);return 0;}
  logmsg('Clique direto '.$name);return 0;
 }
 my $t=eval{Task::TalkNPC->new(x=>$r->{x},y=>$r->{y},sequence=>$seq,actor=>$char)};
 if (!$t) {pause_run($s,'Nao criou dialogo '.$name.': '.error_text($@));return 0;}
 $taskManager->add($t);$s->{capture_task}=$t;$s->{gh_dialog}=$name;delete $s->{gh_wait_at};logmsg('NPC '.$name.' identificado; TalkNPC fara aproximacao e dialogo');return 0;
}
sub patrol {
 my ($cfg,$s,$points,$boss)=@_;
 my $priority=$boss && priority_mode($cfg,$s);
 return if $priority && prefer_boss($cfg,$s,$boss);
 return unless idle();
 # If a miniboss is visible, use the native attack AI; never guess a dead boss.
 my @mon=@{(eval{$monstersList->getItems()}||[])};
 if ($boss && grep {$_ && !$_->{dead} && !$_->{disappeared} && ($_->{name}||'') =~ /$boss/i} @mon) {
  $s->{gh_boss_wait_at}||=time();
  if (time()-$s->{gh_boss_wait_at}>($cfg->{gh_idle_timeout}||300)) {pause_run($s,'Mini-Boss visivel sem ataque; confira mon_control/IA.');}return;
 }
 delete $s->{gh_boss_wait_at};
 my $i=$s->{gh_point}||0;
 if ($i>=@$points) {
  $s->{gh_round}=($s->{gh_round}||0)+1;$s->{gh_point}=0;save();
  if ($s->{gh_round}>=($cfg->{gh_patrol_rounds}||4)) {pause_run($s,'Patrulha esgotada sem anuncio de progresso.');}return;
 }
 return unless route($cfg,$s,$points->[$i],2,0);
 if (!$priority && InstanceBot::InstanceCombat::has_nearby_monsters(12)) {return;}
 $s->{gh_patrol_at}||=time();return if time()-$s->{gh_patrol_at}<($priority?($cfg->{gh_boss_point_wait}//1):($cfg->{gh_point_wait}//1));
 delete $s->{gh_patrol_at};$s->{gh_point}=$i+1;$s->{gh_progress_at}=time();save();
}
sub activate_final {
 my ($cfg,$s)=@_;
 # A live Amdarais proves the event fired even when its announcement was lost.
 if (boss_target('Amdarais')) {$s->{gh_final_started}=1;setstage($s,'final_boss');return;}
 leave_common_attack(undef) if priority_mode($cfg,$s);
 if ($s->{gh_final_back}) {
  if (route($cfg,$s,[158,246],0,0)) {delete @{$s}{qw(gh_final_back gh_final_at)};}
  return;
 }
 return unless route($cfg,$s,[158,250],0,0);
 $s->{gh_final_at}||=time();
 return unless idle();
 return if time()-$s->{gh_final_at}<($cfg->{gh_final_trigger_wait}||15);
 if (++$s->{gh_final_retry}>=3) {pause_run($s,'Amdarais nao nasceu apos aproximacao exata 158,250. Confira a conversa automatica.');return;}
 $s->{gh_final_back}=1; logmsg('Evento de Amdarais ainda nao confirmado; repetindo aproximacao exata.');
}
sub hugin_reward_confirmed {
 my ($s)=@_;return unless $s->{active} && map_now() eq '2@gl_k' && ($s->{gh_stage}||'') eq 'reward';
 unless ($s->{gh_hugin}) {$s->{gh_hugin}=1;save();logmsg('Espolios de Hugin confirmados (missao Space Distortion ou menu de retorno).');}
}
sub hugin_prompt {
 my ($s,$kind,$args)=@_;
 return unless $s->{active} && ($s->{phase}||'') eq 'ACTIVE' && map_now() eq '2@gl_k' && ($s->{gh_stage}||'') eq 'reward';
 my $id=$args->{ID};
 $id=substr($args->{RAW_MSG},2,4) if !defined($id) && $kind eq 'next' && defined($args->{RAW_MSG}) && length($args->{RAW_MSG})>=6;
 return unless defined $id;
 my ($npc)=grep {$_ && ($_->{name}||'') eq 'Hugin#21' && near($_->{pos}||$_->{pos_to},[158,241],3) && defined $_->{ID} && $_->{ID} eq $id} @{(eval{$npcsList->getItems()}||[])};
 return unless $npc;
 $s->{gh_hugin_prompt_serial}++;$s->{gh_hugin_prompt_kind}=$kind;
}
# Native autoNpcTalk owns the dialogue; send one step only in response to
# the live native prompt, not a second competing Task::TalkNPC.
sub hugin_tick {
 my ($cfg,$s)=@_;
 my ($npc)=grep {$_ && ($_->{name}||'') eq 'Hugin#21' && near($_->{pos}||$_->{pos_to},[158,241],3) && defined $_->{ID}} @{(eval{$npcsList->getItems()}||[])};
 if ($s->{gh_hugin_warp_at}) {
  if (time()-$s->{gh_hugin_warp_at}>20) {pause_run($s,'Teleporte de Hugin nao confirmado.');}return;
 }
 if ($npc && defined $talk{ID} && $talk{ID} eq $npc->{ID}) {
  my $a=$ai_v{npc_talk}||{};
  return unless defined $a->{ID} && $a->{ID} eq $npc->{ID};
  my $kind=$a->{talk}||'';
  # Timestamp changes when the receiver sets a fresh prompt. Keep the stamp
  # until the native task has consumed its queued step; never duplicate it.
  my $key=join(':',$kind,$a->{time}||0,($s->{gh_hugin_prompt_kind}||'') eq $kind ? ($s->{gh_hugin_prompt_serial}||0) : 0);
  return unless $kind eq 'next' || $kind eq 'select';
  return if ($s->{gh_hugin_prompt_key}||'') eq $key;
  return unless eval {AI::is('NPC')};
  my $t=eval {$char->args()};
  return unless $t && eval {$t->can('addSteps') && $t->can('noMoreSteps') && $t->noMoreSteps()};
  return if eval {$t->{wait_for_answer}};
  my $step;
  if ($kind eq 'next') {return if $config{autoTalkCont};$step='c';}
  else {
   my $responses=$talk{responses};return unless ref($responses) eq 'ARRAY';
   my @idx=grep {($responses->[$_]||'') =~ /Ir para o 1.*andar.*Sala do Tesouro/i} 0..$#$responses;
   unless (@idx==1) {pause_run($s,'Menu de Hugin inesperado; nenhuma opcao escolhida.');return;}
   hugin_reward_confirmed($s);
   if (!($cfg->{gh_collect_treasure}//1)) {
    my @cancel=grep {($responses->[$_]||'') =~ /Cancelar Conversa|Cancel Chat/i} 0..$#$responses;
    unless (@cancel==1) {pause_run($s,'Menu de Hugin sem cancelamento identificado.');return;}
    $step='r'.$cancel[0];
   } else {$step='r'.$idx[0];}
  }
  my $ok=eval {$t->addSteps($step)};
  if ($ok) {$s->{gh_hugin_prompt_key}=$key;$s->{gh_hugin_warp_at}=time() if $kind eq 'select' && ($cfg->{gh_collect_treasure}//1);logmsg('Hugin: passo dinamico '.$step);}
  return;
 }
 return unless idle();
 if ($s->{gh_hugin} && !($cfg->{gh_collect_treasure}//1)) {finish_treasure($s);return;}
 if ($s->{gh_hugin_click_at}) {
  return if time()-$s->{gh_hugin_click_at}<($cfg->{gh_hugin_retry_wait}||5);
  delete @{$s}{qw(gh_hugin_click_at gh_hugin_prompt_key)};
 }
 return unless route($cfg,$s,[158,241],4,0) && idle();
 return unless $npc && $messageSender && length($npc->{ID})==4;
 if (($s->{gh_hugin_attempts}||0)>=($cfg->{gh_hugin_attempts}||4)) {pause_run($s,'Hugin nao confirmou o retorno; confira o dialogo.');return;}
 $s->{gh_hugin_attempts}++;$s->{gh_hugin_click_at}=time();
 eval {$messageSender->sendTalk($npc->{ID});};logmsg('Hugin: clique direto, aguardando dialogo/menu.');
}
sub finish_treasure {
 my ($s)=@_; return unless $s->{reward_received};
 $s->{completion_pending}=1;$s->{phase}='COMPLETE';save();logmsg('Recompensa confirmada; entregando encerramento ao gerenciador.');
}
sub tick {
 my ($cfg,$s)=@_;return unless InstanceBot::InstanceManager::is_in_game();
 return if ($s->{phase}||'') eq 'PAUSED';
 if ($s->{death_go_pending}) {InstanceBot::EndlessSpace::_tick_death_return($cfg,$s);return;}
 my $m=map_now();return unless $m;
 unless (inside($m)) {InstanceBot::EndlessSpace::tick($cfg,$s);return;}
 return if !$char || ($char->{hp}//1)<=0 || $s->{dead};
 if (($s->{phase}||'') ne 'ACTIVE') {on_map($cfg,$s);return;}
 my $p=player_pos();return unless $p;
 my $stage=$s->{gh_stage}||'';
 return if $stage eq 'first_reward' && handle_reward_error($cfg,$s);
 if ($stage eq 'reward' && delete $s->{gh_hugin_inventory_error}) {pause_run($s,'Hugin recusou recompensa: inventario cheio ou pesado.');return;}
 sync_attack($cfg,$s);
 $s->{gh_progress_at}||=time();
 if (time()-$s->{gh_progress_at}>($cfg->{gh_idle_timeout}||300)) {pause_run($s,'Limite sem progresso na etapa '.$stage);return;}
 if (!$stage) {on_map($cfg,$s);return;}
 # A same-map warp may precede the custom receiver's map hook.
 if ($m eq '1@gl_k' && $s->{reward_received} && $stage ne 'treasure_entry' && near($p,[265,267],5)) {on_map($cfg,$s);return;}
 if ($stage eq 'intro' && $m eq '1@gl_k' && $p->{y}>210) {on_map($cfg,$s);return;}
 if ($stage eq 'west_entry' && $m eq '2@gl_k' && near($p,[126,123],4)) {on_map($cfg,$s);return;}
 if ($stage eq 'east_entry' && $m eq '2@gl_k' && near($p,[174,101],4)) {on_map($cfg,$s);return;}
 if ($stage eq 'final_entry' && $m eq '2@gl_k' && near($p,[150,179],4)) {on_map($cfg,$s);return;}
 if ($stage eq 'west_exit' && near($p,[150,116],4)) {setstage($s,'east_entry');return;}
 if ($stage eq 'east_exit' && near($p,[150,111],4)) {setstage($s,'final_entry');return;}
 if ($stage eq 'intro') {
  # During reentry the already unlocked cut NPC is still available. Never replay
  # the difficulty menu if the prior run has progressed beyond the introduction.
  if (!$s->{gh_intro_mode} && !$s->{gh_first_done}) {
   if (talk($cfg,$s,'Varmundt#0',[149,41],'c r1 n')) {$s->{gh_intro_mode}=1;$s->{gh_progress_at}=time();save();}return;
  }
  if (!$s->{gh_intro_heinrich} && !$s->{gh_first_done}) {
   if (talk($cfg,$s,'Heinrich#1',[149,100],'r0 n')) {$s->{gh_intro_heinrich}=1;$s->{gh_progress_at}=time();save();}return;
  }
  if ($s->{gh_cut_wait}) {if(time()-$s->{gh_cut_wait}>20){delete $s->{gh_cut_wait};pause_run($s,'Corte do primeiro andar nao confirmado.');}return;}
  if (talk($cfg,$s,'#cut01',[149,96],'x')) { $s->{gh_cut_wait}=time(); }return;
 }
 if ($stage eq 'first_boss') {patrol($cfg,$s,[[150,250],[150,253],[151,256],[149,257],[151,264]],'Origem da Maldi');return;}
 if ($stage eq 'first_reward') {
  if (!$s->{gh_first_reward} && !$s->{gh_reward_probe}) {
   if(talk($cfg,$s,'Varmundt#2',[156,258],'x')) {$s->{gh_reward_probe}=1;logmsg('Dialogo de Varmundt concluido; confirmacao pendente pela passagem ao segundo andar.');}return;
  }
  portal($cfg,$s,[150,284]);return;
 }
 if ($stage eq 'west_entry') {portal($cfg,$s,[145,123]);return;}
 if ($stage eq 'west') {patrol($cfg,$s,sector_points('west',0));return;}
 if ($stage eq 'west_boss') {patrol($cfg,$s,sector_points('west',1),'Cavaleiro Desmorto');return;}
 if ($stage eq 'west_exit') {portal($cfg,$s,[136,122]);return;}
 if ($stage eq 'east_entry') {portal($cfg,$s,[154,101]);return;}
 if ($stage eq 'east') {patrol($cfg,$s,sector_points('east',0));return;}
 if ($stage eq 'east_boss') {patrol($cfg,$s,sector_points('east',1),'Cavaleira Desmorta');return;}
 if ($stage eq 'east_exit') {portal($cfg,$s,[165,101]);return;}
 if ($stage eq 'final_entry') {portal($cfg,$s,[150,163]);return;}
 if ($stage eq 'final') {activate_final($cfg,$s);return;}
 if ($stage eq 'final_boss') {patrol($cfg,$s,\@FINAL,'Amdarais');return;}
 if ($stage eq 'reward') {leave_common_attack(undef) if priority_mode($cfg,$s);hugin_tick($cfg,$s);return;}
 if ($stage eq 'treasure_entry') {if (near($p,[149,198],8)) {setstage($s,'treasure');return;}
  return unless $m eq '1@gl_k';
  if ($s->{gh_fenda_wait}) {if(time()-$s->{gh_fenda_wait}>20){delete $s->{gh_fenda_wait};pause_run($s,'Teleporte da fenda nao confirmado.');}return;}
  if(talk($cfg,$s,'Fenda Estranha#1',[269,267],'x')) {$s->{gh_fenda_wait}=time();}return;}
 if ($stage eq 'treasure') {
  my $i=$s->{gh_treasure_index}||0;
  if ($i>=@TREASURE) {return unless idle();$s->{gh_treasure_wait_at}||=time();return if time()-$s->{gh_treasure_wait_at}<($cfg->{gh_treasure_wait}//5);finish_treasure($s);return;}
  if (talk($cfg,$s,'Fenda Estranha#'.($i+2),$TREASURE[$i],'x')) {$s->{gh_treasure_index}=$i+1;$s->{gh_progress_at}=time();save();}return;
 }
 pause_run($s,'Etapa desconhecida '.$stage);
}
1;
