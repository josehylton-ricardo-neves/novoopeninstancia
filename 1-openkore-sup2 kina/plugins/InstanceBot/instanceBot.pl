package InstanceBot;
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Basename qw(dirname);
use Plugins;
use Commands;
use Globals qw($net);
use Network;
use Log ();

our $VERSION = "6.24-magma-storage";
our $ROOT = dirname(abs_path(__FILE__) || __FILE__);
our $CONFIG = _load_config();
our $HOOKS;
our $LOG_HOOK;
our $IN_LOG_HOOK=0;
our $COMMAND_ID;
our $LAST_IN_GAME;

require "$ROOT/modules/InstanceLogger.pl";
require "$ROOT/modules/InstanceCombat.pl";
require "$ROOT/modules/InstanceNPC.pl";
require "$ROOT/modules/InstanceRecovery.pl";
require "$ROOT/modules/InstanceManager.pl";
require "$ROOT/instances/EndlessSpace.pl";
require "$ROOT/instances/CapturedRoutes.pl";
require "$ROOT/instances/ExtraInstances.pl";
require "$ROOT/instances/SaraCapture.pl";
require "$ROOT/instances/Octopus.pm";
require "$ROOT/instances/Sarah.pm";
require "$ROOT/instances/Poring.pm";
require "$ROOT/instances/Glastheim.pl";
require "$ROOT/instances/MagmaRoutes.pl";
require "$ROOT/instances/Magma.pm";

Plugins::register('InstanceBot', 'Independent instance automation for OpenKore', \&unload);

InstanceBot::InstanceLogger::init($ROOT);
InstanceBot::InstanceManager::init($ROOT, $CONFIG);

$HOOKS = Plugins::addHooks(
    ['mainLoop_pre', \&on_main_loop],
    ['packet_sysMsg', \&on_system_message],
    ['packet/inventory_item_added', sub { InstanceBot::InstanceManager::on_gift_item($_[1]||{},$CONFIG); }],
    ['packet/instance_window_leave', sub { InstanceBot::InstanceManager::on_instance_window_leave($_[1]||{},$CONFIG); }],
    ['pre/instance_window_leave', sub { InstanceBot::InstanceManager::on_instance_window_leave($_[1]||{},$CONFIG); }],
    ['npc_talk', \&on_npc_talk],
    ['packet/npc_talk', \&on_npc_talk],
    ['npc_talk_responses', \&on_npc_responses],
    ['packet/npc_talk_responses', \&on_npc_responses],
    ['pre/npc_talk_responses', \&on_npc_responses],
    ['Network::Receive::map_changed', \&on_map_changed],
    ['target_died', sub { my $a=$_[1]||{}; if ($InstanceBot::InstanceManager::SELECTED eq 'polvo') {InstanceBot::ExtraInstances::on_target_died($a,$CONFIG,InstanceBot::InstanceManager::state());} elsif ($InstanceBot::InstanceManager::SELECTED eq 'sara') {my $m=$a->{monster}||$a->{target};if(ref $m){InstanceBot::SaraCapture::death(InstanceBot::InstanceManager::state(),$m->{ID},1,$m);}} }],
    ['pre/actor_died_or_disappeared', sub { if ($InstanceBot::InstanceManager::SELECTED eq 'magma') {InstanceBot::Magma::on_death_packet(InstanceBot::InstanceManager::state(),$_[1]||{});return;} my $a=$_[1]||{};my $raw=$a->{RAW_MSG};if($InstanceBot::InstanceManager::SELECTED eq 'sara' && defined $raw && length($raw)==7 && substr($raw,0,2) eq pack('v',0x0080)){InstanceBot::SaraCapture::death(InstanceBot::InstanceManager::state(),substr($raw,2,4),ord(substr($raw,6,1)));} }],
    ['packet/npc_talk_continue', sub { InstanceBot::Glastheim::hugin_prompt(InstanceBot::InstanceManager::state(),'next',$_[1]||{}) if $InstanceBot::InstanceManager::SELECTED eq 'glastheim'; }],
    ['quest_added', sub { my $a=$_[1]||{}; InstanceBot::Glastheim::hugin_reward_confirmed(InstanceBot::InstanceManager::state()) if $InstanceBot::InstanceManager::SELECTED eq 'glastheim' && ($a->{questID}||0)==12322; }],
    ['packet/mvp_you', sub { InstanceBot::EndlessSpace::on_mvp_you($CONFIG,InstanceBot::InstanceManager::state()) if $InstanceBot::InstanceManager::SELECTED eq 'infinito'; }],
    ['self_died', \&on_self_died],
    ['self_resurrected', \&on_self_resurrected],
    ['Network::stateChanged', \&on_network_state],
);

# Fallback for localized announcements printed by the custom receiver, even
# when packet_sysMsg is not emitted. Match only the two relevant messages.
$LOG_HOOK = Log::addHook(\&on_octopus_log) if Log->can('addHook');

$COMMAND_ID = Commands::register(
    ['ib', 'InstanceBot: start | resume | stop | status | reset', \&cmd_instancebot]
);

InstanceBot::InstanceLogger::log_info('Plugin V'.$VERSION.' carregado. Estado: ' . InstanceBot::InstanceManager::status_text());
_log_version();

sub _load_config {
    my %cfg = (
        enabled                    => 1,
        auto_start                 => 0,
        resume_on_load             => 0,
        repeat                     => 0,
        repeat_count               => 0,
        repeat_delay               => 60,
        difficulty                 => 'normal',
        map_name                   => '1@infi',
        instance_display_name      => 'Espaco Infinito',
        packet_instance_name       => 'Infinite Space',
        entry_packet_id            => '08D7',
        create_action              => 2,
        join_action                => 1,
        explorer_x                 => 42,
        explorer_y                 => 8,
        explorer_resume_wait       => 4,
        exit_command               => '@go 17',
        recovery_exit_command      => '@go 17',
        recovery_exit_map          => 'jawaii',
        recovery_exit_timeout      => 8,
        recovery_exit_retries      => 3,
        exit_delay                 => 5,
        empty_room_grace           => 1,
        clear_radius               => 40,
        portal_search_radius       => 70,
        portal_match_radius        => 8,
        portal_snap_radius         => 8,
        portal_arrival_distance    => 1,
        portal_wait_timeout        => 8,
        portal_click_retries       => 2,
        portal_recovery_retries    => 2,
        portal_route_timeout       => 20,
        portal_retry_delay         => 1,
        entry_timeout              => 60,
        instance_create_timeout    => 15,
        instance_close_map         => 'jawaii',
        instance_close_delay       => 0.5,
        instance_close_timeout     => 10,
        instance_exit_timeout      => 15,
        poring_gift_x              => 199,
        poring_gift_y              => 186,
        poring_gift_timeout        => 40,
        poring_gift_exit_timeout   => 8,
        action_cooldown            => 4,
        recovery_join_delay        => 5,
        recovery_min_hp_percent    => 80,
        recovery_min_sp_percent    => 35,
        recovery_max_wait          => 180,
        recovery_healer            => 1,
        recovery_healer_map        => 'jawaii',
        recovery_healer_x          => 250,
        recovery_healer_y          => 139,
        recovery_healer_range      => 3,
        recovery_healer_retries    => 3,
        recovery_healer_cooldown   => 5,
        manual_resume_min_sp_percent => 35,
        auto_confirm_entry         => 1,
        auto_confirm_entry_delay   => 0.5,
        route_step_delay           => 0.1,
        route_retry_delay          => 1,
        octopus_route_retry_delay  => 2,
        octopus_route_max_retries  => 3,
        octopus_route_timeout      => 30,
        octopus_route_settle_delay => 0.7,
        octopus_route_reentry_max  => 1,
        route_arrival_tolerance    => 2,
        route_settle_delay         => 0.7,
        route_prevent_backtracking => 1,
        route_max_retries          => 3,
        capture_route_timeout      => 20,
        capture_group_distance     => 24,
        capture_group_points       => 8,
        barrier_timeout            => 60,
        dialog_timeout             => 30,
        route_debug                => 1,
        sara_entry_confirm_delay   => 1.0,
        sara_group_points          => 8,
        sara_group_distance        => 24,
        sara_route_max_deviation   => 1,
        sara_warp_wait             => 5,
        sara_patrol_enabled        => 1,
        sara_patrol_max_rounds     => 3,
        sara_dialog_timeout        => 120,
        manager_join_timeout       => 12,
        manager_join_retries       => 3,
        room_match_radius          => 5,
        resume_skip_cleared_floors => 1,
        room_patrol => 1,
        room_patrol_attack_visible => 1,
        room_patrol_attack_retry_delay => 3,
        room_patrol_step => 8,
        room_patrol_route_timeout => 12,
        room_patrol_half_width => 24,
        room_patrol_max_passes => 3,
        room_max_time => 300,
        mvp_chest                  => 1,
        mvp_reward_item_id         => 6905,
        mvp_reward_timeout         => 90,
        mvp_reward_resume_skip_missing => 1,
        mvp_reward_missing_wait    => 6,
        mvp_reward_resume_wait     => 4,
        mvp_reward_pickup_mode     => 'captured',
        mvp_reward_pickup_initial_wait => 0.8,
        mvp_reward_pickup_interval => 0.5,
        mvp_reward_pickup_ack_timeout => 2,
        mvp_reward_pickup_retries  => 2,
        magma_storage_enabled      => 1,
        magma_storage_weight       => 80,
        magma_storage_items        => "7228",
        magma_storage_command      => '@storage',
        magma_storage_timeout      => 10,
        magma_storage_retries      => 3,
        magma_storage_cooldown     => 30,
        sequence_enabled           => 0,
        sequence_order             => 'infinito,polvo,sara,poring,glastheim,magma',
        sequence_repeat            => 0,
        sequence_delay             => 5,
        debug                      => 0,
    );

    my $file = "$ROOT/config.txt";
    if (open my $fh, '<', $file) {
        while (my $line = <$fh>) {
            chomp $line;
            $line =~ s/#.*$//;
            next unless $line =~ /\S/;
            if ($line =~ /^\s*([A-Za-z0-9_]+)\s*=\s*(.*?)\s*$/) {
                $cfg{$1} = $2;
            }
        }
        close $fh;
    }

    $cfg{enabled} = ($cfg{enabled} =~ /^(1|true|yes)$/i) ? 1 : 0;
    $cfg{auto_start} = ($cfg{auto_start} =~ /^(1|true|yes)$/i) ? 1 : 0;
    $cfg{resume_on_load} = ($cfg{resume_on_load} =~ /^(1|true|yes)$/i) ? 1 : 0;
    $cfg{auto_confirm_entry} = ($cfg{auto_confirm_entry} =~ /^(1|true|yes)$/i) ? 1 : 0;
    $cfg{repeat} = ($cfg{repeat} =~ /^(1|true|yes)$/i) ? 1 : 0;
    $cfg{sequence_enabled} = ($cfg{sequence_enabled} =~ /^(1|true|yes)$/i) ? 1 : 0;
    $cfg{sequence_repeat} = ($cfg{sequence_repeat} =~ /^(1|true|yes)$/i) ? 1 : 0;
    $cfg{difficulty} = lc($cfg{difficulty} || 'normal');
    $cfg{difficulty} = 'normal' unless $cfg{difficulty} eq 'normal' || $cfg{difficulty} eq 'hard';
    $cfg{explorer_x} = 42 unless defined $cfg{explorer_x} && $cfg{explorer_x} =~ /^\d+$/;
    $cfg{explorer_y} = 8 unless defined $cfg{explorer_y} && $cfg{explorer_y} =~ /^\d+$/;
    return \%cfg;
}

sub on_main_loop {
    InstanceBot::EndlessSpace::finish_retired_routes();
    unless ($CONFIG->{enabled}) {InstanceBot::Glastheim::restore_attack();InstanceBot::Magma::restore_attack();return;}
    _sync_network_state();
    InstanceBot::InstanceManager::tick($CONFIG);
}

sub on_octopus_log {
    my ($type, $domain, $level, $verbosity, $msg) = @_;
    return if $IN_LOG_HOOK || $type ne 'message' || !defined $msg;
    my $key=$InstanceBot::InstanceManager::SELECTED;
    if ($key eq 'glastheim' && $msg =~ /Space Distortion.*12322.*adicionad/i) {local $IN_LOG_HOOK=1; InstanceBot::Glastheim::hugin_reward_confirmed(InstanceBot::InstanceManager::state());return;}
    if ($key eq 'poring' && $msg =~ /Agora, vamos sair daqui/i) {
        local $IN_LOG_HOOK=1; InstanceBot::InstanceManager::on_gift_message({msg=>$msg},$CONFIG); return;
    }
    if ($msg =~ /N.{1,2}o foi poss.{1,2}vel gerar a inst.{1,2}ncia.*?C.{1,2}digo:|limite de cria.{1,2}.{1,2}o da inst|Tempo restante:/is) {
        local $IN_LOG_HOOK=1; InstanceBot::InstanceManager::creation_failure($msg); return;
    }
    return if $key eq 'infinito' && $msg !~ /Moeda de Inst.*pela conclus/i;
    return unless $msg =~ /Moeda de Inst.*pela conclus/i
        || ($key eq 'magma' && $msg =~ /Caverna de Magma/i)
        || ($key eq 'polvo' && $msg =~ /Eu mesmo vou cuidar de cada um de voc/i)
        || ($key eq 'poring' && $msg =~ /Derrotou todos esses Porings|coluna de luz azul|vem outro chefe|montaram barricadas|Certo. Vamos l.|N.o os deixem escapar/i)
        || ($key eq 'glastheim' && $msg =~ /invent.{1,2}rio\s+est.{1,2}\s+cheio\s+ou\s+muito\s+pesado|n.{1,2}o\s+pegou\s+sua\s+recompensa\s+do\s+1.*andar|entrada para o 2.*andar foi aberta|portal para o oeste abriu|for.as malignas|portal foi aberto a leste|presen.a maligna|novo portal apareceu|corpo de Gerhalt|Parab.ns ao grupo.*15x Moeda de Inst/i)
        || ($key eq 'sara' && $msg =~ /Irene foi derrotado|Irene desembainha|\.\.\.est.{1,2} bem\.|Sarah corre perigo|velhos se afastam|Sarah sai correndo|guardas devem ser derrotados|grupos de guardas|dire..o de (?:2|5|12) horas/i);
    local $IN_LOG_HOOK=1;
    InstanceBot::InstanceManager::on_system_message({msg=>$msg}, $CONFIG);
}

sub on_system_message {
    my (undef, $args) = @_;
    InstanceBot::InstanceManager::on_system_message($args || {}, $CONFIG);
}

sub on_npc_talk {
    my (undef, $args) = @_;
    InstanceBot::InstanceManager::on_npc_talk($args || {}, $CONFIG);
}

sub on_npc_responses {
    my (undef, $args) = @_;
    InstanceBot::InstanceManager::on_npc_responses($args || {}, $CONFIG);
    InstanceBot::Glastheim::hugin_prompt(InstanceBot::InstanceManager::state(),'select',$args||{}) if $_[0] eq 'npc_talk_responses' && $InstanceBot::InstanceManager::SELECTED eq 'glastheim';
}

sub on_map_changed {
    my (undef, $args) = @_;
    InstanceBot::InstanceManager::on_map_changed($args || {}, $CONFIG);
}

sub on_self_died {
    InstanceBot::InstanceManager::on_death($CONFIG);
}

sub on_self_resurrected {
    InstanceBot::InstanceManager::on_resurrected($CONFIG);
}

# DirectConnection fires this hook without a state argument. Poll the actual
# connection state as well, so missing hooks on custom receivers cannot stall recovery.
sub _sync_network_state {
    return unless $CONFIG->{enabled} && $net;
    my $state = eval { $net->getState() };
    return unless defined $state;
    my $in_game = $state == Network::IN_GAME ? 1 : 0;
    my $previous = $LAST_IN_GAME;
    $LAST_IN_GAME = $in_game;
    return if defined($previous) && $previous == $in_game;
    return unless InstanceBot::InstanceManager::state()->{active};
    if ($in_game) {
        InstanceBot::InstanceManager::on_connect($CONFIG);
    } elsif (defined($previous) && $previous) {
        InstanceBot::InstanceManager::on_disconnect($CONFIG);
    }
}
sub on_network_state { _sync_network_state(); }

sub _log_version {
    my $route_version=eval { InstanceBot::ExtraInstances::route_build() } || 'antigo/sem identificador';
    InstanceBot::InstanceLogger::log_info("Versao=$VERSION | motor Sara/Poring=$route_version | pasta=$ROOT");
    InstanceBot::InstanceLogger::log_info('Rotas: grupo_dist='.$CONFIG->{capture_group_distance}.' | grupo_pontos='.$CONFIG->{capture_group_points}.' | tolerancia='.$CONFIG->{route_arrival_tolerance}.' | estabilizacao='.$CONFIG->{route_settle_delay}.'s');
    InstanceBot::InstanceLogger::log_warn('Motor de rotas diferente da versao principal. Feche completamente o OpenKore e reinstale o pacote.') if $route_version ne $VERSION;
}

sub cmd_instancebot {
    my (undef, $args) = @_;
    $args ||= '';
    my ($sub, @rest) = split /\s+/, $args;
    $sub = lc($sub || 'status');

    if ($sub eq 'version') { _log_version(); return; }
    if ($sub eq 'list') { InstanceBot::InstanceLogger::log_info('infinito | polvo | sara | poring | glastheim | magma'); return; }
    if ($sub eq 'sequence') {
        my $cmd = lc($rest[0]||'status');
        if ($cmd eq 'status') { InstanceBot::InstanceLogger::log_info(InstanceBot::InstanceManager::sequence_status_text($CONFIG)); }
        elsif ($cmd eq 'off' || $cmd eq 'stop') { InstanceBot::InstanceManager::sequence_stop(); InstanceBot::InstanceLogger::log_info('Sequencia automatica desativada.'); }
        elsif ($cmd eq 'on') { InstanceBot::InstanceManager::sequence_init($CONFIG,$InstanceBot::InstanceManager::SELECTED); InstanceBot::InstanceLogger::log_info('Sequencia automatica preparada a partir de '.$InstanceBot::InstanceManager::SELECTED.'.'); }
        else { InstanceBot::InstanceLogger::log_info('Uso: ib sequence status | on | off'); }
        return;
    }
    if (InstanceBot::InstanceManager::state()->{completion_pending} && $sub =~ /^(checkpoint|mark)$/) { InstanceBot::InstanceLogger::log_warn('Encerramento pendente; use ib resume.'); return; }
    if ($sub eq 'checkpoint') { InstanceBot::ExtraInstances::checkpoint($CONFIG,InstanceBot::InstanceManager::state(),$InstanceBot::InstanceManager::SELECTED,$rest[0]); return; }
    if ($sub eq 'mark' && $InstanceBot::InstanceManager::SELECTED eq 'polvo') { InstanceBot::ExtraInstances::mark_tentacle($CONFIG,InstanceBot::InstanceManager::state()); return; }
    if (@rest && $sub =~ /^(start|resume|join|reset|status)$/) {
        return unless InstanceBot::InstanceManager::select_profile(lc($rest[0]),$CONFIG);
    }
    if ($sub =~ /^(start|resume|join)$/ && $InstanceBot::InstanceManager::SELECTED =~ /^(sara|poring)$/ && (eval { InstanceBot::ExtraInstances::route_build() } || '') ne $VERSION) {
        InstanceBot::InstanceLogger::log_warn('Motor de rotas desatualizado. Use ib version e reinstale com o OpenKore fechado.'); return;
    }
    if ($sub eq 'start') {
        InstanceBot::InstanceManager::start($CONFIG, 'create');
    } elsif ($sub eq 'resume' || $sub eq 'join') {
        InstanceBot::InstanceManager::start($CONFIG, 'resume');
    } elsif ($sub eq 'stop') {
        InstanceBot::InstanceManager::stop();
    } elsif ($sub eq 'reset') {
        InstanceBot::InstanceManager::reset();
    } elsif ($sub eq 'status') {
        InstanceBot::InstanceLogger::log_info(InstanceBot::InstanceManager::status_text());
    } else {
        InstanceBot::InstanceLogger::log_info('Uso: ib start | ib resume | ib stop | ib status | ib reset | ib sequence');
    }
}

sub unload {
    Log::delHook($LOG_HOOK) if defined $LOG_HOOK;
    InstanceBot::InstanceManager::shutdown();
    eval { Commands::unregister($COMMAND_ID) if $COMMAND_ID; };
    Plugins::delHooks($HOOKS) if $HOOKS;
    InstanceBot::InstanceLogger::log_info('Plugin descarregado.');
}

1;
