#!/bin/sh
# Read-only device inventory for Phase 5 Debian migration feasibility.
# No writes, no reboots, no privileged operations beyond read access.
set -u
echo "=== HOST ==="; uname -a
echo "=== UPTIME ==="; cat /proc/uptime
echo "=== BLOCK DEVICES ==="
lsblk -b -o NAME,MAJ:MIN,RM,SIZE,TYPE,FSTYPE,MOUNTPOINT 2>/dev/null || cat /proc/partitions
echo "=== LOSETUP ==="
losetup -a 2>&1
echo "=== PARTITION TABLE OF LOOP0 ==="
( sfdisk -d /dev/loop0 2>&1 || fdisk -l /dev/loop0 2>&1 || gdisk -l /dev/loop0 2>&1 ) | head -40
echo "=== UFS /dev BLOCK ==="
for d in /sys/block/*; do n=$(basename "$d"); [ -e "/dev/$n" ] || continue; sz=$(cat "$d/size" 2>/dev/null); echo "$n size_sectors=$sz"; done
echo "=== MOUNTS (full) ==="; cat /proc/mounts
echo "=== DF ==="; df -hT 2>&1
echo "=== DF INODES root ==="; df -i / 2>&1
echo "=== CGROUP2 ==="
stat -f -c '%T' /sys/fs/cgroup 2>&1
cat /proc/cgroups 2>/dev/null
ls /sys/fs/cgroup | head -40
echo "=== CGROUP CONTROLLERS AVAILABLE ==="
cat /sys/fs/cgroup/cgroup.controllers 2>&1
cat /sys/fs/cgroup/cgroup.subtree_control 2>&1
echo "=== NAMESPACES ==="
ls -l /proc/self/ns/ 2>&1
echo "=== SECCOMP ==="
cat /proc/sys/kernel/seccomp/actions_avail 2>&1
grep -E 'Seccomp|NoNewPrivs' /proc/self/status 2>&1
echo "=== INIT ==="
ls -l /sbin/init /init 2>&1
cat /proc/1/comm
echo "=== CMDLINE ==="; cat /proc/cmdline
echo "=== MODULES LOADED ==="; wc -l < /proc/modules; cat /proc/modules | awk '{print $1}' | tr '\n' ' '; echo
echo "=== MODULE TREE ==="
for m in /lib/modules/*; do [ -d "$m" ] || continue; echo "$m: $(find "$m" -name '*.ko*' | wc -l) modules, $(du -sh "$m" 2>/dev/null | cut -f1)"; done
echo "=== INITRAMFS CONTENTS (if accessible) ==="
ls -la /boot 2>&1
echo "=== OPENRC SERVICES (enabled) ==="
rc-status -a 2>&1 | head -60
echo "=== SERVICE INIT SCRIPTS ==="
ls /etc/init.d 2>&1 | tr '\n' ' '; echo
echo "=== DEFAULT RUNLEVEL ==="
cat /etc/inittab 2>&1 | grep -v '^#' | grep -v '^$'
echo "=== DEVICEEINFO ==="
cat /etc/deviceinfo 2>&1
echo "=== PMOS VERSION ==="
cat /etc/os-release 2>&1
cat /etc/apk/world 2>&1 | head -80
echo "=== FIRMWARE ==="
ls /lib/firmware 2>&1 | head -20
du -sh /lib/firmware 2>&1
echo "=== FIRMWARE qcom ==="
ls /lib/firmware/qcom 2>&1 | head -30
echo "=== KERNEL CONFIG PROCFS (live) ==="
zcat /proc/config.gz 2>/dev/null | head -2 || echo "no /proc/config.gz"
echo "=== CGROUP V2 PSI ==="
cat /proc/pressure/cpu 2>&1
echo "=== SYSTEMD PRESENT? ==="
which systemd systemctl 2>&1; echo "rc=$?"
echo "=== DRM ==="
for c in /sys/class/drm/card*-*/status; do [ -r "$c" ] || continue; echo "$(dirname $c | xargs basename): $(cat $c)"; done
echo "=== DRM VERSION ==="
cat /sys/class/drm/version 2>/dev/null
echo "=== DRM DRIVER ==="
for d in /sys/class/drm/card*/device/driver; do readlink -f "$d" 2>/dev/null; done
echo "=== UDEV ==="
which udevd udevadm 2>&1
ls /run/udev 2>&1 | head -5
echo "=== NETWORK ==="
ip -br addr 2>&1
echo "=== BT ==="
which bluetoothctl 2>&1; cat /sys/class/bluetooth/hci0/name 2>/dev/null
echo "=== THERMAL ==="
ls /sys/class/thermal/ 2>&1 | tr '\n' ' '; echo
for t in /sys/class/thermal/thermal_zone*/temp; do [ -r "$t" ] && echo "$t: $(cat $t)"; done
echo "=== BATTERY ==="
for f in capacity voltage_now temp status; do [ -r /sys/class/power_supply/battery/$f ] && echo "$f=$(cat /sys/class/power_supply/battery/$f)"; done
echo "=== QCOM REMOTEPROC ==="
ls /sys/class/remoteproc/ 2>&1
for r in /sys/class/remoteproc/remoteproc*; do [ -d "$r" ] && echo "$(basename $r): $(cat $r/state 2>/dev/null)"; done
echo "=== RMTFS/pd-mapper/tqftpserv ==="
ps -ef 2>/dev/null | grep -Ei 'rmtfs|pd_mapper|pd-mapper|tqftpserv|qrtr' | grep -v grep
echo "=== QRTR ==="
ls /sys/bus/qrtr/ 2>&1 | head; ls /dev/qrtr* 2>&1
echo "=== MODPROBE / MODULE LOAD LIST ==="
cat /etc/modules 2>/dev/null; ls /etc/modules-load.d 2>/dev/null
echo "=== USB GADGET ==="
ls /sys/class/udc 2>&1; cat /sys/kernel/config/usb_gadget/*/UDC 2>/dev/null
echo "=== ANYDESK PRESENT? ==="
which anydesk 2>&1; ls -la /opt/anydesk* 2>&1 | head
echo "=== PACKAGES (count) ==="
apk info 2>/dev/null | wc -l
echo "=== END ==="
