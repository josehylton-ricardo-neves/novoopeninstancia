package InstanceBot::Profiles::Poring;
use strict;
use warnings;
use utf8;

# Observations from capture, not route destinations.
sub profile {
    return {
        key => 'vila-poring',
        server_name => 'Poring Village',
        map => '1@begi',
        reward_name => 'Vila dos Porings',
        reward_coins => 3,
        create_action => 2,
        join_action => 1,
        observed_arrivals => [[100, 22]],
        entry => [100, 22],
        validated_route => 0,
    };
}

sub classify_message {
    my ($msg) = @_;
    return unless defined $msg;
    $msg =~ s/\^[0-9A-Fa-f]{6}//g;
    return 'complete' if $msg =~ /Moeda de Inst.*pela conclus.*Vila dos Porings/i;
    return 'wave_defeated' if $msg =~ /Derrotou todos esses Porings/i;
    return 'blue_light' if $msg =~ /coluna de luz azul/i;
    return 'next_boss' if $msg =~ /vem outro chefe/i;
    return 'barricades' if $msg =~ /montaram barricadas/i;
    return;
}

sub tick { InstanceBot::ExtraInstances::tick($_[0], $_[1], 'poring'); }
sub on_map { InstanceBot::ExtraInstances::on_map($_[0], $_[1], 'poring'); }
1;
