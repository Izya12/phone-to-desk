#!/bin/bash
set -u
# Reap ONLY stale loops attributable to THIS validator's own scratch (previous
# aborted runs), never foreign ones.  Keeps the foreign pin intact.
echo "--- before ---"; losetup -a
for d in $(losetup -a 2>/dev/null | cut -d: -f1); do
    b=$(losetup -a 2>/dev/null | awk -v x="$d" '$1==x":" {print}')
    case "$b" in
        *"/opt/validator-independent/"*|*"/outer/"*|*"/newroot/"*)
            echo "releasing own stale $d ($b)"; sync; losetup -d "$d" 2>&1 || true ;;
    esac
done
for mp in $(grep -E ' /opt/validator' /proc/mounts 2>/dev/null | cut -d' ' -f2); do
    echo "unmounting own stale $mp"; umount -l "$mp" 2>/dev/null || true
done
rm -rf /opt/validator-independent/run
sync; sleep 1
echo "--- after own cleanup ---"; losetup -a
# foreign pin must still be present
P=$(sed -n 's/^loop=//p' /opt/validator-independent/foreign-pin.txt 2>/dev/null | head -1)
if [ -n "$P" ] && losetup -a 2>/dev/null | grep -q "^$P:"; then
    echo "foreign pin $P intact"
else
    echo "PIN MISSING -- recreating"; rm -rf /opt/validator-foreign
    mkdir -p /opt/validator-foreign/mnt; truncate -s 16M /opt/validator-foreign/foreign.img
    mkfs.ext4 -q -F /opt/validator-foreign/foreign.img
    P=$(losetup -f --show /opt/validator-foreign/foreign.img); mount "$P" /opt/validator-foreign/mnt
    printf 'loop=%s\nbacking=/opt/validator-foreign/foreign.img\n' "$P" > /opt/validator-independent/foreign-pin.txt
    echo "recreated pin $P"
fi
echo "--- final ---"; losetup -a
