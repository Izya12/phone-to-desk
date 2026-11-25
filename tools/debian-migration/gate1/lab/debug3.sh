echo "--- persistence probe"
echo hello > /tmp/persist-probe.txt; cat /tmp/persist-probe.txt
echo "--- mini protocol test"
LAB=/tmp/mini; rm -rf $LAB; mkdir -p $LAB
# 3 MiB source: data at 0 and at 2 MiB, hole in the middle
truncate -s 3M $LAB/src.img
dd if=/dev/urandom of=$LAB/src.img bs=1M count=1 seek=0 conv=notrunc status=none
dd if=/dev/urandom of=$LAB/src.img bs=1M count=1 seek=2 conv=notrunc status=none
cat > $LAB/gen.pl <<'EOP'
use strict; use warnings;
my ($src)=@ARGV;
open(my $fh,'<:raw',$src) or die;
my $total=-s $src; print pack("Q<",$total);
my $bs=1048576; my $off=0; my $buf;
while(1){ my $r=sysread($fh,$buf,$bs); die unless defined $r; last if $r==0;
  if($buf =~ /[^\x00]/){ print pack("Q<L<L<",$off,$r,0); print $buf; }
  $off+=$r; }
print pack("Q<L<L<",0xFFFFFFFFFFFFFFFF,0,0);
EOP
perl $LAB/gen.pl $LAB/src.img > $LAB/stream.bin 2>$LAB/gen.err
echo "gen_err:"; cat $LAB/gen.err
ls -l $LAB/stream.bin
echo "--- stream head 48 bytes"
od -An -tx1 -N48 $LAB/stream.bin
echo "--- decode manually"
perl -e 'open my $f,"<:raw",shift or die; read($f,my $h,8); my $total=unpack("Q<",$h); print "total=$total\n"; while(1){ read($f,$h,16)==16 or die "heof"; my ($o,$l,$r)=unpack("Q<L<L<",$h); printf "rec off=%d len=%d res=%d\n",$o,$l,$r; last if $o==0xFFFFFFFFFFFFFFFF; seek($f,$l,1) or die "seek"; }' $LAB/stream.bin