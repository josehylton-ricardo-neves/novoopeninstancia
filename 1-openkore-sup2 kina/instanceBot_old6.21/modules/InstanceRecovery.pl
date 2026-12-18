package InstanceBot::InstanceRecovery;
use strict;
use warnings;
use Time::HiRes qw(time);

sub mark_death {
    my ($state) = @_;
    return unless $state;
    return if $state->{dead}; # Ignore repeated self_died events for the same death.
    InstanceBot::EndlessSpace::defer_routes($state);
    $state->{dead} = 1;
    $state->{death_go_pending} = 1;
    delete @{$state}{qw(death_go_attempts death_go_sent_at)};
    $state->{phase} = 'RECOVERY_WAIT';
    $state->{resume_mode} = 1;
    $state->{recovery_reason} = 'death';
    $state->{recovery_since} = time();
    $state->{recovery_action_sent} = 0;
    $state->{explorer_started}=0 unless $state->{explorer_done};
    delete @{$state}{qw(healer_attempts healer_route_attempts healer_next_at join_attempts manager_npc_id manager_retry_after recovery_next_log manager_prompt_seen manager_confirmed explorer_task explorer_wait_started)};
    $state->{recovery_exit_sent} = 0;
}

sub mark_resurrected {
    my ($state) = @_;
    return unless $state;
    return unless $state->{dead} || $state->{death_go_pending};
    $state->{dead} = 0;
    $state->{phase} = 'RECOVERY_WAIT';
    $state->{resume_mode} = 1;
    $state->{recovery_reason} = 'resurrected';
    # Start the recovery clock at the actual resurrection, not at the death event.
    $state->{recovery_since} = time();
    $state->{recovery_action_sent} = 0;
    $state->{explorer_started}=0 unless $state->{explorer_done};
    delete @{$state}{qw(healer_attempts healer_route_attempts healer_next_at join_attempts manager_npc_id manager_retry_after recovery_next_log manager_prompt_seen manager_confirmed explorer_task explorer_wait_started)};
    $state->{recovery_exit_sent} = 0;
}

sub mark_disconnect {
    my ($state) = @_;
    return unless $state && $state->{active} && ($state->{phase}||'') ne 'PAUSED';
    $state->{phase} = 'RECOVERY_WAIT';
    $state->{resume_mode} = 1;
    $state->{recovery_reason} = 'disconnect';
    $state->{recovery_disconnected} = 1;
    InstanceBot::EndlessSpace::defer_routes($state);
    $state->{recovery_since} = time();
    $state->{recovery_action_sent} = 0;
    $state->{explorer_started}=0 unless $state->{explorer_done};
    delete @{$state}{qw(healer_attempts healer_route_attempts healer_next_at join_attempts manager_npc_id manager_retry_after recovery_next_log manager_prompt_seen manager_confirmed explorer_task explorer_wait_started)};
}

sub mark_connect {
    my ($state) = @_;
    return unless $state && $state->{active} && ($state->{phase}||'') ne 'PAUSED';
    $state->{phase} = 'RECOVERY_WAIT';
    $state->{resume_mode} = 1;
    $state->{recovery_reason} = 'reconnect';
    $state->{recovery_disconnected} = 1;
    delete @{$state}{qw(reconnect_return_attempts reconnect_return_at)};
    $state->{recovery_since} = time();
    $state->{recovery_action_sent} = 0;
    $state->{explorer_started}=0 unless $state->{explorer_done};
    delete @{$state}{qw(healer_attempts healer_route_attempts healer_next_at join_attempts manager_npc_id manager_retry_after recovery_next_log manager_prompt_seen manager_confirmed explorer_task explorer_wait_started)};
}

1;
