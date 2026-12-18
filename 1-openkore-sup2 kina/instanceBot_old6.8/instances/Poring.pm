package InstanceBot::Profiles::Poring;
use strict;
use warnings;
use utf8;
use Globals qw($char $npcsList $taskManager);
use AI;
use Task;
use Task::TalkNPC;
use Time::HiRes qw(time);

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
# Completion is gated on Emily's final dialogue and automatic warp.
sub _gift_pending { my ($s)=@_; return $s->{completion_pending} && $s->{reward_received} && !$s->{poring_gift_done}; }
sub _gift_in_map { return InstanceBot::InstanceManager::current_map() eq '1@begi'; }
sub gift_message {
    my ($args,$cfg,$s)=@_;
    return unless _gift_pending($s) && $s->{poring_gift_started} && _gift_in_map();
    my $msg=$args->{msg}||$args->{message}||$args->{Msg}||'';
    $msg =~ s/\^[0-9a-fA-F]{6}//g;
    return unless $msg =~ /Agora, vamos sair daqui/i;
    return if $s->{poring_gift_final};
    $s->{poring_gift_final}=1;
    InstanceBot::InstanceManager::save_state();
    InstanceBot::InstanceLogger::log_info('[poring] Dialogo final de Emily confirmado; aguardando teleporte automatico.');
}
sub gift_item {
    my ($args,$cfg,$s)=@_;
    return unless _gift_pending($s) && $s->{poring_gift_started} && _gift_in_map();
    return if ($args->{fail}||0) != 0 || ($args->{amount}||0)<1;
    my $id=$args->{nameID}||0;
    my $bit=$id==19238?1:$id==23302?2:0;
    return unless $bit && !(($s->{poring_gift_items}||0)&$bit);
    $s->{poring_gift_items}=($s->{poring_gift_items}||0)|$bit;
    InstanceBot::InstanceManager::save_state();
    InstanceBot::InstanceLogger::log_info("[poring] Item adicional confirmado: ID=$id, quantidade=".$args->{amount});
}
sub gift_map {
    my ($cfg,$s)=@_;
    return unless _gift_pending($s) && $s->{poring_gift_started};
    return unless InstanceBot::InstanceManager::current_map() eq 'prontera';
    return unless $s->{poring_gift_final} || ($s->{poring_gift_items}||0)==3;
    $s->{poring_gift_done}=1;
    InstanceBot::EndlessSpace::defer_routes($s);
    InstanceBot::InstanceManager::save_state();
    my $n=($s->{poring_gift_items}||0)==3?'dois IDs confirmados':'itens nao confirmados integralmente (premio pode depender da primeira visita)';
    InstanceBot::InstanceLogger::log_info("[poring] Emily e teleporte para Prontera confirmados; $n.");
}
sub tick_gift {
    my ($cfg,$s)=@_;
    return unless _gift_pending($s);
    gift_map($cfg,$s); return if $s->{poring_gift_done};
    unless (_gift_in_map()) {
        InstanceBot::InstanceManager::_pause_completion('[poring] Fora da vila sem confirmacao do premio de Emily; reentre na instancia existente manualmente, se disponivel, antes de ib resume.'); return;
    }
    return if $s->{dead} || !$char || (defined $char->{hp} && $char->{hp}<=0);
    $s->{phase}='WAIT_PORING_GIFT';
    $s->{poring_gift_wait_at}||=time();
    if (time()-$s->{poring_gift_wait_at}>=($cfg->{poring_gift_timeout}||40)) {
        InstanceBot::InstanceManager::_pause_completion('[poring] Tempo para receber o premio de Emily esgotado; nao foi enviada saida nem remocao.'); return;
    }
    if (my $task=$s->{capture_task}) {
        my $status=eval{$task->getStatus()};
        return unless defined $status && ($status==Task::DONE || $status==Task::STOPPED);
        delete $s->{capture_task};
        $s->{poring_gift_retry_at}=time()+2;
        return;
    }
    if ($s->{poring_gift_final} || ($s->{poring_gift_items}||0)==3) {
        $s->{poring_gift_exit_at}||=time();
        if (time()-$s->{poring_gift_exit_at}>=($cfg->{poring_gift_exit_timeout}||8)) {
            InstanceBot::InstanceManager::_pause_completion('[poring] Premio/dialogo confirmado, mas teleporte automatico nao aconteceu.');
        }
        return;
    }
    return if time()<($s->{poring_gift_retry_at}||0);
    return unless $taskManager && $npcsList && AI::isIdle();
    return if grep {$taskManager->countTasksByName($_)} qw(TalkNPC Route MapRoute);
    my ($x,$y)=($cfg->{poring_gift_x}//199,$cfg->{poring_gift_y}//186);
    my @n=grep {my $p=$_ && ($_->{pos}||$_->{pos_to}); $p && ($_->{name}||'') eq '#gift' && $p->{x}==$x && $p->{y}==$y} @{(eval{$npcsList->getItems()}||[])};
    return unless @n==1;
    my $task=eval{Task::TalkNPC->new(x=>$x,y=>$y,sequence=>'c c n',actor=>$char)};
    unless ($task) { InstanceBot::InstanceManager::_pause_completion('[poring] Nao foi possivel criar a conversa com Emily.'); return; }
    $s->{poring_gift_started}=1;
    $s->{capture_task}=$task;
    InstanceBot::InstanceManager::save_state();
    $taskManager->add($task);
    InstanceBot::InstanceLogger::log_info("[poring] Falando com Emily (#gift) em $x,$y; sequencia c c n.");
}
1;
