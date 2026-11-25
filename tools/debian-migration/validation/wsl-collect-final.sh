#!/bin/bash
set -u
H=/mnt/c/AI/phone-to-desk/artifacts/debian-migration/validation
cp -a /opt/validator-independent/image-audit-results.tsv "$H/wsl-final-evidence/image-audit-results.tsv"
cp -a /opt/validator-independent/image-audit.log "$H/wsl-final-evidence/image-audit.log"
# RB-8 evidence: no ORIGINAL-INIT in RB-3..RB-6 logs
{
for id in RB-3 RB-4 RB-5 RB-6; do
    if grep -q 'ORIGINAL-INIT-REACHED' "/opt/validator-independent/logs/$id.log" 2>/dev/null; then
        echo "$id	FAIL	original /init executed despite unverified cleanup"
    else
        echo "$id	PASS	no original /init executed when cleanup was unverified"
    fi
done
} > "$H/wsl-final-evidence/rb-8-evidence.tsv"
# final guest resource state
{ echo "loops:"; losetup -a; echo "lab mounts:"; grep -cE ' /opt/validator' /proc/mounts || true; } > "$H/wsl-final-evidence/guest-final-resource-state.txt"
cat "$H/wsl-final-evidence/rb-8-evidence.tsv"
echo '--- guest final ---'; cat "$H/wsl-final-evidence/guest-final-resource-state.txt"
