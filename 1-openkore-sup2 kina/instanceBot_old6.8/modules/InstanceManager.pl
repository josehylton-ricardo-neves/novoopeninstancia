package InstanceBot::InstanceManager;
use strict;
use warnings;
use File::Path qw(make_path);
use Time::HiRes qw(time);
use Globals qw($char $field $net $messageSender $taskManager);
use Network;
use I18N qw(bytesToString);

our $ROOT;
our $STATE_FILE;
our $STATE = {};
our $BASE_CFG;
our $SELECTED = 'infinito';
our %PROFILES = (
 infinito => ['EndlessSpace','1@infi','Infinite Space','Espa.o Infinito'],
 polvo => ['OctopusLake','1@cash','Octopus Cave','Caverna do Polvo'],
 sara => ['SarasMemory','1@sara',"Sara's Memories",'Mem.rias de Sarah?'],
 poring => ['PoringVillage','1@begi','Poring Village','Vila (?:dos )?Porings?'],
);
sub configure_profile {
    my ($key,$cfg)=@_;
    my $p=$PROFILES{$key} or return 0;
    $SELECTED=$key;
    @{$cfg}{qw(map_name packet_instance_name instance_display_name)}= $key eq 'infinito' ? @{$BASE_CFG}{qw(map_name packet_instance_name instance_display_name)} : @$p[1,2,3];
    $STATE_FILE="$ROOT/state/$p->[0].state";
    return 1;
}
sub select_profile {
    my ($key,$cfg)=@_; return 1 if $key eq $SELECTED;
    unless ($PROFILES{$key}) { InstanceBot::InstanceLogger::log_warn('Instancia indisponivel: '.$key); return 0; }
    if ($STATE->{completion_pending}) { InstanceBot::InstanceLogger::log_warn('Encerramento da instancia anterior pendente. Use ib resume na instancia selecionada antes de trocar.'); return 0; }
    if ($STATE->{active} && ($STATE->{phase}||'') ne 'PAUSED') { InstanceBot::InstanceLogger::log_warn('Use ib stop antes de trocar de instancia.'); return 0; }
    InstanceBot::EndlessSpace::defer_routes($STATE);
    $STATE->{active}=0; save_state();
    configure_profile($key,$cfg); $STATE=_defaults(); _load_state();
    $STATE->{active}=0; $STATE->{phase}='IDLE';
    save_state();
    return 1;
}
sub confirm_creation {
    my ($state)=@_;
    return unless ($state->{phase}||'') eq 'WAIT_CREATED';
    my $runs=$state->{completed_runs}||0;
    %$state=%{_defaults()};
    $state->{active}=1; $state->{completed_runs}=$runs;
    $state->{attempt}=1; $state->{phase}='WAIT_ENTRY_PROMPT';
    $state->{created_at}=time(); save_state();
    InstanceBot::InstanceLogger::log_info('Nova criacao confirmada: progresso anterior zerado.');
}
# Only a positive server notification can release a rewarded run.
sub finish_run {
    my ($state)=@_;
    return 0 unless $state->{completion_pending} && $state->{reward_received} && $state->{close_confirmed};
    return 0 if $SELECTED eq 'poring' && !$state->{poring_gift_done};
    my $runs=($state->{completed_runs}||0)+($state->{completion_counted}?0:1);
    InstanceBot::EndlessSpace::defer_routes($state);
    %$state=%{_defaults()}; $state->{completed_runs}=$runs;
    $state->{phase}='IDLE'; save_state();
    InstanceBot::InstanceLogger::log_info('Recompensa, saida e remocao da instancia confirmadas; progresso limpo.');
    return 1;
}

sub _pause_completion {
    my ($why)=@_;
    InstanceBot::EndlessSpace::defer_routes($STATE);
    $STATE->{active}=0; $STATE->{phase}='CLOSE_PAUSED'; save_state();
    InstanceBot::InstanceLogger::log_warn($why.' Progresso e recompensa preservados; use ib resume para retomar o encerramento.');
}

sub _close_map_ok {
    my ($cfg)=@_;
    return current_map() eq ($cfg->{instance_close_map}||'jawaii') && current_map() ne $cfg->{map_name};
}

sub tick_completion {
    my ($cfg)=@_;
    return unless $STATE->{active} && $STATE->{completion_pending} && $STATE->{reward_received} && is_in_game();
    return unless current_map() ne '';
    if ($SELECTED eq 'poring' && !$STATE->{poring_gift_done}) {
        InstanceBot::Profiles::Poring::tick_gift($cfg,$STATE); return unless $STATE->{poring_gift_done};
    }
    if ($STATE->{close_confirmed}) {
        return finish_run($STATE) if _close_map_ok($cfg);
    }
    if (!_close_map_ok($cfg)) {
        return if $STATE->{dead} || !$char || (defined($char->{hp}) && $char->{hp}<=0);
        if (!$STATE->{completion_exit_at}) {
            InstanceBot::EndlessSpace::defer_routes($STATE);
            $STATE->{phase}='EXITING'; $STATE->{completion_exit_at}=time(); save_state();
            InstanceBot::EndlessSpace::_send_chat($cfg->{exit_command}||'@go 17');
            InstanceBot::InstanceLogger::log_info('Comando de saida enviado: '.($cfg->{exit_command}||'@go 17'));
        } elsif (time()-$STATE->{completion_exit_at} >= ($cfg->{instance_exit_timeout}||15)) {
            _pause_completion('Saida para o mapa de encerramento nao confirmada.');
        }
        return;
    }
    return if $STATE->{dead} || !$char || (defined($char->{hp}) && $char->{hp}<=0);
    if ($STATE->{close_sent_at}) {
        if (time()-$STATE->{close_sent_at} >= ($cfg->{instance_close_timeout}||10)) {
            _pause_completion('Servidor nao confirmou a remocao 02CE; nenhuma nova instancia sera criada automaticamente.');
        }
        return;
    }
    # Wait for the map transition to settle. This is deliberately not a retry loop.
    unless ($STATE->{close_ready_at}) {
        $STATE->{phase}='WAIT_CLOSE'; $STATE->{close_ready_at}=time(); save_state(); return;
    }
    return if time()-$STATE->{close_ready_at} < ($cfg->{instance_close_delay}//0.5);
    return unless $messageSender;
    my $packet=pack('vV',0x02CF,3);
    $STATE->{phase}='WAIT_CLOSED'; $STATE->{close_sent_at}=time(); save_state();
    my $ok=eval {
        if ($messageSender->can('sendRaw')) { $messageSender->sendRaw('CF 02 03 00 00 00'); }
        else { $messageSender->sendToServer($packet); }
        1;
    };
    if (!$ok) { _pause_completion('Falha no envio de 02CF: '.($@||'erro desconhecido')); return; }
    InstanceBot::InstanceLogger::log_info('Encerramento solicitado (02CF, comando=3); aguardando 02CE.');
}

sub on_instance_window_leave {
    my ($args,$cfg)=@_;
    return unless $STATE->{completion_pending} && $STATE->{reward_received} && _close_map_ok($cfg);
    return if $SELECTED eq 'poring' && !$STATE->{poring_gift_done};
    return unless $STATE->{close_sent_at} || $STATE->{completion_exit_at};
    my $flag;
    if (defined $args->{RAW_MSG}) {
        my $raw=$args->{RAW_MSG};
        return unless length($raw)==10 && substr($raw,0,2) eq pack('v',0x02CE);
        $flag=unpack('V',substr($raw,2,4));
    } else { $flag=$args->{flag}; }
    return unless defined $flag && $flag =~ /^(1|2|3)$/;
    $STATE->{close_confirmed}=1; save_state();
    InstanceBot::InstanceLogger::log_info('Remocao confirmada pelo servidor (02CE, codigo='.$flag.').');
    finish_run($STATE);
}

sub creation_failure {
    my ($msg)=@_;
    return 0 unless $STATE->{active} && ($STATE->{phase}||'') eq 'WAIT_CREATED';
    return 0 unless $msg =~ /N.{1,2}o foi poss.{1,2}vel gerar a inst.{1,2}ncia.*?C.{1,2}digo:\s*(-?\d+)/is;
    my $code=$1;
    $STATE->{active}=0; $STATE->{phase}='IDLE'; save_state();
    InstanceBot::InstanceLogger::log_warn('Criacao recusada pelo servidor (codigo='.$code.'). '.($code == -3?'Verifique se ainda existe uma instancia ativa. ':'').'Progresso preservado; use ib start para nova tentativa.');
    return 1;
}

sub _defaults {
    return {
        active                => 0,
        instance              => $PROFILES{$SELECTED}[0],
        phase                 => 'IDLE',
        current_room          => '',
        cleared_rooms         => {},
        reward_rooms          => {},
        reward_unavailable    => {},
        explorer_done         => 0,
        explorer_started      => 0,
        explorer_wait_started => 0,
        resume_mode           => 0,
        completed_runs        => 0,
        attempt               => 0,
        last_action           => 0,
        last_join_send        => 0,
        last_create_send      => 0,
        entry_wait_since      => 0,
        manager_confirmed     => 0,
        manager_prompt_seen   => 0,
        safe_received         => 0,
        dead                  => 0,
        death_go_pending      => 0,
    };
}

sub init {
    my ($root, $cfg) = @_;
    $ROOT = $root;
    make_path("$ROOT/state") unless -d "$ROOT/state";
    $BASE_CFG={%$cfg};
    my $key='infinito';
    if (open my $fh,'<',"$ROOT/state/selected") { my $v=<$fh>||''; chomp $v; close $fh; $key=$v if $PROFILES{$v}; }
    configure_profile($key,$cfg);
    $STATE = _defaults();
    _load_state();
    if ($STATE->{reward_received} && ($STATE->{phase}||'') =~ /^(COMPLETE|EXITING)$/) { $STATE->{completion_pending}=1; }
    # Cold start: saved progress is not authorization to run.
    if (!$cfg->{resume_on_load}) {
        $STATE->{active} = 0;
        $STATE->{phase} = $STATE->{completion_pending} ? 'CLOSE_PAUSED' : 'IDLE';
        save_state();
    }
    # Migracao de estado antigo salvo durante a morte.
    $STATE->{death_go_pending} = 1 if $STATE->{active} && $STATE->{dead};

    if ($STATE->{active} && $cfg->{resume_on_load} && !$STATE->{completion_pending}) {
        $STATE->{phase} = 'RECOVERY_WAIT';
        $STATE->{resume_mode} = 1;
        # Objetos Task nao sobrevivem ao reload; permitir recriar a conversa por coordenadas.
        delete $STATE->{explorer_task};
        $STATE->{explorer_started} = 0 unless $STATE->{explorer_done};
        $STATE->{manager_confirmed} = 0;
        $STATE->{manager_prompt_seen} = 0;
        $STATE->{entry_wait_since} = time();
        $STATE->{recovery_reason} = 'plugin_reload';
        $STATE->{recovery_disconnected}=1;
        $STATE->{recovery_since} = time();
        $STATE->{recovery_action_sent} = 0;
        delete @{$STATE}{qw(healer_attempts healer_route_attempts healer_next_at join_attempts manager_npc_id manager_retry_after manager_menu_ready manager_menu_at manager_menu_id manager_menu_responses recovery_next_log)};
        save_state();
    }
}

sub _load_state {
    return unless $STATE_FILE && -e $STATE_FILE;
    open my $fh, '<', $STATE_FILE or return;
    while (my $line = <$fh>) {
        chomp $line;
        next unless $line =~ /^([^=]+)=(.*)$/;
        my ($key, $value) = ($1, $2);
        if ($key eq 'reward_rooms' || $key eq 'reward_unavailable') {
            $STATE->{$key}={map { $_=>1 } grep {/^(10|20|30|40|50)$/} split /;/,$value};
        } elsif ($key eq 'cleared_rooms') {
            $STATE->{cleared_rooms} = {};
            for my $room (split /;/, $value) {
                $STATE->{cleared_rooms}{$room} = 1 if $room ne '';
            }
        } elsif ($key =~ /^(active|explorer_done|explorer_started|explorer_wait_started|resume_mode|completed_runs|attempt|dead|death_go_pending|entry_wait_since)$/) {
            $STATE->{$key} = $value + 0;
        } else {
            $STATE->{$key} = $value;
        }
    }
    close $fh;
}

sub save_state {
    return unless $STATE_FILE;
    make_path("$ROOT/state") unless -d "$ROOT/state";
    my $tmp = "$STATE_FILE.tmp";
    open my $fh, '>', $tmp or do {
        InstanceBot::InstanceLogger::log_error("Nao foi possivel gravar o estado: $!");
        return;
    };
    my @cleared = sort keys %{$STATE->{cleared_rooms} || {}};
    print {$fh} "active=" . ($STATE->{active} || 0) . "\n";
    print {$fh} "instance=" . ($STATE->{instance} || 'EndlessSpace') . "\n";
    print {$fh} "phase=" . ($STATE->{phase} || 'IDLE') . "\n";
    print {$fh} "current_room=" . ($STATE->{current_room} || '') . "\n";
    print {$fh} "cleared_rooms=" . join(';', @cleared) . "\n";
    print {$fh} "reward_rooms=" . join(';', sort keys %{$STATE->{reward_rooms}||{}}) . "\n";
    print {$fh} "reward_unavailable=" . join(';', sort keys %{$STATE->{reward_unavailable}||{}}) . "\n";
    print {$fh} "explorer_done=" . ($STATE->{explorer_done} || 0) . "\n";
    print {$fh} "explorer_started=" . ($STATE->{explorer_started} || 0) . "\n";
    print {$fh} "explorer_wait_started=" . ($STATE->{explorer_wait_started} || 0) . "\n";
    print {$fh} "resume_mode=" . ($STATE->{resume_mode} || 0) . "\n";
    print {$fh} "completed_runs=" . ($STATE->{completed_runs} || 0) . "\n";
    print {$fh} "attempt=" . ($STATE->{attempt} || 0) . "\n";
    print {$fh} "dead=" . ($STATE->{dead} || 0) . "\n";
    print {$fh} "death_go_pending=" . ($STATE->{death_go_pending} || 0) . "\n";
    print {$fh} "entry_wait_since=" . ($STATE->{entry_wait_since} || 0) . "\n";
    print {$fh} "recovery_reason=" . ($STATE->{recovery_reason} || '') . "\n";
    for my $key (qw(current_floor highest_floor_reached last_completed_floor)) {
        print {$fh} "$key=" . ($STATE->{$key} || 0) . "\n";
    }
    for my $key (qw(reward_received octopus_stage octopus_step octopus_leg octopus_returning profile_event capture_index octopus_kill_pending octopus_boss_invited created_at sara_route_schema sara_dialogs sara_area sara_unlocked sara_deaths completion_pending completion_counted completion_exit_at close_ready_at close_sent_at close_confirmed poring_gift_started poring_gift_items poring_gift_final poring_gift_done)) {
        print {$fh} "$key=" . ($STATE->{$key} || '') . "\n";
    }
    close $fh;
    rename $tmp, $STATE_FILE;
    if (open my $fh,'>',"$ROOT/state/selected") { print {$fh} "$SELECTED\n"; close $fh; }
}

sub state { return $STATE; }

sub is_in_game {
    return 0 unless $net;
    my $state = eval { $net->getState() };
    return defined $state && $state == Network::IN_GAME;
}

sub current_map {
    return '' unless $field;
    my $name = eval { $field->baseName() };
    $name = $field->{name} unless defined $name && $name ne '';
    $name ||= '';
    $name =~ s/\.gat$//i;
    return $name;
}

sub current_position {
    return unless $char;
    return $char->{pos_to} if $char->{pos_to};
    return $char->{pos} if $char->{pos};
    return;
}

sub start {
    my ($cfg, $mode) = @_;
    $mode ||= 'create';
    if ($STATE->{completion_pending}) {
        if ($mode eq 'create') { InstanceBot::InstanceLogger::log_warn('Encerramento pendente; use ib resume antes de criar.'); return; }
        if ($STATE->{active}) { InstanceBot::InstanceLogger::log_info('Encerramento ja em andamento.'); return; }
        $STATE->{active}=1; $STATE->{phase}='WAIT_CLOSE';
        delete @{$STATE}{qw(completion_exit_at close_ready_at close_sent_at poring_gift_wait_at poring_gift_attempt_at poring_gift_retry_at poring_gift_exit_at)};
        $STATE->{dead}=0 if $char && ($char->{hp}||0)>0;
        save_state();
        InstanceBot::InstanceLogger::log_info('Retomando somente o encerramento da instancia recompensada.'); return;
    }
    if ($STATE->{active} && ($STATE->{phase} || '') ne 'IDLE' && ($STATE->{phase}||'') ne 'PAUSED' && $mode eq 'create') {
        InstanceBot::InstanceLogger::log_warn('Ja existe uma execucao ativa. Use ib status ou ib stop antes de iniciar outra.');
        return;
    }
    if ($mode eq 'create') {
        if (current_map() eq $cfg->{map_name}) { InstanceBot::InstanceLogger::log_warn('Ja dentro da instancia; use ib resume.'); return; }
        InstanceBot::EndlessSpace::defer_routes($STATE);
        $STATE->{active} = 1;
        $STATE->{phase} = 'STARTING';
        $STATE->{last_create_send}=0;
        $STATE->{death_go_pending}=0;
        $STATE->{attempt} = 1;
        $STATE->{instance} = $PROFILES{$SELECTED}[0];
        save_state();
        InstanceBot::InstanceLogger::log_info('Solicitando criacao da instancia selecionada.');
        InstanceBot::EndlessSpace::send_entry_action($cfg, $cfg->{create_action}, 'create');
    } else {
        InstanceBot::EndlessSpace::defer_routes($STATE);
        $STATE->{active} = 1;
        $STATE->{instance} = $PROFILES{$SELECTED}[0];
        $STATE->{phase} = 'RECOVERY_WAIT';
        $STATE->{resume_mode} = 1;
        $STATE->{recovery_reason} = 'manual_resume';
        InstanceBot::ExtraInstances::_clear_capture_runtime($STATE) if $SELECTED eq 'sara' || $SELECTED eq 'poring';
        delete @{$STATE}{qw(reconnect_return_attempts reconnect_return_at)};
        delete @{$STATE}{qw(death_go_attempts death_go_sent_at)};
        $STATE->{recovery_since} = time();
        $STATE->{recovery_action_sent} = 0;
        delete @{$STATE}{qw(healer_attempts healer_route_attempts healer_next_at join_attempts manager_npc_id manager_retry_after manager_menu_ready manager_menu_at manager_menu_id manager_menu_responses recovery_next_log)};
        $STATE->{entry_wait_since} = time();
        $STATE->{manager_confirmed} = 0;
        $STATE->{manager_prompt_seen} = 0;
        save_state();
        InstanceBot::InstanceLogger::log_info('Retomada solicitada. O progresso salvo sera preservado.');
    }
}

sub stop {
    InstanceBot::EndlessSpace::defer_routes($STATE);
    $STATE->{active} = 0;
    $STATE->{phase} = $STATE->{completion_pending} ? 'CLOSE_PAUSED' : 'IDLE';
    save_state();
    InstanceBot::InstanceLogger::log_warn('Automacao pausada pelo comando ib stop. Nenhuma tarefa de outros plugins foi removida.');
}

sub reset {
    if ($STATE->{completion_pending}) { InstanceBot::InstanceLogger::log_warn('Reset recusado: encerramento pendente. Use ib resume.'); return; }
    InstanceBot::EndlessSpace::defer_routes($STATE);
    $STATE = _defaults();
    save_state();
    InstanceBot::InstanceLogger::log_info('Estado do InstanceBot reiniciado.');
}

sub shutdown { save_state(); }

sub status_text {
    my $count = scalar keys %{$STATE->{cleared_rooms} || {}};
    if ($SELECTED eq 'polvo') { return sprintf('InstanceBot [polvo] | ativo=%s | fase=%s | tentaculos=%d/4 | etapa=%s | recompensa=%d | execucoes=%d', $STATE->{active}?'sim':'nao', $STATE->{phase}||'IDLE', ($STATE->{octopus_leg}||0)>4?4:($STATE->{octopus_leg}||0), $STATE->{octopus_stage}||'-', $STATE->{reward_received}||0, $STATE->{completed_runs}||0); }
    if ($SELECTED ne 'infinito') {
        my $r=$InstanceBot::CapturedRoutes::ROUTES{$SELECTED}||[];
        my $i=$STATE->{capture_index}||0; my $a=$r->[$i];
        my $dest=$a ? join(',',@$a[0,1,2]) : '-';
        my $extra='';if($SELECTED eq 'sara' && ($STATE->{sara_route_schema}||0)==66){my $ar=$STATE->{sara_area}||0;$extra=' | area='.$ar.' | mortes observadas='.InstanceBot::SaraCapture::death_count($STATE).'/'.($InstanceBot::SaraCapture::EXPECTED[$ar]||0);}
        return sprintf('InstanceBot [%s] | ativo=%s | fase=%s | checkpoint=%d/%d | destino=%s | espera=%s | recompensa=%d | execucoes=%d', $SELECTED,$STATE->{active}?'sim':'nao',$STATE->{phase}||'IDLE',$i,scalar @$r,$dest,$STATE->{capture_reason}||'-',$STATE->{reward_received}||0,$STATE->{completed_runs}||0).$extra;
    }
    return sprintf('InstanceBot ['.$SELECTED.'] | ativo=%s | fase=%s | sala=%s | andar=%d | maior=%d | salas_limpa=%d | recompensas=%d | bau_ausente=%d | execucoes=%d',
        $STATE->{active} ? 'sim' : 'nao',
        $STATE->{phase} || 'IDLE',
        $STATE->{current_room} || '-',
        $STATE->{current_floor} || 0,
        $STATE->{highest_floor_reached} || 0,
        $count,
        scalar(keys %{$STATE->{reward_rooms}||{}}),
        scalar(keys %{$STATE->{reward_unavailable}||{}}),
        $STATE->{completed_runs} || 0,
    );
}

sub tick {
    my ($cfg) = @_;
    return unless $cfg->{enabled};

    if (!$STATE->{active} && !$STATE->{completion_pending} && $cfg->{auto_start} && is_in_game()) {
        start($cfg, 'create');
    }
    return unless $STATE->{active};
    if ($STATE->{completion_pending}) { tick_completion($cfg); return; }
    if (($STATE->{phase}||'') eq 'WAIT_CREATED' && is_in_game() && $STATE->{entry_wait_since} && time()-$STATE->{entry_wait_since} >= ($cfg->{instance_create_timeout}||15)) {
        $STATE->{active}=0; $STATE->{phase}='IDLE'; save_state();
        InstanceBot::InstanceLogger::log_warn('Criacao nao confirmada no prazo; progresso preservado. Verifique o servidor antes de ib start.'); return;
    }

    # Poll the live TalkNPC menu as a fallback if the receive hook did not
    # handle the manager confirmation on this server's custom receive profile.
    InstanceBot::InstanceNPC::tick_manager_confirm($cfg, $STATE) if is_in_game() && ($STATE->{phase}||'') =~ /^(WAIT_MANAGER_CONFIRM|ENTERING)$/;
    if ($SELECTED eq 'infinito') { InstanceBot::EndlessSpace::tick($cfg,$STATE); }
    elsif ($SELECTED eq 'polvo') { InstanceBot::Profiles::Octopus::tick($cfg,$STATE); }
    elsif ($SELECTED eq 'sara') { InstanceBot::Profiles::Sarah::tick($cfg,$STATE); }
    elsif ($SELECTED eq 'poring') { InstanceBot::Profiles::Poring::tick($cfg,$STATE); }
}

sub on_system_message {
    my ($args, $cfg) = @_;
    return unless $STATE->{active};
    my $msg=$args->{Msg}||$args->{msg}||$args->{message}||'';
    $msg=eval { bytesToString($args->{RawMsg}) }||'' if !$msg && $args->{RawMsg};
    $msg =~ s/\^[0-9A-Fa-f]{6}//g;
    my $pattern=$PROFILES{$SELECTED}[3];
    if (($STATE->{phase}||'') !~ /^(STARTING|WAIT_CREATED)$/ && $msg =~ /Moeda de Inst.*pela conclus/i && $msg =~ /$pattern/i && current_map() eq $cfg->{map_name}) {
        unless ($STATE->{reward_received}) {
            $STATE->{reward_received}=1; $STATE->{completion_pending}=1;
            if ($SELECTED eq 'poring') { InstanceBot::EndlessSpace::defer_routes($STATE); $STATE->{poring_gift_wait_at}=time(); }
            save_state();
            InstanceBot::InstanceLogger::log_info('Recompensa da instancia confirmada pelo servidor.');
        }
        $STATE->{completion_pending}=1;
        $STATE->{phase}='COMPLETE' unless ($STATE->{phase}||'') =~ /^(EXITING|WAIT_CLOSE|WAIT_CLOSED)$/;
        $STATE->{complete_at}=time(); save_state(); return;
    }
    if ($STATE->{completion_pending}) {
        InstanceBot::ExtraInstances::on_message($msg,$cfg,$STATE,$SELECTED) if $SELECTED eq 'sara' && $msg =~ /Irene foi derrotado/i;
        return;
    }
    if ($SELECTED eq 'infinito') { InstanceBot::EndlessSpace::on_system_message($args,$cfg,$STATE); }
    else { InstanceBot::ExtraInstances::on_message($msg,$cfg,$STATE,$SELECTED); }
}

sub on_gift_message {
    my ($args,$cfg)=@_; return unless $SELECTED eq 'poring';
    InstanceBot::Profiles::Poring::gift_message($args,$cfg,$STATE);
}
sub on_gift_item {
    my ($args,$cfg)=@_; return unless $SELECTED eq 'poring';
    InstanceBot::Profiles::Poring::gift_item($args,$cfg,$STATE);
}
sub on_npc_talk {
    my ($args, $cfg) = @_;
    return if creation_failure($args->{msg}||$args->{message}||'');
    if ($STATE->{completion_pending}) { on_gift_message($args,$cfg); return; }
    InstanceBot::EndlessSpace::on_npc_talk($args, $cfg, $STATE);
    if ($SELECTED eq 'sara' && $STATE->{active} && current_map() eq '1@sara') {InstanceBot::SaraCapture::message($args->{msg}||$args->{message}||'',$STATE);}
}

sub on_npc_responses {
    my ($args, $cfg) = @_;
    my $handled = InstanceBot::InstanceNPC::handle_manager_responses($args, $cfg, $STATE);
    save_state() if $handled;
}

sub on_map_changed {
    my ($args, $cfg) = @_;
    if ($STATE->{completion_pending}) {
        InstanceBot::Profiles::Poring::gift_map($cfg,$STATE) if $SELECTED eq 'poring';
        if ($STATE->{active} && _close_map_ok($cfg)) { $STATE->{phase}='WAIT_CLOSE' unless $STATE->{close_sent_at}; $STATE->{close_ready_at}=time() unless $STATE->{close_ready_at}; save_state(); }
        return;
    }
    if ($SELECTED eq 'infinito') { InstanceBot::EndlessSpace::on_map_changed($args,$cfg,$STATE); }
    elsif ($SELECTED eq 'polvo') { InstanceBot::Profiles::Octopus::on_map($cfg,$STATE); }
    elsif ($SELECTED eq 'sara') { InstanceBot::Profiles::Sarah::on_map($cfg,$STATE); }
    elsif ($SELECTED eq 'poring') { InstanceBot::Profiles::Poring::on_map($cfg,$STATE); }
    save_state() if $STATE->{active};
}

sub on_death {
    my ($cfg) = @_;
    return unless $STATE->{active};
    if ($STATE->{completion_pending}) { $STATE->{dead}=1; save_state(); return; }
    InstanceBot::InstanceRecovery::mark_death($STATE);
    save_state();
    InstanceBot::InstanceLogger::log_warn('Morte detectada. Progresso salvo para tentativa de recuperacao.');
}

sub on_resurrected {
    my ($cfg) = @_;
    return unless $STATE->{active};
    if ($STATE->{completion_pending}) { $STATE->{dead}=0; save_state(); return; }
    InstanceBot::InstanceRecovery::mark_resurrected($STATE);
    save_state();
    InstanceBot::InstanceLogger::log_info('Personagem ressuscitado; verificando reentrada/retomada.');
}

sub on_disconnect {
    my ($cfg) = @_;
    return unless $STATE->{active};
    if ($STATE->{completion_pending}) { save_state(); return; }
    InstanceBot::InstanceRecovery::mark_disconnect($STATE);
    save_state();
    InstanceBot::InstanceLogger::log_warn('Desconexao detectada; estado preservado.');
}

sub on_connect {
    my ($cfg) = @_;
    return unless $STATE->{active};
    if ($STATE->{completion_pending}) { $STATE->{dead}=0 if $char && ($char->{hp}||0)>0; save_state(); return; }
    InstanceBot::InstanceRecovery::mark_connect($STATE);
    save_state();
    InstanceBot::InstanceLogger::log_info('Conexao restabelecida; verificando estado da instancia.');
}

1;
