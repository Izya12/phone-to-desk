perl -V:ivsize -V:ptrsize -V:version
perl -e 'my $h=pack("Q<L<L<", 1048576, 1048576, 0); print length($h),"\n"; my ($o,$l,$r)=unpack("Q<L<L<",$h); print "off=$o len=$l res=$r\n";'
perl -e 'print pack("Q<", 536870912)' > /tmp/t1.bin; od -An -tx1 /tmp/t1.bin
perl -e 'my $x=0xFFFFFFFFFFFFFFFF; print "$x\n"; my $p=pack("Q<",$x); print length($p),"\n"; print unpack("H*",$p),"\n";'