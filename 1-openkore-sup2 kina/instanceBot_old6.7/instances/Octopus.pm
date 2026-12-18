package InstanceBot::Profiles::Octopus;
use strict;
use warnings;
use utf8;

# Observations from capture, not route destinations.
sub profile {
    return {
        key => 'caverna-do-polvo',
        server_name => 'Octopus Cave',
        map => '1@cash',
        reward_name => 'Caverna do Polvo',
        reward_coins => 5,
        create_action => 2,
        join_action => 1,
        observed_arrivals => [[199, 99], [252, 46], [199, 99], [151, 48], [199, 99], [250, 111], [199, 99], [250, 111], [199, 100], [148, 128], [199, 99], [210, 172]],
        entry => [199, 99],
        validated_route => 0,
    };
}

sub classify_message {
    my ($msg) = @_;
    return unless defined $msg;
    $msg =~ s/\^[0-9A-Fa-f]{6}//g;
    return 'complete' if $msg =~ /Moeda de Inst.*pela conclus.*Caverna do Polvo/i;
    return 'boss_invitation' if $msg =~ /Eu mesmo vou cuidar de cada um/i;
    return 'gates_blocked' if $msg =~ /bloqueei todos os port/i;
    return 'reward_dialogue' if $msg =~ /recompensa por ter superado a caverna/i;
    return;
}

sub tick { InstanceBot::ExtraInstances::tick($_[0], $_[1], 'polvo'); }
sub on_map { InstanceBot::ExtraInstances::on_map($_[0], $_[1], 'polvo'); }
1;
