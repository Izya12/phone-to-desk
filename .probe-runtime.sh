#!/bin/bash
set -u
T=/opt/validator-independent/probe
mkdir -p "$T"
echo "== loop attach =="
truncate -s 8M "$T/u.img"
printf 'label: gpt\nstart=2048, size=4096, type=L\nstart=8192, type=L\n' | sfdisk "$T/u.img" >/dev/null 2>&1
L=$(losetup -f --show -P "$T/u.img") && echo "loop=$L"
sleep 1
ls -l /dev/loop*p* 2>/dev/null | head -4
[ -b "${L}p1" ] && echo "part node present" || { echo "part node missing, mknod"; for p in p1 p2; do sys=/sys/class/block/$(basename $L)/$(basename $L)$p/dev; [ -e "$sys" ] && { d=$(cat "$sys"); mknod "$L$p" b ${d%:*} ${d#*:}; }; done; ls -l "$L"p* 2>/dev/null; }
mkfs.ext4 -q -F "${L}p2" && echo "mkfs p2 OK"
echo "== tmpfs runroot =="
mkdir -p "$T/rr"; mount -t tmpfs -o size=64m tmpfs "$T/rr" && echo "tmpfs mounted"
echo "== unshare+chroot =="
cat > "$T/rr/init" <<'EOF'
#!/bin/busybox ash
echo "CHROOT-OK args=$*"
exit 0
EOF
chmod 755 "$T/rr/init"
cp -a /opt/gm1901-lab/root/. "$T/rr/" 2>/dev/null
cat > "$T/rr/init" <<'EOF'
#!/bin/busybox ash
echo "CHROOT-OK pid=$$"
exit 0
EOF
chmod 755 "$T/rr/init"
unshare -pfm sh -c "mount -t devtmpfs dev '$T/rr/dev' 2>/dev/null || mount --bind /dev '$T/rr/dev'; exec chroot '$T/rr' /init" 2>&1; echo "unshare rc=$?"
echo "== cleanup =="
umount "$T/rr" 2>/dev/null
losetup -d "$L" 2>/dev/null
losetup -a | sed -n '1,5p'
rm -rf "$T"
