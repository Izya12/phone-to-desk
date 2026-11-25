set -x
LAB=/tmp/gm1901-gate1-lab
ls -l $LAB/src.img
perl $LAB/gen.pl $LAB/src.img > $LAB/debug-stream.bin 2>/tmp/gen.err || true
cat /tmp/gen.err
ls -l $LAB/debug-stream.bin
echo "--- first 16 bytes (header1)"
od -An -tx1 -N16 $LAB/debug-stream.bin
echo "--- bytes at 16+1048576 (header2 expected)"
od -An -tx1 -j $((16+1048576)) -N16 $LAB/debug-stream.bin
echo "--- perl unpack header1/header2"
perl -e 'open my $f,"<:raw",shift or die; my $h; read($f,$h,16); my ($o,$l,$r)=unpack("Q<L<L<",$h); print "h1 off=$o len=$l\n"; seek($f,16+1048576,0); read($f,$h,16); ($o,$l,$r)=unpack("Q<L<L<",$h); print "h2 off=$o len=$l\n";' $LAB/debug-stream.bin