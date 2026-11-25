#!/bin/bash
# =============================================================================
# wsl-setup.sh — prepare the disposable WSL2 Debian 13 guest for the Gate-0 lab.
#
# Runs IN the guest as root:
#   wsl -d Debian -- bash /mnt/c/AI/phone-to-desk/tools/debian-migration/storage/wsl-setup.sh
#
# What it does:
#   1. copies the harness + frozen artifacts from the 9p mount (/mnt/c/...) into
#      the guest's native ext4 at /opt/gm1901-lab (never runs the lab off 9p);
#   2. verifies the frozen artifacts' SHA-256 in the guest (and records the
#      baseline for the after-run comparison);
#   3. builds an x86_64 lab root (the guest cannot execute the shipped aarch64
#      ramdisk): static-ish busybox + musl loader taken from the local amd64
#      alpine image, plus the guest's util-linux binaries copied with their
#      shared libraries. The FROZEN WRAPPER SCRIPT itself is executed unmodified;
#      only the interpreter/userland around it is the x86_64 equivalent;
#   4. records isolation-readiness evidence: loop attach/detach verification,
#      backing-file identity, namespace teardown, no leaked mounts;
#   5. runs a quick control-path check (wrapper must exec the original /init).
# =============================================================================
set -u
SRC=/mnt/c/AI/phone-to-desk
LAB=/opt/gm1901-lab
ROOT=$LAB/root
ART=$LAB/artifacts
EV=$LAB/evidence
rc=0
ok()   { printf 'PASS  %s\n' "$*"; }
bad()  { printf 'FAIL  %s\n' "$*"; rc=1; }
info() { printf '      %s\n' "$*"; }

echo "=== 0. guest identity ==="
id -u | grep -qx 0 && ok "running as root" || bad "not root"
uname -srm
findmnt -no FSTYPE,SOURCE,AVAIL / | sed 's/^/      root: /'

echo
echo "=== 1. copy harness + artifacts to native ext4 ($LAB) ==="
rm -rf "$LAB"
mkdir -p "$LAB" "$ART" "$EV" "$ROOT"
cp -a "$SRC/tools/debian-migration/storage/initramfs/init.debian" "$LAB/init.debian.frozen"
cp -a "$SRC/tools/debian-migration/storage/lib-ownership.sh" "$LAB/lib-ownership.sh"
cp -a "$SRC/tools/debian-migration/storage/smoke-abc.sh" "$LAB/smoke-abc-docker.sh.orig" 2>/dev/null || true
cp -a "$SRC/artifacts/debian-migration/storage/initramfs-debian.cpio" "$ART/"
cp -a "$SRC/artifacts/debian-migration/storage/initramfs-debian.cpio.zst" "$ART/"
cp -a "$SRC/build/debian-rootfs/boot-debian-test.img" "$ART/"
cp -a "$SRC/artifacts/debian-migration/storage/lab-x86_64/busybox" "$ART/busybox-x86_64"
cp -a "$SRC/artifacts/debian-migration/storage/lab-x86_64/ld-musl-x86_64.so.1" "$ART/"
chmod 0444 "$ART"/* "$LAB/init.debian.frozen"
ls -l "$ART" | sed 's/^/      /'

echo
echo "=== 2. frozen artifact SHA-256 in the guest ==="
cat > "$EV/artifact-sha-before.txt" <<'HASHES'
9062023e3698b50fc24460bcab0036890a3f7fbbf49fe2f0f663f901df28a49a  ART/boot-debian-test.img
9e946b2bb3f8276ea9dfa1008b504594b9e3ade37342350b861301461c02a5fe  LAB/init.debian.frozen
c84556b949780afac296701f258237049575a7b501c902de680c829699926c66  ART/initramfs-debian.cpio
dcaa9f492544fdc071cdc2d592df985446160b4f73b98075e9ab395fbbe644d3  ART/initramfs-debian.cpio.zst
HASHES
while read -r want path; do
	real="${path/ART/$ART}"; real="${real/LAB/$LAB}"
	got=$(sha256sum "$real" | cut -d' ' -f1)
	[ "$got" = "$want" ] && ok "sha256 $path" || bad "sha256 $path expected $want got $got"
done < "$EV/artifact-sha-before.txt"
info "sizes: boot=$(stat -c %s "$ART/boot-debian-test.img") wrapper=$(stat -c %s "$LAB/init.debian.frozen") cpio=$(stat -c %s "$ART/initramfs-debian.cpio")"

echo
echo "=== 3. build the x86_64 lab root ==="
mkdir -p "$ROOT"/{bin,sbin,lib,lib64,usr/bin,usr/sbin,usr/lib,etc,dev,proc,sys,run,tmp,outer,newroot,var/lib/debian}
cp "$ART/busybox-x86_64" "$ROOT/bin/busybox"; chmod 755 "$ROOT/bin/busybox"
mkdir -p "$ROOT/lib"; cp "$ART/ld-musl-x86_64.so.1" "$ROOT/lib/ld-musl-x86_64.so.1"; chmod 755 "$ROOT/lib/ld-musl-x86_64.so.1"
true  # (the loader file is copied above; do NOT symlink it to itself)
chroot "$ROOT" /bin/busybox echo "busybox-in-chroot-OK" || bad "busybox does not run in the lab root"

copy_guest_bin() {  # $1 = guest path, $2 = path inside the lab root
	local src="$1" dst="$ROOT$2" lib
	[ -x "$src" ] || { bad "missing $src"; return 1; }
	mkdir -p "$(dirname "$dst")"; cp "$src" "$dst"; chmod 755 "$dst"
	while read -r lib; do
		case "$lib" in
			/*) mkdir -p "$ROOT$(dirname "$lib")"; [ -e "$ROOT$lib" ] || cp "$lib" "$ROOT$lib" ;;
		esac
	done < <(ldd "$src" 2>/dev/null | awk '{for(i=1;i<=NF;i++) if ($i ~ /^\//) print $i}')
}
for b in losetup blkid switch_root mount umount findmnt partx blockdev; do
	for p in /usr/sbin/$b /usr/bin/$b /sbin/$b /bin/$b; do
		[ -x "$p" ] && { copy_guest_bin "$p" "/usr/bin/$b" && info "lab root: /usr/bin/$b (from $p)"; break; }
	done
done
# wrapper expects these paths verbatim (mirroring the proven ramdisk layout)
chroot "$ROOT" /bin/busybox --install -s || bad "busybox --install -s failed"
chroot "$ROOT" /usr/bin/losetup --version >/dev/null 2>&1 && ok "util-linux losetup runs in the lab root" \
	|| bad "util-linux losetup does NOT run in the lab root"
chroot "$ROOT" /usr/bin/blkid -o value -s UUID /dev/null >/dev/null 2>&1; info "blkid chroot rc=$? (expected non-zero: no device)"
chroot "$ROOT" /usr/bin/switch_root --help >/dev/null 2>&1; info "switch_root chroot rc=$? (usage exit is fine)"

echo
echo "=== 4. isolation readiness ==="
truncate -s 16M "$LAB/probe.img"
dev=$(losetup -f)
losetup -P --direct-io=on "$dev" "$LAB/probe.img" || bad "attach failed"
info "attached $dev"
[ -n "$(cat /sys/block/"$(basename "$dev")"/loop/backing_file)" ] && ok "backing_file populated" || bad "backing_file empty"
sync; losetup -d "$dev"; sleep 0.3
[ -z "$(cat /sys/block/"$(basename "$dev")"/loop/backing_file 2>/dev/null)" ] \
	&& ok "verified detach: backing_file empty" || bad "detach NOT verified"
[ "$(losetup -a | wc -l)" = "0" ] && ok "no loop devices left attached" || bad "loop leftovers"
rm -f "$LAB/probe.img"
# namespace teardown + PID 1 + real switch_root
mkdir -p "$LAB/nstest"/{dev,proc,sys,run}
unshare -pfm --mount-proc bash -c '
  mount -t tmpfs tmpfs /tmp
  echo "namespace-pid=$$"
  mount -t proc proc /proc 2>/dev/null || true
  grep -q " /proc " /proc/mounts && echo "proc-mounted=yes"
' > "$EV/ns.txt" 2>&1
grep -q "namespace-pid=1" "$EV/ns.txt" && ok "unshare -pfm gives PID 1" || bad "namespace PID is not 1"
grep -q "proc-mounted=yes" "$EV/ns.txt" && ok "proc mount inside namespace" || bad "proc mount failed"
[ "$(losetup -a | wc -l)" = "0" ] && ok "namespace teardown left no loop" || bad "namespace leaked a loop"
mount | grep -q "gm1901-lab" && bad "leaked lab mount" || ok "no leaked lab mounts"

echo
echo "=== 5. quick control-path check of the frozen wrapper in the lab root ==="
cp "$LAB/init.debian.frozen" "$ROOT/init.debian"; chmod 755 "$ROOT/init.debian"
cat > "$ROOT/init" <<'EOF'
#!/bin/busybox ash
echo "ORIGINAL-INIT-REACHED (lab stand-in)"
if grep -q " /proc " /proc/mounts 2>/dev/null; then echo "PROC-WAS-LEFT-MOUNTED=yes"; else echo "PROC-WAS-LEFT-MOUNTED=no"; fi
exit 0
EOF
chmod 755 "$ROOT/init"
rm -rf "$LAB/tmpns"; mkdir -p "$LAB/tmpns"
chroot "$ROOT" /bin/busybox true
env DEBIAN_CMDLINE="quiet splash pmos_boot_uuid=x pmos_root_uuid=y" timeout -k 5 20 \
unshare -pfm sh -c "
	mount -t tmpfs -o size=64m tmpfs '$LAB/tmpns'
	cp -a '$ROOT/.' '$LAB/tmpns/'
	mount -t devtmpfs dev '$LAB/tmpns/dev' 2>/dev/null || mount --bind /dev '$LAB/tmpns/dev'
	exec chroot '$LAB/tmpns' /init.debian
" > "$EV/control-check.log" 2>&1
grep -q "ORIGINAL-INIT-REACHED" "$EV/control-check.log" && ok "control path: original /init executed" \
	|| bad "control path did not reach the original /init"
grep -q "PROC-WAS-LEFT-MOUNTED=no" "$EV/control-check.log" && ok "control path: /proc restored" \
	|| bad "control path left /proc mounted"
umount "$LAB/tmpns" 2>/dev/null || true
sed 's/^/      /' "$EV/control-check.log" | head -8

echo
if [ "$rc" = 0 ]; then
	echo "=== SETUP: ALL PASS ==="
else
	echo "=== SETUP: FAILURES ABOVE ==="
fi
echo "lab=$LAB evidence=$EV"
exit "$rc"
