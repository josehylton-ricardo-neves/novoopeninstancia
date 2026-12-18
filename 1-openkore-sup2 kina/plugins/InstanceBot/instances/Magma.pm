package InstanceBot::Magma;
use strict;
use warnings;
use Time::HiRes qw(time);
use Globals qw($char $field $monstersList $taskManager $messageSender %config);
use AI ();
use Task;
use Task::Route;

# Only the two recorded waves. Do not select the MVP or unknown classes.
our %CLASSES=(1=>{map {$_=>1} qw(1367 1379 1382 1384 1385 1387)},2=>{map {$_=>1} 20372..20378});
our %saved_attack;
sub inside { InstanceBot::InstanceManager::current_map() eq 'mag_dun03' }
sub save { InstanceBot::InstanceManager::save_state() }
sub logmsg { InstanceBot::InstanceLogger::log_info('[magma] '.$_[0]) }
sub dist { my ($p,$q)=@_; return 9999 unless $p && $q; my $x=abs($p->{x}-$q->[0]);my $y=abs($p->{y}-$q->[1]);return $x>$y?$x:$y; }
sub player_position { my $p=eval {require Utils; Utils::calcPosition($char)}; return $p if ref($p) eq 'HASH' && defined $p->{x} && defined $p->{y};return $char && ($char->{pos}||$char->{pos_to}); }
sub restore_attack {
 for my $k (keys %saved_attack) {next unless defined $config{$k} && $config{$k} eq '-1'; if ($saved_attack{$k}[0]) {$config{$k}=$saved_attack{$k}[1]} else {delete $config{$k}}}
 %saved_attack=();
}
sub sync_attack {
 my ($cfg,$s)=@_;
 unless ($cfg->{enabled} && ($s->{active} || ($s->{completion_pending} && !$s->{magma_manual_stop})) && inside() && InstanceBot::InstanceManager::is_in_game()) {restore_attack();return;}
 # Native automatic targeting is disabled here only. Explicit char->attack
 # retains the normal skill/attack AI and cannot select an unrecorded MVP.
 for my $k (qw(attackAuto attackAuto_outOfLock attackAuto_routeToLock)) { $saved_attack{$k}=[exists $config{$k},$config{$k}] unless exists $saved_attack{$k}; $config{$k}=-1; }
}
sub reset_runtime {
 my ($s)=@_; InstanceBot::EndlessSpace::defer_routes($s);
 delete @{$s}{qw(magma_seen magma_retry magma_target magma_goal magma_settle magma_route_retry magma_route_at magma_route_fail magma_search_points magma_last_log magma_wait_at magma_last_progress)};
}
sub pause_run {
 my ($s,$why)=@_; reset_runtime($s); $s->{phase}='PAUSED'; save();
 InstanceBot::InstanceLogger::log_warn('[magma] '.$why.'; use ib resume magma.');
}
sub set_wave {
 my ($s,$wave,$remaining)=@_;
 return if $s->{magma_wave2_done} || ($s->{magma_wave}||0)>$wave;
 return if $wave==1 && $s->{magma_wave1_done};
 if (($s->{magma_wave}||0)!=$wave || ($s->{magma_stage}||'') ne 'farm') {
  reset_runtime($s); $s->{magma_wave}=$wave;$s->{magma_stage}='farm';$s->{magma_point}=0;$s->{magma_round}=0;
  $s->{magma_wave1_done}=1 if $wave==2;
  $s->{magma_remaining}=200; logmsg('Onda '.$wave.' iniciada/identificada.');
 }
 if (defined $remaining && $remaining<=($s->{magma_remaining}//200)) {$s->{magma_remaining}=$remaining;}
 $s->{magma_last_progress}=time(); save();
}
sub on_message {
 my ($msg,$cfg,$s)=@_;return unless $s->{active} && inside() && $msg =~ /Caverna de Magma/i;
 return if $s->{magma_wave2_done};
 if ($msg =~ /A\s*2.{0,4}\s*Onda foi expurgada com sucesso/i || $msg =~ /\[3.{0,4}\s*Onda\].*Muspellskoll.*despertou/i) {
  reset_runtime($s); $s->{magma_wave}=2;$s->{magma_wave1_done}=1;$s->{magma_wave2_done}=1;$s->{magma_remaining}=0;
  $s->{magma_stage}='exit';$s->{phase}='COMPLETE';$s->{completion_pending}=1;
  # Partial objective, not a server reward or completed MVP.
  sync_attack($cfg,$s);save();logmsg('Onda 2 concluida pelo servidor. Saindo sem enfrentar o MVP.');return;
 }
 if ($msg =~ /A\s*1.{0,4}\s*Onda foi totalmente aniquilada/i) {
  return if $s->{magma_wave1_done} || ($s->{magma_wave}||0)>1;
  reset_runtime($s);$s->{magma_wave}=1;$s->{magma_wave1_done}=1;$s->{magma_remaining}=0;$s->{magma_stage}='wait2';$s->{magma_wait_at}=time();save();logmsg('Onda 1 concluida; aguardando anuncio da onda 2.');return;
 }
 if ($msg =~ /\[([12]).{0,4}\s*Onda\]\s*200/i) {set_wave($s,0+$1,200);return;}
 if ($msg =~ /Restam\s+(\d+)\s+monstros na Onda\s+([12])/i) {my ($n,$w)=($1,$2);set_wave($s,0+$w,0+$n) if $n<=200;return;}
}
sub on_map {
 my ($cfg,$s)=@_;return unless $s->{active};delete @{$s}{qw(magma_storage magma_storage_next)};reset_runtime($s);
 unless (inside()) {restore_attack();if (($s->{phase}||'') eq 'ACTIVE' && !$s->{completion_pending} && !$s->{death_go_pending}) {pause_run($s,'Saiu do mapa antes da confirmacao da onda 2');}return;}
 return if $s->{death_go_pending} || $s->{completion_pending};
 $s->{phase}='ACTIVE';$s->{dead}=0;$s->{magma_stage}||='wait1';$s->{magma_wait_at}=time();
 delete @{$s}{qw(recovery_disconnected manager_confirmed manager_prompt_seen)};sync_attack($cfg,$s);save();
}
sub visible {
 my ($wave)=@_; my $classes=$CLASSES{$wave}||{};
 return grep {$_ && defined $_->{ID} && $classes->{$_->{nameID}||0} && !$_->{dead} && !$_->{disappeared}} @{(eval{$monstersList->getItems()}||[])};
}
sub on_death_packet {
 my ($s,$a)=@_;return unless $s->{active} && inside();my $r=$a->{RAW_MSG};
 return unless defined $r && length($r)==7 && substr($r,0,2) eq pack('v',0x0080) && ord(substr($r,6,1))==1;
 my $id=unpack('H*',substr($r,2,4));my $known=$s->{magma_seen} && delete $s->{magma_seen}{$id};delete $s->{magma_retry}{$id} if $s->{magma_retry};
 $s->{magma_last_progress}=time() if $known;
}
sub mob_xy { my ($m)=@_;my $p=$m->{pos_to}||$m->{pos}||{};return [$p->{x}//0,$p->{y}//0]; }
sub remember {
 my ($s,@m)=@_;for my $m (@m) {my $p=$m->{pos_to}||$m->{pos};next unless $p && defined $p->{x} && defined $p->{y};my $id=unpack('H*',$m->{ID});$s->{magma_seen}{$id}={xy=>[$p->{x},$p->{y}],at=>time(),searched=>0};}
}
sub busy { return !AI::isIdle() || !$taskManager || grep {$taskManager->countTasksByName($_)} qw(TalkNPC Route MapRoute); }
sub search_points {
 my ($cfg,$s,$wave)=@_;
 # First pass follows the user's path, second also covers the other captured
 # path, then visit a serpentine grid of walkable cells across map bounds.
 my $round=$s->{magma_round}||0;
 return $InstanceBot::MagmaRoutes::ROUTES{$wave} if !$round;
 return $InstanceBot::MagmaRoutes::ROUTES{3-$wave} if $round==1;
 return $s->{magma_search_points} if $s->{magma_search_points};
 my @p;my $step=$cfg->{magma_grid_step}||12;$step=12 if $step<8 || $step>20;
 my @offset=sort {abs($a)<=>abs($b)} (-int($step/2)..int(($step-1)/2));
 my $width=eval{$field->width()}||$field->{width}||300;my $height=eval{$field->height()}||$field->{height}||300;
 my $row=0;
 for(my $y=int($step/2);$y-int($step/2)<$height;$y+=$step) {my @xs;for(my $x=int($step/2);$x-int($step/2)<$width;$x+=$step){push @xs,$x}for my $x ($row%2?reverse(@xs):@xs){
  my $xy;for my $dy (@offset) {for my $dx (@offset) {my ($xx,$yy)=($x+$dx,$y+$dy);next if $xx<0||$yy<0||$xx>=$width||$yy>=$height;if(eval{$field->isWalkable($xx,$yy)}){$xy=[$xx,$yy];last}}last if $xy;}
  push @p,$xy if $xy;
 }$row++;}
 $s->{magma_search_points}=\@p;return \@p;
}
sub route_start {
 my ($cfg,$s,$goal)=@_;my ($x,$y)=@{$goal->{xy}};
 return 0 unless $field && $taskManager && $char;
 my $t=eval {Task::Route->new(field=>$field,x=>$x,y=>$y,actor=>$char,distFromGoal=>1,notifyUponArrival=>0,attackOnRoute=>0,maxTime=>($cfg->{magma_route_timeout}||35))};
 return 0 unless $t;$t->{stopWhenMapChanged}=1;$t->{disableOnMapTeleport}=1;
 $taskManager->add($t);$s->{route_task}=$t;$s->{magma_goal}=$goal;$s->{magma_route_at}=time();return 1;
}
sub finish_goal {
 my ($s,$goal,$ok)=@_;
 if ($goal->{lost}) {my $r=$s->{magma_seen}{$goal->{lost}};$r->{searched}=1 if $r;}
 else { $s->{magma_point}=($s->{magma_point}||0)+1; }
 logmsg('Destino nao confirmado: '.join(',',@{$goal->{xy}}).'; sera revisitado em outra varredura.') unless $ok;
 delete @{$s}{qw(magma_goal magma_settle magma_route_fail magma_route_retry magma_route_at)};
}
# Storage uses only the requested item classes, not items_control or global
# storageAuto. Runtime state survives wave transitions but not map changes.
sub storage_items {
 my ($list,$ids)=@_;return unless $list;
 my $items=eval{$list->getItems()};return unless ref($items) eq 'ARRAY';
 return [grep {$_ && $ids->{$_->{nameID}||0} && ($_->{amount}||0)>0 && !$_->{equipped} && defined $_->{ID}} @$items];
}
sub storage_total {my ($items)=@_;my $n=0;$n+=$_->{amount} for @$items;return $n;}
sub storage_open {return eval{$char->storage->isReady()}||0;}
sub storage_close_send {return eval{$messageSender->sendStorageClose();1}||0;}
sub storage_abort {
 my ($s)=@_;my $r=delete $s->{magma_storage};
 storage_close_send() if $r && inside() && InstanceBot::InstanceManager::is_in_game() && storage_open();
}
sub storage_finish {
 my ($cfg,$s,$why)=@_;my $r=delete $s->{magma_storage}||{};
 $s->{magma_storage_next}=time()+($cfg->{magma_storage_cooldown}//30);
 logmsg('Storage: '.$why.'; depositadas confirmadas='.($r->{deposited}||0).'. Retomando instancia.');
 return 0;
}
sub storage_tick {
 my ($cfg,$s,$exit)=@_;
 my $r=$s->{magma_storage};my $now=time();
 my $timeout=$cfg->{magma_storage_timeout}||10;my $tries=$cfg->{magma_storage_retries}||3;
 unless ($r) {
  return 0 if $exit || !($cfg->{magma_storage_enabled}//1) || $now<($s->{magma_storage_next}||0);
  return 0 unless $char && ($char->{weight_max}||0)>0 && defined $char->{weight};
  return 0 if 100*$char->{weight}/$char->{weight_max}<($cfg->{magma_storage_weight}//80);
  return 0 unless eval{$char->inventory->isReady()};
  my %ids=map {0+$_=>1} grep {/^[1-9]\d*$/} split /\s*,\s*/,($cfg->{magma_storage_items}//'7228');
  my $items=storage_items(eval{$char->inventory},\%ids);return 0 unless $items && @$items;
  # Do not take ownership of a storage session opened by another plugin/user.
  return 0 if storage_open();
  $r=$s->{magma_storage}={state=>'prepare',ids=>\%ids,until=>$now+$timeout,attempts=>0,deposited=>0};
  logmsg(sprintf('Storage: peso %.1f%%; iniciando deposito seletivo.',100*$char->{weight}/$char->{weight_max}));
 }
 if ($exit && $r->{state} ne 'closing') {
  return storage_finish($cfg,$s,'onda 2 concluida') unless storage_open() || $r->{state} eq 'opening';
  # An outstanding open may still arrive; wait for its bounded deadline.
  return 1 if !storage_open() && $now<$r->{until};
  return storage_finish($cfg,$s,'onda 2 concluida') unless storage_open();
  $r->{state}='close';
 }
 if ($r->{state} eq 'prepare') {
  if ($s->{route_task}) {InstanceBot::EndlessSpace::defer_routes($s);delete @{$s}{qw(magma_settle magma_route_at)};return 1;}
  if (busy()) {return storage_finish($cfg,$s,'AI ocupada; tentativa adiada') if $now>=$r->{until};return 1;}
  if (storage_open()) {
   return storage_finish($cfg,$s,'storage aberto externamente') unless $r->{attempts};
   $r->{state}='deposit';$r->{ready_at}=$now+0.5;$r->{attempts}=0;return 1;
  }
  my $ok=eval{InstanceBot::EndlessSpace::_send_chat($cfg->{magma_storage_command}||'@storage')};
  $r->{state}='opening';$r->{until}=$now+$timeout;$r->{attempts}++;return 1;
 }
 if ($r->{state} eq 'opening') {
  if (storage_open()) {$r->{state}='deposit';$r->{ready_at}=$now+0.5;$r->{attempts}=0;return 1;}
  if ($now >= $r->{until}) {return storage_finish($cfg,$s,'abertura nao confirmada') if $r->{attempts}>=$tries;$r->{state}='prepare';$r->{until}=$now+$timeout;}
  return 1;
 }
 if ($r->{state} eq 'deposit' || $r->{state} eq 'ack') {
  return storage_finish($cfg,$s,'storage fechou antes do fim') unless storage_open();
  return 1 if $now<($r->{ready_at}||0);
  my $items=storage_items(eval{$char->inventory},$r->{ids});
  if ($r->{state} eq 'ack') {
   my $pending=$r->{pending};my ($current)=grep {$_->{ID} eq $pending->{id}} @{ $items||[] };
   my $remaining=$current ? $current->{amount} : 0;
   my $stored=storage_items(eval{$char->storage},{$pending->{class}=>1});
   if ($items && $stored && $remaining<$pending->{before} && storage_total($stored)>=$pending->{stored}+$pending->{before}-$remaining) {
    my $delta=$pending->{before}-$remaining;$r->{deposited}+=$delta;
    logmsg('Storage: deposito confirmado ID='.$pending->{class}.' x '.$delta);$r->{attempts}=0;$r->{state}='deposit';delete $r->{pending};
   } elsif ($now >= $r->{until}) {
    # Never resend an uncertain transfer: close, then allow a fresh session.
    logmsg('Storage: deposito sem confirmacao; encerrando tentativa sem reenviar.');$r->{state}='close';
   } else {return 1;}
  }
  if ($r->{state} eq 'deposit') {
   if (!$items || !@$items) {$r->{state}='close';}
   else {
    my $i=$items->[0];my $stored=storage_items(eval{$char->storage},{$i->{nameID}=>1});
    if (!$stored) {$r->{state}='close';}
    else {
     $r->{pending}={id=>$i->{ID},class=>$i->{nameID},before=>$i->{amount},stored=>storage_total($stored)};
     my $ok=eval{local $config{storageAuto_type}=0;$messageSender->sendStorageAdd($i->{ID},$i->{amount});1};
     $r->{state}=$ok?'ack':'close';$r->{until}=$now+$timeout;return 1 if $ok;
    }
   }
  }
 }
 if ($r->{state} eq 'close') {
  return storage_finish($cfg,$s,'storage fechado') unless storage_open();
  storage_close_send();$r->{state}='closing';$r->{until}=$now+$timeout;$r->{close_attempts}=1;return 1;
 }
 if ($r->{state} eq 'closing') {
  return storage_finish($cfg,$s,'storage fechado') unless storage_open();
  if ($now >= $r->{until}) {
   if ($r->{close_attempts}>=$tries) {
    if ($exit) {return storage_finish($cfg,$s,'fechamento nao confirmado; prioridade para saida da onda 2');}
    storage_finish($cfg,$s,'fechamento nao confirmado');pause_run($s,'Feche o storage manualmente antes de retomar');return 1;
   }
   storage_close_send();$r->{close_attempts}++;$r->{until}=$now+$timeout;
  }
  return 1;
 }
 return 1;
}

sub tick {
 my ($cfg,$s)=@_;return unless InstanceBot::InstanceManager::is_in_game();return if ($s->{phase}||'') eq 'PAUSED';
 if ($s->{death_go_pending}) {InstanceBot::EndlessSpace::_tick_death_return($cfg,$s);return;}
 unless (inside()) {restore_attack();InstanceBot::EndlessSpace::tick($cfg,$s);return;}
 return if !$char || ($char->{hp}//1)<=0 || $s->{dead};
 if (($s->{phase}||'') ne 'ACTIVE') {on_map($cfg,$s);return;}
 sync_attack($cfg,$s);
 return if storage_tick($cfg,$s,0);
 my $stage=$s->{magma_stage}||'wait1';
 if ($stage ne 'farm') {
  # Re-entry can miss the announcement. Positive class evidence identifies
  # a live wave; absence never advances a stage.
  if (visible(2)) {set_wave($s,2,undef);return;}
  if (!$s->{magma_wave1_done} && visible(1)) {set_wave($s,1,undef);return;}
  $s->{magma_wait_at}||=time();if(time()-$s->{magma_wait_at}>($cfg->{magma_wave_timeout}||45)){pause_run($s,'Sem anuncio ou monstros da onda esperada');}return;
 }
 my $w=$s->{magma_wave}||1;
 $s->{magma_last_progress}||=time();
 if (time()-$s->{magma_last_progress}>($cfg->{magma_no_progress_timeout}||900)) {pause_run($s,'Sem morte observada ou progresso confirmado no prazo; nenhuma conclusao presumida');return;}
 if ($w==1 && visible(2)) {set_wave($s,2,undef);return;}
 my $p=player_position();return unless $p;
 my @m=visible($w);remember($s,@m);
 # A visible monster always takes precedence over advancing a patrol point.
 if (@m) {
  if ($s->{route_task}) {InstanceBot::EndlessSpace::defer_routes($s);delete @{$s}{qw(magma_settle magma_route_at)};return;}
  return if busy();
  my @sorted=sort {dist($p,mob_xy($a)) <=> dist($p,mob_xy($b))} @m;
  my ($m)=grep {time()>=($s->{magma_retry}{unpack('H*',$_->{ID})}||0)} @sorted;
  if ($m) {$s->{magma_retry}{unpack('H*',$m->{ID})}=time()+($cfg->{magma_attack_retry}||2);eval{$char->attack($m->{ID})};}
  return;
 }
 if (my $t=$s->{route_task}) {
  my $st=eval{$t->getStatus()};return unless defined $st && ($st==Task::DONE || $st==Task::STOPPED);
  delete $s->{route_task};$s->{magma_settle}=time()+0.7;
 }
 return if busy();
 my $g=$s->{magma_goal};
 if ($g) {
  if (dist($p,$g->{xy})<=2) {finish_goal($s,$g,1);$g=undef;}
  elsif ($s->{magma_settle}) {return if time()<$s->{magma_settle};delete $s->{magma_settle};$s->{magma_route_fail}++;if($s->{magma_route_fail}>=($cfg->{magma_route_retries}||2)){finish_goal($s,$g,0);$g=undef;}}
 }
 # Revisit last known locations of monsters that left visibility before dying.
 # No death is inferred from disappearance or from the revisit.
 unless ($g) {
  my @lost=sort {dist($p,$s->{magma_seen}{$a}{xy}) <=> dist($p,$s->{magma_seen}{$b}{xy})} grep {!$s->{magma_seen}{$_}{searched} && time()-$s->{magma_seen}{$_}{at}<90} keys %{$s->{magma_seen}||{}};
  if (@lost) {$g={xy=>$s->{magma_seen}{$lost[0]}{xy},lost=>$lost[0]};}
  else {
   my $points=search_points($cfg,$s,$w);my $i=$s->{magma_point}||0;
   if ($i>=@$points) {$s->{magma_round}=($s->{magma_round}||0)+1;$s->{magma_point}=0;save();logmsg('Nova varredura: '.$s->{magma_round}.'; aguardando confirmacao do servidor.');return;}
   $g={xy=>$points->[$i]};
  }
 }
 if (dist($p,$g->{xy})<=2) {finish_goal($s,$g,1);return;}
 $s->{magma_goal}=$g;
 return if time()<($s->{magma_route_retry}||0);
 unless(route_start($cfg,$s,$g)) {$s->{magma_route_fail}++;$s->{magma_route_retry}=time()+1;if($s->{magma_route_fail}>=($cfg->{magma_route_retries}||2)){finish_goal($s,$g,0);}}
}
sub status {
 my ($s)=@_;return sprintf('InstanceBot [magma] | ativo=%s | fase=%s | etapa=%s | onda=%d/2 | restantes_servidor=%s | onda1=%s | onda2=%s | ponto=%d | volta=%d | execucoes=%d | storage=%s', $s->{active}?'sim':'nao',$s->{phase}||'IDLE',$s->{magma_stage}||'-',$s->{magma_wave}||0,defined($s->{magma_remaining})&&$s->{magma_remaining} ne ''?$s->{magma_remaining}:'-',$s->{magma_wave1_done}?'sim':'nao',$s->{magma_wave2_done}?'sim':'nao',$s->{magma_point}||0,$s->{magma_round}||0,$s->{completed_runs}||0,$s->{magma_storage}?$s->{magma_storage}{state}:'idle');
}
1;
