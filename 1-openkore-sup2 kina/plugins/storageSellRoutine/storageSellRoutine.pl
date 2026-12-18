package storageSellRoutine;

use strict;
use warnings;
use Time::HiRes qw(time);

use Plugins;
use Globals qw($char $field $net $messageSender %config);
use Log qw(message warning error);
use Network;
use AI;
use Commands;
use Misc;

Plugins::register(
    'storageSellRoutine',
    'Orquestra retorno configurado -> storage -> sell -> retorno configurado.',
    \&unload
);

my $hooks = Plugins::addHooks(
    ['AI_pre',                           \&onAI,                undef],
    ['AI_pre/manual',                    \&onAI,                undef],
    ['map_loaded',                       \&onMapLoaded,         undef],
    ['Network::serverConnect/mapserver', \&onMapServerConnect, undef],
    ['AI_storage_auto_completed',        \&onStorageCompleted, undef],
    ['AI_sell_auto_completed',           \&onSellCompleted,    undef],
    ['ai_canStartStorageSellBuy',        \&blockNativeAuto,    undef],
	['albertaAfterService_completed', \&onAfterServiceCompleted, undef],
);

my $commands = Commands::register(
    [
        'ssr',
        'Controle do storageSellRoutine: ssr start|reset|restart|status',
        \&cmd_ssr
    ],
);

my $phase          = 'IDLE';
my $phase_since    = 0;
my $reason         = '';
my $startup_pending = 1;
my $death_pending   = 0;
my $last_completed  = 0;
my $go_attempts     = 0;
my $go_last_sent    = 0;
my $go_arrived_at   = 0;
my $manual_owned    = 0;
my $service_retries = 0;

sub cfg {
    my ($key, $default) = @_;
    return $default if !defined $config{$key} || $config{$key} eq '';
    return $config{$key};
}

sub enabled {
    return cfg('storageSellRoutine', 0) ? 1 : 0;
}

sub in_game {
    return 0 unless $net;
    return $net->getState() == Network::IN_GAME ? 1 : 0;
}

sub city_map {
    return cfg('storageSellRoutine_cityMap', 'alberta');
}

sub go_command {
    return cfg('storageSellRoutine_goCommand', '@go alberta');
}

sub set_phase {
    my ($new_phase) = @_;
    $phase = $new_phase;
    $phase_since = time;
}

# A fila customizada NAO interrompe o processAutoTeleport do CoreLogic.
# MANUAL suspende a IA automatica (inclusive Teleport), mas permite enviar chat
# e processar o mapa. O hook AI_pre/manual acompanha o @go durante a espera.
sub hold_ai {
    AI::clear();
    AI::queue('storageSellRoutineHold', { started => time });
    if (AI::state() == AI::AUTO()) {
        AI::state(AI::MANUAL());
        $manual_owned = 1;
        message "[storageSellRoutine] IA automatica pausada durante \@go (protege SP).\n", 'success';
    }
}

sub release_hold {
    AI::clear('storageSellRoutineHold');
    if ($manual_owned) {
        $manual_owned = 0;
        AI::state(AI::AUTO());
        message "[storageSellRoutine] IA automatica restaurada.\n", 'success';
    }
}

sub set_go_phase {
    my ($new_phase) = @_;
    set_phase($new_phase);
    $go_attempts   = 0;
    $go_last_sent  = 0;
    $go_arrived_at = 0;
}

sub send_go_destination {
    my $cmd = go_command();
    unless (defined $cmd && $cmd =~ /\S/) {
        error "[storageSellRoutine] storageSellRoutine_goCommand esta vazio.\n";
        set_phase('ERROR_HOLD');
        return;
    }

    $go_attempts++;
    $go_last_sent = time;
    message sprintf(
        "[storageSellRoutine] Tentativa \@go #%d: %s (aguardando confirmacao do mapa).\n",
        $go_attempts, $cmd
    ), 'success';
    my $sent = eval { $messageSender->sendChat($cmd); 1 };
    warning "[storageSellRoutine] Falha no envio do chat: $@\n" unless $sent;
}

sub process_go_wait {
    return unless $phase eq 'GO_STORAGE' || $phase eq 'GO_SERVICE' || $phase eq 'GO_FINAL';
    return unless $field && $messageSender;

    # Nao confundir 'chat enviado' com comando aceito pelo servidor.
    # Em mapas iguais, o fallback por nome permite seguir sem map_loaded.
    if ($field->baseName eq city_map()) {
        if (!$go_arrived_at) {
            $go_arrived_at = time;
            message "[storageSellRoutine] Mapa de destino confirmado: " . city_map() . ".\n", 'success';
        }
        return if time - $go_arrived_at < cfg('storageSellRoutine_goSettle', 1.0);
        if ($phase eq 'GO_STORAGE') {
            begin_storage();
        } elsif ($phase eq 'GO_SERVICE') {
            finish_service_only();
        } else {
            finish_and_handoff();
        }
        return;
    }

    $go_arrived_at = 0;
    my $max_fast = cfg('storageSellRoutine_goFastAttempts', 4);
    my $interval = $go_attempts >= $max_fast
        ? cfg('storageSellRoutine_goSlowRetry', 20)
        : cfg('storageSellRoutine_goRetry', 5);
    $interval = 1 if $interval < 1;
    return if $go_last_sent && time - $go_last_sent < $interval;

    warning sprintf(
        "[storageSellRoutine] \@go ainda nao confirmado; mapa=%s, SP=%.1f%%. Reenviando.\n",
        $field->baseName, sp_percent()
    ) if $go_attempts;
    send_go_destination();
}

sub reset_runtime {
    my ($why) = @_;

    $why ||= 'reset manual';

    message "[storageSellRoutine] Resetando ciclo: $why\n", 'success';

    # Avisa os plugins dependentes que todo o ciclo esta sendo resetado.
    Plugins::callHook('storageSellRoutine_manual_reset', {
        reason => $why,
    });

    # Remove qualquer tarefa pertencente ao ciclo.
    release_hold();
    AI::clear(
        'storageSellRoutineHold',
        'storageAuto',
        'transferItems',
        'sellAuto',
        'buyAuto',
        'NPC',
        'route',
        'mapRoute',
        'move'
    );

    $phase           = 'IDLE';
    $phase_since     = 0;
    $reason          = '';
    $startup_pending = 0;
    $death_pending   = 0;
    $last_completed  = 0;
    $go_attempts     = 0;
    $go_last_sent    = 0;
    $go_arrived_at   = 0;
    $service_retries = 0;

    message "[storageSellRoutine] Reset concluido. Estado = IDLE.\n", 'success';
}




sub start_routine {
    my ($why) = @_;
    return unless enabled();
    return unless in_game();
    return unless $char && $field && $messageSender;

    $reason = $why || 'manual';

    message "[storageSellRoutine] Iniciando rotina. Motivo: $reason\n", 'success';

    $service_retries = 0;
    hold_ai();
    set_go_phase('GO_STORAGE');
    process_go_wait();
}


sub start_service_only {
    my ($why) = @_;
    return unless enabled();
    return unless in_game();
    return unless $char && $field && $messageSender;

    $reason = $why || 'recuperacao';

    message "[storageSellRoutine] Indo para " . city_map() . " sem storage/sell. Motivo: $reason\n", 'success';

    hold_ai();
    set_go_phase('GO_SERVICE');
    process_go_wait();
}

#sub finish_service_only {
#    return unless $phase eq 'GO_SERVICE';
#
#    release_hold();
#
#    AI::clear(
#        'route',
#        'mapRoute',
#        'move',
#        'attack',
#        'items_take',
#        'items_gather'
#    );
#
#    my $finished_reason = $reason;
#
#    $reason = '';
#    $last_completed = time;
#
#    set_phase('IDLE');
#
#    message "[storageSellRoutine] Destino " . city_map() . " confirmado. Pulando storage/sell e indo para healer.\n", 'success';
#
#    Plugins::callHook('storageSellRoutine_completed', {
#        reason       => $finished_reason,
#        map          => ($field ? $field->baseName : ''),
#        service_only => 1,
#    });
#}



sub finish_service_only {
    return unless $phase eq 'GO_SERVICE';

    release_hold();

    AI::clear(
        'route',
        'mapRoute',
        'move',
        'attack',
        'items_take',
        'items_gather'
    );

    my $finished_reason = $reason;
    $reason = '';

    # Espera o albertaAfterService terminar.
    set_phase('POST_SERVICE');

    message "[storageSellRoutine] Destino " . city_map() . " confirmado. Pulando storage/sell e indo para healer.\n", 'success';

    Plugins::callHook('storageSellRoutine_completed', {
        reason       => $finished_reason,
        map          => ($field ? $field->baseName : ''),
        service_only => 1,
    });
}



sub begin_storage {
    return unless $phase eq 'GO_STORAGE';

    release_hold();
    AI::clear('route', 'mapRoute', 'move', 'attack', 'items_take', 'items_gather');

    message "[storageSellRoutine] Destino " . city_map() . " confirmado. Iniciando autostorage.\n", 'success';
    Commands::run('autostorage');
    set_phase('STORAGE');
}

sub begin_sell {
    release_hold();
    AI::clear('buyAuto');

    message "[storageSellRoutine] Storage concluido. Iniciando autosell.\n", 'success';
    Commands::run('autosell');
    set_phase('SELL');
}

sub begin_final_go {
    hold_ai();
    set_go_phase('GO_FINAL');

    message "[storageSellRoutine] Venda concluida. Voltando para " . city_map() . ".\n", 'success';
    process_go_wait();
}

#sub finish_and_handoff {
#    return unless $phase eq 'GO_FINAL';
#
#    release_hold();
#    AI::clear('route', 'mapRoute', 'move');
#
#    my $finished_reason = $reason;
#    $reason = '';
#    $last_completed = time;
#    set_phase('IDLE');
#
#    message "[storageSellRoutine] Storage + sell concluido. Entregando para a rotina pos-servico.\n", 'success';
#
#    Plugins::callHook('storageSellRoutine_completed', {
#        reason => $finished_reason,
#        map    => ($field ? $field->baseName : ''),
#    });
#}


sub finish_and_handoff {
    return unless $phase eq 'GO_FINAL';

    release_hold();
    AI::clear('route', 'mapRoute', 'move');

    my $finished_reason = $reason;
    $reason = '';

    # IMPORTANTE:
    # Não volta para IDLE ainda.
    # O albertaAfterService ainda precisa curar e teleportar.
    set_phase('POST_SERVICE');

    message "[storageSellRoutine] Storage + sell concluido. Entregando para a rotina pos-servico.\n", 'success';

    Plugins::callHook('storageSellRoutine_completed', {
        reason => $finished_reason,
        map    => ($field ? $field->baseName : ''),
    });
}


sub weight_limit {
    my $limit = $config{'itemsMaxWeight_sellOrStore'};
    if (!defined $limit || $limit eq '' || $limit <= 0) {
        $limit = $config{'itemsMaxWeight'};
    }
    return $limit || 0;
}

sub hp_percent {
    return 100 unless $char && $char->{hp_max};
    return ($char->{hp} * 100) / $char->{hp_max};
}

sub sp_percent {
    return 100 unless $char && $char->{sp_max};
    return ($char->{sp} * 100) / $char->{sp_max};
}

#sub trigger_reason {
#    return unless $char;
#
#    my $weight_max = weight_limit();
#    if ($weight_max > 0) {
#        my $weight = Misc::percent_weight($char);
#        return sprintf('peso %.1f%% >= %.1f%%', $weight, $weight_max)
#            if $weight >= $weight_max;
#    }
#
#    my $hp_limit = cfg('storageSellRoutine_hp', 10);
#    if ($hp_limit > 0) {
#        my $hp = hp_percent();
#        return sprintf('HP %.1f%% <= %.1f%%', $hp, $hp_limit)
#            if $hp <= $hp_limit;
#    }
#
#    my $sp_limit = cfg('storageSellRoutine_sp', 5);
#    if ($sp_limit > 0) {
#        my $sp = sp_percent();
#        return sprintf('SP %.1f%% <= %.1f%%', $sp, $sp_limit)
#            if $sp <= $sp_limit;
#    }
#
#    return;
#}



sub storage_trigger_reason {
    return unless $char;

    my $weight_max = weight_limit();

    if ($weight_max > 0) {
        my $weight = Misc::percent_weight($char);

        return sprintf(
            'peso %.1f%% >= %.1f%%',
            $weight,
            $weight_max
        ) if $weight >= $weight_max;
    }

    return;
}

sub resource_trigger_reason {
    return unless $char;

    my $hp_limit = cfg('storageSellRoutine_hp', 10);

    if ($hp_limit > 0) {
        my $hp = hp_percent();

        return sprintf(
            'HP %.1f%% <= %.1f%%',
            $hp,
            $hp_limit
        ) if $hp <= $hp_limit;
    }

    my $sp_limit = cfg('storageSellRoutine_sp', 5);

    if ($sp_limit > 0) {
        my $sp = sp_percent();

        return sprintf(
            'SP %.1f%% <= %.1f%%',
            $sp,
            $sp_limit
        ) if $sp <= $sp_limit;
    }

    return;
}






sub cmd_ssr {
    my (undef, $args) = @_;

    $args //= '';
    $args =~ s/^\s+//;
    $args =~ s/\s+$//;
    $args = lc($args);

    if ($args eq 'start') {

        unless (enabled()) {
            warning "[storageSellRoutine] Plugin desativado no config: storageSellRoutine 0\n";
            return;
        }

        unless (in_game()) {
            warning "[storageSellRoutine] Nao esta IN_GAME.\n";
            return;
        }

        if ($phase ne 'IDLE') {
            warning "[storageSellRoutine] Ciclo ja esta ativo na fase $phase. Use: ssr restart\n";
            return;
        }

        $startup_pending = 0;
        $death_pending = 0;

        start_routine('comando manual');

        return;
    }

    if ($args eq 'reset') {

        reset_runtime('comando ssr reset');

        return;
    }

    if ($args eq 'restart') {

        unless (enabled()) {
            warning "[storageSellRoutine] Plugin desativado no config: storageSellRoutine 0\n";
            return;
        }

        unless (in_game()) {
            warning "[storageSellRoutine] Nao esta IN_GAME.\n";
            return;
        }

        reset_runtime('comando ssr restart');

        start_routine('restart manual');

        return;
    }

    if ($args eq 'status') {

        my $map = $field ? $field->baseName : '-';

        my $elapsed = 0;
        if ($phase_since) {
            $elapsed = time - $phase_since;
        }

        message sprintf(
            "[storageSellRoutine] STATUS phase=%s map=%s reason='%s' elapsed=%.1fs startup_pending=%d death_pending=%d go_attempts=%d IA_pausada=%d SP=%.1f%%\n",
            $phase,
            $map,
            ($reason || ''),
            $elapsed,
            $startup_pending ? 1 : 0,
            $death_pending ? 1 : 0,
            $go_attempts,
            $manual_owned ? 1 : 0,
            sp_percent(),
        ), 'success';

        return;
    }

    message(
        "[storageSellRoutine] Uso: ssr start | ssr reset | ssr restart | ssr status\n",
        'success'
    );
}




sub onAfterServiceCompleted {
    my (undef, $args) = @_;
    return unless $phase eq 'POST_SERVICE';

    if ($args && defined $args->{success} && !$args->{success}) {
        $service_retries++;
        my $max_retries = cfg('storageSellRoutine_serviceRetries', 2);
        my $why = $args->{reason} || 'falha nao especificada';
        warning "[storageSellRoutine] Pos-servico falhou ($why), tentativa $service_retries/$max_retries.\n";
        if ($service_retries <= $max_retries) {
            start_service_only('recuperar falha no pos-servico');
        } else {
            hold_ai();
            set_phase('ERROR_HOLD');
            error "[storageSellRoutine] Falha persistente. IA pausada para preservar SP. Confira NPC/config e use ssr restart.\n";
        }
        return;
    }

    $last_completed = time;
    $reason = '';
    $service_retries = 0;
    set_phase('IDLE');
    message "[storageSellRoutine] Pos-servico concluido. Estado = IDLE.\n", 'success';
}



sub onAI {
    unless (enabled()) {
        if ($manual_owned) {
            release_hold();
            set_phase('IDLE');
        }
        return;
    }
    return unless in_game();
    return unless $char && $field;
    # So roda sob AI MANUAL quando o proprio plugin a pausou.
    return if AI::state() != AI::AUTO() && !$manual_owned;

    # Se morrer durante qualquer fase, a rotina sera reiniciada depois do respawn.
    if ($char->{dead}) {
        $death_pending = 1;
        return;
    }

    if ($death_pending) {
        $death_pending = 0;
        $startup_pending = 0;
        start_routine('morte/respawn');
        return;
    }

    # Primeira entrada no map server da sessao.
    if ($phase eq 'IDLE' && $startup_pending && cfg('storageSellRoutine_onStart', 1)) {
        $startup_pending = 0;
        start_routine('inicio do jogo');
        return;
    }

    # Reconfirma o mapa a cada tick e reenvia @go caso nao tenha sido aceito.
    if ($phase eq 'GO_STORAGE' || $phase eq 'GO_SERVICE' || $phase eq 'GO_FINAL') {
        process_go_wait();
        return;
    }

    # Bloqueio seguro: ao esgotar as tentativas de recuperacao, nao gasta SP.
    return if $phase eq 'ERROR_HOLD';

    # Se autostorage nao chegou a ser enfileirado (ex.: storage indisponivel),
    # nao deixa a rotina travada para sempre: segue para a venda.
    if ($phase eq 'STORAGE'
        && time - $phase_since >= cfg('storageSellRoutine_queueGrace', 3)
        && !AI::inQueue('storageAuto')) {
        warning "[storageSellRoutine] storageAuto nao esta mais na fila; seguindo para autosell.\n";
        begin_sell();
        return;
    }

    # Mesmo principio para autosell: finaliza o ciclo em vez de ficar preso.
    if ($phase eq 'SELL'
        && time - $phase_since >= cfg('storageSellRoutine_queueGrace', 3)
        && !AI::inQueue('sellAuto')) {
        warning "[storageSellRoutine] sellAuto nao esta mais na fila; seguindo para o retorno a " . city_map() . ".\n";
        begin_final_go();
        return;
    }
	
	
    if ($phase eq 'POST_SERVICE') {
        my $max_wait = cfg('storageSellRoutine_postServiceTimeout', 45);
        if ($max_wait > 0 && time - $phase_since >= $max_wait) {
            warning "[storageSellRoutine] Timeout pos-servico, cancelando NPC/rota para tentar novamente.\n";
            Plugins::callHook('storageSellRoutine_manual_reset', {
                reason => 'timeout do pos-servico',
            });
            onAfterServiceCompleted(undef, { success => 0, reason => 'timeout' });
        }
        return;
    }

    return unless $phase eq 'IDLE';

    my $cooldown = cfg('storageSellRoutine_cooldown', 3);
    return if $last_completed && time - $last_completed < $cooldown;

    #my $why = trigger_reason();
    #start_routine($why) if defined $why;
	
	my $storage_why = storage_trigger_reason();

	# Peso sempre tem prioridade.
	# Se atingiu itemsMaxWeight_sellOrStore, sempre faz storage + sell.
	if (defined $storage_why) {
		start_routine($storage_why);
		return;
	}

	my $resource_why = resource_trigger_reason();

	if (defined $resource_why) {

		# 1 = HP/SP baixo tambem faz storage + sell.
		if (cfg('storageSellRoutine_lowResourceStorage', 0)) {
			start_routine($resource_why);
		}

		# 0 = HP/SP baixo pula storage/sell.
		else {
			start_service_only($resource_why);
		}

		return;
	}
	
	
}

#sub onMapLoaded {
#    return unless enabled();
#    return unless $field;
#
#    if ($phase eq 'GO_STORAGE' && $field->baseName eq city_map()) {
#        begin_storage();
#        return;
#    }
#	
#	if ($phase eq 'GO_SERVICE' && $field->baseName eq city_map()) {
#        finish_service_only();
#        return;
#    }
#
#    if ($phase eq 'GO_FINAL' && $field->baseName eq city_map()) {
#        finish_and_handoff();
#        return;
#    }
#}




sub onMapLoaded {
    return unless enabled() && $field;
    return unless $phase eq 'GO_STORAGE' || $phase eq 'GO_SERVICE' || $phase eq 'GO_FINAL';
    if ($field->baseName eq city_map()) {
        $go_arrived_at = time;
        message "[storageSellRoutine] map_loaded de " . city_map() . ": aguardando estabilizacao.\n", 'success';
    } else {
        $go_arrived_at = 0;
    }
}




sub onStorageCompleted {
    my (undef, $args) = @_;
    return unless $phase eq 'STORAGE';

    # O CoreLogic normalmente pode encadear sell/buy sozinho.
    # Nesta rotina quem controla a ordem somos nos.
    $args->{return} = 1 if $args;
    begin_sell();
}

sub onSellCompleted {
    my (undef, $args) = @_;
    return unless $phase eq 'SELL';

    # Evita o encadeamento automatico para buyAuto.
    $args->{return} = 1 if $args;
    begin_final_go();
}

sub blockNativeAuto {
    my (undef, $args) = @_;
    return if $phase eq 'IDLE';
    $args->{return} = 1 if $args;
}

sub onMapServerConnect {
    # Uma troca legitima de map-server pode ocorrer DURANTE o @go ou
    # durante o teleportador. Nao apague a fase nessas transicoes.
    if ($phase eq 'GO_STORAGE' || $phase eq 'GO_SERVICE'
        || $phase eq 'GO_FINAL' || $phase eq 'POST_SERVICE') {
        message "[storageSellRoutine] Conexao map-server durante ciclo; preservando fase $phase.\n", 'success';
        return;
    }
    release_hold();
    $phase = 'IDLE';
    $phase_since = 0;
    $reason = '';
    $death_pending = 0;
    $startup_pending = 1;
    $go_attempts = 0;
    $go_last_sent = 0;
    $go_arrived_at = 0;
}

#sub unload {
#    Plugins::delHooks($hooks);
#    AI::clear('storageSellRoutineHold');
#    message "[storageSellRoutine] Plugin descarregado.\n", 'success';
#}

sub unload {
    Plugins::delHooks($hooks);
    Commands::unregister($commands) if $commands;

    release_hold();

    message "[storageSellRoutine] Plugin descarregado.\n", 'success';
}

1;
