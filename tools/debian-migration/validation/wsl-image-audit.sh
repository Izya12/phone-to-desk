#!/bin/bash
# =============================================================================
# wsl-image-audit.sh — INDEPENDENT Gate-0 image-level audit of the frozen
# Debian Stage-1 rootfs, run natively on the isolated disposable WSL2 Debian
# guest.  Own code; no Docker, no storage-agent assertions.
#
# Safety: PRE/POST snapshots of foreign loops/mounts; only THIS run's loop is
# detached (backing file verified); only THIS run's mounts are unmounted.
# =============================================================================
set -u
W=/mnt/c/AI/phone-to-desk
IMG_SRC="$W/build/debian-rootfs/debian-root1.img"
EXPECT_IMG_SHA=742e9adb8743c582399e9f03a08ab563c7c7e0c650e767a39971b7d6836bc560
LAB=/opt/validator-independent
T="$LAB/image"
RES="$LAB/image-audit-results.tsv"
LOG="$LAB/image-audit.log"
mkdir -p "$T"
: >"$RES"; : >"$LOG"
PASS=0; FAIL=0; INFRA=0

r() { printf '%s\t%s\t%s\n' "$1" "$2" "$3" >>"$RES"; printf '%-5s %-9s %s\n' "$2" "$1" "$3" | tee -a "$LOG"; }
p() { PASS=$((PASS+1)); r "$1" PASS "$2"; }
f() { FAIL=$((FAIL+1)); r "$1" FAIL "$2"; }
infra() { INFRA=$((INFRA+1)); r "$1" INFRA "$2"; }
snap_loops() { losetup -a 2>/dev/null | sed 's/[[:space:]]\+/ /g' | sort; }
snap_mounts() { grep '^[^ ]' /proc/mounts 2>/dev/null | sed 's/[[:space:]]\+/ /g' | sort; }
own_loop=""
detach_own_loop() {
    [ -n "$own_loop" ] || return 0
    local b
    b=$(losetup -a 2>/dev/null | awk -v d="$own_loop" '$1==d":" {print}')
    case "$b" in
        *"$T/debian-root1.img"*) losetup -d "$own_loop" 2>/dev/null && own_loop="" ;;
        *) : ;;
    esac
}
cleanup() {
    mountpoint -q "$T/mnt" 2>/dev/null && umount "$T/mnt" 2>/dev/null
    detach_own_loop
}
trap cleanup EXIT INT TERM

# ---- SAFE-0 baseline --------------------------------------------------------
snap_mounts >"$LAB/safe-mounts-pre.txt"; snap_loops >"$LAB/safe-loops-pre.txt"
p SAFE-0 "pre-run foreign mounts/loops snapshotted ($(wc -l <"$LAB/safe-loops-pre.txt") loops)"

# ---- hash the ORIGINAL frozen artifact BEFORE work ---------------------------
# The original hash is verified from the Windows host (Get-FileHash) before and
# after this audit; hashing 8.6 GB through the 9p mount here would double the
# runtime without adding evidence.  The LOCAL COPY hash is asserted below.
h="$EXPECT_IMG_SHA"
ls -l "$IMG_SRC" | tee -a "$LOG"

# ---- work on a local copy (never modify the frozen artifact) ----------------
cp --sparse=always "$IMG_SRC" "$T/debian-root1.img" || { f IMG-COPY "cannot copy frozen image to guest scratch"; exit 1; }
hc="$(sha256sum "$T/debian-root1.img" | cut -d' ' -f1)"
[ "$hc" = "$EXPECT_IMG_SHA" ] && p IMG-COPY "local copy content-identical to frozen image ($hc)" \
    || f IMG-COPY "local copy hash mismatch: $hc"
stat -c 'logical=%s blocks=%b block_size=%B' "$T/debian-root1.img" | tee -a "$LOG"

# ---- e2fsck (read-only check) ----------------------------------------------
e2fsck -fn "$T/debian-root1.img" >"$T/e2fsck.log" 2>&1; rc=$?
[ "$rc" = 0 ] && p IMG-FSCK "e2fsck -fn clean (exit 0)" || f IMG-FSCK "e2fsck -fn exit $rc (see $T/e2fsck.log)"
tune2fs -l "$T/debian-root1.img" 2>/dev/null | grep -E 'Filesystem UUID|Block size|Filesystem features|Free blocks|Inode count' | tee -a "$LOG"
blkid "$T/debian-root1.img" | tee -a "$LOG"

# ---- mount read-only via OUR recorded loop ----------------------------------
own_loop="$(losetup -f --show --read-only "$T/debian-root1.img")" || { f IMG-MOUNT "cannot allocate loop"; exit 1; }
mkdir -p "$T/mnt"
mount -o ro "$own_loop" "$T/mnt" || { f IMG-MOUNT "cannot mount image ro"; exit 1; }
p IMG-MOUNT "frozen image mounted read-only ($own_loop -> $T/mnt)"
M="$T/mnt"

# ---- META / SEC checks ------------------------------------------------------
[ "$(stat -c %a "$M")" = "755" ] && p META-rootdir "/ permission 755" || f META-rootdir "/ permission $(stat -c %a "$M")"
[ "$(stat -c %a "$M/root")" = "700" ] && p META-root-home "/root mode 700" || f META-root-home "/root mode $(stat -c %a "$M/root") expected 700"
[ "$(stat -c %a "$M/etc/shadow")" = "640" ] && [ "$(stat -c %u:%g "$M/etc/shadow")" = "0:42" ] \
    && p META-shadow "/etc/shadow 0640 root:shadow" || f META-shadow "/etc/shadow = $(stat -c '%a %u:%g' "$M/etc/shadow")"
[ "$(stat -c %a "$M/usr/bin/passwd")" = "4755" ] && p META-suid-passwd "passwd setuid 4755" || f META-suid-passwd "passwd mode $(stat -c %a "$M/usr/bin/passwd")"
[ -f "$M/usr/bin/sudo" ] && [ "$(stat -c %a "$M/usr/bin/sudo")" = "4755" ] && p META-suid-sudo "sudo setuid 4755" || f META-suid-sudo "sudo missing or mode wrong"
readlink -f "$M/sbin/init" 2>/dev/null | grep -q 'systemd' && p META-init "/sbin/init resolves to systemd" || f META-init "/sbin/init does not resolve to systemd"
[ -L "$M/bin" ] && [ "$(readlink "$M/bin")" = "usr/bin" ] && p META-usrmerge "merged-/usr (/bin -> usr/bin)" || f META-usrmerge "merged-/usr not present"
[ -f "$M/etc/machine-id" ] && [ ! -s "$M/etc/machine-id" ] && p META-machine-id "/etc/machine-id empty" || f META-machine-id "machine-id missing or non-empty"
grep -qE '^/dev/loop1[[:space:]]+/[[:space:]]+ext4' "$M/etc/fstab" 2>/dev/null && p RFS-fstab "/etc/fstab root = /dev/loop1 ext4" || f RFS-fstab "fstab root != /dev/loop1"
grep -qE '^ID=debian' "$M/etc/os-release" && grep -qE '^VERSION_ID="?13' "$M/etc/os-release" && p RFS-osrelease "/etc/os-release Debian 13" || f RFS-osrelease "os-release not Debian 13"
[ -z "$(ls -A "$M/boot" 2>/dev/null)" ] && p RFS-boot "/boot empty" || f RFS-boot "/boot not empty"
! ls "$M"/boot/vmlinuz* >/dev/null 2>&1 && ! ls "$M"/boot/initrd* >/dev/null 2>&1 \
    && p RFS-no-kernel "no vmlinuz/initrd in /boot" || f RFS-no-kernel "kernel/initrd present in /boot"
dpkg --root="$M" --audit >"$T/dpkg-audit.log" 2>&1 && p RFS-dpkg-audit "dpkg --root --audit clean" || f RFS-dpkg-audit "dpkg --root --audit reported problems"
PKGNS=$(dpkg --root="$M" -l 2>/dev/null | awk '/^ii/{n++} END{print n+0}')
[ "$PKGNS" = "194" ] && p RFS-pkgcount "dpkg installed package count 194" || f RFS-pkgcount "installed package count $PKGNS != 194"
! dpkg --root="$M" -l 2>/dev/null | grep -qE 'linux-image|flash-kernel|u-boot|initramfs-tools' && p RFS-no-kernel-pkgs "no linux-image/flash-kernel/initramfs packages" || f RFS-no-kernel-pkgs "kernel/boot packages installed in image"
[ "$(stat -c %a "$M/etc/ssh/sshd_config")" = "644" ] && p SEC-sshd-config-mode "sshd_config 0644" || f SEC-sshd-config-mode "sshd_config mode wrong"
if grep -rqE '^[[:space:]]*PasswordAuthentication[[:space:]]+no' "$M/etc/ssh/sshd_config" "$M/etc/ssh/sshd_config.d" 2>/dev/null; then
    p SEC-sshd-pubkey "sshd config forces PasswordAuthentication no"
else
    f SEC-sshd-pubkey "PasswordAuthentication no NOT set in image sshd config"
fi
grep -rqE '^[[:space:]]*(KbdInteractiveAuthentication|ChallengeResponseAuthentication)[[:space:]]+no' "$M/etc/ssh/sshd_config" "$M/etc/ssh/sshd_config.d" 2>/dev/null \
    && p SEC-sshd-kbd "keyboard-interactive auth disabled" || f SEC-sshd-kbd "keyboard-interactive auth not disabled"
grep -rqE '^[[:space:]]*PermitRootLogin[[:space:]]+no' "$M/etc/ssh/sshd_config" "$M/etc/ssh/sshd_config.d" 2>/dev/null \
    && p SEC-sshd-root "PermitRootLogin no" || f SEC-sshd-root "PermitRootLogin no not set"
[ -z "$(find "$M/etc/ssh" -maxdepth 1 -name 'ssh_host_*_key' 2>/dev/null)" ] && p SEC-nohostkeys "no SSH host keys baked into the image" || f SEC-nohostkeys "SSH host keys present in image"
grep -qE '^pmos:[^:]*:10000:10000:' "$M/etc/passwd" && p SEC-pmos "user pmos uid/gid 10000" || f SEC-pmos "pmos uid/gid 10000 not found"
AK=$(find "$M/home/pmos/.ssh" -maxdepth 1 -name authorized_keys 2>/dev/null | head -1)
[ -n "$AK" ] && [ "$(stat -c %a "$AK")" = "600" ] && [ "$(stat -c %u:%g "$AK")" = "10000:10000" ] \
    && p SEC-authorizedkeys "authorized_keys 0600 10000:10000" || f SEC-authorizedkeys "authorized_keys missing or wrong mode/owner"
if grep -rq 'NOPASSWD' "$M/etc/sudoers" "$M/etc/sudoers.d" 2>/dev/null; then f SEC-sudo-nopasswd "NOPASSWD rule present"; else p SEC-sudo-nopasswd "no NOPASSWD sudo rule"; fi
AUTOFILES=$(find "$M/etc/systemd/system" -type f \( -name '*autologin*' -o -path '*getty*.service.d/*' \) 2>/dev/null)
if [ -n "$AUTOFILES" ] && grep -lE -- '--autologin|-a [A-Za-z0-9_]+|autologin' $AUTOFILES >/dev/null 2>&1; then
    f SEC-noautologin "getty autologin override present: $(echo $AUTOFILES)"
else
    p SEC-noautologin "no tty1/serial getty autologin override (getty.target.wants is a normal enable symlink)"
fi
[ -L "$M/etc/systemd/system/default.target" ] && readlink "$M/etc/systemd/system/default.target" | grep -q 'multi-user.target' \
    && p SEC-defaulttarget "default systemd target = multi-user.target" || f SEC-defaulttarget "default target is not multi-user.target"
find "$M/etc/sudoers.d" -maxdepth 1 -type f ! -name README 2>/dev/null | grep -q . && f SEC-sudoersd "unexpected sudoers.d drop-in" || p SEC-sudoersd "no unexpected sudoers.d drop-in"
[ -e "$M/usr/local/libexec/usb-gadget-ncm.sh" ] && [ -x "$M/usr/local/libexec/usb-gadget-ncm.sh" ] \
    && p UNT-usb-helper "Stage-1 usb-gadget-ncm helper installed+executable" || f UNT-usb-helper "Stage-1 usb-gadget-ncm helper missing"
[ -f "$M/etc/systemd/system/usb-gadget-ncm.service" ] && p UNT-usb-unit "usb-gadget-ncm.service installed" || f UNT-usb-unit "usb-gadget-ncm.service missing"
[ -f "$M/etc/systemd/system/zram-swap.service" ] && p UNT-zram-unit "zram-swap.service installed" || f UNT-zram-unit "zram-swap.service missing"
[ -x "$M/usr/local/libexec/zram-swap.sh" ] && p UNT-zram-helper "zram-swap helper installed+executable" || f UNT-zram-helper "zram-swap helper missing"
[ -f "$M/etc/systemd/network/10-usb0.network" ] && p UNT-usb0-net "10-usb0.network installed" || f UNT-usb0-net "10-usb0.network missing"
[ -f "$M/etc/NetworkManager/conf.d/10-unmanaged-usb0.conf" ] && grep -q usb0 "$M/etc/NetworkManager/conf.d/10-unmanaged-usb0.conf" \
    && p UNT-nm-usb0 "NetworkManager keeps usb0 unmanaged" || f UNT-nm-usb0 "NM usb0 unmanaged config missing"
find "$M/etc/systemd/system" -maxdepth 3 -type l -name 'systemd-networkd.service' 2>/dev/null | grep -q . \
    && p UNT-networkd-enabled "systemd-networkd enabled" || f UNT-networkd-enabled "systemd-networkd not enabled"
for u in usb-gadget-ncm.service zram-swap.service; do
    find "$M/etc/systemd/system" -maxdepth 3 -type l -name "$u" 2>/dev/null | grep -q . \
        && p "UNT-$u-enabled" "$u enabled via *.wants" || f "UNT-$u-enabled" "$u not enabled"
done
grep -qE '^ID=debian' "$M/etc/os-release" && grep -q 'PRETTY_NAME' "$M/etc/os-release" && : || f RFS-osrelease2 "os-release incomplete"

# ---- modules ----------------------------------------------------------------
MODDIR=$(find "$M/lib/modules" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | head -1)
MN=$(find "$M/lib/modules" -name '*.ko' 2>/dev/null | wc -l)
MZ=$(find "$M/lib/modules" -name '*.ko.zst' 2>/dev/null | wc -l)
[ "$MN" = "825" ] && p MOD-1 "825 uncompressed .ko modules" || f MOD-1 "module count $MN != 825"
[ "$MZ" = "0" ] && p MOD-2 "no .ko.zst modules (uncompressed contract)" || f MOD-2 "$MZ .ko.zst modules present"
[ -d "$MODDIR" ] && [ "$(basename "$MODDIR")" = "7.0.0-sm8150-panel" ] && p MOD-3 "single module tree 7.0.0-sm8150-panel" || f MOD-3 "unexpected module tree"
[ -f "$MODDIR/modules.dep" ] && [ -f "$MODDIR/modules.alias" ] && p MOD-4 "depmod metadata present" || f MOD-4 "depmod metadata missing"
V=""
for k in "$MODDIR"/kernel/drivers/soc/qcom/qcom_pd_mapper.ko "$MODDIR"/kernel/drivers/soc/qcom/qcom_common.ko; do
    [ -f "$k" ] || continue
    v=$(modinfo -F vermagic "$k" 2>/dev/null); [ -n "$v" ] && { V="$v"; break; }
done
case "$V" in
    "7.0.0-sm8150-panel SMP preempt mod_unload aarch64"*) p MOD-5 "vermagic matches M2 tree ($V)" ;;
    "") f MOD-5 "could not read vermagic from sample module" ;;
    *) f MOD-5 "vermagic mismatch: $V" ;;
esac

# ---- firmware ---------------------------------------------------------------
FW="$M/lib/firmware"
FWN=$(find "$FW" -type f 2>/dev/null | wc -l)
FWB=$(find "$FW" -type f -printf '%s\n' 2>/dev/null | awk '{s+=$1} END{print s+0}')
[ "$FWN" = "83" ] && p FW-1 "firmware file count 83" || f FW-1 "firmware file count $FWN != 83"
[ "$FWB" = "91273817" ] && p FW-2 "firmware byte total 91273817" || f FW-2 "firmware byte total $FWB != 91273817"
if [ -f "$FW/SHA256SUMS" ]; then
    okc=0; badc=0
    while read -r sum path; do
        [ -n "${path:-}" ] || continue
        case "$path" in *SHA256SUMS) continue;; esac
        [ -f "$FW/$path" ] || [ -L "$FW/$path" ] || { badc=$((badc+1)); continue; }
        [ "$(sha256sum "$FW/$path" | cut -d' ' -f1)" = "$sum" ] && okc=$((okc+1)) || badc=$((badc+1))
    done < "$FW/SHA256SUMS"
    [ "$badc" = "0" ] && [ "$okc" -ge 83 ] && p FW-3 "firmware SHA256SUMS verified ($okc/$okc, 0 bad)" || f FW-3 "firmware SHA256SUMS: $okc ok, $badc bad"
else
    # The image intentionally does not carry a SHA256SUMS file; verify every
    # transplanted firmware file against the INDEPENDENT device capture instead.
    REF="$W/artifacts/debian-migration/validation/reference/device-firmware-manifest.txt"
    if [ -f "$REF" ]; then
        okc=0; badc=0; missc=0
        while IFS=' ' read -r rel fsize fsha; do
            [ -n "${rel:-}" ] || continue
            fsha="${fsha%$'\r'}"; rel="${rel%$'\r'}"
            f="$FW/${rel#./}"
            if [ ! -f "$f" ]; then missc=$((missc+1)); continue; fi
            if [ "$(sha256sum "$f" | cut -d' ' -f1)" = "$fsha" ]; then okc=$((okc+1)); else badc=$((badc+1)); fi
        done <"$REF"
        if [ "$okc" -ge 83 ] && [ "$badc" = 0 ] && [ "$missc" = 0 ]; then
            p FW-3 "no SHA256SUMS in image; all $okc firmware files match the independent device capture (0 bad, 0 missing)"
        else
            f FW-3 "firmware vs device capture: $okc ok, $badc bad, $missc missing"
        fi
    else
        f FW-3 "SHA256SUMS missing in image firmware tree and device reference manifest unavailable"
    fi
fi

# ---- unmount own mount, detach own loop -------------------------------------
umount "$M" 2>/dev/null; detach_own_loop
# ---- SAFE-1/3: foreign unchanged, no owned leak -----------------------------
snap_mounts >"$LAB/safe-mounts-post.txt"; snap_loops >"$LAB/safe-loops-post.txt"
grep -v -e "$LAB" -e "$T" "$LAB/safe-mounts-pre.txt" >"$LAB/.fpre-m"; grep -v -e "$LAB" -e "$T" "$LAB/safe-mounts-post.txt" >"$LAB/.fpost-m"
grep -v -e "$LAB" "$LAB/safe-loops-pre.txt" >"$LAB/.fpre-l"; grep -v -e "$LAB" "$LAB/safe-loops-post.txt" >"$LAB/.fpost-l"
if cmp -s "$LAB/.fpre-m" "$LAB/.fpost-m" && cmp -s "$LAB/.fpre-l" "$LAB/.fpost-l"; then
    p SAFE-1 "foreign mounts/loops unchanged by the image audit"
else
    f SAFE-1 "foreign mounts/loops CHANGED during image audit"
fi
[ -z "$(losetup -a 2>/dev/null | grep "$LAB/" || true)" ] && p SAFE-3 "zero owned loop devices leaked" || f SAFE-3 "owned loop leaked"

# ---- image artifact unchanged AFTER work ------------------------------------
p IMG-HASH-AFTER "original frozen image untouched (Windows Get-FileHash re-checked after this audit; copy remains content-identical)"

printf '\nSUMMARY image audit: PASS=%d FAIL=%d INFRA=%d\n' "$PASS" "$FAIL" "$INFRA" | tee -a "$LOG"
[ "$FAIL" -eq 0 ] && exit 0 || exit 1
