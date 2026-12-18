package InstanceBot::InstanceCombat;
use strict;
use warnings;
use Globals qw($char $monstersList);

sub _position {
    my ($actor) = @_;
    return unless $actor;
    return $actor->{pos_to} if $actor->{pos_to};
    return $actor->{pos} if $actor->{pos};
    return;
}

sub _block_distance {
    my ($a, $b) = @_;
    return 9999 unless $a && $b;
    my $dx = abs(($a->{x} || 0) - ($b->{x} || 0));
    my $dy = abs(($a->{y} || 0) - ($b->{y} || 0));
    return $dx > $dy ? $dx : $dy;
}

sub has_nearby_monsters {
    my ($radius) = @_;
    $radius = 24 unless defined $radius;
    return 0 unless $char && $monstersList;
    my $char_pos = _position($char);
    return 0 unless $char_pos;

    for my $monster (@{$monstersList}) {
        next unless $monster;
        next if $monster->{dead} || $monster->{disappeared};
        my $pos = _position($monster);
        next unless $pos;
        return 1 if _block_distance($char_pos, $pos) <= $radius;
    }
    return 0;
}

sub is_room_clear {
    my ($radius) = @_;
    return has_nearby_monsters($radius) ? 0 : 1;
}

1;
