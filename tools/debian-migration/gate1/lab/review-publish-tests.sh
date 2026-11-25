#!/bin/bash
# OFFLINE GATE-1 PUBLISHER/RECEIVER REVIEW LAB
# Runs inside a disposable privileged container (arm64 image, python3 present).
# Uses only disposable loop-mounted ext4 images under /var/tmp. No phone access.
set -u
W=/var/tmp/gate1review
TOOL=/work/tools/debian-migration/gate1/sparse_transfer.py
PASS=0; FAIL=0
ok()   { PASS=$((PASS+1)); echo "PASS  $*"; }
bad()  { FAIL=$((FAIL+1)); echo "FAIL  $*"; }
note() { echo "NOTE  $*"; }

echo "===== GATE-1 PUBLISHER REVIEW LAB ====="
date -u
echo "kernel=$(uname -r) arch=$(uname -m)"
python3 -V
id
echo

cleanup() {
  for m in "$W/mnt" "$W/small"; do
    mountpoint -q "$m" 2>/dev/null && umount -l "$m" 2>/dev/null
  done
  rm -rf "$W"
}
trap cleanup EXIT INT TERM
rm -rf "$W"; mkdir -p "$W/mnt" "$W/small"

# -------- extraction of the real receiver / publisher code from the tool --------
export PYTHONDONTWRITEBYTECODE=1
python3 - "$TOOL" "$W" <<'PY'
import sys
tool, w = sys.argv[1], sys.argv[2]
sys.path.insert(0, tool.rsplit('/', 1)[0])
import sparse_transfer as s
open(w + '/receiver.py', 'w').write(s.RECEIVER)
open(w + '/publisher.py', 'w').write(s.PUBLISH)
print("extracted receiver.py (%d B) publisher.py (%d B)" % (len(s.RECEIVER), len(s.PUBLISH)))
PY
[ -s "$W/receiver.py" ] && [ -s "$W/publisher.py" ] && ok "T0 real receiver/publisher code extracted from sparse_transfer.py" || { bad "T0 extraction"; exit 1; }

# -------- unprivileged identity (simulates pmos owning the staging dir) --------
if command -v setpriv >/dev/null 2>&1; then RUNAS="setpriv --reuid=65534 --regid=65534 --clear-groups"
elif command -v runuser >/dev/null 2>&1; then RUNAS="runuser -u nobody --"
else bad "no setpriv/runuser"; exit 1; fi
echo "unprivileged runner: $RUNAS"
echo

# -------- main disposable ext4 with the phone's feature set --------
truncate -s 512M "$W/fs.img"
mkfs.ext4 -F -q -L G1REVIEW \
  -O 64bit,metadata_csum,orphan_file,has_journal,extent,sparse_super,flex_bg,dir_index,filetype,ext_attr,resize_inode \
  "$W/fs.img"
mount -o loop "$W/fs.img" "$W/mnt" || { bad "T0 mount"; exit 1; }
dumpe2fs -h "$W/fs.img" 2>/dev/null | grep -E 'Filesystem features' | head -1
ok "T0 disposable ext4 mounted at $W/mnt (phone-like features)"

PARENT="$W/mnt/var/lib/debian"
STAGE="$PARENT/staging"
FINAL="$PARENT/debian-root.img"
mkdir -p "$STAGE"
chmod 0755 "$PARENT"
chown 65534:65534 "$STAGE"
chmod 0770 "$STAGE"
echo "parent=$(stat -c '%U:%G %a' "$PARENT") staging=$(stat -c '%U:%G %a' "$STAGE")"

# -------- sparse source + stream generator --------
python3 - "$W/src.img" <<'PY'
import os, sys
p = sys.argv[1]
nominal = 64 * 1024 * 1024
with open(p, 'wb') as f:
    f.truncate(nominal)
    for off in (0, 3, 16, 32, 48):
        f.seek(off * 1024 * 1024)
        f.write(os.urandom(1024 * 1024))
    f.seek(nominal - 37)
    f.write(b'GATE1-REVIEW-TAIL')
PY
NOMINAL=67108864
SRC_SHA=$(sha256sum "$W/src.img" | cut -d' ' -f1)
cat > "$W/gen.py" <<'EOP'
import sys
src = sys.argv[1]
data = open(src, 'rb').read()
bs = 1024 * 1024
out = sys.stdout.buffer
out.write(len(data).to_bytes(8, 'little'))
off = 0
while off < len(data):
    chunk = data[off:off + bs]
    if chunk != b'\0' * len(chunk):
        out.write(off.to_bytes(8, 'little') + len(chunk).to_bytes(4, 'little') + b'\0\0\0\0')
        out.write(chunk)
    off += len(chunk)
out.write((0xFFFFFFFFFFFFFFFF).to_bytes(8, 'little') + b'\0' * 8)
EOP
python3 "$W/gen.py" "$W/src.img" > "$W/stream.bin" 2>/dev/null || true
if [ ! -s "$W/stream.bin" ]; then
  # fall back to perl-free generator via python -c (binary stdout)
  python3 -c "import sys;open('$W/src.img','rb').read()" >/dev/null
fi
echo "source nominal=$NOMINAL sha=$SRC_SHA stream=$(stat -c %s "$W/stream.bin" 2>/dev/null || echo 0) B"
python3 "$W/gen.py" "$W/src.img" > "$W/stream.bin" || { bad "T0 stream generation"; exit 1; }
ok "T0 sparse source + protocol stream generated"

stream_to() {  # $1 = temp path, $2 = stream file, $3 = nominal
  cat "$2" | $RUNAS python3 "$W/receiver.py" "$1" "$3"
}

# =============================================================================
echo; echo "--- T1 happy path: unprivileged receive -> root publish"
T1="$STAGE/debian-root-$(echo "$SRC_SHA" | cut -c1-8)-T1.img.partial"
stream_to "$T1" "$W/stream.bin" "$NOMINAL" > "$W/t1.recv" 2>&1; RC=$?
grep -q "RECEIVER-OK $SRC_SHA" "$W/t1.recv" && [ "$RC" -eq 0 ] && ok "T1a receiver (unprivileged) full SHA-256 OK" || { bad "T1a receiver rc=$RC"; cat "$W/t1.recv"; }
BEFORE_BLOCKS=$(stat -c %b "$T1")
python3 "$W/publisher.py" "$T1" "$FINAL" "$SRC_SHA" "$NOMINAL" "$STAGE" > "$W/t1.pub" 2>&1; PRC=$?
grep -q "^PUBLISH-OK" "$W/t1.pub" && [ "$PRC" -eq 0 ] && ok "T1b privileged publisher reports PUBLISH-OK (rc=0)" || { bad "T1b publisher rc=$PRC"; cat "$W/t1.pub"; }
[ -f "$FINAL" ] && [ "$(sha256sum "$FINAL" | cut -d' ' -f1)" = "$SRC_SHA" ] && ok "T1c final file SHA-256 equals frozen value" || bad "T1c final sha"
[ "$(stat -c '%u:%g %a' "$FINAL")" = "0:0 600" ] && ok "T1d final is root:root 0600" || bad "T1d final metadata $(stat -c '%u:%g %a' "$FINAL")"
[ "$(stat -c %s "$FINAL")" = "$NOMINAL" ] && ok "T1e final logical size correct" || bad "T1e final size"
AFTER_BLOCKS=$(stat -c %b "$FINAL")
[ "$AFTER_BLOCKS" -lt $((NOMINAL / 512 / 4)) ] && ok "T1f final allocation sparse: $((BEFORE_BLOCKS*512)) B of $NOMINAL nominal" || bad "T1f not sparse (blocks=$AFTER_BLOCKS)"
[ ! -e "$T1" ] && ok "T1g staging name removed after publication" || bad "T1g staging name remains"
echo "T1 publish output:"; sed 's/^/    /' "$W/t1.pub"

# preserve a copy of the valid final for later no-clobber tests
cp -p "$FINAL" "$W/good-final.bin"
GOOD_SHA=$(sha256sum "$W/good-final.bin" | cut -d' ' -f1)

# =============================================================================
echo; echo "--- T2 existing destination is never overwritten"
T2="$STAGE/debian-root-$(echo "$SRC_SHA" | cut -c1-8)-T2.img.partial"
stream_to "$T2" "$W/stream.bin" "$NOMINAL" >/dev/null 2>&1
mkdir -p "$PARENT"
echo "EXISTING-FINAL-MARKER" > "$FINAL"
chmod 644 "$FINAL"
EXIST_SHA=$(sha256sum "$FINAL" | cut -d' ' -f1)
python3 "$W/publisher.py" "$T2" "$FINAL" "$SRC_SHA" "$NOMINAL" "$STAGE" > "$W/t2.pub" 2>&1; PRC=$?
[ "$PRC" -ne 0 ] && grep -q "PUBLISH-FAIL" "$W/t2.pub" && ok "T2a publisher fails on existing destination (rc=$PRC)" || bad "T2a publisher unexpectedly succeeded"
[ "$(sha256sum "$FINAL" | cut -d' ' -f1)" = "$EXIST_SHA" ] && ok "T2b existing file content intact" || bad "T2b existing file changed"
[ -f "$T2" ] && ok "T2c staged file returned/preserved, no partial publish" || bad "T2c staged file lost"
rm -f "$FINAL"
echo "T2 output:"; sed 's/^/    /' "$W/t2.pub"

# =============================================================================
echo; echo "--- T3 concurrent destination creation during publish"
T3="$STAGE/debian-root-$(echo "$SRC_SHA" | cut -c1-8)-T3.img.partial"
stream_to "$T3" "$W/stream.bin" "$NOMINAL" >/dev/null 2>&1
python3 "$W/publisher.py" "$T3" "$FINAL" "$SRC_SHA" "$NOMINAL" "$STAGE" > "$W/t3.pub" 2>&1 &
PUBPID=$!
# attacker (the staging owner) notices the root-owned verify file and creates the final name first
for i in $(seq 1 4000); do
  V=$(ls "$PARENT"/.debian-root-verify-*.img 2>/dev/null | head -1)
  if [ -n "$V" ]; then
    echo "RACE-ATTACKER-WON" > "$FINAL" 2>/dev/null || true
    break
  fi
  kill -0 $PUBPID 2>/dev/null || break
done
wait $PUBPID; PRC=$?
if [ -f "$FINAL" ] && [ "$(cat "$FINAL")" = "RACE-ATTACKER-WON" ]; then
  [ "$PRC" -ne 0 ] && grep -q "PUBLISH-FAIL" "$W/t3.pub" && ok "T3a concurrent creator wins race; publisher fails, no overwrite (rc=$PRC)" || bad "T3a publisher did not fail"
  ok "T3b concurrent creator's file intact"
elif [ -f "$FINAL" ] && [ "$(sha256sum "$FINAL" | cut -d' ' -f1)" = "$SRC_SHA" ]; then
  ok "T3 publisher won race; final is the verified image (no overwrite of a pre-existing file)"
else
  bad "T3 unexpected final state"
fi
rm -f "$FINAL" "$PARENT"/.debian-root-verify-*.img
echo "T3 output:"; sed 's/^/    /' "$W/t3.pub"

# =============================================================================
echo; echo "--- T4 malformed staging path / traversal is refused before any move"
T4="$STAGE/debian-root-$(echo "$SRC_SHA" | cut -c1-8)-T4.img.partial"
stream_to "$T4" "$W/stream.bin" "$NOMINAL" >/dev/null 2>&1
python3 "$W/publisher.py" "$STAGE/not-a-debian-name.partial" "$FINAL" "$SRC_SHA" "$NOMINAL" "$STAGE" > "$W/t4a.pub" 2>&1; R1=$?
python3 "$W/publisher.py" "$PARENT/../staging/../../etc/debian-root-evil.img.partial" "$FINAL" "$SRC_SHA" "$NOMINAL" "$STAGE" > "$W/t4b.pub" 2>&1; R2=$?
python3 "$W/publisher.py" "$T4" "$PARENT/other/debian-root.img" "$SRC_SHA" "$NOMINAL" "$STAGE" > "$W/t4c.pub" 2>&1; R3=$?
{ [ "$R1" -ne 0 ] && [ "$R2" -ne 0 ] && [ "$R3" -ne 0 ]; } && ok "T4a malformed/outside staging paths refused (rc=$R1,$R2,$R3)" || bad "T4a malformed path accepted"
[ ! -e "$FINAL" ] && ok "T4b no final created by malformed attempts" || bad "T4b final exists"
[ ! -e "$PARENT/other/debian-root.img" ] && ok "T4c alternate destination not created" || bad "T4c alternate destination created"
echo "T4 outputs:"; sed 's/^/    /' "$W/t4a.pub" "$W/t4b.pub" "$W/t4c.pub"

# =============================================================================
echo; echo "--- T5 symlink attacks"
# T5a receiver must refuse an existing symlink at the staging path
ln -s "$W/symlink-target.bin" "$STAGE/debian-root-deadbeef-T5.img.partial"
echo "TARGET-UNTOUCHED" > "$W/symlink-target.bin"
TGT_SHA=$(sha256sum "$W/symlink-target.bin" | cut -d' ' -f1)
stream_to "$STAGE/debian-root-deadbeef-T5.img.partial" "$W/stream.bin" "$NOMINAL" > "$W/t5a.recv" 2>&1; R5A=$?
[ "$R5A" -ne 0 ] && ok "T5a receiver refuses symlink staging path (rc=$R5A)" || bad "T5a receiver followed symlink"
[ "$(sha256sum "$W/symlink-target.bin" | cut -d' ' -f1)" = "$TGT_SHA" ] && ok "T5b symlink target untouched" || bad "T5b target modified"
rm -f "$STAGE/debian-root-deadbeef-T5.img.partial"
# T5c publisher: replace a verified staged file with a symlink (unprivileged owner can)
T5="$STAGE/debian-root-$(echo "$SRC_SHA" | cut -c1-8)-T5.img.partial"
stream_to "$T5" "$W/stream.bin" "$NOMINAL" >/dev/null 2>&1
echo "MALICIOUS-CONTENT" > "$W/malicious.bin"
rm -f "$T5"
ln -s "$W/malicious.bin" "$T5"
MAL_SHA=$(sha256sum "$W/malicious.bin" | cut -d' ' -f1)
python3 "$W/publisher.py" "$T5" "$FINAL" "$SRC_SHA" "$NOMINAL" "$STAGE" > "$W/t5c.pub" 2>&1; R5C=$?
[ "$R5C" -ne 0 ] && ok "T5c publisher refuses symlink substitution (rc=$R5C)" || bad "T5c publisher accepted symlink"
[ ! -e "$FINAL" ] && ok "T5d no final created from symlink attack" || bad "T5d final created"
[ "$(sha256sum "$W/malicious.bin" | cut -d' ' -f1)" = "$MAL_SHA" ] && ok "T5e malicious target untouched" || bad "T5e malicious target changed"
rm -f "$T5" "$PARENT"/.debian-root-verify-*.img
echo "T5a output:"; sed 's/^/    /' "$W/t5a.recv"
echo "T5c output:"; sed 's/^/    /' "$W/t5c.pub"

# T5f staging directory itself being a symlink is refused
ln -s "$STAGE" "$PARENT/stage-link"
T5F="$PARENT/stage-link/debian-root-$(echo "$SRC_SHA" | cut -c1-8)-T5.img.partial"
python3 "$W/publisher.py" "$T5F" "$PARENT/debian-root.img" "$SRC_SHA" "$NOMINAL" "$PARENT/stage-link" > "$W/t5f.pub" 2>&1; R5F=$?
[ "$R5F" -ne 0 ] && grep -q "staging-dir-symlink" "$W/t5f.pub" && ok "T5f publisher refuses symlinked staging directory" || bad "T5f symlinked stage accepted"
rm -f "$PARENT/stage-link"

# =============================================================================
echo; echo "--- T6 checksum mismatch after transfer"
T6="$STAGE/debian-root-$(echo "$SRC_SHA" | cut -c1-8)-T6.img.partial"
stream_to "$T6" "$W/stream.bin" "$NOMINAL" >/dev/null 2>&1
# staging owner tampers with one byte (allowed while the file is pmos-owned)
$RUNAS python3 -c "import sys;f=open(sys.argv[1],'r+b');f.seek(0);f.write(b'X');f.close()" "$T6"
TAM_SHA=$(sha256sum "$T6" | cut -d' ' -f1)
[ "$TAM_SHA" != "$SRC_SHA" ] && ok "T6a staged file tampered (sha=$TAM_SHA)" || bad "T6a tamper failed"
python3 "$W/publisher.py" "$T6" "$FINAL" "$SRC_SHA" "$NOMINAL" "$STAGE" > "$W/t6.pub" 2>&1; R6=$?
[ "$R6" -ne 0 ] && grep -q "sha256-mismatch" "$W/t6.pub" && ok "T6b publisher rejects tampered file (rc=$R6)" || bad "T6b tampered file accepted"
[ ! -e "$FINAL" ] && ok "T6c no final published from tampered file" || bad "T6c final published"
[ -f "$T6" ] && ok "T6d failed staged bytes preserved for inspection/cleanup" || bad "T6d staged bytes lost"
rm -f "$T6" "$PARENT"/.debian-root-verify-*.img

# =============================================================================
echo; echo "--- T7 power-loss-equivalent interruption points"
# T7a kill after move to root-owned verify dir, before final rename
T7="$STAGE/debian-root-$(echo "$SRC_SHA" | cut -c1-8)-T7.img.partial"
stream_to "$T7" "$W/stream.bin" "$NOMINAL" >/dev/null 2>&1
python3 "$W/publisher.py" "$T7" "$FINAL" "$SRC_SHA" "$NOMINAL" "$STAGE" > "$W/t7a.pub" 2>&1 &
P7=$!
for i in $(seq 1 4000); do
  V=$(ls "$PARENT"/.debian-root-verify-*.img 2>/dev/null | head -1)
  if [ -n "$V" ]; then sleep 0.05; kill -9 $P7 2>/dev/null; break; fi
  kill -0 $P7 2>/dev/null || break
done
wait $P7 2>/dev/null
[ ! -e "$FINAL" ] && ok "T7a crash before final rename: destination absent (no partial published)" || bad "T7a destination exists after crash"
V7=$(ls "$PARENT"/.debian-root-verify-*.img 2>/dev/null | head -1)
[ -n "$V7" ] && ok "T7b root-owned verify file remains as expected after crash" || note "T7b verify file already renamed (timing)"
rm -f "$PARENT"/.debian-root-verify-*.img
# T7c kill after final rename: final is complete and valid, never partial
T7C="$STAGE/debian-root-$(echo "$SRC_SHA" | cut -c1-8)-T7c.img.partial"
stream_to "$T7C" "$W/stream.bin" "$NOMINAL" >/dev/null 2>&1
python3 "$W/publisher.py" "$T7C" "$FINAL" "$SRC_SHA" "$NOMINAL" "$STAGE" > "$W/t7c.pub" 2>&1 &
P7C=$!
for i in $(seq 1 4000); do
  if [ -f "$FINAL" ]; then kill -9 $P7C 2>/dev/null; break; fi
  kill -0 $P7C 2>/dev/null || break
done
wait $P7C 2>/dev/null
if [ -f "$FINAL" ]; then
  [ "$(sha256sum "$FINAL" | cut -d' ' -f1)" = "$SRC_SHA" ] && ok "T7c crash after publication: final is complete/valid (never partial)" || bad "T7c final corrupt after crash"
  [ "$(stat -c '%u:%g %a' "$FINAL")" = "0:0 600" ] && ok "T7d crash after publication: final is root:root 0600" || bad "T7d metadata wrong"
else
  bad "T7c final absent (timing too early)"
fi
rm -f "$FINAL" "$PARENT"/.debian-root-verify-*.img

# =============================================================================
echo; echo "--- T8 interrupted SSH stream (truncated transfer)"
T8="$STAGE/debian-root-$(echo "$SRC_SHA" | cut -c1-8)-T8.img.partial"
head -c 1500000 "$W/stream.bin" | $RUNAS python3 "$W/receiver.py" "$T8" "$NOMINAL" > "$W/t8.recv" 2>&1; R8=$?
[ "$R8" -ne 0 ] && ok "T8a truncated stream fails the receiver (rc=$R8)" || bad "T8a truncated stream reported success"
[ -f "$T8" ] && ok "T8b partial staging file remains for cleanup" || bad "T8b partial file missing"
[ ! -e "$FINAL" ] && ok "T8c no final published after interrupted transfer" || bad "T8c final published"
rm -f "$T8"
echo "T8 output:"; tail -1 "$W/t8.recv" | sed 's/^/    /'

# =============================================================================
echo; echo "--- T9 short-write/ENOSPC behaviour on an almost-full ext4"
truncate -s 96M "$W/small.img"
mkfs.ext4 -F -q "$W/small.img"
mount -o loop "$W/small.img" "$W/small" || { bad "T9 mount"; } 
SP=$W/small/staging; mkdir -p "$SP"; chown 65534:65534 "$SP"; chmod 0770 "$SP"
# 80 MiB payload into a nominal 80 MiB file on an ~90 MiB free fs (no room for metadata)
python3 -c "import os;f=open('$W/big.img','wb');f.write(os.urandom(80*1024*1024));f.close()"
python3 "$W/gen.py" "$W/big.img" > "$W/big.stream"
T9="$SP/debian-root-$(echo "$SRC_SHA" | cut -c1-8)-T9.img.partial"
cat "$W/big.stream" | $RUNAS python3 "$W/receiver.py" "$T9" 83886080 > "$W/t9.recv" 2>&1; R9=$?
[ "$R9" -ne 0 ] && ok "T9a ENOSPC/short write fails the receiver (rc=$R9)" || bad "T9a ENOSPC reported success"
[ -f "$T9" ] && [ ! -e "$W/small/debian-root.img" ] && ok "T9b partial only, no final" || bad "T9b unexpected state"
FREEB=$(df -B1 "$W/small" | awk 'NR==2{print $4}')
rm -f "$T9"
FREEA=$(df -B1 "$W/small" | awk 'NR==2{print $4}')
[ "$FREEA" -gt "$FREEB" ] && ok "T9c cleanup restores space ($FREEB -> $FREEA B available)" || bad "T9c space not restored"
tail -1 "$W/t9.recv" | sed 's/^/    /'
umount "$W/small"

# =============================================================================
echo; echo "--- T10 host-tool reserve/refusal unit tests (no device)"
python3 - "$TOOL" <<'PY' > "$W/t10.out" 2>&1
import sys, types
sys.path.insert(0, sys.argv[1].rsplit('/', 1)[0])
import sparse_transfer as st

GOOD = {
 "AVAIL": "107374182400",  # 100 GiB
 "FINAL": "ABSENT", "PYTHON3": "YES", "SHA256SUM": "YES",
 "OPREAD": "True", "ONOFOLLOW": "True", "RENAMEAT2": "YES",
 "STAGING": "EXISTS", "STAGING_SYMLINK": "NO", "STAGING_WRITABLE": "YES",
 "PARENT_SYMLINK": "NO",
}
def mk(**kw):
    d = dict(GOOD); d.update(kw)
    return "\n".join("%s=%s" % (k, v) for k, v in d.items()) + "\n"
def run(text):
    st.ssh_run = lambda args, script, timeout=60: (0, text, "")
    args = types.SimpleNamespace(stage_dir="/var/lib/debian/staging",
                                 final_path="/var/lib/debian/debian-root.img",
                                 reserve=47244640256, margin=2147483648)
    try:
        st.preflight_remote(args, 569376768, True)
        return "OK"
    except SystemExit:
        return "REFUSED"
cases = [
    ("good", mk(), "OK"),
    ("low-space", mk(AVAIL=str(45 * 1024**3)), "REFUSED"),
    ("final-exists", mk(FINAL="EXISTS"), "REFUSED"),
    ("renameat2-missing", mk(RENAMEAT2="NO"), "REFUSED"),
    ("staging-symlink", mk(STAGING_SYMLINK="YES"), "REFUSED"),
    ("no-onofollow", mk(ONOFOLLOW="False"), "REFUSED"),
]
bad = 0
for name, text, expect in cases:
    real = run(text)
    print("%s: expect=%s got=%s -> %s" % (name, expect, real, "PASS" if real == expect else "FAIL"))
    if real != expect: bad += 1
sys.exit(1 if bad else 0)
PY
if [ $? -eq 0 ]; then ok "T10 reserve/space/final/symlink/renameat2 refusals enforced"; else bad "T10 host-tool refusal logic"; fi
sed 's/^/    /' "$W/t10.out"

# =============================================================================
echo; echo "--- T11 final path is a symlink: no traversal, target intact"
T11="$STAGE/debian-root-$(echo "$SRC_SHA" | cut -c1-8)-T11.img.partial"
stream_to "$T11" "$W/stream.bin" "$NOMINAL" >/dev/null 2>&1
echo "SYMLINK-TARGET" > "$W/final-target.bin"
ln -sf "$W/final-target.bin" "$FINAL"
TGT2=$(sha256sum "$W/final-target.bin" | cut -d' ' -f1)
python3 "$W/publisher.py" "$T11" "$FINAL" "$SRC_SHA" "$NOMINAL" "$STAGE" > "$W/t11.pub" 2>&1; R11=$?
[ "$R11" -ne 0 ] && ok "T11a publisher refuses pre-existing symlink at destination (rc=$R11)" || bad "T11a symlink destination accepted"
[ "$(sha256sum "$W/final-target.bin" | cut -d' ' -f1)" = "$TGT2" ] && ok "T11b symlink target untouched" || bad "T11b target modified"
rm -f "$FINAL" "$T11" "$PARENT"/.debian-root-verify-*.img

# =============================================================================
echo; echo "--- T12 no partial file is ever published (sweep)"
ls -la "$PARENT" | sed 's/^/    /'
EXTRA=$(find "$PARENT" -maxdepth 1 -name 'debian-root.img' -o -name '.debian-root-verify-*' | wc -l)
[ "$EXTRA" -eq 0 ] && ok "T12 destination clean after all failure cases" || bad "T12 residual destination artifacts: $EXTRA"

# =============================================================================
echo
echo "===== RESULT: PASS=$PASS FAIL=$FAIL ====="
[ "$FAIL" -eq 0 ] && echo "LAB-STATUS: PASS" || echo "LAB-STATUS: FAIL"
exit $([ "$FAIL" -eq 0 ] && echo 0 || echo 1)
