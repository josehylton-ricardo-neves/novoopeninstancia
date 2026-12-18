#########################################################################
# autoLootKeeper - ThanatosRO / OpenKore
# Reenvia @autoloot 100 apos login, reconexao e a cada 120 segundos.
# Independente do eventMacro. Nao altera a fila/estado da IA.
#########################################################################
package autoLootKeeper;

use strict;
use warnings;
use Time::HiRes qw(time);

use Plugins;
use Globals qw($char $net $messageSender %config);
use Log qw(message warning);
use Network;
use AI;

Plugins::register(
    'autoLootKeeper',
    'Mantem @autoloot 100 ativo periodicamente e apos reconexao',
    \&unload
);

my $hooks = Plugins::addHooks(
    ['AI_pre',                           \&onAI, undef],
    ['Network::serverConnect/mapserver', \&onMapServerConnect, undef],
);

my $session_active = 0;
my $next_regular_at = 0;
my $next_recheck_at = 0;
my $startup_sent = 0;

sub option {
    my ($key, $default) = @_;
    return $default unless defined $config{$key} && $config{$key} ne '';
    return $config{$key};
}

sub reset_session {
    $session_active = 0;
    $next_regular_at = 0;
    $next_recheck_at = 0;
    $startup_sent = 0;
}

sub onMapServerConnect {
    # Em cada nova conexao ao mapserver, programa um novo envio inicial.
    reset_session();
}

sub send_autoloot {
    my ($reason) = @_;
    my $command = option('autoLootKeeper_command', '@autoloot 100');

    # Protege de valor vazio e evita mensagem vazia no chat.
    unless ($command =~ /\S/) {
        warning "[autoLootKeeper] Comando vazio: ajuste autoLootKeeper_command.\n";
        return 0;
    }

    # sendChat solicita o envio: nao prova que o servidor aceitou a opcao.
    my $ok = eval { $messageSender->sendChat($command); 1 };
    unless ($ok) {
        warning "[autoLootKeeper] Falha no envio do comando ($reason): $@\n";
        return 0;
    }

    message "[autoLootKeeper] $reason: comando solicitado ao servidor: $command\n", 'success';
    return 1;
}

sub onAI {
    if (!option('autoLootKeeper', 0)) {
        reset_session() if $session_active;
        return;
    }

    if (!$net || $net->getState() != Network::IN_GAME || !$char || !$messageSender) {
        reset_session() if $session_active;
        return;
    }

    my $now = time;

    if (!$session_active) {
        $session_active = 1;
        $startup_sent = 0;
        $next_recheck_at = 0;
        my $delay = option('autoLootKeeper_startDelay', 2);
        $delay = 0 if $delay < 0;
        $next_regular_at = $now + $delay;
    }

    # Nao enviar chat no meio de uma conversa com NPC.
    # Se houver NPC na fila, o envio atrasado ocorre ao sair dela.
    return if AI::inQueue('NPC');

    # Reforco da primeira ativacao apos o login/reconexao.
    if ($next_recheck_at && $now >= $next_recheck_at) {
        if (send_autoloot('reforco apos login/reconexao')) {
            $next_recheck_at = 0;
        } else {
            $next_recheck_at = $now + 5;
        }
        return;
    }

    return if $now < $next_regular_at;

    my $first = !$startup_sent;
    my $reason = $first ? 'entrada/reconexao' : 'renovacao periodica';

    if (send_autoloot($reason)) {
        $startup_sent = 1;
        my $interval = option('autoLootKeeper_interval', 120);
        $interval = 30 if $interval < 30; # evita flood acidental
        $next_regular_at = $now + $interval;

        if ($first) {
            my $retry = option('autoLootKeeper_startRetry', 10);
            $next_recheck_at = $now + $retry if $retry > 0;
        }
    } else {
        $next_regular_at = $now + 5;
    }
}

sub unload {
    Plugins::delHooks($hooks);
    reset_session();
    message "[autoLootKeeper] Plugin descarregado.\n", 'success';
}

1;
