use strict; use warnings; use Test::More; use FindBin; use lib "$FindBin::Bin/stubs";
use Globals qw($char $field $taskManager $portalsList);
require "$FindBin::Bin/../instances/EndlessSpace.pl";
our ($clock,$attacking)=(100,0); our @moves;
{ package EPRList; sub getItems {$_[0]{items}}
  package EPRChar; sub sendMove {push @main::moves,[$_[1],$_[2]]}
  package EPRRoute; sub getStatus {$_[0]{status}} sub stop {$_[0]{status}=3} sub getError {$_[0]{error}}
  package EPRManager; sub countTasksByName {$_[1] eq 'Route' ? scalar(grep {$_->{status}==1} @{$_[0]{routes}}) : 0} sub add {push @{$_[0]{routes}},$_[1]}
  package EPRField; sub isWalkable {!$_[0]{blocked}{"$_[1],$_[2]"}}
}
{no warnings qw(redefine prototype once);
 *AI::isIdle=sub{1}; *AI::inQueue=sub{$attacking};
 *InstanceBot::EndlessSpace::time=sub(){$clock};
 *InstanceBot::InstanceManager::save_state=sub{};
 *InstanceBot::InstanceLogger::log_info=sub{}; *InstanceBot::InstanceLogger::log_warn=sub{}; *InstanceBot::InstanceLogger::log_error=sub{};
 *Task::Route::new=sub {my($class,%a)=@_;bless {%a,status=>1},'EPRRoute'};
}
my $cfg={portal_match_radius=>8,portal_retry_delay=>1,portal_click_retries=>2,portal_recovery_retries=>2};
sub portal {+{pos=>{x=>$_[0],y=>$_[1]}}}
sub setup {my($room)=@_;my($x,$y)=split /,/,$room;$char=bless {pos_to=>{x=>$x,y=>$y}},'EPRChar';$field=bless {blocked=>{}},'EPRField';$taskManager=bless {routes=>[]},'EPRManager';$portalsList=bless {items=>[]},'EPRList';@moves=();$attacking=0;return {current_room=>$room,phase=>'ROOM_READY',highest_floor_reached=>40,last_completed_floor=>39,reward_rooms=>{10=>1,20=>1,30=>1}};}
sub start_route {InstanceBot::EndlessSpace::_route_to_portal($cfg,$_[0])}
sub tick_route {InstanceBot::EndlessSpace::_tick_route($cfg,$_[0])}
sub fail_route {my($s)=@_;$s->{route_task}{status}=4;$s->{route_task}{error}={message=>'Unable to calculate a route.'};tick_route($s);$clock+=2}
for my $c (['198,137',198,168],['198,220',194,235],['198,245',194,267],['280,137',280,168],['280,220',280,235],['280,245',280,267]) {my $s=setup($c->[0]);start_route($s);is($s->{route_destination},"$c->[1],$c->[2]","confirmed fallback $c->[0]");}
my $s=setup('198,220');$portalsList->{items}=[portal(198,168)];start_route($s);is($s->{route_target_source},'fallback','previous floor portal ignored');fail_route($s);is($s->{portal_failures},1,'one failure');start_route($s);is($s->{route_target_source},'approach','uses alternative');is($s->{route_destination},'198,235','verified intermediate point');my $route=$s->{route_task};$portalsList->{items}=[portal(198,168),portal(194,235)];$char->{pos_to}={x=>198,y=>235};$route->{status}=4;tick_route($s);is($s->{phase},'ROOM_READY','arrival at intermediate point reopens direct route');start_route($s);is($s->{route_target_source},'portal','routes to visible portal');is($s->{route_destination},'194,235','correct portal after recovery');is($s->{portal_failures},1,'no extra failure for redirection');
$s=setup('280,137');start_route($s);$route=$s->{route_task};$portalsList->{items}=[portal(280,127),portal(281,168)];tick_route($s);is($route->{status},3,'cancels only owned route when real portal changes');is($s->{phase},'ROOM_READY','reschedules');start_route($s);is($s->{route_destination},'281,168','visible portal replaces fallback');
$s=setup('280,220');start_route($s);fail_route($s);$field->{blocked}{'280,235'}=1;start_route($s);isnt($s->{route_destination},'280,235','does not repeat blocked target');$route=$s->{route_task};$route->{status}=4;tick_route($s);ok($s->{route_task},'waits for actor list at approach point');$clock+=1;tick_route($s);is($s->{portal_failures},2,'missing portal after wait counts bounded attempt');is(scalar @moves,0,'no blind click at fallback after approach');start_route($s); # may be inside retry wait
$clock+=2;start_route($s);ok($s->{route_task},'next alternative available');fail_route($s);start_route($s);ok($s->{route_task},'fourth attempt available');fail_route($s);is($s->{phase},'PAUSED','bounded failures still pause safely');
$s=setup('198,220');start_route($s);$attacking=1;tick_route($s);is($s->{phase},'ROOM_READY','combat takes priority');ok(!$s->{portal_failures},'combat does not consume attempts');is($s->{highest_floor_reached},40,'saved progress preserved');
done_testing();
