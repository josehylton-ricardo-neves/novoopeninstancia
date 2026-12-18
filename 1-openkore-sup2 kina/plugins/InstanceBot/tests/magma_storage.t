use strict;use warnings;use Test::More;use FindBin;use lib "$FindBin::Bin/stubs";
use Globals qw($char $taskManager $messageSender %config);
require "$FindBin::Bin/../instances/Magma.pm";
our ($clock,$map,$idle)=(100,'mag_dun03',1);our (@chat,@send,@logs);our $closed=0;
{package Bag;sub isReady {$_[0]{ready}}sub getItems {$_[0]{items}}
 package Char;sub inventory {$_[0]{inv}}sub storage {$_[0]{storage}}
 package TM;sub countTasksByName {0}
 package Sender;sub sendStorageAdd {push @main::send,[$_[1],$_[2],$Globals::config{storageAuto_type}]}
 sub sendStorageClose {$main::closed++}
}
{no warnings qw(redefine once);*InstanceBot::Magma::time=sub () {$clock};*InstanceBot::InstanceManager::current_map=sub {$map};*InstanceBot::InstanceManager::is_in_game=sub {1};*InstanceBot::InstanceManager::save_state=sub {};*InstanceBot::EndlessSpace::defer_routes=sub {delete $_[0]{route_task}};*InstanceBot::EndlessSpace::_send_chat=sub {push @chat,$_[0];1};*InstanceBot::InstanceLogger::log_info=sub {push @logs,$_[0]};*InstanceBot::InstanceLogger::log_warn=sub {push @logs,$_[0]};*AI::isIdle=sub {$idle};}
my $cfg={magma_storage_weight=>80,magma_storage_items=>'7228',magma_storage_timeout=>10,magma_storage_retries=>3,magma_storage_cooldown=>30};
my $s={magma_goal=>{xy=>[200,120]},magma_point=>5,magma_wave=>2};
my $gold={ID=>pack('v',4),nameID=>7228,amount=>12};my $other={ID=>pack('v',8),nameID=>501,amount=>50};
my $inv=bless {ready=>1,items=>[$gold,$other]},'Bag';my $storage=bless {ready=>0,items=>[]},'Bag';
$char=bless {weight=>79,weight_max=>100,inv=>$inv,storage=>$storage},'Char';$taskManager=bless {},'TM';$messageSender=bless {},'Sender';$config{storageAuto_type}=1;
sub tick {InstanceBot::Magma::storage_tick($cfg,$s,$_[0]||0)}
ok(!tick(),'79 percent does not trigger');$char->{weight}=80;$s->{route_task}={};ok(tick(),'80 percent triggers');ok(!$s->{route_task},'route retired');is_deeply($s->{magma_goal}{xy},[200,120],'destination preserved');is($s->{magma_point},5,'patrol point preserved');is(scalar @chat,0,'does not open before owned route cleared');$idle=0;tick();is(scalar @chat,0,'waits for AI idle');$idle=1;tick();is_deeply(\@chat,['@storage'],'opens storage');tick();is(scalar @send,0,'no deposit before opening');$storage->{ready}=1;tick();$clock++;tick();is_deeply($send[0],[$gold->{ID},12,0],'only gold stack sent to personal storage');is($config{storageAuto_type},1,'global storage type restored');tick();is(scalar @send,1,'no duplicate before ack');$inv->{items}=[$other];tick();is($closed,0,'inventory reduction alone not enough');$storage->{items}=[{ID=>pack('v',11),nameID=>7228,amount=>12}];tick();is($closed,1,'closes after verified deposit');ok(tick(),'waits for close ack');$storage->{ready}=0;ok(!tick(),'resumes after close');is($s->{magma_point},5,'point unchanged');is($s->{magma_wave},2,'wave unchanged');like(join(' ',@logs),qr/depositadas confirmadas=12/,'confirmed count logged');ok(!tick(),'cooldown prevents repeated opening');$clock+=31;ok(!tick(),'no gold means no open');
# opening timeout is bounded and does not issue a deposit
$inv->{items}=[$gold,$other];tick();for (1..3){$clock+=11;tick();tick();}ok(!$s->{magma_storage},'unconfirmed opening eventually releases');is(scalar @send,1,'no blind deposit');
# wave2 completion has priority; close existing owned session without new transfer
$clock+=31;tick();$storage->{ready}=1;tick();my $n=@send;ok(tick(1),'completion waits for close');is(scalar @send,$n,'no deposit after wave2');$storage->{ready}=0;ok(!tick(1),'completion can exit');
# external storage is not commandeered
$clock+=31;$storage->{ready}=1;ok(!tick(),'external storage left alone');$storage->{ready}=0;
$cfg->{magma_storage_enabled}=0;ok(!tick(),'disabled is inert');$cfg->{magma_storage_enabled}=1;
# failed acknowledgement never blindly repeats same transfer
$clock+=31;tick();$storage->{ready}=1;tick();$clock++;tick();$n=@send;$clock+=11;tick();is(scalar @send,$n,'uncertain deposit not resent');$storage->{ready}=0;ok(!tick(),'returns after timeout and close');
done_testing();
