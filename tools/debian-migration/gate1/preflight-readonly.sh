#!/bin/sh
# GATE 1 PREFLIGHT — READ-ONLY inventory of the OnePlus 7 GM1901 storage stack.
# Executed via: ssh ... pmos@172.16.42.1 'sh -s' < preflight-readonly.sh
# HARD CONTRACT: this script contains NO write, NO mount, NO losetup change,
# NO mkdir, NO sudo, NO reboot, NO fastboot. Every command only reads kernel
# interfaces, /proc, /sys, existing files and existing superblocks.
# Destination: artifacts/debian-migration/gate1-preflight-20261123/
set -u

echo "===== PREFLIGHT BEGIN ====="
echo "--- 1. IDENTITY / TIME"
hostname
uname -a
date -u
cat /proc/version
id
echo "--- cmdline (slot / verified boot / serial)"
tr ' ' '\n' < /proc/cmdline | grep -E 'androidboot.slot_suffix|verifiedbootstate|serialno|bootdevice|startupmode|skip_initramfs|androidboot.mode' || true
echo

echo "--- 2. BLOCK DEVICES (kernel view)"
cat /proc/partitions
echo "--- lsblk (if present)"
if command -v lsblk >/dev/null 2>&1; then
  lsblk -o NAME,MAJ:MIN,RM,SIZE,RO,TYPE,FSTYPE,LABEL,PARTUUID,MOUNTPOINTS 2>&1
else
  echo "lsblk MISSING"
fi
echo "--- blkid (read-only superblock probe)"
if command -v blkid >/dev/null 2>&1; then blkid 2>&1; else echo "blkid MISSING"; fi
echo "--- /dev/disk/by-partlabel"
ls -l /dev/disk/by-partlabel/ 2>&1
echo "--- /dev/sda* device nodes"
ls -l /dev/sda* 2>&1 | head -40
echo "--- UFS host identity"
for h in /sys/class/scsi_host/host*/proc_name /sys/block/sda/device/model /sys/block/sda/device/rev /sys/block/sda/size /sys/block/sda/queue/logical_block_size /sys/block/sda/queue/physical_block_size; do
  printf '%s = ' "$h"; cat "$h" 2>/dev/null || echo "?"
done
echo

echo "--- 3. LOOP DEVICES (current)"
losetup -a 2>&1
echo "--- losetup -l"
losetup -l 2>&1
echo "--- per-loop sysfs"
for d in /sys/block/loop*; do
  [ -e "$d" ] || continue
  echo "dev $(basename "$d")"
  for f in loop/backing_file loop/offset loop/sizelimit loop/partscan loop/autoclear loop/dio size ro; do
    [ -e "$d/$f" ] && printf '  %s=' "$f" && cat "$d/$f" 2>/dev/null
  done
  for p in "$d"/"$(basename "$d")"p*; do
    [ -e "$p" ] || continue
    printf '  part %s size=%s start=%s\n' "$(basename "$p")" "$(cat "$p/size" 2>/dev/null)" "$(cat "$p/start" 2>/dev/null)"
  done
done
echo "--- loop module params"
cat /sys/module/loop/parameters/max_loop 2>/dev/null
cat /sys/module/loop/parameters/max_part 2>/dev/null
echo

echo "--- 4. MOUNT TABLE (exact)"
cat /proc/mounts
echo "--- findmnt tree (if present)"
if command -v findmnt >/dev/null 2>&1; then findmnt -A 2>&1; else echo "findmnt MISSING"; fi
echo "--- mount containing /var/lib and /var/lib/debian"
if command -v findmnt >/dev/null 2>&1; then
  findmnt -T /var/lib 2>&1
  findmnt -T /var/lib/debian 2>&1
else
  stat -c 'path=%n dev=%d ino=%i mode=%a' /var/lib /var/lib/debian 2>&1
fi
echo "--- /var/lib/debian existence"
ls -la /var/lib/debian 2>&1
ls -la /var/lib 2>&1 | head -30
echo "--- overlay / tmpfs / zram involvement"
grep -E 'overlay|tmpfs|zram' /proc/mounts 2>/dev/null || echo "none"
cat /proc/swaps
echo

echo "--- 5. CAPACITY"
df -B1 2>&1
echo "--- inodes"
df -i 2>&1
echo "--- stat -f / (fs type, blocks, free, available, inodes)"
stat -f -c 'type=%T bsize=%s blocks=%b free=%f avail=%a files=%c ffree=%d' / 2>&1
echo "--- stat -f /boot"
stat -f -c 'type=%T bsize=%s blocks=%b free=%f avail=%a files=%c ffree=%d' /boot 2>&1
echo "--- root fs superblock (read-only; may require root)"
if command -v tune2fs >/dev/null 2>&1; then tune2fs -l /dev/loop0p2 2>&1 | grep -E 'Filesystem volume name|Filesystem UUID|Filesystem features|Filesystem state|Block count|Reserved block count|Free blocks|Free inodes|Inode count|Block size|Reserved GDT blocks|Journal inode|Journal size|Filesystem created|Last mount time|Last write time|Mount count|Maximum mount count|Filesystem flags' ; else echo "tune2fs MISSING"; fi
echo "--- root fs free-space estimate via dumpe2fs (read-only)"
if command -v dumpe2fs >/dev/null 2>&1; then dumpe2fs -h /dev/loop0p2 2>&1 | grep -E 'Block count|Reserved block count|Free blocks|Free inodes|Inode count|Block size|Filesystem features|Filesystem state'; else echo "dumpe2fs MISSING"; fi
echo "--- top-level usage (bounded depth)"
du -x -B1 -d1 / 2>/dev/null | sort -n | tail -20
echo

echo "--- 6. /boot AND M2 ROLLBACK MATERIAL (ON DEVICE)"
ls -la /boot 2>&1
df -B1 /boot 2>&1
for f in /boot/boot.img /boot/vmlinuz /boot/initramfs /boot/linux.efi; do
  if [ -f "$f" ]; then
    printf '%s size=%s sha256=' "$f" "$(stat -c %s "$f" 2>/dev/null)"
    sha256sum "$f" 2>/dev/null | cut -d' ' -f1
  fi
done
echo "--- boot_a block device readability probe (read-only, 1 MiB)"
ls -l /dev/sde11 2>&1
dd if=/dev/sde11 bs=1M count=1 2>&1 >/dev/null | head -3
echo

echo "--- 7. FILESYSTEM SUPPORT (sparse / hole punching / rename)"
cat /proc/filesystems
echo "--- tools available to the unprivileged pmos user"
for t in dd fallocate truncate sha256sum sha1sum rsync tar cpio cp mv ln rm sync du stat df lsblk blkid tune2fs dumpe2fs e2fsck resize2fs mke2fs losetup findmnt zstd gzip xz bzip2 nc python3 python perl busybox ssh sshd scp tar; do
  p=$(command -v "$t" 2>/dev/null)
  printf '%-12s %s\n' "$t" "${p:-MISSING}"
done
echo "--- dd capabilities (busybox)"
busybox dd --help 2>&1 | sed -n '1,30p'
echo "--- fallocate"
fallocate --help 2>&1 | sed -n '1,12p'
echo "--- e2fsprogs versions"
/sbin/mke2fs -V 2>&1 | head -1
/sbin/tune2fs -V 2>&1 | head -1
/sbin/e2fsck -V 2>&1 | head -1
/sbin/resize2fs -V 2>&1 | head -1
echo "--- truncate/stat versions"
truncate --version 2>&1 | head -1
stat --version 2>&1 | head -1
echo "--- busybox sparse test capability (help only, no write)"
busybox dd --help 2>&1 | grep -i sparse || echo "no conv=sparse in busybox dd"
echo

echo "--- 8. SSH / RECOVERY CHANNELS"
ip -br addr 2>&1
ip route 2>&1
echo "--- sshd state"
rc-service sshd status 2>&1
ps -o pid,ppid,user,args 2>/dev/null | grep -E '[s]shd|[d]ropbear' || echo "no sshd process found"
echo "--- listening sockets"
if command -v ss >/dev/null 2>&1; then ss -ltn 2>&1; elif command -v netstat >/dev/null 2>&1; then netstat -ltn 2>&1; else echo "no ss/netstat"; fi
echo "--- usb gadget state"
ls -l /sys/class/udc 2>&1
cat /sys/kernel/config/usb_gadget/*/UDC 2>/dev/null
ip -br addr show usb0 2>&1
echo "--- LAN reachable addresses (no probing of other hosts)"
ip -4 -br addr 2>&1
echo

echo "--- 9. POWER / THERMAL (safety gates)"
for ps in /sys/class/power_supply/*; do
  [ -d "$ps" ] || continue
  echo "ps=$(basename "$ps")"
  for f in type status capacity voltage_now temp current_now online; do
    [ -e "$ps/$f" ] && printf '  %s=' "$f" && cat "$ps/$f" 2>/dev/null
  done
done
cat /sys/class/thermal/thermal_zone0/type 2>/dev/null
cat /sys/class/thermal/thermal_zone0/temp 2>/dev/null
echo "--- uptime / memory / rootfs"
uptime
head -3 /proc/meminfo
echo

echo "--- 10. EXISTING BOOT FILES / DEVICEINFO (no write)"
cat /etc/fstab 2>&1
echo "--- deviceinfo"
cat /etc/deviceinfo 2>&1
echo "--- installed pmOS identity"
cat /etc/os-release 2>/dev/null | head -8
echo

echo "===== PREFLIGHT END ====="
