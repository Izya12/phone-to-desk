set -u
LAB=/root/gm1901-lab; rm -rf $LAB; mkdir -p $LAB
truncate -s 512M $LAB/src.img
for off in 0 3 64 128 300 448 500; do dd if=/dev/urandom of=$LAB/src.img bs=1M count=1 seek=$off conv=notrunc status=none; done
printf 'GATE1-TAIL-MARKER' | dd of=$LAB/src.img bs=1 seek=$((512*1024*1024-17)) conv=notrunc status=none
cat > $LAB/gen.pl <<'EOP'
use strict; use warnings;
my ($src)=@ARGV;
open(my $fh,'<:raw',$src) or die;
my $total=-s $src; print pack("Q<",$total);
my $bs=1048576; my $off=0; my $buf;
while(1){ my $r=sysread($fh,$buf,$bs); die unless defined $r; last if $r==0;
  if($buf =~ /[^\x00]/){ print pack("Q<L<L<",$off,$r,0); print $buf; }
  $off+=$r; }
print pack("Q<L<L<",18446744073709551615,0,0);
EOP
cat > $LAB/recv.pl <<'EOP'
use strict; use warnings;
use Fcntl qw(:DEFAULT :seek);
my ($dst,$nominal)=@ARGV;
sysopen(my $fh,$dst,O_WRONLY|O_CREAT|O_EXCL,0600) or die "open: $!";
truncate($fh,$nominal) or die "trunc: $!";
my $n=0;
while (1) {
  my $hdr=''; my $got=0;
  while ($got<16) { my $r=sysread(STDIN,$hdr,16-$got,$got); die "hdr eof $got" unless defined $r && $r>0; $got+=$r; }
  my ($off,$len,$res)=unpack("Q<L<L<",$hdr);
  printf STDERR "hdr%d off=%d len=%d got=%d hex=%s\n",$n,$off,$len,$got,unpack("H*",$hdr);
  last if $off==18446744073709551615;
  my $data=''; $got=0;
  while ($got<$len) { my $r=sysread(STDIN,$data,$len-$got,$got); die "data eof $got/$len" unless defined $r && $r>0; $got+=$r; }
  sysseek($fh,$off,SEEK_SET)==$off or die "seek: $!";
  my $w=0; while($w<$len){ my $x=syswrite($fh,$data,$len-$w,$w); die "wr: $!" unless $x>0; $w+=$x; }
  $n++;
}
close($fh) or die; system("sync"); print "RECEIVER-OK\n";
EOP
perl $LAB/gen.pl $LAB/src.img > $LAB/stream.bin 2>/dev/null
ls -l $LAB/stream.bin
echo "=== A: receiver with FILE stdin"
perl $LAB/recv.pl $LAB/destA.img 536870912 < $LAB/stream.bin 2>$LAB/A.err; echo "rcA=$?"; head -4 $LAB/A.err
echo "=== B: receiver with PIPE stdin"
perl $LAB/gen.pl $LAB/src.img 2>/dev/null | perl $LAB/recv.pl $LAB/destB.img 536870912 2>$LAB/B.err; echo "rcB=$?"; head -4 $LAB/B.err
echo "=== C: shas"
sha256sum $LAB/src.img $LAB/destA.img $LAB/destB.img 2>&1