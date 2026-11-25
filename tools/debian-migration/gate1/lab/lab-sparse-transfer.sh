#!/bin/bash
# OFFLINE LAB (WSL root only) — verify the sparse-preserving transfer algorithm
# and the destination-filesystem operations proposed for GATE 1.
# Nothing here touches the phone. /tmp in this WSL distro is volatile, so the
# lab workspace is /root/gm1901-gate1-lab and is removed at the end.
set -u
LAB=/root/gm1901-gate1-lab
MNT=$LAB/mnt
MNT2=$LAB/mnt2
BBDIR=/mnt/c/AI/phone-to-desk/artifacts/debian-migration/storage/lab-x86_64

cleanup() {
  mountpoint -q "$MNT" && umount "$MNT" 2>/dev/null
  mountpoint -q "$MNT2" && umount "$MNT2" 2>/dev/null
}
trap cleanup EXIT INT TERM

rm -rf "$LAB"; mkdir -p "$LAB" "$MNT" "$MNT2"
echo "===== GATE-1 LAB: sparse transfer + destination fs ops (offline WSL) ====="
date -u
echo "wsl_kernel=$(uname -r)"
echo "wsl_root_fstype=$(findmnt -no FSTYPE /)  source=$(findmnt -no SOURCE /)"
echo "tmp_fstype=$(findmnt -no FSTYPE /tmp 2>/dev/null || echo unknown)  lab_dir=$LAB (persistent root fs)"
echo

echo "--- 1. destination-like ext4 filesystem (features mirrored from the phone)"
truncate -s 2048M "$LAB/fs.img"
mkfs.ext4 -F -q -L GATE1LAB \
  -O 64bit,metadata_csum,orphan_file,has_journal,extent,sparse_super,flex_bg,dir_index,filetype,ext_attr,resize_inode \
  "$LAB/fs.img"
mount -o loop "$LAB/fs.img" "$MNT" || { echo "MOUNT FAILED"; exit 1; }
echo "mounted=$(findmnt -no OPTIONS "$MNT")"
dumpe2fs -h "$LAB/fs.img" 2>/dev/null | grep -E 'Filesystem features|Block size|Block count'
df -B1 "$MNT" | tail -1
df -i "$MNT" | tail -1
echo

echo "--- 2. source sparse image (512 MiB nominal, sparse data)"
truncate -s 512M "$LAB/src.img"
for off in 0 3 64 128 300 448 500; do
  dd if=/dev/urandom of="$LAB/src.img" bs=1M count=1 seek=$off conv=notrunc status=none
done
printf 'GATE1-TAIL-MARKER' | dd of="$LAB/src.img" bs=1 seek=$((512*1024*1024-17)) conv=notrunc status=none
SRC_SHA=$(sha256sum "$LAB/src.img" | cut -d' ' -f1)
echo "source_sha256=$SRC_SHA"
stat -c 'source_size=%s source_blocks_512=%b' "$LAB/src.img"
echo "source_du=$(du -B1 "$LAB/src.img" | cut -f1)"

cat > "$LAB/gen.pl" <<'EOP'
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
print pack("Q<L<L<", 18446744073709551615, 0, 0);
EOP

cat > "$LAB/recv.pl" <<'EOP'
use strict; use warnings;
use Fcntl qw(:DEFAULT :seek);
my ($dst, $nominal) = @ARGV;
sysopen(my $fh, $dst, O_WRONLY|O_CREAT|O_EXCL, 0600) or die "open $dst: $!";
truncate($fh, $nominal) or die "truncate: $!";
my $hdr; my $got;
# stream header: Q< total_size, must equal the nominal size argument
$got = 0;
while ($got < 8) { my $r = sysread(STDIN, $hdr, 8 - $got, $got); die "short total" unless defined $r && $r > 0; $got += $r; }
my $total = unpack("Q<", $hdr);
die "total $total != nominal $nominal" unless $total == $nominal;
while (1) {
  $got = 0;
  while ($got < 16) {
    my $r = sysread(STDIN, $hdr, 16 - $got, $got);
    die "short header (EOF at $got)" unless defined $r && $r > 0;
    $got += $r;
  }
  my ($off, $len, $res) = unpack("Q<L<L<", $hdr);
  last if $off == 18446744073709551615;
  die "record out of range off=$off len=$len" if $off + $len > $nominal;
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

echo
echo "--- 3. stream transfer (generator -> receiver), sparseness preserved"
perl "$LAB/gen.pl" "$LAB/src.img" | perl "$LAB/recv.pl" "$MNT/debian-root.img.partial" 536870912
RC=$?
echo "transfer_pipeline_rc=$RC"
DST_SHA=$(sha256sum "$MNT/debian-root.img.partial" | cut -d' ' -f1)
echo "dest_sha256=$DST_SHA"
echo "sha_match=$([ "$SRC_SHA" = "$DST_SHA" ] && echo YES || echo NO)"
stat -c 'dest_size=%s dest_blocks_512=%b' "$MNT/debian-root.img.partial"
echo "dest_du=$(du -B1 "$MNT/debian-root.img.partial" | cut -f1)"
cmp -s "$LAB/src.img" "$MNT/debian-root.img.partial" && echo "cmp=identical" || echo "cmp=DIFFER"
echo

echo "--- 4. same-filesystem atomic rename + no-clobber + sync"
INO_BEFORE=$(stat -c %i "$MNT/debian-root.img.partial")
mv -n "$MNT/debian-root.img.partial" "$MNT/debian-root.img"
echo "mv_n_rc=$?"
INO_AFTER=$(stat -c %i "$MNT/debian-root.img")
echo "rename_inode_same=$([ "$INO_BEFORE" = "$INO_AFTER" ] && echo YES || echo NO)"
sync
POST_SHA=$(sha256sum "$MNT/debian-root.img" | cut -d' ' -f1)
echo "post_sync_sha=$POST_SHA"
echo "post_sync_sha_match=$([ "$POST_SHA" = "$SRC_SHA" ] && echo YES || echo NO)"

echo "--- 5. busybox operation semantics (lab binary is 1.36.1; device has 1.38.0)"
mkdir -p "$LAB/bb"
cp "$BBDIR/busybox" "$LAB/bb/busybox"
cp "$BBDIR/ld-musl-x86_64.so.1" "$LAB/bb/ld-musl"
chmod +x "$LAB/bb/busybox" "$LAB/bb/ld-musl"
BB() { "$LAB/bb/ld-musl" "$LAB/bb/busybox" "$@"; }
echo "lab_busybox_version=$("$LAB/bb/ld-musl" "$LAB/bb/busybox" 2>&1 | head -1)"
echo "SHOULD-NOT-OVERWRITE" > "$LAB/bb/other"
BB mv -n "$LAB/bb/other" "$MNT/debian-root.img" 2>&1; echo "busybox_mv_n_rc=$?"
echo "other_still_exists=$([ -e "$LAB/bb/other" ] && echo YES || echo NO)"
echo "final_sha_after_mv_n=$(sha256sum "$MNT/debian-root.img" | cut -d' ' -f1)"
BB truncate -s 4M "$LAB/bb/trunc" 2>&1; stat -c 'busybox_truncate_size=%s' "$LAB/bb/trunc"
BB sync -f "$MNT/debian-root.img" 2>&1; echo "busybox_sync_f_rc=$?"
echo "busybox_sha256sum=$(BB sha256sum "$MNT/debian-root.img" 2>&1 | cut -d' ' -f1)"
echo "busybox_no_conv_sparse=$(BB dd --help 2>&1 | grep -c 'conv=sparse' || true)"
echo

echo "--- 6. fallocate -d fallback (only if a non-sparse copy already happened)"
truncate -s 64M "$LAB/falloc.img"
dd if="$LAB/src.img" of="$LAB/falloc.img" bs=1M count=64 conv=notrunc status=none
F_BEFORE=$(stat -c %b "$LAB/falloc.img")
F_SHA_BEFORE=$(sha256sum "$LAB/falloc.img" | cut -d' ' -f1)
fallocate -d "$LAB/falloc.img"; echo "fallocate_d_rc=$?"
F_AFTER=$(stat -c %b "$LAB/falloc.img")
F_SHA_AFTER=$(sha256sum "$LAB/falloc.img" | cut -d' ' -f1)
echo "falloc_blocks_before=$F_BEFORE falloc_blocks_after=$F_AFTER"
echo "falloc_sha_unchanged=$([ "$F_SHA_BEFORE" = "$F_SHA_AFTER" ] && echo YES || echo NO)"
echo

echo "--- 7. ENOSPC behaviour on a deliberately small ext4 (800 MiB)"
truncate -s 800M "$LAB/small.img"
mkfs.ext4 -F -q "$LAB/small.img"
mount -o loop "$LAB/small.img" "$MNT2" || { echo "MOUNT2 FAILED"; exit 1; }
df -B1 "$MNT2" | tail -1
# 900 MiB of non-zero payload into a 900 MiB nominal file on an ~740 MiB free fs
dd if=/dev/urandom of="$LAB/big_src.img" bs=1M count=900 status=none
perl "$LAB/gen.pl" "$LAB/big_src.img" | perl "$LAB/recv.pl" "$MNT2/enospc.img.partial" 943718400 2> "$LAB/enospc.err"
ENOSPC_RC=$?
echo "enospc_transfer_rc=$ENOSPC_RC (non-zero expected)"
grep -E 'No space left|write at offset' "$LAB/enospc.err" | tail -1
echo "enospc_partial_exists=$([ -e "$MNT2/enospc.img.partial" ] && echo YES || echo NO)"
echo "enospc_final_absent=$([ -e "$MNT2/enospc.img" ] && echo NO || echo YES)"
df -B1 "$MNT2" | tail -1
rm -f "$MNT2/enospc.img.partial"
echo "after_cleanup_final_absent=$([ -e "$MNT2/enospc.img" ] && echo NO || echo YES)"
df -B1 "$MNT2" | tail -1
echo

echo "--- 8. interrupted-transfer behaviour (truncated stream)"
perl "$LAB/gen.pl" "$LAB/src.img" > "$LAB/stream.bin"
head -c 1500000 "$LAB/stream.bin" | perl "$LAB/recv.pl" "$MNT/interrupted.img.partial" 536870912 2> "$LAB/intr.err"
INTR_RC=$?
echo "interrupted_transfer_rc=$INTR_RC (non-zero expected)"
tail -1 "$LAB/intr.err"
echo "interrupted_partial_exists=$([ -e "$MNT/interrupted.img.partial" ] && echo YES || echo NO)"
echo "interrupted_final_absent=$([ -e "$MNT/interrupted.img" ] && echo NO || echo YES)"
rm -f "$MNT/interrupted.img.partial"
echo "after_cleanup_partial_absent=$([ -e "$MNT/interrupted.img.partial" ] && echo NO || echo YES)"
echo "existing_step4_final_still_intact=$([ -e "$MNT/debian-root.img" ] && echo YES || echo NO)"

echo
echo "--- 9. final resource state"
umount "$MNT2"; umount "$MNT"
echo "mnt_unmounted=$(mountpoint -q "$MNT" && echo NO || echo YES)"
echo "mnt2_unmounted=$(mountpoint -q "$MNT2" && echo NO || echo YES)"
losetup -a 2>/dev/null | grep -E 'gate1-lab|fs\.img|small\.img' || echo "no_lab_loops_left"
echo "===== LAB END ====="
rm -rf "$LAB"
