package InstanceBot::ExtraInstances;
use strict;
use warnings;
use Time::HiRes qw(time);
use Globals qw($char $field $taskManager $monstersList $npcsList);
use Task;
use Task::Route;
use Task::TalkNPC;
use AI ();

sub route_build { return "6.24-magma-storage"; }

# Candidate portal coordinates and approach points from the supplied capture.
# Destination tiles of warp are NOT portal entry tiles.
# V6.14: captured turns retained; only short, near-collinear forward segments grouped.
our @LEGS=(
 {n=>4,portal=>[210,82],arrival=>[252,46],target=>[372,131],points=>[[262,39],[272,34],[279,29],[286,30],[274,37],[277,37],[285,30],[293,27],[303,26],[308,27],[316,28],[327,33],[316,29],[325,31],[331,34],[340,37],[346,37],[352,41],[360,44],[358,46],[368,55],[367,64],[364,65],[367,68],[367,78],[365,82],[366,91],[367,99],[367,105],[363,113],[366,122],[372,131]],via=>[[],[[264,38],[267,37]],[[276,32]],[[284,29]],[],[],[],[[289,28],[293,28]],[],[],[],[],[],[[317,30]],[],[[336,35]],[[343,37]],[],[[359,44]],[],[],[[367,60]],[],[[365,66]],[[367,70],[368,73],[368,76]],[],[[366,85],[366,88]],[[366,94],[367,96]],[[368,102]],[[366,107],[365,111]],[[365,116],[365,119]],[[367,125],[371,130]]]},
 {n=>1,portal=>[194,82],arrival=>[151,48],target=>[20,114],points=>[[146,41],[143,37],[135,32],[130,28],[127,27],[128,27],[119,28],[112,29],[104,29],[94,30],[85,30],[78,31],[74,31],[64,41],[61,44],[56,44],[49,50],[43,56],[38,63],[42,64],[40,68],[41,77],[41,84],[41,88],[36,97],[35,100],[26,106],[20,114]],via=>[[[148,43]],[],[[138,35]],[[132,30],[131,28]],[],[],[[122,27]],[[115,29]],[[108,29]],[[101,29],[98,30]],[[91,30],[88,30]],[[81,30]],[],[[72,33],[70,36],[67,39]],[[63,43]],[],[[53,46],[50,48]],[[48,52],[46,54]],[[42,59],[39,62]],[],[],[[41,71],[41,74]],[[41,81]],[],[[39,91],[37,95]],[],[[31,103],[29,105]],[[24,108],[22,110],[20,113]]]},
 {n=>3,portal=>[208,100],arrival=>[250,111],target=>[307,215],points=>[[257,104],[267,101],[270,102],[267,101],[276,101],[286,102],[295,102],[299,104],[300,109],[300,118],[304,122],[301,131],[301,139],[300,146],[295,152],[294,159],[292,164],[292,174],[293,184],[294,194],[295,202],[295,209],[299,208],[307,215]],via=>[[],[[262,102]],[],[],[],[[280,102],[283,102]],[[289,102],[293,102]],[[297,103]],[[300,107]],[[299,115]],[[302,119]],[[303,125],[303,127]],[[301,134],[300,137]],[[301,143]],[[298,148],[297,150]],[[295,156]],[[292,162]],[[292,168],[292,171]],[[292,177],[293,179],[293,181]],[[294,187],[294,190]],[[295,197],[295,199]],[[295,206]],[],[[302,211],[303,212],[305,214]]]},
 {n=>2,portal=>[188,100],arrival=>[148,128],target=>[88,190],points=>[[142,124],[142,119],[139,110],[129,100],[121,93],[111,90],[101,91],[93,92],[85,94],[78,100],[75,110],[73,119],[72,122],[78,126],[82,132],[82,135],[92,141],[99,149],[100,157],[97,166],[100,171],[95,180],[93,186],[87,189],[88,190]],via=>[[],[[141,121]],[[140,116],[140,113]],[[137,107],[135,105],[132,102]],[[126,98],[123,95]],[[117,91]],[[107,90],[104,90]],[[98,92],[95,92]],[[88,93]],[[81,97],[79,98]],[[77,103],[76,107]],[[75,113],[74,116]],[],[[76,124]],[[80,129]],[],[[85,137],[89,139]],[[94,144],[97,146]],[[99,151],[99,154]],[[100,160],[98,163]],[[98,169]],[[99,173],[97,177]],[[94,183]],[[89,187]],[]]},
 {n=>0,portal=>[198,115],arrival=>[210,172],target=>[199,188],points=>[[208,177],[201,184],[199,188]],via=>[[[209,177]],[[205,180]],[]]},
);
sub _near {
 my ($p,$xy,$d)=@_; return 0 unless $p && $xy;
 return abs($p->{x}-$xy->[0])<=$d && abs($p->{y}-$xy->[1])<=$d;
}
sub _pause {
 my ($s,$why)=@_; InstanceBot::EndlessSpace::defer_routes($s); $s->{phase}='PAUSED';
 InstanceBot::InstanceManager::save_state(); InstanceBot::InstanceLogger::log_warn($why);
}
sub _save { InstanceBot::InstanceManager::save_state(); }
sub on_message {
 my ($msg,$cfg,$s,$key)=@_;
 my $event='';
 if ($key eq 'polvo') {
  # The invitation is issued when the final fixed tentacle dies. A warp to
  # the center can arrive before the attack AI has emitted target_died.
  if (InstanceBot::InstanceManager::current_map() eq $cfg->{map_name}
      && ($s->{octopus_leg}||0)==3
      && ($s->{phase}||'') =~ /^(ACTIVE|PAUSED)$/
      && ($s->{octopus_stage}||'') =~ /^(walk|fight)$/
      && $msg =~ /Eu mesmo vou cuidar de cada um de voc/i) {
   $s->{octopus_boss_invited}=1; _save();
   _confirm_last_at_center($cfg,$s);
  }
  return;
 } elsif ($key eq 'sara') {
  InstanceBot::SaraCapture::message($msg,$s);
  $event='irene_derrotado' if $msg =~ /Irene foi derrotado/i;
  $event='direcao_'.$1 if $msg =~ /dire..o de (2|5|12) horas/i;
 } elsif ($key eq 'poring') {
  $event='grupo_derrotado' if $msg =~ /Derrotou todos esses Porings/i;
  $event='luz_azul' if $msg =~ /coluna de luz azul/i;
  $event='novo_chefe' if $msg =~ /vem outro chefe/i;
  $event='barricadas' if $msg =~ /montaram barricadas/i;
 }
 if ($event && ($s->{profile_event}||'') ne $event) { $s->{profile_event}=$event; _save(); InstanceBot::InstanceLogger::log_info("Evento $key: $event"); }
}
sub _confirm_last_at_center {
 my ($cfg,$s)=@_;
 return 0 unless $s->{active} && ($s->{octopus_leg}||0)==3;
 return 0 unless $s->{octopus_boss_invited} && !$s->{death_go_pending} && !$s->{dead};
 return 0 unless InstanceBot::InstanceManager::current_map() eq $cfg->{map_name};
 my $p=$char && ($char->{pos}||$char->{pos_to});
 return 0 unless _near($p,[199,99],3);
 InstanceBot::EndlessSpace::defer_routes($s);
 _octopus_clear_retry($s);
 delete $s->{octopus_route_reentries}; $s->{octopus_leg}=4; $s->{octopus_stage}='portal'; $s->{octopus_step}=0;
 $s->{phase}='ACTIVE'; $s->{resume_mode}=0;
 delete @{$s}{qw(octopus_boss_invited octopus_kill_pending octopus_wait_at octopus_returning)};
 _save();
 InstanceBot::InstanceLogger::log_info('Quatro tentaculos confirmados: convite do MVP e retorno ao centro. Avancando para o MVP.');
 return 1;
}
sub on_map {
 my ($cfg,$s,$key)=@_; return unless $s->{active};
 my $map=InstanceBot::InstanceManager::current_map(); return unless $map;
 return if $s->{death_go_pending};
 InstanceBot::EndlessSpace::defer_routes($s);
 delete $s->{capture_task};
 if ($map eq $cfg->{map_name}) {
  $s->{phase}='ACTIVE'; $s->{dead}=0;
  delete @{$s}{qw(recovery_disconnected manager_confirmed manager_prompt_seen)};
  if ($key eq 'polvo') {
   _octopus_clear_retry($s);
   my $p=$char->{pos}||$char->{pos_to}; my $i=$s->{octopus_leg}||0; my $leg=$LEGS[$i];
   if (_near($p,[199,99],3)) {
    return if _confirm_last_at_center($cfg,$s);
    if ($i==3 && delete $s->{octopus_kill_pending}) { $s->{octopus_leg}=4; delete @{$s}{qw(octopus_boss_invited octopus_route_reentries)}; }
    elsif ($i==3 && ($s->{octopus_stage}||'') =~ /^(walk|fight)$/ && !$s->{resume_mode}) { _pause($s,'Retorno ao centro sem morte confirmada; verifique e use ib mark.'); return; }
    $s->{resume_mode}=0;
    # After the fourth target the server returns the player to the center.
    # Require a tracked death or explicit confirmation; a warp alone is not a kill.
    $s->{octopus_stage}='portal'; $s->{octopus_step}=0;
    delete @{$s}{qw(octopus_returning octopus_wait_at)};
   } elsif ($leg && _near($p,$leg->{arrival},4)) { $s->{octopus_stage}='walk'; $s->{octopus_step}=0; delete $s->{octopus_wait_at}; }
   else {
    $s->{octopus_returning}=1; $s->{octopus_return_at}=time(); _save();
    InstanceBot::EndlessSpace::_send_chat($cfg->{recovery_exit_command}||'@go 17');
    InstanceBot::InstanceLogger::log_info('Posicao de retomada fora do centro: retornando para reentrar com progresso preservado.');
   }
  } else {
   _clear_capture_runtime($s); sync_capture($s,$key);
  }
 } elsif ($s->{octopus_returning}) {
  $s->{phase}='RECOVERY_WAIT'; $s->{recovery_since}=time(); $s->{recovery_action_sent}=0;
  delete @{$s}{qw(octopus_returning recovery_disconnected join_attempts)};
 }
 _save();
}
# Polvo only: a temporary route failure is not a failed instance.
sub _octopus_clear_retry {
 my ($s)=@_;
 delete @{$s}{qw(octopus_route_retry_at octopus_route_retries octopus_route_reason octopus_route_log_at octopus_route_goal octopus_route_settle_at octopus_route_error octopus_route_via octopus_route_via_active)};
}
sub _octopus_immobilized {
 return 0 unless $char;
 return 1 if eval { $char->statusActive('EFST_STOP') };
 my $statuses=$char->{statuses};
 return ref($statuses) eq 'HASH' && $statuses->{EFST_STOP} ? 1 : 0;
}
sub _octopus_route_wait {
 my ($s,$reason)=@_;
 return unless $s->{octopus_route_retry_at};
 return if time()<($s->{octopus_route_log_at}||0);
 $s->{octopus_route_log_at}=time()+5;
 InstanceBot::InstanceLogger::log_info("[polvo] Recuperacao de rota: $reason; checkpoint preservado.");
}
sub _octopus_route_failed {
 my ($cfg,$s,$reason)=@_;
 $reason ||= "destino nao alcancado";
 my $delay=$cfg->{octopus_route_retry_delay}//2; $delay=0 if $delay<0;
 $s->{octopus_route_retry_at}=time()+$delay;
 $s->{octopus_route_reason}=$reason;
 delete $s->{octopus_route_log_at};
 _save();
 InstanceBot::InstanceLogger::log_warn('[polvo] Rota interrompida: '.$reason.'; ponto preservado.');
}
sub _octopus_error_text {
 my ($e)=@_; return 'sem erro informado' unless $e;
 return join(' ',map {$_.'='.$e->{$_}} grep {defined $e->{$_}} qw(code message)) || 'erro sem descricao' if ref($e) eq 'HASH';
 return "$e";
}
sub _octopus_reenter {
 my ($cfg,$s)=@_;
 my $max=$cfg->{octopus_route_reentry_max}//1;
 if (($s->{octopus_route_reentries}||0)>=$max) {
  _pause($s,'[polvo] Limite de recuperacao atingido; progresso preservado. Use ib resume.'); return;
 }
 $s->{octopus_route_reentries}++;
 _octopus_clear_retry($s);
 $s->{octopus_returning}=1; $s->{octopus_return_at}=time();
 $s->{resume_mode}=1; _save();
 InstanceBot::InstanceLogger::log_warn('[polvo] Rota esgotada; retornando para reentrar na mesma instancia e no mesmo tentaculo.');
 InstanceBot::EndlessSpace::_send_chat($cfg->{recovery_exit_command}||'@go 17');
}
sub _route {
 my ($cfg,$s,$xy,$dist)=@_;
 return unless $taskManager && $char && $field;
 if (_octopus_immobilized()) { _octopus_route_wait($s,'EFST_STOP ativo'); return; }
 unless (AI::isIdle()) { _octopus_route_wait($s,'aguardando IA/combate'); return; }
 if (grep {$taskManager->countTasksByName($_)} qw(TalkNPC Route MapRoute)) { _octopus_route_wait($s,'aguardando tarefa existente'); return; }
 my $p=_capture_position(); return unless $p;
 if ($s->{octopus_route_retry_at}) {
  return if time()<$s->{octopus_route_retry_at};
  my $max=$cfg->{octopus_route_max_retries}//3; $max=0 if $max<0;
  if (($s->{octopus_route_retries}||0)>=$max) { _octopus_reenter($cfg,$s); return; }
  $s->{octopus_route_retries}++;
  delete @{$s}{qw(octopus_route_retry_at octopus_route_log_at)};
  # On first failure insert captured intermediate waypoints from this segment.
  # Start at the nearest intermediate to avoid returning to the beginning.
  if (!$s->{octopus_route_via_active} && ($s->{octopus_stage}||'') eq 'walk') {
   my $leg=$LEGS[$s->{octopus_leg}||0];
   my @via=@{$leg->{via}[$s->{octopus_step}||0]||[]};
   if (@via) {
    my $best=0;
    for my $k (1..$#via) {
     $best=$k if abs($p->{x}-$via[$k][0])+abs($p->{y}-$via[$k][1]) < abs($p->{x}-$via[$best][0])+abs($p->{y}-$via[$best][1]);
    }
    @via=@via[$best..$#via];
    $s->{octopus_route_via}=\@via;
   }
   $s->{octopus_route_via_active}=1;
  }
  InstanceBot::InstanceLogger::log_info('[polvo] Recuperando rota para '.join(',',@$xy).' (tentativa '.$s->{octopus_route_retries}.'/'.$max.').');
 }
 my $via=$s->{octopus_route_via};
 if ($via && @$via) {
  shift @$via while @$via && _near($p,$via->[0],1);
 }
 my $subgoal=$via && @$via ? 1:0;
 my $dest=$subgoal?$via->[0]:$xy; my $d=$subgoal?1:$dist;
 my $task=eval {Task::Route->new(field=>$field,x=>$dest->[0],y=>$dest->[1],actor=>$char,distFromGoal=>$d,notifyUponArrival=>1,attackOnRoute=>1,maxTime=>($cfg->{octopus_route_timeout}||30))};
 unless ($task) { _octopus_route_failed($cfg,$s,'falha ao criar Task::Route: '._octopus_error_text($@)); return; }
 $task->{stopWhenMapChanged}=1; $task->{disableOnMapTeleport}=1;
 my $ok=eval {$taskManager->add($task);1};
 unless ($ok) { _octopus_route_failed($cfg,$s,'falha ao adicionar Task::Route: '._octopus_error_text($@));return; }
 $s->{route_task}=$task; $s->{octopus_route_at}=time();
 $s->{octopus_route_goal}=[$dest->[0],$dest->[1],$d,$subgoal];
 InstanceBot::InstanceLogger::log_info('[polvo] Rota '.join(',',@$dest).' origem='.$p->{x}.','.$p->{y}.' ponto='.($s->{octopus_step}||0).($subgoal?' (intermediario da captura)':''));
}
# target_died is emitted by the OpenKore attack AI with the dead monster.
# Require both the target name and fixed coordinates, never just disappearance.
sub on_target_died {
 my ($args,$cfg,$s)=@_;
 return unless $s->{active} && InstanceBot::InstanceManager::current_map() eq $cfg->{map_name};
 return if ($s->{phase}||'') ne 'ACTIVE';
 my $i=$s->{octopus_leg}||0; return unless $i<4;
 my $m=$args->{monster} || $args->{target}; return unless ref $m;
 my $name=$m->{name}||''; my $pos=$m->{pos}||$m->{pos_to};
 return unless $name =~ /Tent.culo de Polvo/i && _near($pos,$LEGS[$i]{target},8);
 return if $name =~ /#(\d+)/ && $1!=$LEGS[$i]{n};
 $s->{octopus_kill_pending}=1;
}
sub mark_tentacle {
 my ($cfg,$s,$verified)=@_; return unless $s->{active} && InstanceBot::InstanceManager::current_map() eq $cfg->{map_name};
 my $i=$s->{octopus_leg}||0; return unless $i<4;
 my $leg=$LEGS[$i]; my $p=$char->{pos}||$char->{pos_to};
 unless ($verified || _near($p,$leg->{target},15) || ($i==3 && _near($p,[199,99],3))) {
  InstanceBot::InstanceLogger::log_warn('Confirmacao recusada: personagem fora da area esperada.'); return;
 }
 InstanceBot::EndlessSpace::defer_routes($s);
 _octopus_clear_retry($s);
 delete @{$s}{qw(octopus_wait_at octopus_route_reentries)}; $s->{octopus_leg}=$i+1; $s->{octopus_step}=0; $s->{octopus_stage}='portal'; $s->{phase}='ACTIVE'; _save();
 InstanceBot::InstanceLogger::log_info('Tentaculo #'.$leg->{n}.($verified?' confirmado por target_died.':' confirmado manualmente.'));
 if ($i<3) {
  $s->{octopus_returning}=1; $s->{octopus_return_at}=time(); _save();
  InstanceBot::EndlessSpace::_send_chat($cfg->{recovery_exit_command}||'@go 17');
 } elsif (!_near($p,[199,99],3)) { $s->{octopus_stage}='wait_center'; $s->{octopus_wait_at}=time(); _save(); }
}
sub tick {
 my ($cfg,$s,$key)=@_; return unless InstanceBot::InstanceManager::is_in_game();
 my $map=InstanceBot::InstanceManager::current_map(); return unless $map;
 return if $key eq 'polvo' && _confirm_last_at_center($cfg,$s);
 if ($s->{death_go_pending}) { InstanceBot::EndlessSpace::_tick_death_return($cfg,$s); return; }
 if ($s->{reward_received} && ($key eq 'polvo' || ($s->{phase}||'') =~ /^(COMPLETE|EXITING)$/) && ($s->{phase}||'') !~ /^(STARTING|WAIT_CREATED)$/) {
  if ($map ne $cfg->{map_name}) { InstanceBot::InstanceManager::tick_completion($cfg); return; }
  if (($s->{phase}||'') ne 'EXITING') { InstanceBot::EndlessSpace::_start_exit($cfg,$s); }
  return;
 }
 return if ($s->{phase}||'') eq 'PAUSED';
 if ($map ne $cfg->{map_name}) { InstanceBot::EndlessSpace::tick($cfg,$s); return; }
 return if ($s->{phase}||'') eq 'PAUSED';
 if (($s->{phase}||'') eq 'RECOVERY_WAIT' || ($s->{phase}||'') eq 'ENTERING') {
  on_map($cfg,$s,$key); return;
 }
 return unless ($s->{phase}||'') eq 'ACTIVE';
 if ($key ne 'polvo') { tick_capture($cfg,$s,$key); return; }
 my $p=_capture_position(); return unless $p;
 if (delete $s->{octopus_kill_pending}) { mark_tentacle($cfg,$s,1); return; }
 if ($s->{octopus_returning}) {
  if (time()-($s->{octopus_return_at}||0)>15) { _pause($s,'Retorno nao confirmado; use ib resume.'); } return;
 }
 my $i=$s->{octopus_leg}||0; my $leg=$LEGS[$i] or return;
 my $stage=$s->{octopus_stage}||'portal';
 if ($stage eq 'wait_center') {
  if (_near($p,[199,99],3)) {$s->{octopus_stage}='portal'; _save();}
  elsif (time()-($s->{octopus_wait_at}||0)>15) {_pause($s,'Teleporte automatico nao confirmado.');} return;
 }
 if (my $task=$s->{route_task}) {
  my $status=eval {$task->getStatus()}; my $status_error=$@;
  unless (!defined($status) || $status==Task::DONE || $status==Task::STOPPED) {
   # A running Task::Route owns its movement; do not interrupt combat.
   return;
  }
  my $err=eval {$task->getError()}; my $err_read=$@;
  delete $s->{route_task};
  $s->{octopus_route_error}='status='.(defined($status)?$status:'indefinido').' erro='._octopus_error_text($status_error||$err_read||$err);
  $s->{octopus_route_settle_at}=time()+($cfg->{octopus_route_settle_delay}//0.7);
  InstanceBot::InstanceLogger::log_info('[polvo] Task::Route terminou: '.$s->{octopus_route_error}.' pos='.$p->{x}.','.$p->{y});
 }
 if (exists $s->{octopus_route_settle_at}) {
  my $goal=$s->{octopus_route_goal};
  return if time()<$s->{octopus_route_settle_at};
  return if _octopus_immobilized() || !AI::isIdle();
  delete @{$s}{qw(octopus_route_settle_at octopus_route_goal)};
  if ($goal && _near($p,[$goal->[0],$goal->[1]],$goal->[2])) {
   if ($goal->[3]) {
    shift @{$s->{octopus_route_via}} if @{$s->{octopus_route_via}||[]};
    delete $s->{octopus_route_error};
    # Intermediate success does not consume the main checkpoint or reset retry budget.
    return;
   }
   _octopus_clear_retry($s);
  } else {
   _octopus_route_failed($cfg,$s,($s->{octopus_route_error}||'sem destino').' pos='.$p->{x}.','.$p->{y}.' alvo='.($goal?join(',',@$goal[0,1]):'?'));return;
  }
 }
 if ($stage eq 'portal') {
  if (_near($p,$leg->{arrival},4)) {_octopus_clear_retry($s);$s->{octopus_stage}='walk';$s->{octopus_step}=0;_save();return;}
  if (_near($p,$leg->{portal},0)) {
   _octopus_clear_retry($s);
   return if _octopus_immobilized() || !AI::isIdle();
   unless ($s->{octopus_wait_at}) { $s->{octopus_wait_at}=time(); eval { $char->sendMove(@{$leg->{portal}}); } if AI::isIdle(); }
   if(time()-$s->{octopus_wait_at}>8){_pause($s,'Portal candidato nao teleportou; atravesse manualmente e use ib resume.');} return;
  }
  _route($cfg,$s,$leg->{portal},0); return;
 }
 if ($stage eq 'walk') {
  if ($i==4 && !$s->{octopus_buff_sent}) { $s->{octopus_buff_sent}=1; InstanceBot::EndlessSpace::_send_chat($cfg->{octopus_buff_command}||'@buff') if ($cfg->{octopus_buff_command}//'@buff') ne ''; }
  my $j=$s->{octopus_step}||0; my $point=$leg->{points}[$j];
  if (!$point || ($j==$#{$leg->{points}} && _near($p,$leg->{target},8))) {
   _octopus_clear_retry($s); $s->{octopus_stage}='fight'; _save();
   InstanceBot::InstanceLogger::log_info($i<4?'Aguardando combate. Apos confirmar a morte, use ib mark.':'Aguardando MVP e mensagem de recompensa.'); return;
  }
  if (_near($p,$point,1)) {_octopus_clear_retry($s);$s->{octopus_step}=$j+1;_save();return;}
  _route($cfg,$s,$point,1); return;
 }
 if ($stage eq 'fight' && $i==3 && _near($p,[199,99],3)) {
  # The automatic warp after last tentacle is a useful signal but the operator confirms.
  return;
 }
}
sub sync_capture {
 my ($s,$key)=@_; my $r=$InstanceBot::CapturedRoutes::ROUTES{$key} or return;
 my $p=_capture_position(); return unless $p;
 if ($key eq 'sara') {return if InstanceBot::SaraCapture::sync($s,$p,$r);_pause($s,'[sara] Posicao fora da area salva; use ib resume na entrada.');return;}
 my $idx=$s->{capture_index}||0;
 # A confirmed warp is the only automatic jump across a segment boundary.
 for my $j (0..$#$r) {
  next unless $r->[$j][0] eq 'warp' && _near($p,[$r->[$j][1],$r->[$j][2]],2);
  if ($j >= $idx || $j==0) {
   $s->{capture_index}=$j+1; delete $s->{capture_wait_at}; _save(); return;
  }
 }
 # Resume inside the same movement segment: if the server position is
 # already at a nearby forward waypoint, keep the confirmed steps. Do not
 # cross a dialogue, buff or warp and do not infer progress from distant tiles.
 if ($idx && $r->[$idx] && $r->[$idx][0] eq 'move') {
  my ($best,$best_d);
  for my $j ($idx..$idx+8) {
   last unless $r->[$j] && $r->[$j][0] eq 'move';
   my $d=abs($p->{x}-$r->[$j][1])+abs($p->{y}-$r->[$j][2]);
   if ($d<=2 && (!defined $best_d || $d<$best_d)) {($best,$best_d)=($j,$d);}
  }
  if (defined $best && $best>$idx) {
   $s->{capture_index}=$best; _save();
   InstanceBot::InstanceLogger::log_info("[$key] retomada ajustada ao ponto proximo $best, sem atravessar eventos.");return;
  }
  return if defined $best;
 }
 if ($idx && $r->[$idx-1] && $r->[$idx-1][0] eq 'move' && _near($p,[$r->[$idx-1][1],$r->[$idx-1][2]],8)) {return;}
 if ($idx && !$s->{capture_task}) { _pause($s,'Posicao de retomada nao confirmada; verifique o percurso e use ib checkpoint.'); }
}
# calcPosition interpolates actual walking position instead of reusing the
# origin of the last movement. Fallback for older/custom builds.
sub _capture_position {
 return unless $char;
 my $p=eval { require Utils; Utils::calcPosition($char) };
 return $p if ref($p) eq 'HASH' && defined $p->{x} && defined $p->{y};
 return $char->{pos}||$char->{pos_to};
}
sub _clear_capture_runtime {
 my ($s)=@_;
 delete @{$s}{qw(sara_dialog_verify_until sara_patrol_round capture_task capture_goal capture_settle_until capture_route_started capture_next_at capture_wait_at capture_retry_count capture_blocked_since capture_force_single capture_reason capture_debug_at capture_dialog_started poring_combat_since poring_combat_signature poring_attack_retry)};
}
sub _capture_log {
 my ($cfg,$s,$key,$why,$force)=@_;
 $s->{capture_reason}=$why;
 return unless $cfg->{route_debug};
 return unless $force || time()>=($s->{capture_debug_at}||0);
 $s->{capture_debug_at}=time()+5;
 my $p=_capture_position()||{}; my $i=$s->{capture_index}||0;
 InstanceBot::InstanceLogger::log_info("[$key][rota ".route_build()."] checkpoint=$i pos=".($p->{x}//'?').','.($p->{y}//'?')." $why");
}
sub _capture_advance {
 my ($cfg,$s,$idx)=@_;
 $s->{capture_index}=$idx;
 delete @{$s}{qw(sara_dialog_verify_until capture_goal capture_settle_until capture_route_started capture_wait_at capture_retry_count capture_blocked_since capture_force_single capture_reason capture_debug_at capture_dialog_started)};
 $s->{capture_next_at}=time()+($cfg->{route_step_delay}//0.2);
 _save();
}
sub _capture_goal {
 my ($cfg,$s,$r,$idx,$p,$key)=@_;
 my $end=$idx;
 my $max=$cfg->{capture_group_points}//8; my $radius=$cfg->{capture_group_distance}//24;
 if (($key||'') eq 'sara') { $max=$cfg->{sara_group_points}//8;$radius=$cfg->{sara_group_distance}//24;$max=($max>3?3:$max) if $s->{sara_patrol_round}; }
 $max=1 if $max<1; $max=20 if $max>20;
 $radius=1 if $radius<1; $radius=40 if $radius>40;
 # Never group over a dialog, warp, buff or the exact approach tile before warp.
 unless ($s->{capture_force_single}) {
  for my $j ($idx+1..$idx+$max-1) {
   last unless $r->[$j] && $r->[$j][0] eq 'move';
   last if $r->[$j+1] && $r->[$j+1][0] eq 'warp';
   last unless _near($p,[$r->[$j][1],$r->[$j][2]],$radius);
   # Preserve significant turns/reversals in the recorded path rather than
   # cutting across a corner or retracing a combat detour in a single task.
   my ($ax,$ay)=($r->[$j-1][1],$r->[$j-1][2]);
   my ($bx,$by)=($r->[$j][1],$r->[$j][2]);
   my ($dx,$dy)=($ax-$p->{x},$ay-$p->{y});
   my ($ux,$uy)=($bx-$ax,$by-$ay);
   my $dot=$dx*$ux+$dy*$uy;
   last if $dot<0;
   # Do not group a sharp turn when both legs are meaningful.
   last if ($dx*$dx+$dy*$dy)>=16 && ($ux*$ux+$uy*$uy)>=9
       && 4*$dot*$dot<($dx*$dx+$dy*$dy)*($ux*$ux+$uy*$uy);
   if (($key||'') eq 'sara') {
    last if $InstanceBot::SaraCapture::ANCHOR{$j-1};
    my ($ex,$ey)=($bx-$p->{x},$by-$p->{y});my $len=$ex*$ex+$ey*$ey;last unless $len;
    my $ok=1;my $dev=$cfg->{sara_route_max_deviation}//1;
    for my $k ($idx..$j-1){my ($kx,$ky)=($r->[$k][1]-$p->{x},$r->[$k][2]-$p->{y});my $proj=$kx*$ex+$ky*$ey;my $cross=$kx*$ey-$ky*$ex;if($proj<0||$proj>$len||$cross*$cross>$dev*$dev*$len){$ok=0;last;}}
    last unless $ok;
   }
   $end=$j;
  }
 }
 my $portal=$r->[$end+1] && $r->[$end+1][0] eq 'warp';
 my $talk=$r->[$end+1] && $r->[$end+1][0] eq 'talk';
 my $tol=$cfg->{route_arrival_tolerance}//2;
 $tol=0 if $tol<0; $tol=3 if $tol>3;
 return {index=>$end,x=>$r->[$end][1],y=>$r->[$end][2],dist=>$portal?0:1,
  arrival_tol=>$portal?0:($talk?1:(($key||'') eq 'sara' && $InstanceBot::SaraCapture::ANCHOR{$end}?1:$tol)),start_x=>$p->{x},start_y=>$p->{y}};
}
sub _sara_patrol_start {
 my ($cfg,$s,$area)=@_;return 0 unless $area>=1 && $area<=5 && ($cfg->{sara_patrol_enabled}//1);
 my $round=++$s->{sara_patrol_round};
 if($round>($cfg->{sara_patrol_max_rounds}||3)){_pause($s,"[sara] Area $area: patrulhas esgotadas; passagem ou recompensa nao confirmada.");return 1;}
 my $lo=$InstanceBot::SaraCapture::AREAS[$area][0];
 InstanceBot::InstanceLogger::log_info("[sara] Area $area: patrulha fiel $round; mortes observadas=".InstanceBot::SaraCapture::death_count($s)."/$InstanceBot::SaraCapture::EXPECTED[$area]");
 _capture_advance($cfg,$s,$lo+1);return 1;
}
sub _capture_retry {
 my ($cfg,$s,$key,$why)=@_;
 delete @{$s}{qw(capture_settle_until capture_route_started)};
 # Preserve the same forward goal across retries. Recomputing from the
 # original checkpoint after a partial walk caused the oscillation in V6.3.
 $s->{capture_retry_count}=($s->{capture_retry_count}||0)+1;
 $s->{capture_blocked_since}||=time();
 my $limit=$cfg->{barrier_timeout}||60;
 # Poring may have a temporarily closed barrier. Retry without stepping
 # backwards; do not count normal position settling as a blocked route.
 if (time()-$s->{capture_blocked_since}>=$limit || ($key ne 'poring' && $s->{capture_retry_count}>=($cfg->{route_max_retries}||3))) {
  if ($key eq 'sara') {my $a=$s->{sara_area}||0;my $g=$s->{capture_goal};if($a>=1 && $a<5 && $g && $g->{index}==$InstanceBot::SaraCapture::AREAS[$a][1] && !InstanceBot::SaraCapture::portal_visible($a) && !(($s->{sara_unlocked}||0)&(1<<$a))){return if _sara_patrol_start($cfg,$s,$a);}}
  _pause($s,"[$key] checkpoint ".($s->{capture_index}||0)." bloqueado: $why. Use ib resume apos verificar.");return;
 }
 $s->{capture_next_at}=time()+($cfg->{route_retry_delay}//1);
 _capture_log($cfg,$s,$key,"aguardando liberacao/rota: $why; tentativa $s->{capture_retry_count}",1);
}
sub tick_capture {
 my ($cfg,$s,$key)=@_; my $r=$InstanceBot::CapturedRoutes::ROUTES{$key} or return;
 my $p=_capture_position(); return unless $p;
 InstanceBot::SaraCapture::migrate($s) if $key eq 'sara';
 my $idx=$s->{capture_index}||0;
 if ($key eq 'poring' && !$s->{capture_task} && (!$r->[$idx] || $r->[$idx][0] eq 'move' || $r->[$idx][0] eq 'warp')) {return if InstanceBot::Profiles::Poring::combat_before_move($cfg,$s,$p);}
 if ($key eq 'sara') {
  my $a=InstanceBot::SaraCapture::area($idx);$s->{sara_area}=$a unless $r->[$idx] && $r->[$idx][0] eq 'warp';
  if ($s->{sara_patrol_round} && AI::isIdle() && !$s->{route_task} && !$s->{capture_goal} && $a>=1 && $a<5 && ($r->[$idx] && $r->[$idx][0] eq 'move') && (InstanceBot::SaraCapture::portal_visible($a) || (($s->{sara_unlocked}||0)&(1<<$a)))) {my $end=$InstanceBot::SaraCapture::AREAS[$a][1];if($idx<$end){_capture_advance($cfg,$s,$end);return;}}
  if ($r->[$idx] && $r->[$idx][0] eq 'talk') {
   my $bit=InstanceBot::SaraCapture::dialog_bit($r->[$idx][1]);
   InstanceBot::SaraCapture::mark_dialog($s,1) if $bit==1 && InstanceBot::SaraCapture::portal_visible(0);
   InstanceBot::SaraCapture::mark_dialog($s,2) if $bit==2 && InstanceBot::SaraCapture::portal_visible(1);
   if ($bit && (($s->{sara_dialogs}||0)&$bit) && !$s->{capture_task}) {_capture_advance($cfg,$s,$idx+1);return;}
  }
 }
 if (my $t=$s->{capture_task}) {
  my $status=eval {$t->getStatus()};
  unless (defined $status && ($status==Task::DONE || $status==Task::STOPPED)) {
   if(time()-($s->{capture_dialog_started}||time())>($key eq 'sara'?($cfg->{sara_dialog_timeout}||120):($cfg->{dialog_timeout}||30))) {_pause($s,'Dialogo excedeu timeout; use ib resume.');}
   else {_capture_log($cfg,$s,$key,'aguardando dialogo',0);} return;
  }
  delete $s->{capture_task};
  if ($key eq 'sara') {
   my $bit=InstanceBot::SaraCapture::dialog_bit($r->[$idx][1]);
   InstanceBot::SaraCapture::mark_dialog($s,1) if $bit==1 && InstanceBot::SaraCapture::portal_visible(0);
   InstanceBot::SaraCapture::mark_dialog($s,2) if $bit==2 && InstanceBot::SaraCapture::portal_visible(1);
   unless (($s->{sara_dialogs}||0)&$bit) {
    # Normal server close may precede event or portal appearance. Wait briefly for proof, never skip on NPC absence alone.
    $s->{sara_dialog_verify_until}=time()+5;return;
   }
  } elsif ($status==Task::STOPPED || eval {$t->getError()}) {_pause($s,'Dialogo interrompido; verifique e use ib checkpoint.');return;}
  _capture_advance($cfg,$s,$idx+1); return;
 }
 if (my $t=$s->{route_task}) {
  my $g=$s->{capture_goal}; my $status=eval {$t->getStatus()};
  unless (defined $status && ($status==Task::DONE || $status==Task::STOPPED)) {
   _capture_log($cfg,$s,$key,'rota em curso para '.($g?"$g->{x},$g->{y}":'?'),0); return;
  }
  delete $s->{route_task};
  # DONE may precede the final movement update. Hold the original goal and
  # give calcPosition time to converge; do not schedule a reverse route.
  if ($g) {
   $s->{capture_settle_until}=time()+($cfg->{route_settle_delay}//0.5);
  } else {
   _capture_retry($cfg,$s,$key,'rota terminou sem destino registrado');return;
  }
 }
 if (my $g=$s->{capture_goal}) {
  # Re-evaluate the same goal on every loop (also while waiting to retry).
  if (_near($p,[$g->{x},$g->{y}],$g->{arrival_tol}//$g->{dist})) {
   _capture_log($cfg,$s,$key,"chegada confirmada ao checkpoint $g->{index}",1);
   _capture_advance($cfg,$s,$g->{index}+1);return;
  }
  if (exists $s->{capture_settle_until}) {
   if (time()<$s->{capture_settle_until}) {
    _capture_log($cfg,$s,$key,"aguardando posicao final de $g->{x},$g->{y}",0);return;
   }
   # If the grouped route never made progress, try the first waypoint to
   # activate a local event. Do not fall back after partial forward travel.
   if ($g->{index}>$idx
       && _near($p,[$g->{start_x},$g->{start_y}],1)) {
    delete $s->{capture_goal}; $s->{capture_force_single}=1;
   }
   _capture_retry($cfg,$s,$key,'destino nao alcancado apos estabilizacao');return;
  }
 }
 return if time()<($s->{capture_next_at}||0);
 if ($key eq 'sara' && $s->{sara_dialog_verify_until}) {
  my $q=$r->[$idx];my $bit=$q && $q->[0] eq 'talk'?InstanceBot::SaraCapture::dialog_bit($q->[1]):0;
  InstanceBot::SaraCapture::mark_dialog($s,1) if $bit==1 && InstanceBot::SaraCapture::portal_visible(0);
  if ($bit && (($s->{sara_dialogs}||0)&$bit)) {delete $s->{sara_dialog_verify_until};_capture_advance($cfg,$s,$idx+1);return;}
  if(time()<$s->{sara_dialog_verify_until}){return;}delete $s->{sara_dialog_verify_until};_pause($s,"[sara] Fim do dialogo sem evento confirmado; checkpoint $idx.");return;
 }
 my $a=$r->[$idx];
 unless ($a) {
  if ($s->{reward_received}) {InstanceBot::EndlessSpace::_start_exit($cfg,$s);return;}
  $s->{capture_wait_at}||=time(); _capture_log($cfg,$s,$key,'aguardando recompensa final',0);
  if ($key eq 'sara' && AI::isIdle() && time()-$s->{capture_wait_at}>($cfg->{sara_warp_wait}||5)){return if _sara_patrol_start($cfg,$s,5);}
  if(time()-$s->{capture_wait_at}>($cfg->{barrier_timeout}||60)){_pause($s,'Percurso terminou sem recompensa confirmada. Verifique a fase final.');}return;
 }
 my ($type,$x,$y,$frame)=@$a;
 if ($type eq 'warp') {
  if (_near($p,[$x,$y],2)) {delete $s->{sara_patrol_round};$s->{sara_area}=InstanceBot::SaraCapture::area($idx) if $key eq 'sara';_capture_advance($cfg,$s,$idx+1);return;}
  $s->{capture_wait_at}||=time();
  if ($key eq 'sara' && $idx && time()-$s->{capture_wait_at}>($cfg->{sara_warp_wait}||5) && AI::isIdle()) {
   my $area=InstanceBot::SaraCapture::area($idx)-1;
   if ($area>=1 && !InstanceBot::SaraCapture::portal_visible($area) && !(($s->{sara_unlocked}||0)&(1<<$area)) && ($cfg->{sara_patrol_enabled}//1)) {
    return if _sara_patrol_start($cfg,$s,$area);
   }
  }
  if(time()-$s->{capture_wait_at}>($cfg->{barrier_timeout}||60)){_pause($s,"Teleporte esperado no frame $frame nao confirmado.");return;}
  my $prev=$idx ? $r->[$idx-1] : undef;
  if ($prev && $prev->[0] eq 'move' && AI::isIdle()) {eval {$char->sendMove($prev->[1],$prev->[2]);}; $s->{capture_next_at}=time()+($cfg->{route_retry_delay}//1);}
  _capture_log($cfg,$s,$key,"aguardando teleporte para $x,$y",0);return;
 }
 unless(AI::isIdle()) {_capture_log($cfg,$s,$key,'aguardando IA (combate/outra tarefa)',0);return;}
 if ($type eq 'move') {
  return unless $taskManager && $field;
  return if grep {$taskManager->countTasksByName($_)} qw(TalkNPC Route MapRoute);
  my $g=$s->{capture_goal}||_capture_goal($cfg,$s,$r,$idx,$p,$key);
  if (_near($p,[$g->{x},$g->{y}],$g->{arrival_tol}//$g->{dist})) {_capture_advance($cfg,$s,$g->{index}+1);return;}
  $s->{capture_goal}=$g;
  my $task=eval {Task::Route->new(field=>$field,x=>$g->{x},y=>$g->{y},actor=>$char,distFromGoal=>$g->{dist},notifyUponArrival=>1,attackOnRoute=>($key eq 'poring'?2:1),maxTime=>($cfg->{capture_route_timeout}||20))};
  unless($task){_capture_retry($cfg,$s,$key,'nao foi possivel criar rota');return;}
  $task->{stopWhenMapChanged}=1;$task->{disableOnMapTeleport}=1;
  $taskManager->add($task);$s->{route_task}=$task;$s->{capture_goal}=$g;$s->{capture_route_started}=time();
  _capture_log($cfg,$s,$key,"rota para $g->{x},$g->{y} (ate checkpoint $g->{index}, frame $frame)",1);return;
 }
 if ($type eq 'buff') { InstanceBot::EndlessSpace::_send_chat('@buff');_capture_advance($cfg,$s,$idx+1);return; }
 if ($type eq 'talk') {
  return unless $taskManager && $npcsList;
  return if grep {$taskManager->countTasksByName($_)} qw(TalkNPC Route MapRoute);
  # Captured NPC coordinates are authoritative when explicitly verified.
  # Keep the original name as a stable dialogue key for SaraCapture, not a filter.
  my $xy=$key eq 'sara' && ref($a->[4]) eq 'ARRAY' ? $a->[4] : undef;
  return if $xy && InstanceBot::InstanceManager::current_map() ne '1@sara';
  my $label=$xy ? "coordenada $xy->[0],$xy->[1]" : $x;
  my @n=grep {
   my $n=$_; my $np=$n && ($n->{pos}||$n->{pos_to});
   $n && !$n->{dead} && !$n->{disappeared} && $np && defined $np->{x} && defined $np->{y}
     && _near($np,[$p->{x},$p->{y}],20)
     && ($xy ? _near($np,$xy,0) : ($n->{name}||'') eq $x)
  } @{(eval{$npcsList->getItems()}||[])};
  if (@n!=1) { $s->{capture_wait_at}||=time();_capture_log($cfg,$s,$key,"aguardando NPC $label",0);if(time()-$s->{capture_wait_at}>($cfg->{dialog_timeout}||30)){_pause($s,"NPC $label nao identificado de forma unica; frame $frame.");}return; }
  my $pos=$n[0]{pos}||$n[0]{pos_to};
  my $task=eval{Task::TalkNPC->new(x=>$pos->{x},y=>$pos->{y},sequence=>$y,actor=>$char)};
  unless($task){_pause($s,"Nao foi possivel iniciar dialogo $x.");return;}
  delete $s->{capture_wait_at};$taskManager->add($task);$s->{capture_task}=$task;$s->{capture_dialog_started}=time();
  _capture_log($cfg,$s,$key,"dialogo obrigatorio $label (NPC: ".($n[0]{name}//'desconhecido').")",1);return;
 }
}
sub checkpoint {
 my ($cfg,$s,$key,$idx)=@_;my $r=$InstanceBot::CapturedRoutes::ROUTES{$key} or return;
 unless(defined $idx && $idx =~ /^\d+$/ && $idx<@$r && InstanceBot::InstanceManager::current_map() eq $cfg->{map_name}) {InstanceBot::InstanceLogger::log_warn('Checkpoint invalido. Use indice do percurso no mapa correto.');return;}
 InstanceBot::EndlessSpace::defer_routes($s);$s->{capture_index}=$idx;$s->{phase}='ACTIVE';_clear_capture_runtime($s);_save();
}
1;
