#!/bin/sh
echo "== ksrc dirs =="
ls -d /root/ksrc* 2>/dev/null
for d in /root/ksrc /root/ksrc2; do
  echo "-- $d"
  ls "$d" 2>/dev/null | head -10
  sed -n '1,5p' "$d/Makefile" 2>/dev/null
done
echo "== ufs driver files =="
find /root/ksrc /root/ksrc2 -path '*drivers/ufs*' -name 'ufs-qcom*' 2>/dev/null | head
echo "== dts files (sm8150 / oneplus) =="
find /root/ksrc /root/ksrc2 -name 'sm8150*.dtsi' 2>/dev/null | head -20
find /root/ksrc /root/ksrc2 -name 'sm8150*oneplus*' 2>/dev/null | head -20
find /root/ksrc /root/ksrc2 -name '*guacamole*' 2>/dev/null | head -20
echo "== pmaports checkouts =="
find /root/.local/var/pmbootstrap/cache_git -maxdepth 2 -type d 2>/dev/null | head -20
