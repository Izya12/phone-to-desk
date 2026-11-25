LAB=/tmp/repro; rm -rf $LAB; mkdir -p $LAB
truncate -s 512M $LAB/src.img
for off in 0 3 64 128 300 448 500; do dd if=/dev/urandom of=$LAB/src.img bs=1M count=1 seek=$off conv=notrunc status=none; done
printf 'GATE1-TAIL-MARKER' | dd of=$LAB/src.img bs=1 seek=$((512*1024*1024-17)) conv=notrunc status=none
cat > $LAB/gen.pl <<'EOP'
use strict; use warnings;
my ($src) = @ARGV;
open(my $fh, '<:raw', $src) or die "src: $!";
my $total = -s $src;
print pack("Q<", $total);
my $bs = 1048576;
my $off = 0; my $buf;
while (1) {
  my $r = sysread($fh, $buf, $bs);
  die "read: $!" unless defined $r;
  last if $r == 0;
  if ($buf =~ /[^\x00]/) {
    print pack("Q<L<L<", $off, $r, 0);
    print $buf;
  }
  $off += $r;
}
print pack("Q<L<L<", 0xFFFFFFFFFFFFFFFF, 0, 0);
EOP
cat > $LAB/recv.pl <<'EOP'
use strict; use warnings;
use Fcntl qw(:DEFAULT :seek);
my ($dst, $nominal) = @ARGV;
sysopen(my $fh, $dst, O_WRONLY|O_CREAT|O_EXCL, 0600) or die "open $dst: $!";
truncate($fh, $nominal) or die "truncate: $!";
my $hdr;
while (1) {
  my $got = 0;
  while ($got < 16) {
    my $r = sysread(STDIN, $hdr, 16 - $got, $got);
    die "short header (EOF at $got)" unless defined $r && $r > 0;
    $got += $r;
  }
  my ($off, $len, $res) = unpack("Q<L<L<", $hdr);
  last if $off == 0xFFFFFFFFFFFFFFFF;
  my $data = ''; $got = 0;
  while ($got < $len) {
    my $r = sysread(STDIN, $data, $len - $got, $got);
    die "short data at offset $off ($got/$len)" unless defined $r && $r > 0;
    $got += $r;
  }
  sysseek($fh, $off, SEEK_SET) == $off or die "seek $off: $!";
  my $w = 0;
  while ($w < $len) {
    my $n = syswrite($fh, $data, $len - $w, $w);
    die "write at offset $off: $!" unless defined $n && $n > 0;
    $w += $n;
  }
}
close($fh) or die "close: $!";
system("sync");
print "RECEIVER-OK\n";
EOP
perl $LAB/gen.pl $LAB/src.img 2>$LAB/gen.err | tee $LAB/stream.bin | perl $LAB/recv.pl $LAB/dest.img 536870912 2>$LAB/recv.err
echo "pipeline_rc=$?"
echo "--- gen.err"; head -2 $LAB/gen.err
echo "--- recv.err"; head -3 $LAB/recv.err
ls -l $LAB/stream.bin $LAB/src.img $LAB/dest.img 2>&1
echo "src_sha=$(sha256sum $LAB/src.img | cut -d' ' -f1)"
echo "dst_sha=$(sha256sum $LAB/dest.img | cut -d' ' -f1)"
echo "--- decode stream headers"
perl -e 'open my $f,"<:raw",shift or die; read($f,my $h,8); my $t=unpack("Q<",$h); print "total=$t\n"; while(read($f,$h,16)==16){ my ($o,$l,$r)=unpack("Q<L<L<",$h); printf "off=%d len=%d\n",$o,$l; last if $o==0xFFFFFFFFFFFFFFFF; seek($f,$l,1); }' $LAB/stream.bin