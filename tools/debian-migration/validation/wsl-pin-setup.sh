#!/bin/bash
set -u
echo "--- before ---"; losetup -a
for d in /dev/loop0 /dev/loop1 /dev/loop2 /dev/loop3; do
    b=$(losetup -a 2>/dev/null | awk -v x="$d" '$1==x":" {print}')
    case "$b" in
        *"/opt/validator-foreign/"*|*"/opt/vf.img"*)
            echo "detaching own leftover $d ($b)"; sync; losetup -d "$d" 2>&1; echo "rc=$?" ;;
    esac
done
sync; sleep 1
echo "--- after ---"; losetup -a
echo "--- create foreign pin ---"
rm -rf /opt/validator-foreign; mkdir -p /opt/validator-foreign/mnt /opt/validator-independent
truncate -s 16M /opt/validator-foreign/foreign.img
mkfs.ext4 -q -F /opt/validator-foreign/foreign.img || { echo "mkfs failed"; exit 1; }
L=$(losetup -f --show /opt/validator-foreign/foreign.img) || { echo "losetup failed"; exit 1; }
echo "pinned loop: $L"
mount "$L" /opt/validator-foreign/mnt || { echo "mount failed"; exit 1; }
printf 'loop=%s\nbacking=/opt/validator-foreign/foreign.img\n' "$L" > /opt/validator-independent/foreign-pin.txt
cat /opt/validator-independent/foreign-pin.txt
echo "--- final loops ---"; losetup -a
echo "--- pin content ---"; ls -l /opt/validator-foreign/mnt
