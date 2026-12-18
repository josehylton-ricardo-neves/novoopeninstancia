package InstanceBot::Profiles::Sarah;
use strict;
use warnings;
use utf8;

# Observations from capture, not route destinations.
sub profile {
    return {
        key => 'memorias-de-sarah',
        server_name => 'Sara\'s Memories',
        map => '1@sara',
        reward_name => 'Memórias de Sarah',
        reward_coins => 5,
        create_action => 2,
        join_action => 1,
        observed_arrivals => [[250, 155], [94, 320], [230, 311], [263, 94], [164, 81], [155, 196]],
        entry => [250, 155],
        validated_route => 0,
    };
}

sub classify_message {
    my ($msg) = @_;
    return unless defined $msg;
    $msg =~ s/\^[0-9A-Fa-f]{6}//g;
    return 'complete' if $msg =~ /Moeda de Inst.*pela conclus.*Memórias de Sarah/i;
    return 'boss_defeated' if $msg =~ /Irene foi derrotado/i;
    return 'direction_' . $1 if $msg =~ /dire..o de (2|5|12) horas/i;
    return;
}

sub tick { InstanceBot::ExtraInstances::tick($_[0], $_[1], 'sara'); }
sub on_map { InstanceBot::ExtraInstances::on_map($_[0], $_[1], 'sara'); }
1;
