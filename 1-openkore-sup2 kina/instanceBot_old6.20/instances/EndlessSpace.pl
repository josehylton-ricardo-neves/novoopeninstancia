package InstanceBot::EndlessSpace;
use strict;
use warnings;
use Time::HiRes qw(time);
use Globals qw($char $field $net $messageSender $taskManager $portalsList $npcsList $monstersList %items %config);
use Network;
use Task;
use Task::Route;
use AI ();
use Misc ();
use Plugins ();

# Referencias fortes mantidas ate o proximo mainLoop_pre: os hooks do
# OpenKore podem estar iterando uma copia da lista de callbacks.
our @retired_routes;
sub defer_routes {
    my ($state)=@_;
    for my $key (qw(route_task patrol_task healer_route_task reward_task explorer_task capture_task)) {
        my $task=delete $state->{$key};
        push @retired_routes,$task if ref $task;
    }
}
# Public Task API: DONE is only valid when returned by iterate().
sub _cancel_owned_route {
    my ($task)=@_;
    return 1 unless ref $task;
    my $ok=eval {
        my $status=$task->getStatus();
        $task->stop() if $status!=Task::DONE && $status!=Task::STOPPED;
        1;
    };
    InstanceBot::InstanceLogger::log_warn("Falha ao cancelar rota propria: $@") unless $ok;
    return $ok;
}
sub finish_retired_routes {
    my @tasks=splice @retired_routes;
    for my $task (@tasks) {
        # Apenas tarefas criadas pelo InstanceBot; nunca limpar a fila global.
        _cancel_owned_route($task);
    }
}

use Commands;
use I18N qw(bytesToString);

# Coordenadas de fallback extraidas dos dois percursos presentes no PCAP.
# O plugin prefere um portal vivo detectado pelo OpenKore; esta tabela e fallback.
our %PORTAL_FALLBACK = (
    '30,10'   => [29,30],
    '30,41'   => [29,61],
    '30,73'   => [30,95],
    '30,105'  => [30,127],
    '30,137'  => [31,167],
    '30,220'  => [30,242],
    '30,253'  => [30,275],
    '30,285'  => [30,306],
    '30,317'  => [30,339],
    '30,349'  => [31,381],
    '112,10'  => [112,31],
    '112,41'  => [114,63],
    '112,73'  => [113,95],
    '112,105' => [113,127],
    '112,137' => [113,169],
    '112,220' => [112,242],
    '112,253' => [112,275],
    '112,285' => [112,306],
    '112,317' => [114,339],
    '112,349' => [112,379],
    '198,10'  => [199,31],
    '198,41'  => [198,63],
    '198,73'  => [198,95],
    '198,105' => [198,127],
    '198,137' => [198,168],
    '198,220' => [194,235],
    '198,245' => [194,267],
    '198,277' => [198,295],
    '198,309' => [198,327],
    '198,341' => [195,393],
    '280,10'  => [280,31],
    '280,41'  => [280,63],
    '280,73'  => [280,95],
    '280,105' => [280,127],
    '280,137' => [280,168],
    '280,220' => [280,235],
    '280,245' => [280,267],
    '280,277' => [280,295],
    '280,309' => [280,327],
    '280,341' => [280,391],
    '362,10'  => [362,31],
    '362,41'  => [362,63],
    '362,73'  => [362,95],
    '362,105' => [362,127],
    '362,137' => [362,169],
    '362,220' => [362,243],
    '362,245' => [362,263],
    '362,277' => [362,295],
    '362,309' => [365,330],
);

# Limites de busca independentes da coordenada de passagem corrigida.
our %ROOM_SEARCH_END = ('198,220'=>243, '280,220'=>243, '198,137'=>169, '280,137'=>169);

# Ha duas saidas observadas para esta sala em tentativas diferentes.
our %PORTAL_ALTERNATES = (
    '30,349' => [[31,381], [114,31]],
);

# Ordem geometrica inferida das entradas conhecidas (10 por coluna).
sub floor_number {
    my ($room) = @_;
    my @keys = sort { my ($ax,$ay)=split /,/, $a; my ($bx,$by)=split /,/, $b; $ax <=> $bx || $ay <=> $by } (keys %PORTAL_FALLBACK, '362,341');
    for my $i (0..$#keys) { return $i+1 if $keys[$i] eq ($room || ''); }
    return 0;
}
# Progresso persistido vale somente para a mesma execucao da instancia.
# Chegar a N prova que os andares 1..N-1 foram atravessados, nao que N terminou.
sub _saved_floor_complete {
    my ($state,$room)=@_;
    my $n=floor_number($room);
    return 0 unless $n;
    return 1 if $state->{cleared_rooms}{$room};
    my $highest=$state->{highest_floor_reached}||0;
    my $completed=$state->{last_completed_floor}||0;
    return 1 if $highest =~ /^\d+$/ && $highest<=50 && $highest>$n;
    return 1 if $completed =~ /^\d+$/ && $completed<=50 && $completed>=$n;
    return 0;
}
sub _record_floor {
    my ($state) = @_;
    my $n = floor_number($state->{current_room});
    $state->{current_floor} = $n;
    $state->{highest_floor_reached} = $n if $n > ($state->{highest_floor_reached} || 0);
    my $highest=$state->{highest_floor_reached}||0;
    # Reconciliar tambem estados antigos que salvaram apenas o maior andar.
    if ($highest =~ /^\d+$/ && $highest>=1 && $highest<=50 && $highest-1>($state->{last_completed_floor}||0)) {
        $state->{last_completed_floor}=$highest-1;
    }
}
sub _confirm_room {
    my ($state) = @_;
    my $room = $state->{current_room};
    return unless floor_number($room);
    return if $state->{cleared_rooms}{$room} && ($state->{last_completed_floor}||0)>=floor_number($room);
    $state->{cleared_rooms}{$room}=1;
    my $n=floor_number($room);
    $state->{last_completed_floor}=$n if $n > ($state->{last_completed_floor} || 0);
    InstanceBot::InstanceManager::save_state();
}
# A busca pertence ao plugin; o ataque continua na fila normal da IA.
sub _stop_patrol_route {
    my ($state)=@_;
    my $task=delete $state->{patrol_task};
    return unless ref $task;
    _cancel_owned_route($task);
    delete $state->{patrol_target};
}
sub _reset_patrol {
    my ($state)=@_;
    # Nao destruir tarefas durante eventos de mapa.
    my $task=delete $state->{patrol_task};
    push @retired_routes,$task if ref $task;
    delete @{$state}{qw(patrol_points patrol_index patrol_pass patrol_started patrol_target patrol_failures patrol_elapsed patrol_last_tick patrol_combat patrol_attack_retry patrol_attack_scan_at patrol_attack_pending)};
}
sub _patrol_pause {
    my ($state,$reason)=@_;
    _stop_patrol_route($state);
    $state->{phase}='PAUSED';
    InstanceBot::InstanceLogger::log_warn("$reason; use ib resume apos verificar.");
    InstanceBot::InstanceManager::save_state();
}
# Seleciona apenas atores vivos da sala atual; delega filtros de alcance,
# prioridade, LOS e mon_control ao seletor nativo do OpenKore.
sub _patrol_visible_target {
    my ($cfg,$state,$x,$y,$exit)=@_;
    return unless ($cfg->{room_patrol_attack_visible}//1) && $monstersList;
    return unless AI::state()==AI::AUTO() && ($config{attackAuto}//2)>0;
    my $now=time();
    return if $now<($state->{patrol_attack_scan_at}||0);
    $state->{patrol_attack_scan_at}=$now+0.25;
    my $list=eval { $monstersList->getItems() };
    return unless ref $list eq 'ARRAY';
    my $half=$cfg->{room_patrol_half_width}||24;
    $half=30 if $half>30;
    my $retry=$state->{patrol_attack_retry}||={};
    delete $retry->{$_} for grep {$retry->{$_}<=$now} keys %$retry;
    my @ids; my %visible;
    for my $m (@$list) {
        next unless $m && defined $m->{ID} && length($m->{ID});
        next if $m->{dead} || $m->{disappeared} || $m->{ignore} || $m->{avoid};
        next if ($retry->{$m->{ID}}||0)>$now;
        my $p=$m->{pos_to}||$m->{pos};
        next unless $p && defined $p->{x} && defined $p->{y};
        # As salas compartilham o mesmo mapa; nao perseguir atores de outro andar.
        next if abs($p->{x}-$x)>$half || $p->{y}<$y-2 || $p->{y}>$exit->[1];
        next if _dist(_position(),$p)>($cfg->{clear_radius}||40);
        next if $config{avoidHiddenMonsters} && ($m->{statuses}{EFFECTSTATE_BURROW} || $m->{statuses}{EFFECTSTATE_HIDING});
        next unless Misc::checkMonsterCleanness($m->{ID});
        my $control=Misc::mon_control($m->{name},$m->{nameID});
        next unless $control && ($control->{attack_auto}==1 || $control->{attack_auto}==2);
        my %hook=(monster=>$m,return=>1);
        Plugins::callHook('checkMonsterAutoAttack',\%hook);
        next unless $hook{return};
        push @ids,$m->{ID}; $visible{$m->{ID}}=$m;
    }
    return unless @ids;
    my $id=Misc::getBestTarget(\@ids,$config{attackCheckLOS},$config{attackCanSnipe},$char,'');
    return unless defined $id && exists $visible{$id};
    return $visible{$id};
}

sub _patrol {
    my ($cfg,$state)=@_;
    return unless $cfg->{room_patrol} && $taskManager && $char && $field;
    my $room=$state->{current_room};
    my ($x,$y)=split /,/, $room;
    my $exit=$PORTAL_FALLBACK{$room};
    $exit=[$exit->[0],$ROOM_SEARCH_END{$room}] if $exit && $ROOM_SEARCH_END{$room};
    $exit=[362,391] if $room eq '362,341';
    unless ($exit) { _patrol_pause($state,"Sem limites de patrulha conhecidos para $room"); return; }
    # Priorizar combate em curso e selecionar alvo visivel antes de seguir a busca.
    # Nunca interromper ataque/skills de outro plugin.
    my $now=time();
    my $delta=$now-($state->{patrol_last_tick}||$now);
    $state->{patrol_last_tick}=$now;
    if (AI::inQueue('attack')) {
        if ($state->{patrol_task}) {
            _stop_patrol_route($state); # retomar o mesmo ponto depois do combate
            InstanceBot::InstanceLogger::log_info("Patrulha suspensa para combate na sala $room.");
        }
        $state->{patrol_combat}=1;
        return;
    }
    # Nao contar o tempo de combate/skills/conversas no limite de busca.
    return unless AI::isIdle();
    # A rota direta do TaskManager nem sempre aparece na fila da IA.
    # Ao encontrar alvo elegivel, parar somente nossa rota e aguardar sua remocao.
    my $own=$state->{patrol_task};
    my $own_active=ref($own) && $own->getStatus()!=Task::DONE && $own->getStatus()!=Task::STOPPED;
    my $other_routes=$taskManager->countTasksByName('Route')-($own_active ? 1 : 0);
    if ($state->{patrol_attack_pending} && $now<($state->{patrol_attack_scan_at}||0)) { return; }
    if ($other_routes<=0 && !$taskManager->countTasksByName('TalkNPC') && !$taskManager->countTasksByName('MapRoute')) {
        my $target=_patrol_visible_target($cfg,$state,$x,$y,$exit);
        delete $state->{patrol_attack_pending};
        if ($target) {
            if ($own_active) {
                InstanceBot::InstanceLogger::log_info("Patrulha suspensa: monstro visivel $target->{name} ($target->{nameID}) na sala $room.");
                _stop_patrol_route($state);
                $state->{patrol_attack_pending}=1;
                return;
            }
            # A tarefa parada pode ainda estar registrada ate o TaskManager iterar.
            return if $taskManager->countTasksByName('Route');
            my $id=$target->{ID};
            $state->{patrol_attack_retry}{$id}=$now+($cfg->{room_patrol_attack_retry_delay}||3);
            InstanceBot::InstanceLogger::log_info("Alvo de patrulha: $target->{name} ($target->{nameID}); solicitando ataque pela IA.");
            $char->attack($id);
            $state->{patrol_combat}=1;
            return;
        }
    }
    $state->{patrol_elapsed}+=($delta>1 ? 1 : $delta);
    if ($state->{patrol_elapsed}>($cfg->{room_max_time}||300)) {
        _patrol_pause($state,"Limite de patrulha atingido em $room"); return;
    }
    if (my $task=$state->{patrol_task}) {
        my $status=$task->getStatus();
        return unless $status==Task::DONE || $status==Task::STOPPED;
        delete $state->{patrol_task};
        return if $status==Task::STOPPED; # tentar o mesmo ponto, sem marcar visitado
        my $err=eval { $task->getError() };
        if ($err) {
            $state->{patrol_failures}++;
            InstanceBot::InstanceLogger::log_warn("Ponto de patrulha inacessivel ($state->{patrol_target}); tentando o proximo.");
        }
        delete $state->{patrol_target};
        $state->{patrol_index}++;
    }
    return if grep { $taskManager->countTasksByName($_) } qw(TalkNPC Route MapRoute);
    unless ($state->{patrol_points}) {
        my $step=$cfg->{room_patrol_step}||8; $step=4 if $step<4;
        my $half=$cfg->{room_patrol_half_width}||24; $half=30 if $half>30;
        my @points; my %seen;
        my $add=sub {
            my ($xx,$yy)=@_;
            return if $xx<0 || $yy<0 || $yy<$y+2 || $yy>$exit->[1]-2;
            return if $seen{"$xx,$yy"}++;
            return unless eval { $field->isWalkable($xx,$yy) };
            push @points,[$xx,$yy];
        };
        # Primeiro avancar ao centro, depois percorrer faixas alternadas.
        my $mid=int(($y+$exit->[1])/2);
        $add->($x,$mid);
        my @xs=sort {$a<=>$b} grep {$_ >= $x-$half && $_ <= $x+$half} map {$x+$_*$step} (-int($half/$step)..int($half/$step));
        my @ys; for (my $yy=$y+2;$yy<=$exit->[1]-2;$yy+=$step) {push @ys,$yy}
        push @ys,$exit->[1]-2 unless @ys && $ys[-1]==$exit->[1]-2;
        my $row=0;
        for my $yy (@ys) { for my $xx ($row%2 ? reverse(@xs) : @xs) {$add->($xx,$yy)} $row++ }
        $add->($exit->[0],$exit->[1]-2);
        $state->{patrol_points}=\@points; $state->{patrol_index}=0;
        InstanceBot::InstanceLogger::log_info("Busca ativa na sala $room: ".scalar(@points)." pontos caminhaveis.");
    }
    my $points=$state->{patrol_points};
    if (($state->{patrol_index}||0)>=@$points) {
        $state->{patrol_pass}++;
        if (!@$points || $state->{patrol_pass}>=($cfg->{room_patrol_max_passes}||3)) {
            _patrol_pause($state,"Patrulha esgotada em $room sem portal confirmado"); return;
        }
        $state->{patrol_index}=0;
    }
    my ($tx,$ty)=@{$points->[$state->{patrol_index}||0]};
    my $pos=_position();
    if (_dist($pos,{x=>$tx,y=>$ty})<=1) { $state->{patrol_index}++; return; }
    my $task=eval { Task::Route->new(field=>$field,x=>$tx,y=>$ty,actor=>$char,
        # Permitir ataque proativo a monstros passivos durante a patrulha.
        distFromGoal=>1,notifyUponArrival=>0,attackOnRoute=>2,maxTime=>($cfg->{room_patrol_route_timeout}||12)) };
    unless ($task) { $state->{patrol_index}++; return; }
    $task->{stopWhenMapChanged}=1;
    $task->{disableOnMapTeleport}=1;
    $taskManager->add($task); $state->{patrol_task}=$task;
    $state->{patrol_target}="$tx,$ty";
    InstanceBot::InstanceLogger::log_info("Patrulha ".($state->{patrol_index}+1)."/".scalar(@$points)." da sala $room: ($tx,$ty).");
    delete $state->{patrol_combat};
}

# Baús: coordenadas e nomes extraidos do PCAP (0090, 09FF, 0ADD).
our %MVP_CHESTS=(10=>[30,369],20=>[112,369],30=>[194,380],40=>[280,380],50=>[366,380]);
# Combat completion and chest completion are independent.
sub _chest_pending {
    my ($cfg,$s,$floor)=@_;
    $floor ||= floor_number($s->{current_room});
    return ($cfg->{mvp_chest}//1) && exists $MVP_CHESTS{$floor} && !$s->{reward_rooms}{$floor};
}
sub final_chest_ready { my ($cfg,$s)=@_; return !_chest_pending($cfg,$s,50); }
# Mark reward resolved for progression, but distinguish assumption from receipt.
sub _reward_resolve_missing {
    my ($s,$floor,$why)=@_;
    $s->{reward_rooms}{$floor}=1;
    $s->{reward_unavailable}{$floor}=1;
    $s->{portal_ready}=1;
    if (($s->{reward_attempt_floor}||0)==$floor) {
        delete @{$s}{qw(reward_attempt_floor reward_attempt_baseline reward_attempt_observed)};
    }
    _confirm_room($s);
    InstanceBot::InstanceLogger::log_info("MVP andar $floor: $why; recompensa considerada concluida (sem confirmacao de coleta).");
    InstanceBot::InstanceManager::save_state();
    _reward_reset($s);
    return 0;
}
# 010C (mvp_you) is a positive local MVP kill notification. Scope to current
# instance and boss floor, and do not count ordinary monster deaths.
sub on_mvp_you {
    my ($cfg,$s)=@_;
    return unless $s->{active} && !$s->{dead} && !$s->{death_go_pending};
    return unless _map_name() eq ($cfg->{map_name}||'1@infi');
    return unless ($s->{phase}||'') =~ /^(ACTIVE|ROOM_READY|ROUTING|WAIT_MAP_CHANGE|WAIT_FINAL)$/;
    my $floor=floor_number($s->{current_room});
    return unless exists $MVP_CHESTS{$floor};
    return if ($s->{highest_floor_reached}||0)>$floor || $s->{reward_rooms}{$floor};
    $s->{safe_received}=1;
    _confirm_room($s);
    InstanceBot::InstanceManager::save_state();
    InstanceBot::InstanceLogger::log_info("MVP andar $floor: derrota confirmada pelo servidor; iniciando etapa do bau.");
}


sub _reward_npc {
    my ($floor)=@_; my $xy=$MVP_CHESTS{$floor} or return;
    my $list=eval { $npcsList->getItems() } || [];
    for my $npc (@$list) {
        next unless $npc && !$npc->{disappeared} && !$npc->{dead};
        my $p=$npc->{pos}||$npc->{pos_to};
        next unless $p && $p->{x}==$xy->[0] && $p->{y}==$xy->[1];
        next unless lc($npc->{name}||'') eq "#w${floor}_t";
        return $npc;
    }
    return;
}
sub _reward_items {
    my ($cfg,$xy)=@_;
    return sort { _dist(_position(),$a->{pos}) <=> _dist(_position(),$b->{pos}) }
        grep { $_ && ($_->{nameID}||0)==($cfg->{mvp_reward_item_id}||6905) && $_->{pos} && _dist($_->{pos},{x=>$xy->[0],y=>$xy->[1]})<=6 }
        values %items;
}
sub _reward_inventory {
    my ($cfg)=@_; my $total=0;
    my $inv=eval { $char->inventory() }; return undef unless $inv;
    eval { for my $i (@$inv) { $total+=($i->{amount}||0) if $i && ($i->{nameID}||0)==($cfg->{mvp_reward_item_id}||6905); } 1 } or return undef;
    return $total;
}
sub _reward_reset {
    my ($s)=@_;
    my $t=delete $s->{reward_task}; push @retired_routes,$t if ref $t;
    delete @{$s}{qw(reward_clock reward_last_tick reward_baseline reward_clicked_at reward_clicks reward_seen reward_drop_ids reward_last_take reward_last_empty reward_target reward_failures reward_logged reward_missing_since reward_missing_verified reward_revisit reward_first_drop_at reward_pending_take reward_take_attempts reward_manual_logged)};
}
# Evidence from before entry/recovery, not the current safe announcement.
sub _reward_mark_revisit {
    my ($s)=@_;
    my $room=$s->{current_room}||'';
    my $floor=floor_number($room);
    $s->{reward_revisit}=1 if $floor && _saved_floor_complete($s,$room);
}
sub _reward_pause {
    my ($s,$msg)=@_;
    _cancel_owned_route(delete $s->{reward_task});
    $s->{phase}='PAUSED';
    InstanceBot::InstanceLogger::log_error("Recompensa MVP: $msg; use ib resume para tentar novamente.");
    InstanceBot::InstanceManager::save_state();
}
# ThanatosRO PCAP: 0362 + 4-byte ground object ID, not item nameID.
# Keep the sender transport (hooks/encryption) intact; only build the payload.
sub _reward_take_packet {
    my ($id)=@_;
    return unless defined($id) && !ref($id) && length($id)==4 && !utf8::is_utf8($id) && $id ne "\0\0\0\0";
    return pack('v',0x0362).$id;
}
sub _reward_take_one {
    my ($cfg,$s,$floor,$item,$inv,$now)=@_;
    my $mode=lc($cfg->{mvp_reward_pickup_mode}||'captured');
    if ($mode eq 'manual') {
        unless ($s->{reward_manual_logged}++) {
            InstanceBot::InstanceLogger::log_info("MVP andar $floor: coleta manual; InstanceBot nao envia pacote de coleta.");
        }
        return 1;
    }
    my $id=$item->{ID};
    my $packet=_reward_take_packet($id);
    unless (defined $packet) { _reward_pause($s,'ID binario de item invalido; nenhum pacote enviado'); return 1; }
    my $hex=uc(unpack('H*',$packet)); $hex=~s/(..)(?=.)/$1 /g;
    my $tries=$s->{reward_take_attempts}{$id}||0;
    my $limit=$cfg->{mvp_reward_pickup_retries}||2;
    if ($tries >= $limit) { _reward_pause($s,"item sem confirmacao apos $limit tentativas (ID ".unpack('V',$id).')'); return 1; }
    return 1 unless _in_game() && $messageSender;
    $s->{reward_take_attempts}{$id}=$tries+1;
    $s->{reward_pending_take}={id=>$id,at=>$now,inv=>$inv};
    $s->{reward_last_take}=$now;
    InstanceBot::InstanceLogger::log_info("MVP andar $floor: coleta solicitada (modo=$mode, ID=".unpack('V',$id).", tentativa=".($tries+1).", referencia PCAP=$hex).");
    my $ok=eval {
        if ($mode eq 'native') { $messageSender->sendTake($id); }
        elsif ($mode eq 'captured') {
            if ($messageSender->can('sendToServer')) { $messageSender->sendToServer($packet); }
            elsif ($messageSender->can('sendRaw')) { $messageSender->sendRaw($hex); }
            else { die 'sender sem sendToServer/sendRaw'; }
        } else { die "modo de coleta invalido: $mode"; }
        1;
    };
    unless ($ok) { _reward_pause($s,"falha ao enviar coleta: $@"); return 1; }
    return 1;
}
# Returns 1 while chest/loot owns progression, 0 when normal flow may continue.
sub _tick_reward {
    my ($cfg,$s)=@_;
    return 0 unless $cfg->{mvp_chest}//1;
    my $floor=floor_number($s->{current_room}); my $xy=$MVP_CHESTS{$floor} or return 0;
    return 0 if $s->{reward_rooms}{$floor};
    # A higher reached floor proves this one was already traversed. Do not
    # search its chest again even when migrating an old state without receipts.
    if (($s->{highest_floor_reached}||0)>$floor && ($s->{highest_floor_reached}||0)<=50) {
        return _reward_resolve_missing($s,$floor,'andar ja ultrapassado; ignorando bau na retomada');
    }
    my $npc=_reward_npc($floor); my @loot=_reward_items($cfg,$xy);
    my $portal=$floor==50 ? undef : _find_portal($s->{current_room},$cfg);
    # A prior absence is not proof of pickup. If loot reappears, collect it.
    if ($npc || @loot) { delete $s->{reward_unavailable}{$floor}; delete @{$s}{qw(reward_missing_since reward_missing_verified)}; }

    # A normal boss drop is not evidence that the chest has opened.
    my $final_notice=$floor==50 && ($s->{reward_received} || $s->{final_notice_received} || ($s->{phase}||'') eq 'COMPLETE');
    return 0 unless $npc || $s->{safe_received} || $s->{portal_ready} || $s->{reward_logged} || $final_notice || $portal
        || _saved_floor_complete($s,$s->{current_room});
    $s->{portal_ready}=1;
    _stop_patrol_route($s);
    _cancel_owned_route(delete $s->{route_task}) if $s->{route_task};
    if (($s->{phase}||'') =~ /^(ROUTING|WAIT_MAP_CHANGE)$/) { $s->{phase}='ROOM_READY'; }
    unless ($s->{reward_logged}) {
        $s->{reward_logged}=1;
        $s->{reward_baseline}=_reward_inventory($cfg);
        if (($s->{reward_attempt_floor}||0)==$floor && defined($s->{reward_attempt_baseline}) && $s->{reward_attempt_baseline}=~/^\d+$/) {
            $s->{reward_baseline}=0+$s->{reward_attempt_baseline};
            $s->{reward_clicked_at}=time();
        }
        InstanceBot::InstanceLogger::log_info("MVP andar $floor: buscando bau em ($xy->[0],$xy->[1]) antes de sair.");
    }
    my $now=time(); my $dt=$now-($s->{reward_last_tick}||$now); $s->{reward_last_tick}=$now;
    if (AI::inQueue('attack')) { _cancel_owned_route(delete $s->{reward_task}); delete @{$s}{qw(reward_missing_since reward_last_empty)}; return 1; }
    # Count all time outside combat, including other AI tasks blocking collection.
    $s->{reward_clock}+=($dt>1?1:$dt);
    if ($s->{reward_clock}>($cfg->{mvp_reward_timeout}||90)) { _reward_pause($s,"tempo limite no andar $floor (bau/coleta nao confirmados)"); return 1; }
    if (my $task=$s->{reward_task}) {
        my $status=$task->getStatus(); return 1 unless $status==Task::DONE || $status==Task::STOPPED;
        delete $s->{reward_task};
        if ($status==Task::DONE && eval { $task->getError() }) { $s->{reward_failures}++; }
    }
    if (($s->{reward_failures}||0)>=3) { _reward_pause($s,'rota de recompensa falhou 3 vezes'); return 1; }
    my $inv=_reward_inventory($cfg);
    my $gain=defined $inv && defined $s->{reward_baseline} ? $inv-$s->{reward_baseline} : 0;
    if (@loot) {
        $s->{reward_seen}=1; delete $s->{reward_last_empty};
        unless (defined $s->{reward_first_drop_at}) {
            $s->{reward_first_drop_at}=$now;
            InstanceBot::InstanceLogger::log_info("MVP andar $floor: po espacial detectado (".scalar(@loot)." objetos visiveis); aguardando estabilizacao antes da coleta.");
        }
        for my $item (@loot) { $s->{reward_drop_ids}{$item->{ID}}=$item->{amount}||1 if defined $item->{ID}; }
    }
    unless (AI::isIdle() && $taskManager && !grep { $taskManager->countTasksByName($_) } qw(TalkNPC Route MapRoute)) {
        delete $s->{reward_missing_since}; return 1;
    }
    # Only one outstanding pickup. Wait for both the object removal and the
    # inventory update; do not spam take requests while waiting for the server.
    if (my $pending=$s->{reward_pending_take}) {
        my $still=grep { defined($_->{ID}) && $_->{ID} eq $pending->{id} } @loot;
        if (!$still && defined($inv) && defined($pending->{inv}) && $inv>$pending->{inv}) {
            InstanceBot::InstanceLogger::log_info("MVP andar $floor: coleta confirmada no inventario (ID=".unpack('V',$pending->{id}).').');
            delete $s->{reward_pending_take};
        } elsif ($now-$pending->{at}<($cfg->{mvp_reward_pickup_ack_timeout}||2)) {
            return 1;
        } else {
            InstanceBot::InstanceLogger::log_warn("MVP andar $floor: coleta sem confirmacao (ID=".unpack('V',$pending->{id}).'); reavaliando itens visiveis.');
            delete $s->{reward_pending_take};
        }
    }
    my $observed=0; $observed+=$_ for values %{$s->{reward_drop_ids}||{}};
    my $opened=($s->{reward_attempt_floor}||0)==$floor;
    if ($opened && $observed > ($s->{reward_attempt_observed}||0)) {
        $s->{reward_attempt_observed}=$observed;
        InstanceBot::InstanceManager::save_state();
    }
    $observed=$s->{reward_attempt_observed}||0 if $opened && ($s->{reward_attempt_observed}||0)>$observed;
    if (!@loot && !$npc && $opened && $s->{reward_clicked_at} && $gain>0 && $observed>0 && $gain >= $observed && _dist(_position(),{x=>$xy->[0],y=>$xy->[1]})<=6) {
        $s->{reward_last_empty}||=$now;
        if ($now-$s->{reward_last_empty}>=2) {
            $s->{reward_rooms}{$floor}=1;
            delete $s->{reward_unavailable}{$floor};
            delete @{$s}{qw(reward_attempt_floor reward_attempt_baseline reward_attempt_observed)};
            _confirm_room($s);
            InstanceBot::InstanceLogger::log_info("MVP andar $floor: recompensa recolhida (+$gain item(ns) ID ".($cfg->{mvp_reward_item_id}||6905).').');
            InstanceBot::InstanceManager::save_state();
            _reward_reset($s); return 0;
        }
        return 1;
    }
    delete $s->{reward_last_empty};
    # Absence at the actual chest location is a bounded, nonblocking fallback.
    # Never apply it while the chest or reward items are visible.
    if (!$npc && !@loot && _dist(_position(),{x=>$xy->[0],y=>$xy->[1]})<=2) {
        my $wait=$s->{reward_revisit} && ($cfg->{mvp_reward_resume_skip_missing}//1)
            ? ($cfg->{mvp_reward_resume_wait}//4) : ($cfg->{mvp_reward_missing_wait}//6);
        $wait=6 unless $wait =~ /^\d+(?:\.\d+)?$/ && $wait>0;
        unless (defined $s->{reward_missing_since}) {
            $s->{reward_missing_since}=$now;
            InstanceBot::InstanceLogger::log_info("MVP andar $floor: bau ausente; aguardando ${wait}s na coordenada.");
        }
        if ($now-$s->{reward_missing_since}>=$wait) {
            return _reward_resolve_missing($s,$floor,"bau e po espacial ausentes apos ${wait}s");
        }
        return 1;
    }
    delete $s->{reward_missing_since};
    my ($tx,$ty,$dist)=($xy->[0],$xy->[1],2);
    if (@loot) { ($tx,$ty,$dist)=($loot[0]{pos}{x},$loot[0]{pos}{y},1); }
    if (_dist(_position(),{x=>$tx,y=>$ty})>$dist) {
        my $t=eval { Task::Route->new(field=>$field,x=>$tx,y=>$ty,actor=>$char,distFromGoal=>$dist,attackOnRoute=>1,maxTime=>12) };
        if ($t) { $t->{stopWhenMapChanged}=1; $t->{disableOnMapTeleport}=1; $taskManager->add($t); $s->{reward_task}=$t; }
        else { $s->{reward_failures}++; }
        return 1;
    }
    if (@loot) {
        return 1 if $now-$s->{reward_first_drop_at}<($cfg->{mvp_reward_pickup_initial_wait}//0.8);
        return 1 if $now-($s->{reward_last_take}||0)<($cfg->{mvp_reward_pickup_interval}//0.5);
        return _reward_take_one($cfg,$s,$floor,$loot[0],$inv,$now);
    }
    if ($npc && defined $npc->{ID} && length($npc->{ID})==4 && (!$s->{reward_clicked_at} || $now-$s->{reward_clicked_at}>=4)) {
        if (($s->{reward_clicks}||0)>=3) { _reward_pause($s,'bau nao abriu apos 3 cliques'); return 1; }
        return 1 unless defined $inv && $messageSender;
        if (!$opened) {
            $s->{reward_baseline}=$inv;
            $s->{reward_attempt_floor}=$floor;
            $s->{reward_attempt_baseline}=$inv;
            $s->{reward_attempt_observed}=0;
            delete @{$s}{qw(reward_drop_ids reward_first_drop_at reward_last_empty)};
            InstanceBot::InstanceManager::save_state();
        }
        $s->{reward_clicks}++; $s->{reward_clicked_at}=$now;
        my $ok=eval { $messageSender->sendTalk($npc->{ID}); 1 };
        unless ($ok) { _reward_pause($s,'falha ao clicar no bau'); return 1; }
        InstanceBot::InstanceLogger::log_info("MVP andar $floor: clique no bau enviado; aguardando po espacial.");
    }
    return 1;
}

sub _in_game {
    return 0 unless $net;
    my $s = eval { $net->getState() };
    return defined $s && $s == Network::IN_GAME;
}

sub _map_name {
    return '' unless $field;
    my $name = eval { $field->baseName() };
    $name = $field->{name} unless defined $name && $name ne '';
    $name ||= '';
    $name =~ s/\.gat$//i;
    return $name;
}

sub _position {
    return unless $char;
    return $char->{pos_to} if $char->{pos_to};
    return $char->{pos} if $char->{pos};
    return;
}

sub _dist {
    my ($a, $b) = @_;
    return 9999 unless $a && $b;
    my $dx = abs(($a->{x} || 0) - ($b->{x} || 0));
    my $dy = abs(($a->{y} || 0) - ($b->{y} || 0));
    return $dx > $dy ? $dx : $dy;
}

sub _nearest_room_key {
    my ($x, $y, $radius) = @_;
    $radius = 5 unless defined $radius;
    my $best;
    my $best_dist = 9999;
    my %known = map { $_ => 1 } (keys %PORTAL_FALLBACK, '362,341');
    for my $key (keys %known) {
        my ($rx, $ry) = split /,/, $key;
        my $d = _dist({x => $x, y => $y}, {x => $rx, y => $ry});
        if ($d <= $radius && $d < $best_dist) {
            $best = $key;
            $best_dist = $d;
        }
    }
    return $best || "$x,$y";
}

# Reconnect may spawn at an arbitrary cell rather than a floor entrance.
# Prefer exact entry, then saved room with compatible geometry, then an
# unambiguous room footprint. Never invent a new room key from coordinates.
sub _recover_room_key {
    my ($cfg,$state,$pos)=@_;
    return unless $pos && defined $pos->{x} && defined $pos->{y};
    my $exact="$pos->{x},$pos->{y}";
    return $exact if floor_number($exact);
    my $near=_nearest_room_key($pos->{x},$pos->{y},$cfg->{room_match_radius}||5);
    my $saved=$state->{current_room}||'';
    my @matches;
    for my $room (keys %PORTAL_FALLBACK,'362,341') {
        my ($x,$y)=split /,/,$room;
        my $exit=$PORTAL_FALLBACK{$room}||[362,391];
        $exit=[$exit->[0],$ROOM_SEARCH_END{$room}] if $ROOM_SEARCH_END{$room};
        my $half=$cfg->{room_patrol_half_width}||24; $half=30 if $half>30;
        next if abs($pos->{x}-$x)>$half+2 || $pos->{y}<$y-2 || $pos->{y}>$exit->[1]+2;
        push @matches,$room;
    }
    return $saved if floor_number($saved) && grep {$_ eq $saved} @matches;
    return $near if floor_number($near) && grep {$_ eq $near} @matches;
    return $matches[0] if @matches==1;
    return;
}

sub _parse_raw_text {
    my ($args, $offset) = @_;
    return '' unless $args;
    my $raw = $args->{RAW_MSG} || '';
    return '' unless length($raw) > $offset;
    my $text = eval { bytesToString(unpack('Z*', substr($raw, $offset))) };
    return defined $text ? $text : '';
}

sub _send_chat {
    my ($text) = @_;
    return 0 unless defined $text && $text ne '';
    Commands::run('c ' . $text);
    return 1;
}

sub send_entry_action {
    my ($cfg, $action, $label) = @_;
    return 0 unless _in_game() && $messageSender;
    my $packet_id = hex($cfg->{entry_packet_id} || '08D7');
    my $name = $cfg->{packet_instance_name} || 'Infinite Space';
    my $packet = pack('vva24', $packet_id, $action, $name);
    my $hex = unpack('H*', $packet);
    $hex =~ s/(..)/$1 /g;
    my $ok = eval {
        if ($messageSender->can('sendRaw')) {
            $messageSender->sendRaw($hex);
        } else {
            $messageSender->sendToServer($packet);
        }
        1;
    };
    if ($ok) {
        my $state = InstanceBot::InstanceManager::state();
        $state->{last_action} = time();
        if (($label || '') eq 'create') {
            $state->{last_create_send} = time();
            $state->{entry_wait_since} = $state->{last_create_send};
            $state->{phase} = 'WAIT_CREATED';
        } else {
            $state->{last_join_send} = time();
            $state->{join_attempts}=($state->{join_attempts}||0)+1;
            $state->{entry_wait_since} = $state->{last_join_send};
            $state->{manager_confirmed} = 0;
            $state->{manager_prompt_seen} = 0;
            delete @{$state}{qw(manager_npc_id manager_retry_after manager_menu_ready manager_menu_at manager_menu_id manager_menu_responses)};
            $state->{phase} = 'WAIT_MANAGER_CONFIRM';
        }
        InstanceBot::InstanceLogger::log_info("Pacote de entrada enviado (acao=$action, tipo=$label).");
        InstanceBot::InstanceManager::save_state();
        return 1;
    }
    InstanceBot::InstanceLogger::log_error('Falha ao enviar o pacote de entrada 08D7: ' . ($@ || 'erro desconhecido'));
    return 0;
}

sub on_npc_talk {
    my ($args, $cfg, $state) = @_;
    return unless $state->{active};
    return if $state->{death_go_pending};

    # O hook npc_talk do OpenKore fornece texto decodificado em {msg}.
    # RAW_MSG pertence ao hook de pacote e nao esta presente neste callback.
    my $text = $args->{msg} || $args->{message} || '';
    my $id=$args->{ID};
    my $raw=$args->{RAW_MSG};
    if (defined $raw && length($raw)>=9 && substr($raw,0,2) eq pack('v',0x00B4)) {
        my $len=unpack('v',substr($raw,2,2));
        if ($len>=9 && $len<=length($raw)) {
            $id=substr($raw,4,4);
            $text=_parse_raw_text($args,8) unless $text ne '';
        }
    }
    return unless $text ne '';
    $text =~ s/\^[0-9A-Fa-f]{6}//g;

    # A definitive manager refusal must not trigger repeated join requests.
    if (($state->{phase} || '') =~ /^(WAIT_MANAGER_CONFIRM|ENTERING)$/
        && $text =~ /Seu grupo ainda n.o possui a inst.ncia|O l.der do grupo precisa clicar em\s*<Criar>/i) {
        InstanceBot::InstanceManager::stop();
        InstanceBot::InstanceLogger::log_warn('Instancia inexistente no servidor. Progresso preservado; use ib start quando puder criar novamente.');
        return;
    }

    my $instance_pattern=$InstanceBot::InstanceManager::PROFILES{$InstanceBot::InstanceManager::SELECTED}[3];
    if ($text =~ /foi criada com sucesso/i && $text =~ /$instance_pattern/i) {
        my $phase = $state->{phase} || '';
        if ($phase eq 'WAIT_CREATED') { InstanceBot::InstanceManager::confirm_creation($state); }
        return;
    }

    if ($text =~ /gostaria de entrar na inst/i && $text =~ /$instance_pattern/i
        && ($state->{phase} || '') eq 'WAIT_MANAGER_CONFIRM') {
        return unless defined $id && length($id)==4;
        return if $state->{manager_prompt_seen} && defined $state->{manager_npc_id} && $state->{manager_npc_id} eq $id;
        $state->{manager_npc_id}=$id;
        $state->{manager_prompt_seen} = 1;
        InstanceBot::InstanceLogger::log_info('Convite de entrada do Gerenciador detectado; aguardando opcoes Sim/Nao.');
        InstanceBot::InstanceManager::save_state();
        return;
    }
}

sub on_system_message {
    my ($args, $cfg, $state) = @_;
    return unless $state->{active};
    return if $state->{death_go_pending} || ($state->{phase}||'') eq 'RECOVERY_WAIT';
    my $msg = $args->{Msg} || $args->{msg} || $args->{message} || '';
    if (!$msg && $args->{RawMsg}) {
        $msg = eval { bytesToString($args->{RawMsg}) } || '';
    }
    return unless $msg ne '';

    if ($msg =~ /Esta\s+(?:\x{E1}rea|sala)\s+est(?:\x{E1}|a)\s+segura/i) {
        my $room = $state->{current_room} || '';
        if ($room ne '') {
            _confirm_room($state);
            $state->{safe_received} = 1;
            $state->{safe_at} = time();
            if ($room eq '362,341') {
                $state->{phase} = 'WAIT_FINAL';
            } else {
                $state->{phase} = 'ROOM_READY' unless $state->{phase} eq 'ROUTING' || $state->{phase} eq 'WAIT_MAP_CHANGE';
            }
            InstanceBot::InstanceLogger::log_info("Sala $room confirmada como segura pelo servidor.");
            InstanceBot::InstanceManager::save_state();
        } else {
            InstanceBot::InstanceLogger::log_warn('Mensagem de sala segura recebida, mas a coordenada atual ainda nao foi identificada.');
        }
        return;
    }

    if ($msg =~ /n\x{E3}o h\x{E1} outro caminho a partir daqui/i || $msg =~ /voltar para fora/i) {
        $state->{final_notice_received}=1;
        $state->{complete_at} = time();
        InstanceBot::InstanceLogger::log_info('Mensagem final detectada; aguardando confirmacao do bau do andar 50.');
        InstanceBot::InstanceManager::save_state();
        return;
    }
}

sub on_map_changed {
    my ($args, $cfg, $state) = @_;
    return unless $state->{active};
    my $map = _map_name();
    defer_routes($state);

    # Uma troca de mapa durante a morte nao pode reativar a instancia.
    return if $state->{death_go_pending};
    return if ($state->{phase}||'') eq 'RECOVERY_WAIT' && $state->{recovery_disconnected};

    if ($map eq ($cfg->{map_name} || '1@infi')) {
        my $pos = _position();
        return unless $pos;
        my $room = _nearest_room_key($pos->{x}, $pos->{y}, $cfg->{room_match_radius} || 5);
        my $previous = $state->{current_room} || '';
        $state->{current_room} = $room;
        _record_floor($state);
        _reward_reset($state);
        _reward_mark_revisit($state);
        _reset_patrol($state);
        $state->{room_entered_at} = time();
        delete $state->{explorer_wait_started};
        $state->{safe_received} = 0;
        $state->{route_task} = undef;
        $state->{route_target} = undef;
        $state->{route_target_source} = undef;
        $state->{fallback_route_attempted} = 0;
        _reset_portal_attempts($state);
        $state->{phase} = 'ACTIVE';
        $state->{entry_wait_since} = 0;
        $state->{manager_prompt_seen} = 0;
        $state->{manager_confirmed} = 0;
        $state->{dead} = 0;
        InstanceBot::InstanceLogger::log_info("Entrada/mudanca de sala: $previous -> $room. Andar: $state->{current_floor}" . ($state->{current_floor} && $state->{current_floor}%10==0 ? " (MVP)" : ""));
        InstanceBot::InstanceManager::save_state();
    } elsif (($state->{phase} || '') eq 'EXITING') {
        $state->{outside_since} = time();
        InstanceBot::InstanceLogger::log_info('Personagem saiu do mapa da instancia.');
    }
}

sub _fallback_targets {
    my ($room) = @_;
    return $PORTAL_ALTERNATES{$room} if $PORTAL_ALTERNATES{$room};
    return [$PORTAL_FALLBACK{$room}] if $PORTAL_FALLBACK{$room};
    return [];
}

sub _find_portal {
    my ($room, $cfg) = @_;
    return unless $portalsList;
    my $items = eval { $portalsList->getItems() };
    return unless $items;
    my $char_pos = _position();
    my $fallbacks = _fallback_targets($room);
    my $best;
    my $best_score = 999999;
    my $match_radius = defined $cfg->{portal_match_radius}
        ? $cfg->{portal_match_radius}
        : (defined $cfg->{portal_snap_radius} ? $cfg->{portal_snap_radius} : 8);

    for my $portal (@{$items}) {
        next unless $portal;
        next if $portal->{dead} || $portal->{disappeared};
        my $pos = $portal->{pos_to} || $portal->{pos};
        next unless $pos;
        my $from_char = _dist($char_pos, $pos);
        next if $from_char > (defined $cfg->{portal_search_radius} ? $cfg->{portal_search_radius} : 70);

        my $to_fallback = 9999;
        for my $target (@{$fallbacks}) {
            my $d = _dist($pos, {x => $target->[0], y => $target->[1]});
            $to_fallback = $d if $d < $to_fallback;
        }

        # Em mapas de instancia, o OpenKore pode manter portais de salas anteriores
        # na portalsList. So aceitamos um portal que esteja perto da saida conhecida
        # desta sala. Isso impede, por exemplo, reutilizar (30,31) na sala (30,41),
        # cuja saida esperada fica perto de (29,61).
        next if @{$fallbacks} && $to_fallback > $match_radius;

        my $score = @{$fallbacks} ? ($to_fallback * 100 + $from_char) : $from_char;
        if ($score < $best_score) {
            $best = $portal;
            $best_score = $score;
        }
    }
    return $best;
}

sub _choose_target {
    my ($room, $cfg) = @_;
    my $portal = _find_portal($room, $cfg);
    if ($portal) {
        my $pos = $portal->{pos_to} || $portal->{pos};
        return ($pos->{x}, $pos->{y}, $portal);
    }
    my $fallbacks = _fallback_targets($room);
    if (@{$fallbacks}) {
        my $char_pos = _position();
        my $best = $fallbacks->[0];
        my $best_dist = _dist($char_pos, {x => $best->[0], y => $best->[1]});
        for my $candidate (@{$fallbacks}) {
            my $d = _dist($char_pos, {x => $candidate->[0], y => $candidate->[1]});
            if ($d < $best_dist) {
                $best = $candidate;
                $best_dist = $d;
            }
        }
        return ($best->[0], $best->[1], undef);
    }
    return;
}

# Um portal liberado (especialmente apos MVP) nao significa ausencia de escravos.
# Nao disputar a movimentacao com a IA de combate nem cobrar tentativas por isso.
sub _reset_portal_attempts {
    my ($state)=@_;
    delete @{$state}{qw(portal_clicked portal_click_count portal_wait_since portal_failures portal_retry_at portal_combat_wait portal_ready route_started_at fast_resume_logged portal_failed_targets portal_approach_wait route_destination)};
}

sub _portal_wait_for_combat {
    my ($state)=@_;
    if (AI::inQueue('attack')) {
        if (my $task=delete $state->{route_task}) {
            _cancel_owned_route($task);
        }
        delete @{$state}{qw(portal_wait_since portal_clicked route_started_at)};
        $state->{phase}='ROOM_READY';
        unless ($state->{portal_combat_wait}) {
            $state->{portal_combat_wait}=1;
            InstanceBot::InstanceLogger::log_info("Portal liberado na sala $state->{current_room}; aguardando combate, sem consumir tentativas.");
        }
        return 1;
    }
    if (delete $state->{portal_combat_wait}) {
        InstanceBot::InstanceLogger::log_info("Combate terminado na sala $state->{current_room}; retomando rota ao portal.");
    }
    return 0;
}

sub _portal_failure {
    my ($cfg,$state,$reason)=@_;
    return if _portal_wait_for_combat($state);
    if (my $task=delete $state->{route_task}) { _cancel_owned_route($task); }
    delete @{$state}{qw(portal_wait_since portal_clicked route_started_at)};
    my $failed=$state->{route_destination} || $state->{route_target};
    $state->{portal_failed_targets}{$failed}=1 if defined $failed && $failed =~ /^\d+,\d+$/;
    delete @{$state}{qw(portal_approach_wait route_destination)};
    my $failures=++$state->{portal_failures};
    my $limit=($cfg->{portal_click_retries}||2)+($cfg->{portal_recovery_retries}//2);
    if ($failures >= $limit) {
        $state->{phase}='PAUSED';
        InstanceBot::InstanceLogger::log_error("Portal da sala $state->{current_room}: $reason. Limite de $limit falhas sem combate atingido; use ib resume.");
    } else {
        $state->{phase}='ROOM_READY';
        $state->{portal_retry_at}=time()+($cfg->{portal_retry_delay}//1);
        InstanceBot::InstanceLogger::log_warn("Portal da sala $state->{current_room}: $reason (falha $failures/$limit); recalculando rota.");
    }
    InstanceBot::InstanceManager::save_state();
}

# Escolher uma aproximacao curta, dentro da sala, sem repetir o tile falho.
# A tarefa Route continua responsavel por verificar se ha caminho real.
sub _portal_approach {
    my ($state,$tx,$ty)=@_;
    my ($rx,$ry)=split /,/,($state->{current_room}||'');
    return unless defined $ry && $field;
    my $end=$ROOM_SEARCH_END{$state->{current_room}} || $PORTAL_FALLBACK{$state->{current_room}}->[1];
    my $mid=$ry+int(($ty-$ry)*2/3);
    my @points=([$rx,$ry+15],[$rx,$mid],[$tx,$ty-3],[$tx-3,$ty],[$tx+3,$ty],[$rx-4,$mid],[$rx+4,$mid],[$rx,$ry+8],[$tx,$ty-6]);
    for my $p (@points) {
        my ($x,$y)=@$p;
        next if $x<0 || $y<$ry+2 || $y>$end || abs($x-$rx)>24;
        next if $state->{portal_failed_targets}{"$x,$y"};
        next if _dist(_position(),{x=>$x,y=>$y})<=1;
        next unless eval { $field->isWalkable($x,$y) };
        return ($x,$y);
    }
    return;
}

sub _route_to_portal {
    my ($cfg, $state) = @_;
    return if _chest_pending($cfg,$state);
    return if _portal_wait_for_combat($state);
    return if time()<($state->{portal_retry_at}||0);
    return unless AI::isIdle();
    my $room = $state->{current_room} || '';
    my ($tx, $ty, $portal) = _choose_target($room, $cfg);
    if (!defined $tx || !defined $ty) {
        InstanceBot::InstanceLogger::log_error("Sem portal ou coordenada de fallback para a sala $room. Automacao pausada por seguranca.");
        $state->{phase} = 'PAUSED';
        InstanceBot::InstanceManager::save_state();
        return;
    }

    return if !$taskManager || !$char;
    # Nao toma tarefas de rota/conversa que pertencam a outros plugins.
    if ($taskManager->countTasksByName('TalkNPC') || $taskManager->countTasksByName('Route') || $taskManager->countTasksByName('MapRoute')) {
        return;
    }

    my $arrival_distance = defined $cfg->{portal_arrival_distance}
        ? $cfg->{portal_arrival_distance} : 1;
    my ($route_x,$route_y)=($tx,$ty);
    my $approach=0;
    if ($state->{portal_failed_targets}{"$tx,$ty"} && !($portal && _dist(_position(),{x=>$tx,y=>$ty})==0)) {
        my ($ax,$ay)=_portal_approach($state,$tx,$ty);
        if (defined $ax) {
            ($route_x,$route_y)=($ax,$ay);
            $arrival_distance=0;
            $approach=1;
        }
    }
    # Se a tentativa anterior terminou sobre o tile do portal sem transicao,
    # sair dele antes de pisar novamente, em vez de repetir a mesma posicao.
    if (!$approach && $portal && ($state->{portal_failures}||0) && _dist(_position(),{x=>$tx,y=>$ty})==0) {
        for my $offset ([0,-1],[-1,0],[1,0],[0,1]) {
            my ($nx,$ny)=($tx+$offset->[0],$ty+$offset->[1]);
            next if $nx<0 || $ny<0 || !eval { $field->isWalkable($nx,$ny) };
            ($route_x,$route_y)=($nx,$ny);
            $arrival_distance=0;
            InstanceBot::InstanceLogger::log_info("Saindo do tile do portal em ($tx,$ty) para tentar atravessar novamente.");
            last;
        }
    }
    $state->{route_destination}="$route_x,$route_y";
    my $task = eval {
        Task::Route->new(
            field              => $field,
            x                  => $route_x,
            y                  => $route_y,
            actor              => $char,
            # Mantem a aproximacao padrao do OpenKore (uma celula). Ao concluir,
            # _click_portal_at_target envia o movimento final para o tile do portal.
            distFromGoal       => $arrival_distance,
            notifyUponArrival  => 1,
            attackOnRoute      => 1,
            maxTime            => ($cfg->{portal_route_timeout} || 20),
        );
    };
    if (!$task) {
        InstanceBot::InstanceLogger::log_error('Nao foi possivel criar tarefa Route: ' . ($@ || 'erro desconhecido'));
        _portal_failure($cfg,$state,'nao foi possivel criar a rota');
        return;
    }
    $task->{stopWhenMapChanged}=1;
    $task->{disableOnMapTeleport}=1;
    $taskManager->add($task);
    $state->{route_task} = $task;
    $state->{route_target} = "$tx,$ty";
    $state->{route_target_source} = $approach ? 'approach' : $portal ? 'portal' : 'fallback';
    $state->{fallback_route_attempted} = 0;
    $state->{phase} = 'ROUTING';
    $state->{route_started_at} = time();
    my $source_label = $approach ? 'aproximacao alternativa' : $portal ? 'portal atual validado' : 'coordenada de fallback da sala';
    InstanceBot::InstanceLogger::log_info("Rota para portal da sala $room: $route_x,$route_y (origem: $source_label).");
}

sub _click_portal_at_target {
    my ($cfg, $state) = @_;
    return if _portal_wait_for_combat($state);
    return unless AI::isIdle();
    my $room = $state->{current_room} || '';
    my $target = $state->{route_target} || '';
    my ($tx, $ty) = split /,/, $target;
    my $portal = _find_portal($room, $cfg);
    my ($move_x, $move_y);

    if ($portal) {
        my $pos = $portal->{pos_to} || $portal->{pos};
        if ($pos) {
            $move_x = $pos->{x};
            $move_y = $pos->{y};
        }
    }

    # Actor::Portal nao implementa sendTalk(). Portais de mapa sao atravessados
    # caminhando ate o tile; a interacao anterior tentava chamar um metodo
    # inexistente e, por isso, nao executava uma acao real.
    if (!defined $move_x || !defined $move_y) {
        ($move_x, $move_y) = ($tx, $ty);
        InstanceBot::InstanceLogger::log_info(
            "Nenhum portal atual visivel perto da saida da sala $room; repetindo movimento para a coordenada de aproximacao ($move_x,$move_y)."
        );
    }

    # Se o combate deslocou o personagem, ou o portal real diverge do
    # fallback, aproximar novamente em vez de enviar um movimento distante.
    if (!defined $move_x || !defined $move_y || _dist(_position(),{x=>$move_x,y=>$move_y}) > (($cfg->{portal_arrival_distance}//1)+2)) {
        _portal_failure($cfg,$state,'personagem distante do ponto de passagem');
        return;
    }
    InstanceBot::InstanceLogger::log_info("Portal da sala $room: enviando movimento para ($move_x,$move_y).");
    my $sent = eval {
        $char->sendMove($move_x, $move_y);
        1;
    };
    if ($sent) {
        $state->{portal_clicked} = 1;
    } else {
        _portal_failure($cfg,$state,'falha no envio do movimento');
        return;
    }

    $state->{portal_click_count} = ($state->{portal_click_count} || 0) + 1;
    $state->{phase} = 'WAIT_MAP_CHANGE';
    $state->{portal_wait_since} = time();
}

sub _tick_route {
    my ($cfg, $state) = @_;
    return if _portal_wait_for_combat($state);
    my $task = $state->{route_task};
    if (!$task) {
        $state->{phase} = 'ROOM_READY';
        return;
    }
    # Uma saida viva detectada durante fallback substitui o destino antigo.
    # Nunca cancelar rota de outro plugin nem cobrar uma falha por redirecionar.
    if (($state->{route_target_source}||'') ne 'portal') {
        my $portal=_find_portal($state->{current_room},$cfg);
        if ($portal) {
            my $p=$portal->{pos_to}||$portal->{pos};
            my $key="$p->{x},$p->{y}";
            if ($key ne ($state->{route_destination}||'') && !$state->{portal_failed_targets}{$key}) {
                _cancel_owned_route($task);
                delete @{$state}{qw(route_task route_started_at route_destination portal_approach_wait portal_retry_at)};
                $state->{phase}='ROOM_READY';
                InstanceBot::InstanceLogger::log_info("Portal real detectado em ($key); substituindo rota de aproximacao.");
                return;
            }
        }
    }
    my $status = eval { $task->getStatus() };
    if (!defined $status || $status == Task::STOPPED) {
        _portal_failure($cfg,$state,'rota interrompida');
        return;
    }
    if ($status == Task::DONE) {
        # Manter a tarefa concluida ate a IA ficar livre para o movimento final.
        return unless AI::isIdle();
        my $err = eval { $task->getError() };
        delete $state->{route_task};
        if ($err) {
            my $message = ref($err) eq 'HASH'
                ? ($err->{message} || $err->{code} || 'erro sem descricao') : $err;
            _portal_failure($cfg,$state,"rota falhou: $message");
            return;
        }
        if (($state->{route_target_source}||'') eq 'approach') {
            my $portal=_find_portal($state->{current_room},$cfg);
            if ($portal) {
                my $p=$portal->{pos_to}||$portal->{pos};
                if (_dist(_position(),$p)>(($cfg->{portal_arrival_distance}//1)+2)) {
                    # A chegada ao ponto intermediario alterou a origem da rota.
                    # Permitir nova tentativa ao portal a partir dessa posicao.
                    delete $state->{portal_failed_targets}{"$p->{x},$p->{y}"};
                    $state->{phase}='ROOM_READY';
                    return;
                }
            }
        }
        if (($state->{route_target_source}||'') eq 'approach' && !_find_portal($state->{current_room},$cfg)) {
            # Aguardar brevemente a lista de atores apos aproximacao; nao pisar
            # no fallback distante como se fosse a passagem real.
            $state->{portal_approach_wait} ||= time();
            if (time()-$state->{portal_approach_wait}<0.7) { $state->{route_task}=$task; return; }
            _portal_failure($cfg,$state,'portal nao visivel apos aproximacao');
            return;
        }
        _click_portal_at_target($cfg, $state);
    } elsif (time()-($state->{route_started_at}||time()) > ($cfg->{portal_route_timeout}||20)+5) {
        _portal_failure($cfg,$state,'tempo limite de rota atingido');
    }
}

sub _tick_wait_map_change {
    my ($cfg, $state) = @_;
    # O combate pode cancelar o movimento enviado ao portal. Descartar
    # essa tentativa, sem esperar o timeout e sem contabilizar falha.
    return if _portal_wait_for_combat($state);
    unless (AI::isIdle()) {
        $state->{portal_wait_since}=time();
        return;
    }
    my $elapsed = time() - ($state->{portal_wait_since} || time());
    return if $elapsed < ($cfg->{portal_wait_timeout} || 8);
    _portal_failure($cfg,$state,'mudanca de sala nao confirmada');
}

sub _start_exit {
    my ($cfg, $state) = @_;
    return if $state->{exit_sent};
    return unless final_chest_ready($cfg,$state);
    my $cmd = $cfg->{exit_command} || '';
    if ($cmd ne '') {
        _send_chat($cmd);
        InstanceBot::InstanceLogger::log_info("Comando de saida enviado: $cmd");
    }
    $state->{exit_sent} = 1;
    $state->{phase} = 'EXITING';
    $state->{exit_at} = time();
    InstanceBot::InstanceManager::save_state();
}

sub _recovery_stats {
    my ($cfg) = @_;
    return (0, 'HP/SP indisponiveis') unless $char;

    my $hp = $char->{hp};
    my $hp_max = $char->{hp_max};
    my $sp = $char->{sp};
    my $sp_max = $char->{sp_max};
    return (0, 'HP/SP indisponiveis')
        unless defined $hp && defined $hp_max && $hp_max > 0
            && defined $sp && defined $sp_max && $sp_max > 0;

    my $hp_pct = 100 * $hp / $hp_max;
    my $sp_pct = 100 * $sp / $sp_max;
    my $min_hp = defined $cfg->{recovery_min_hp_percent} ? $cfg->{recovery_min_hp_percent} : 80;
    my $min_sp = defined $cfg->{recovery_min_sp_percent} ? $cfg->{recovery_min_sp_percent} : 35;
    my $ready = ($hp_pct >= $min_hp && $sp_pct >= $min_sp) ? 1 : 0;
    my $detail = sprintf('HP %.1f%% (min %.1f%%), SP %.1f%% (min %.1f%%)', $hp_pct, $min_hp, $sp_pct, $min_sp);
    return ($ready, $detail, $hp_pct, $sp_pct);
}

# Retorno obrigatorio somente apos morte. Nao envia @go com HP zero.
# A chegada a Jawaii e verificada antes de liberar a recuperacao normal.
sub _tick_death_return {
    my ($cfg, $state) = @_;
    return 0 unless $state->{death_go_pending};
    return 1 unless _in_game() && $char;
    return 1 if $char->{dead} || !defined($char->{hp}) || $char->{hp} <= 0;
    $state->{dead}=0;
    my $cmd = $cfg->{recovery_exit_command} // '@go 17';
    my $target = $cfg->{recovery_exit_map} || 'jawaii';
    my $now = time();
    my $map = _map_name();
    return 1 unless $map ne '';
    if ($cmd eq '' || ($state->{death_go_attempts} && $map eq $target &&
            $now - ($state->{death_go_sent_at} || 0) >= 1)) {
        $state->{death_go_pending}=0;
        $state->{phase}='RECOVERY_WAIT';
        $state->{recovery_since}=$now;
        delete @{$state}{qw(death_go_attempts death_go_sent_at healer_attempts healer_route_attempts healer_next_at recovery_next_log)};
        InstanceBot::InstanceLogger::log_info($cmd eq '' ? 'Retorno apos morte desativado; recuperando HP/SP.' : "Retorno a $target confirmado; recuperando HP/SP antes de reentrar.");
        InstanceBot::InstanceManager::save_state();
        return 1;
    }
    my $timeout = $cfg->{recovery_exit_timeout} || 8;
    return 1 if $state->{death_go_attempts} && $now - ($state->{death_go_sent_at} || 0) < $timeout;
    my $limit = $cfg->{recovery_exit_retries} || 3;
    if (($state->{death_go_attempts} || 0) >= $limit) {
        $state->{phase}='PAUSED';
        InstanceBot::InstanceLogger::log_error("Retorno apos morte nao confirmado em $target; use ib resume para tentar novamente.");
        InstanceBot::InstanceManager::save_state();
        return 1;
    }
    $state->{death_go_attempts}++;
    $state->{death_go_sent_at}=$now;
    my $ok=eval { _send_chat($cmd) };
    InstanceBot::InstanceLogger::log_info("Retorno apos morte: $cmd (tentativa $state->{death_go_attempts}/$limit); aguardando $target.");
    InstanceBot::InstanceLogger::log_warn('Falha ao enviar comando de retorno.') unless $ok;
    return 1;
}

sub _tick_recovery {
    my ($cfg, $state) = @_;
    return unless _in_game();
    return unless $char;
    return if $char->{dead} || (defined $char->{hp} && $char->{hp} <= 0);

    my $since = $state->{recovery_since} || time();
    my $elapsed = time() - $since;
    return if $elapsed < ($cfg->{recovery_join_delay} || 5);

    # Already inside: do not wait for city healing thresholds while mobs may
    # be attacking. Identify the actual room and rebuild transient tasks.
    my $map=_map_name();
    return unless $map ne '';
    if ($map eq ($cfg->{map_name}||'1@infi')) {
        my $pos=$char->{pos} || _position();
        return unless $pos && defined $pos->{x} && defined $pos->{y};
        my $key=_recover_room_key($cfg,$state,$pos);
        if (!$key) {
            # Unknown position: return to a known city and join, preserving progress.
            my $now=time();
            return if $state->{reconnect_return_attempts} && $now-($state->{reconnect_return_at}||0)<($cfg->{recovery_exit_timeout}||8);
            my $cmd=$cfg->{recovery_exit_command}//'@go 17';
            if ($cmd eq '' || ($state->{reconnect_return_attempts}||0)>=($cfg->{recovery_exit_retries}||3)) {
                $state->{phase}='PAUSED';
                InstanceBot::InstanceLogger::log_error("Reconexao: nao foi possivel identificar a sala em ($pos->{x},$pos->{y}); use ib resume apos verificar.");
                InstanceBot::InstanceManager::save_state(); return;
            }
            $state->{reconnect_return_attempts}++; $state->{reconnect_return_at}=$now;
            InstanceBot::InstanceLogger::log_warn("Reconexao: sala incerta em ($pos->{x},$pos->{y}); retornando com $cmd para reentrar.");
            eval { _send_chat($cmd) };
            return;
        }
        $state->{current_room}=$key;
        _record_floor($state);
        _reward_reset($state);
        _reward_mark_revisit($state);
        _reset_patrol($state);
        _reset_portal_attempts($state);
        $state->{safe_received}=$state->{cleared_rooms}{$key}?1:0;
        $state->{phase}='ACTIVE'; $state->{dead}=0;
        $state->{room_entered_at}=time(); $state->{recovery_next_log}=0;
        delete @{$state}{qw(recovery_disconnected reconnect_return_attempts reconnect_return_at)};
        InstanceBot::InstanceLogger::log_info("Recuperacao dentro da instancia: sala $key, andar $state->{current_floor}; retomando da posicao ($pos->{x},$pos->{y}).");
        InstanceBot::InstanceManager::save_state();
        return;
    }
    if (delete $state->{reconnect_return_at}) {
        $state->{recovery_since}=time();
        delete $state->{reconnect_return_attempts};
        $elapsed=0;
    }

    # Do not re-enter an active instance with the 1 HP / nearly 0 SP state
    # shown in the failure log. Let @restock and OpenKore's itemAuto recover first.
    my %limits=%$cfg;
    if (($state->{recovery_reason}||'') eq 'manual_resume') {
        $limits{recovery_min_sp_percent}=$cfg->{manual_resume_min_sp_percent} if defined $cfg->{manual_resume_min_sp_percent};
    }
    my ($ready, $detail) = _recovery_stats(\%limits);
    unless ($ready) {
        my $max_wait = $cfg->{recovery_max_wait} || 180;
        if ($elapsed >= $max_wait) {
            $state->{phase} = 'PAUSED';
            InstanceBot::InstanceLogger::log_error("Recuperacao pausada: HP/SP ainda insuficientes apos ${max_wait}s ($detail). Verifique \@restock e o uso automatico de pocoes; depois use ib resume.");
            InstanceBot::InstanceManager::save_state();
            return;
        }
        return if InstanceBot::InstanceNPC::tick_recovery_healer($cfg,$state,_map_name());
        if (time() >= ($state->{recovery_next_log} || 0)) {
            InstanceBot::InstanceLogger::log_info("Aguardando recuperacao antes de reentrar na instancia: $detail.");
            $state->{recovery_next_log} = time() + 10;
        }
        return;
    }

    # Aguarda somente a propria rota de cura, se ainda estiver em execucao.
    if (my $task=$state->{healer_route_task}) {
        return unless eval { $task->getStatus()==Task::DONE || $task->getStatus()==Task::STOPPED };
        delete $state->{healer_route_task};
    }

    my $last = $state->{last_join_send} || 0;
    return if time() - $last < ($cfg->{action_cooldown} || 4);
    InstanceBot::InstanceLogger::log_info("HP/SP recuperados ($detail); solicitando reentrada automatica.");
    delete $state->{recovery_disconnected};
    send_entry_action($cfg, $cfg->{join_action} || 1, 'join');
    $state->{recovery_action_sent} = 1;
    $state->{recovery_next_log} = 0;
}

sub tick {
    my ($cfg, $state) = @_;
    return unless $state->{active};
    return unless _in_game();

    # O sinal persistente sobrevive a desconexao/reload e evita que a
    # reentrada comece antes do retorno solicitado apos a morte.
    if ($state->{death_go_pending}) {
        return if ($state->{phase} || '') eq 'PAUSED';
        _tick_death_return($cfg,$state);
        return;
    }

    my $map = _map_name();
    my $instance_map = $cfg->{map_name} || '1@infi';

    if (($state->{phase} || '') eq 'STARTING') {
        my $last_create = $state->{last_create_send} || 0;
        if (!$last_create || time() - $last_create > ($cfg->{action_cooldown} || 4)) {
            send_entry_action($cfg, $cfg->{create_action} || 2, 'create');
        }
        return;
    }

    if (($state->{phase} || '') eq 'RECOVERY_WAIT') {
        _tick_recovery($cfg, $state);
        return unless _map_name() eq $instance_map && $state->{phase} eq 'ACTIVE';
    }

    if ($map ne $instance_map) {
        if (($state->{phase} || '') eq 'WAIT_ENTRY_PROMPT') {
            my $created_at = $state->{created_at} || time();
            if (time() - $created_at >= 0.5) {
                # A acao=1 solicita a abertura do convite Sim/Nao do gerenciador.
                send_entry_action($cfg, $cfg->{join_action} || 1, 'join');
            }
            return;
        }
        if (($state->{phase} || '') eq 'WAIT_CREATED' || ($state->{phase} || '') eq 'WAIT_MANAGER_CONFIRM' || ($state->{phase} || '') eq 'ENTERING') {
            my $since = $state->{entry_wait_since} || $state->{last_join_send} || $state->{last_create_send} || time();
            my $phase=$state->{phase}||'';
            return if $phase eq 'WAIT_MANAGER_CONFIRM' && !$cfg->{auto_confirm_entry} && $state->{manager_menu_ready};
            my $limit=($phase eq 'WAIT_MANAGER_CONFIRM' || $phase eq 'ENTERING') ? ($cfg->{manager_join_timeout}||12) : ($cfg->{entry_timeout}||60);
            if (time() - $since > $limit) {
                if ($phase ne 'WAIT_CREATED' && ($state->{join_attempts}||0)<($cfg->{manager_join_retries}||3)) {
                    # Nao recria a instancia, solicita outro convite com novo ID.
                    InstanceBot::InstanceLogger::log_warn('Entrada nao confirmada; solicitando novo convite.');
                    return if send_entry_action($cfg,$cfg->{join_action}||1,'join');
                }
                InstanceBot::InstanceLogger::log_error('Tempo esgotado aguardando a proxima etapa de entrada na instancia. Use ib resume para tentar novamente.');
                $state->{phase} = 'PAUSED';
                $state->{entry_wait_since} = 0;
                InstanceBot::InstanceManager::save_state();
            }
        }
        if (($state->{phase} || '') eq 'EXITING' && $cfg->{repeat}) {
            my $runs = $state->{completed_runs} || 0;
            my $max = $cfg->{repeat_count} || 0;
            if (!$max || $runs < $max) {
                my $exit_at = $state->{exit_at} || time();
                if (time() - $exit_at >= ($cfg->{repeat_delay} || 60)) {
                    $state->{exit_sent} = 0;
                    $state->{phase} = 'STARTING';
                    $state->{attempt} = ($state->{attempt} || 0) + 1;
                    send_entry_action($cfg, $cfg->{create_action} || 2, 'create');
                }
            } else {
                $state->{active} = 0;
                $state->{phase} = 'IDLE';
                InstanceBot::InstanceLogger::log_info('Limite de repeticoes atingido.');
            }
        }
        return;
    }

    # Dentro do mapa 1@infi.
    InstanceBot::InstanceNPC::tick_explorer_talk($cfg, $state);
    if (!$state->{explorer_done}) {
        my $room = $state->{current_room} || '';
        my $is_entry_room = ($room =~ /^\d+,10$/) ? 1 : 0;
        my $saved_progress = scalar keys %{$state->{cleared_rooms} || {}};
        my $saved_floor = _saved_floor_complete($state,$room);

        # A Exploradora so pertence a etapa de preparacao da primeira sala.
        # Qualquer sala concluida salva anteriormente tambem prova que a
        # dificuldade ja foi escolhida nesta execucao.
        if (!$is_entry_room || $saved_progress || $saved_floor) {
            $state->{explorer_done} = 1;
            $state->{resume_mode} = 0;
            delete $state->{explorer_wait_started};
            my $reason = !$is_entry_room ? "retomada na sala $room" : "progresso salvo da instancia";
            InstanceBot::InstanceLogger::log_info("Etapa da Exploradora ignorada ($reason); continuando a instancia existente.");
            InstanceBot::InstanceManager::save_state();
        } else {
            my $npc_visible = InstanceBot::InstanceNPC::explorer_present($cfg);
            my $nearby_monsters = InstanceBot::InstanceCombat::has_nearby_monsters($cfg->{clear_radius} || 24);

            # Monstros na sala inicial significam que o desafio ja foi iniciado.
            # Nao tente repetir o dialogo de dificuldade em uma instancia em andamento.
            if ($nearby_monsters || _find_portal($room,$cfg)) {
                $state->{explorer_done} = 1;
                $state->{explorer_started} = 0;
                $state->{resume_mode} = 0;
                delete $state->{explorer_wait_started};
                InstanceBot::InstanceLogger::log_info('Monstros detectados na sala inicial; desafio ja iniciado. Pulando dialogo da Exploradora e continuando o combate.');
                InstanceBot::InstanceManager::save_state();
            } elsif ($state->{safe_received}) {
                # A mensagem do servidor e prova positiva de que a etapa foi concluida.
                $state->{explorer_done} = 1;
                $state->{resume_mode} = 0;
                delete $state->{explorer_wait_started};
                InstanceBot::InstanceManager::save_state();
            } elsif ($npc_visible) {
                # NPC visivel: iniciar/aguardar TalkNPC. Se outra tarefa esta
                # ocupando o TalkNPC/Route, nao marcar a etapa como concluida.
                my $started = InstanceBot::InstanceNPC::start_explorer_talk($cfg, $state);
                if ($started) {
                    InstanceBot::InstanceLogger::log_info('Dialogo do NPC de dificuldade iniciado por coordenadas.');
                }
                return;
            } elsif ($state->{resume_mode}) {
                # Na retomada, a NPC pode ja ter sido removida porque a dificuldade
                # foi escolhida antes do reinicio. Damos uma janela para o mapa
                # carregar; se ela continuar ausente, prosseguimos sem repetir o dialogo.
                $state->{explorer_wait_started} ||= time();
                my $waited = time() - $state->{explorer_wait_started};
                my $wait_limit = defined $cfg->{explorer_resume_wait} ? $cfg->{explorer_resume_wait} : 4;
                if ($waited >= $wait_limit) {
                    $state->{explorer_done} = 1;
                    $state->{explorer_started} = 0;
                    $state->{resume_mode} = 0;
                    delete $state->{explorer_wait_started};
                    InstanceBot::InstanceLogger::log_warn("Exploradora nao encontrada em ( $cfg->{explorer_x},$cfg->{explorer_y} ) apos ${wait_limit}s de retomada; assumindo que a dificuldade ja foi selecionada e continuando a sala $room.");
                    InstanceBot::InstanceManager::save_state();
                } else {
                    InstanceBot::InstanceNPC::start_explorer_talk($cfg, $state);
                    return;
                }
            } else {
                # Em uma instancia nova, nunca pular a selecao de dificuldade
                # apenas porque a NPC demorou a aparecer.
                InstanceBot::InstanceNPC::start_explorer_talk($cfg, $state);
                return;
            }
        }
    }

    my $phase = $state->{phase} || 'ACTIVE';
    # Fast resume: before the reward gate so an old MVP floor with pending
    # loot is still checked even when its exit is outside the actor list.
    # Never infer the final exit/completion from historical progress alone.
    my $saved_room=$state->{current_room}||'';
    if (($cfg->{resume_skip_cleared_floors}//1) && $phase =~ /^(ACTIVE|ROOM_READY|ROUTING|WAIT_MAP_CHANGE)$/
        && !$state->{safe_received} && !$state->{portal_ready}
        && exists $PORTAL_FALLBACK{$saved_room} && _saved_floor_complete($state,$saved_room)) {
        $state->{portal_ready}=1;
        _stop_patrol_route($state);
        unless ($state->{fast_resume_logged}) {
            $state->{fast_resume_logged}=1;
            InstanceBot::InstanceLogger::log_info("Retomada rapida: andar ".floor_number($saved_room)." ja concluido; sem patrulha, seguindo para recompensa pendente/portal.");
        }
    }
    if ($phase ne 'PAUSED' && $phase ne 'EXITING' && _tick_reward($cfg,$state)) { return; }
    $phase=$state->{phase} || 'ACTIVE';
    if ($phase eq 'ROUTING') {
        _tick_route($cfg, $state);
        return;
    }
    if ($phase eq 'WAIT_MAP_CHANGE') {
        _tick_wait_map_change($cfg, $state);
        return;
    }
    if ($phase eq 'PAUSED') { _stop_patrol_route($state); return; }
    if (floor_number($state->{current_room})==50 && final_chest_ready($cfg,$state) && $state->{final_notice_received} && !$state->{reward_received}) {
        $state->{phase}='COMPLETE'; $phase='COMPLETE';
        unless ($state->{completion_counted}) { $state->{completed_runs}=($state->{completed_runs}||0)+1; $state->{completion_counted}=1; InstanceBot::InstanceManager::save_state(); }
    }
    if ($phase eq 'WAIT_FINAL') {
        _stop_patrol_route($state);
        return;
    }
    if ($phase eq 'COMPLETE') {
        _stop_patrol_route($state);
        return if $state->{reward_received}; # manager owns confirmed currency closure
        my $complete_at = $state->{complete_at} || time();
        if (time() - $complete_at >= ($cfg->{exit_delay} || 5)) {
            _start_exit($cfg, $state);
        }
        return;
    }
    if ($phase eq 'EXITING') {
        return;
    }

    my $room = $state->{current_room} || '';
    return if $room eq '';
    if ($room eq '362,341') {
        if (final_chest_ready($cfg,$state) && ($state->{reward_received} || $state->{safe_received} || $state->{reward_rooms}{50})) { $state->{phase}='WAIT_FINAL'; return; }
        _patrol($cfg,$state); return;
    }

    # Somente evidencia positiva do servidor/portal confirma conclusao.
    my $portal = _find_portal($room,$cfg);
    if ($portal || $state->{safe_received} || $state->{portal_ready}) {
        $state->{portal_ready}=1;
        _confirm_room($state);
        # Interromper somente a propria patrulha e dar prioridade ao portal.
        _stop_patrol_route($state);
        _route_to_portal($cfg,$state);
        return;
    }
    return if time()-($state->{room_entered_at} || time()) < (defined $cfg->{empty_room_grace} ? $cfg->{empty_room_grace} : 1);
    _patrol($cfg,$state);
}

1;
