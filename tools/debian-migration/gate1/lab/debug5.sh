LAB=/tmp/repro
echo "=== A. receiver with FILE stdin"
rm -f $LAB/destA.img
perl $LAB/recv.pl $LAB/destA.img 536870912 < $LAB/stream.bin; echo "rcA=$?"
sha256sum $LAB/destA.img | cut -d" " -f1
echo "=== B. instrumented receiver, pipe stdin"
cat > $LAB/recv_dbg.pl <<'EOP'
use strict; use warnings;
use Fcntl qw(:DEFAULT :seek);
my ($dst,$nominal)=@ARGV;
sysopen(my $fh,$dst,O_WRONLY|O_CREAT|O_EXCL,0600) or die $!;
truncate($fh,$nominal) or die $!;
my $n=0;
while (1) {
  my $hdr=''; my $got=0;
  while ($got<16) { my $r=sysread(STDIN,$hdr,16-$got,$got); die "hdr eof $got" unless defined $r && $r>0; $got+=$r; }
  my ($off,$len,$res)=unpack("Q<L<L<",$hdr);
  printf STDERR "hdr %d: off=%d len=%d got=%d hex=%s\n",$n,$off,$len,$got,unpack("H*",$hdr);
  last if $off==18446744073709551615;
  my $data=''; $got=0;
  while ($got<$len) { my $r=sysread(STDIN,$data,$len-$got,$got); die "data eof $got/$len" unless defined $r && $r>0; $got+=$r; }
  sysseek($fh,$off,SEEK_SET)==$off or die $!;
  my $w=0; while($w<$len){ my $x=syswrite($fh,$data,$len-$w,$w); die "wr $!" unless $x>0; $w+=$x; }
  $n++;
}
close($fh); system("sync"); print "OK\n";
EOP
rm -f $LAB/destB.img
perl $LAB/gen.pl $LAB/src.img 2>/dev/null | perl $LAB/recv_dbg.pl $LAB/destB.img 536870912 2>$LAB/dbg.err
echo "rcB=$?"
head -5 $LAB/dbg.err