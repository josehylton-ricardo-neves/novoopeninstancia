package InstanceBot::InstanceNPC;
use strict;
use warnings;
use utf8;
use Globals qw($char $npcsList $taskManager $messageSender $field %talk);
use I18N qw(bytesToString);
use Task::Route;
use Task;
use Task::TalkNPC;
use Commands;
use Time::HiRes qw(time);

# A Exploradora aparece em dois atores (#w0_0 e #w0) no mesmo tile.
# A selecao e feita exclusivamente por coordenadas; nome e ID nao entram na busca.
sub _npc_at_coordinates {
    my ($x, $y) = @_;
    return 0 unless $npcsList && defined $x && defined $y;
    my $items = eval { $npcsList->getItems() };
    return 0 unless $items;

    for my $npc (@{$items}) {
        next unless $npc;
        my $pos = $npc->{pos} || $npc->{pos_to};
        next unless $pos;
        next unless defined $pos->{x} && defined $pos->{y};
        next unless $pos->{x} == $x && $pos->{y} == $y;
        # Nao filtra por nome ou ID: basta existir um ator nessa coordenada.
        return 1;
    }
    return 0;
}

sub explorer_present {
    my ($cfg) = @_;
    my $x = defined $cfg->{explorer_x} ? $cfg->{explorer_x} : 42;
    my $y = defined $cfg->{explorer_y} ? $cfg->{explorer_y} : 8;
    return _npc_at_coordinates($x, $y);
}

sub start_explorer_talk {
    my ($cfg, $state) = @_;
    return 0 if $state->{explorer_done} || $state->{explorer_started};
    return 0 unless $npcsList && $taskManager && $char;
    return 0 if time() < ($state->{explorer_retry_after} || 0);

    my $x = defined $cfg->{explorer_x} ? $cfg->{explorer_x} : 42;
    my $y = defined $cfg->{explorer_y} ? $cfg->{explorer_y} : 8;

    unless (_npc_at_coordinates($x, $y)) {
        # Evita inundar o console enquanto a NPC ainda nao apareceu na lista.
        if (time() >= ($state->{explorer_next_log} || 0)) {
            InstanceBot::InstanceLogger::log_debug("Aguardando NPC de dificuldade nas coordenadas ($x,$y).");
            $state->{explorer_next_log} = time() + 10;
        }
        return 0;
    }

    # Nao entra em conflito com tarefas de rota/conversa de outros plugins.
    return 0 if $taskManager->countTasksByName('TalkNPC');
    return 0 if $taskManager->countTasksByName('Route');
    return 0 if $taskManager->countTasksByName('MapRoute');

    my $sequence = ($cfg->{difficulty} || 'hard') eq 'normal' ? 'c c r0 n' : 'c c r1 n';
    my $task = eval {
        Task::TalkNPC->new(
            x        => $x,
            y        => $y,
            sequence => $sequence,
            actor    => $char,
        );
    };
    if (!$task) {
        my $error = $@ || 'erro desconhecido';
        InstanceBot::InstanceLogger::log_warn("Nao foi possivel criar TalkNPC em ($x,$y): $error");
        $state->{explorer_retry_after} = time() + 15;
        return 0;
    }

    $taskManager->add($task);
    $state->{explorer_task} = $task;
    $state->{explorer_started} = 1;
    InstanceBot::InstanceLogger::log_info("Iniciando dialogo do NPC de dificuldade por coordenadas ($x,$y); dificuldade=" . ($cfg->{difficulty} || 'hard') . '.');
    InstanceBot::InstanceManager::save_state();
    return 1;
}

sub tick_explorer_talk {
    my ($cfg, $state) = @_;
    my $task = $state->{explorer_task};
    return unless $task;

    my $status = eval { $task->getStatus() };
    if (defined $status && $status == Task::STOPPED) {
        delete $state->{explorer_task};
        $state->{explorer_started}=0;
        return;
    }
    if (defined $status && $status == Task::DONE) {
        my $err = eval { $task->getError() };
        if ($err) {
            my $message = ref($err) eq 'HASH'
                ? ($err->{message} || $err->{code} || 'erro sem descricao')
                : $err;
            InstanceBot::InstanceLogger::log_warn("Dialogo do NPC em ($cfg->{explorer_x},$cfg->{explorer_y}) terminou com erro: $message");
            $state->{explorer_started} = 0;
            $state->{explorer_retry_after} = time() + 15;
        } else {
            $state->{explorer_done} = 1;
            $state->{resume_mode} = 0;
            delete $state->{explorer_wait_started};
            InstanceBot::InstanceLogger::log_info('Dificuldade selecionada; dialogo do NPC concluido.');
        }
        delete $state->{explorer_task};
        InstanceBot::InstanceManager::save_state();
    }
}

# Hook npc_talk_responses do OpenKore entrega respostas ja decodificadas
# em $args->{responses}; nao entrega RAW_MSG neste callback.
sub _manager_waiting {
    my ($state) = @_;
    return 0 unless $state && $state->{active};
    my $phase = $state->{phase} || '';
    return $phase =~ /^(?:WAIT_MANAGER_CONFIRM|ENTERING|RECOVERY_CONFIRM)$/ ? 1 : 0;
}

# O PCAP do ThanatosRO contem ^3CB371[]^000000 Sim:^FF0000[]^000000 Nao.
sub _normalize_choice {
    my ($choice) = @_;
    $choice = '' unless defined $choice;
    $choice =~ s/\^[0-9A-Fa-f]{6}//g;
    $choice =~ s/^\s*\[\s*\]\s*//;
    $choice =~ s/^\s+|\s+$//g;
    return lc $choice;
}

sub _send_manager_yes {
    my ($npc_id, $responses, $state, $source) = @_;
    return 0 unless _manager_waiting($state) && !$state->{manager_confirmed};
    return 0 unless $state->{manager_prompt_seen};
    return 0 unless defined $npc_id && length($npc_id) == 4;
    return 0 unless defined $state->{manager_npc_id} && $npc_id eq $state->{manager_npc_id};
    return 0 unless ref($responses) eq 'ARRAY' && @$responses >= 2;
    return 0 unless _normalize_choice($responses->[0]) eq 'sim';
    return 0 unless _normalize_choice($responses->[1]) =~ /^n.{1,2}o$/s;
    return 0 unless $messageSender;
    # Nao usa Commands::run: o retorno desse comando nao confirma envio e
    # %talk pode ser limpo pelo Task::TalkNPC antes do mainLoop.
    my $sent = eval { $messageSender->sendTalkResponse($npc_id, 1); 1 };
    unless ($sent) {
        InstanceBot::InstanceLogger::log_warn('Falha no envio direto do Sim: ' . ($@ || 'erro desconhecido'));
        $state->{manager_retry_after} = time() + 1;
        return 0;
    }
    $state->{manager_confirmed} = 1;
    $state->{phase} = 'ENTERING';
    $state->{entry_wait_since} = time();
    InstanceBot::InstanceLogger::log_info('Opcao Sim enviada diretamente ao Gerenciador (NPC=' . unpack('V',$npc_id) . ", origem=$source); aguardando mudanca de mapa.");
    InstanceBot::InstanceManager::save_state();
    return 1;
}

sub handle_manager_responses {
    my ($args, $cfg, $state) = @_;
    return 0 unless $args && $state;
    return 0 if time() < ($state->{manager_retry_after} || 0);
    my ($id,$responses) = @{$args}{qw(ID responses)};
    # O perfil padrao 00B7 pode entregar somente RAW_MSG em packet/...
    # ou pre/...; o hook decodificado entrega ID e respostas.
    my $raw = $args->{RAW_MSG};
    if (defined $raw && length($raw)>=9 && substr($raw,0,2) eq pack('v',0x00B7)) {
        my $len=unpack('v',substr($raw,2,2));
        if ($len>=9 && $len<=length($raw)) {
            $id=substr($raw,4,4);
            my $bytes=unpack('Z*',substr($raw,8,$len-8));
            my $decoded=eval { bytesToString($bytes) };
            $decoded=$bytes unless defined $decoded;
            $responses=[split /:/,$decoded];
        }
    }
    return 0 unless _manager_waiting($state) && !$state->{manager_confirmed};
    return 0 unless $state->{manager_prompt_seen} && defined $id && length($id)==4;
    return 0 unless defined $state->{manager_npc_id} && $id eq $state->{manager_npc_id};
    return 0 unless ref($responses) eq 'ARRAY' && @$responses>=2;
    return 0 unless _normalize_choice($responses->[0]) eq 'sim' && _normalize_choice($responses->[1]) =~ /^n.{1,2}o$/s;
    unless ($state->{manager_menu_ready}) {
        $state->{manager_menu_ready}=1;
        $state->{manager_menu_id}=$id;
        $state->{manager_menu_responses}=[@$responses];
        my $delay=defined $cfg->{auto_confirm_entry_delay} ? $cfg->{auto_confirm_entry_delay} : 0.5;
        $delay=$cfg->{sara_entry_confirm_delay}//1.0 if ($cfg->{map_name}||'') eq '1@sara';
        $delay=0 if $delay<0;
        $state->{manager_menu_at}=time()+$delay;
        InstanceBot::InstanceLogger::log_info($cfg->{auto_confirm_entry} ? 'Menu Sim/Nao recebido; confirmacao agendada.' : 'Confirmacao manual: escolha talk resp 0 para entrar.');
    }
    return 1;
}

sub tick_manager_confirm {
    my ($cfg, $state) = @_;
    return 0 unless _manager_waiting($state) && !$state->{manager_confirmed};
    return 0 if time() < ($state->{manager_retry_after} || 0);
    # A live menu is a fallback for receivers that omit the menu hook.
    handle_manager_responses({ID=>$talk{ID},responses=>$talk{responses}},$cfg,$state)
        unless $state->{manager_menu_ready};
    return 0 unless $cfg->{auto_confirm_entry} && $state->{manager_menu_ready};
    return 0 if time()<($state->{manager_menu_at}||0);
    # Do not answer a different live NPC. Use captured validated menu if the
    # custom receiver does not populate %talk.
    return 0 if defined $talk{ID} && length($talk{ID})==4 && $talk{ID} ne $state->{manager_menu_id};
    return _send_manager_yes($state->{manager_menu_id},$state->{manager_menu_responses},$state,'mainLoop atrasado');
}

# Recuperacao: apenas NPC configurado, sem alterar filas de outros plugins.
sub tick_recovery_healer {
    my ($cfg,$state,$map)=@_;
    return 0 unless $cfg->{recovery_healer} && $map eq ($cfg->{recovery_healer_map} || 'jawaii');
    return 0 unless $char && $npcsList && $taskManager && $messageSender;
    my $x=$cfg->{recovery_healer_x}; my $y=$cfg->{recovery_healer_y};
    return 0 unless defined $x && defined $y && $x =~ /^\d+$/ && $y =~ /^\d+$/;
    if (my $task=$state->{healer_route_task}) {
        return 1 unless eval { $task->getStatus()==Task::DONE || $task->getStatus()==Task::STOPPED };
        delete $state->{healer_route_task};
        if ($task->getStatus()==Task::STOPPED || eval { $task->getError() }) {
            InstanceBot::InstanceLogger::log_warn('Rota para curandeira falhou.');
            $state->{healer_attempts}++;
        }
    }
    return 0 if ($state->{healer_attempts}||0)>=($cfg->{recovery_healer_retries}||3);
    return 1 if time()<($state->{healer_next_at}||0);
    return 0 if grep { $taskManager->countTasksByName($_) } qw(TalkNPC Route MapRoute);
    my $pos=$char->{pos_to} || $char->{pos}; return 0 unless $pos;
    my $dx=abs($pos->{x}-$x); my $dy=abs($pos->{y}-$y);
    my $range=$cfg->{recovery_healer_range}||3;
    if ($dx>$range || $dy>$range) {
        return 0 if ($state->{healer_route_attempts}||0)>=($cfg->{recovery_healer_retries}||3);
        $state->{healer_route_attempts}++;
        my $task=eval { Task::Route->new(field=>$field,x=>$x,y=>$y,actor=>$char,distFromGoal=>2,notifyUponArrival=>1) };
        if ($task) {
            $task->{stopWhenMapChanged}=1;
            $task->{disableOnMapTeleport}=1;
            $taskManager->add($task); $state->{healer_route_task}=$task;
            $state->{healer_next_at}=time()+2;
            InstanceBot::InstanceLogger::log_info("Indo ate a curandeira ($map $x,$y).");
            return 1;
        }
        $state->{healer_attempts}++; $state->{healer_next_at}=time()+5; return 0;
    }
    my $items=eval { $npcsList->getItems() } || [];
    my ($npc)=grep { $_ && ($_->{pos}||$_->{pos_to}) &&
        ($_->{pos}||$_->{pos_to})->{x}==$x && ($_->{pos}||$_->{pos_to})->{y}==$y } @$items;
    $state->{healer_attempts}++; $state->{healer_next_at}=time()+($cfg->{recovery_healer_cooldown}||5);
    unless ($npc && defined $npc->{ID} && length($npc->{ID})==4) {
        InstanceBot::InstanceLogger::log_warn("Curandeira nao visivel em ($x,$y)."); return 0;
    }
    my $ok=eval { $messageSender->sendTalk($npc->{ID}); 1 };
    InstanceBot::InstanceLogger::log_info("Clique na curandeira enviado (tentativa $state->{healer_attempts}); aguardando HP/SP.") if $ok;
    return $ok ? 1 : 0;
}

1;
