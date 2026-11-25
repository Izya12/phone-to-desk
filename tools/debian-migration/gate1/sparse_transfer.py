#!/usr/bin/env python3
"""GATE 1 — reproducible, sparse-preserving transfer of the frozen Debian image.

OWNER-EXECUTED, DEVICE-WRITING TOOL. It is NOT run by the agent. GATE 1 is NOT
authorized until the owner approves it separately. Default mode is a READ-ONLY
dry-run: it only hashes the local artifact and performs read-only SSH checks.

Device-write design (after separate owner approval; each step is a separate
owner command):

  setup (privileged, interactive once):
      /var/lib/debian            0755 root:root
      /var/lib/debian/staging    0750 pmos:pmos     <- unprivileged transfer target

  transfer (as pmos, no sudo):
      unique file  /var/lib/debian/staging/debian-root-<sha8>-<UTC>.img.partial
      opened O_CREAT|O_EXCL|O_NOFOLLOW (never overwrites, never follows a
      symlink); only non-zero 1 MiB chunks are written, so holes stay holes
      (543 of 8192 chunks ≈ 0.53 GiB for the 8 GiB image); fsync; the device
      computes the complete SHA-256 from its own bytes; the host compares it
      with the frozen value.

  publish (privileged, interactive, only after the SHA-256 check):
      1. renameat2(staging/temp -> /var/lib/debian/.debian-root-verify-<rand>.img,
         RENAME_NOREPLACE)   — atomic move into the root-owned directory; the
         unprivileged staging owner can no longer substitute the path;
      2. open the verify file O_NOFOLLOW, fstat must be a regular file of the
         exact nominal size, then fchown(0,0)+fchmod(0600) BEFORE hashing, so the
         content is frozen and root-owned while it is still invisible;
      3. hash the whole file through the open fd and compare with the frozen
         SHA-256;
      4. renameat2(verify -> final, RENAME_NOREPLACE) — the destination name can
         only appear atomically and never replaces an existing entry; fsync the
         directory;
      5. verify final size/inode/uid/gid/mode and print the post-state.
      A partial or unverified file is never placed at the final path, so the
      boot wrapper (which opens exactly that path) can never see one.

Usage:
  python tools/debian-migration/gate1/sparse_transfer.py                # dry-run, read-only
  python tools/debian-migration/gate1/sparse_transfer.py --setup        # OWNER: create dirs (sudo TTY)
  python tools/debian-migration/gate1/sparse_transfer.py --execute      # OWNER: transfer + verify only
  python tools/debian-migration/gate1/sparse_transfer.py --publish-only <temp>   # OWNER: publish (sudo TTY)
  python tools/debian-migration/gate1/sparse_transfer.py --verify       # read-only final-state check
  python tools/debian-migration/gate1/sparse_transfer.py --simulate-local DIR   # offline self-test
"""

import argparse
import hashlib
import os
import re
import shlex
import struct
import subprocess
import sys
import time

IMAGE_DEFAULT = "build/debian-rootfs/debian-root1.img"
SHA_DEFAULT = "742e9adb8743c582399e9f03a08ab563c7c7e0c650e767a39971b7d6836bc560"
SIZE_DEFAULT = 8_589_934_592
CHUNK_DEFAULT = 1_048_576
RESERVE_DEFAULT = 47_244_640_256      # 44 GiB: max(40 GiB, 20% of the 220 GiB fs)
MARGIN_DEFAULT = 2_147_483_648        # 2 GiB for delayed allocation / metadata

FINAL_DEFAULT = "/var/lib/debian/debian-root.img"
STAGE_DEFAULT = "/var/lib/debian/staging"

RECEIVER = r"""
import os, sys, hashlib, struct, stat
temp = sys.argv[1]
nominal = int(sys.argv[2])
def readn(n):
    buf = b""
    while len(buf) < n:
        chunk = sys.stdin.buffer.read(n - len(buf))
        if not chunk:
            raise SystemExit("RECEIVER-FAIL: short stream")
        buf += chunk
    return buf
flags = os.O_WRONLY | os.O_CREAT | os.O_EXCL | getattr(os, "O_NOFOLLOW", 0) | getattr(os, "O_BINARY", 0)
fd = os.open(temp, flags, 0o600)
try:
    os.ftruncate(fd, nominal)
    total = struct.unpack("<Q", readn(8))[0]
    if total != nominal:
        raise SystemExit("RECEIVER-FAIL: total %d != nominal %d" % (total, nominal))
    written = 0
    while True:
        off, ln, _res = struct.unpack("<QII", readn(16))
        if off == 0xFFFFFFFFFFFFFFFF:
            break
        if off + ln > nominal:
            raise SystemExit("RECEIVER-FAIL: record out of range")
        data = readn(ln)
        done = 0
        os.lseek(fd, off, os.SEEK_SET)
        while done < ln:
            done += os.write(fd, data[done:])
        written += ln
    st = os.fstat(fd)
    if not stat.S_ISREG(st.st_mode) or st.st_size != nominal:
        raise SystemExit("RECEIVER-FAIL: staged file metadata mismatch")
    os.fsync(fd)
finally:
    os.close(fd)
# persist the directory entry, then hash the complete file from its own bytes
try:
    dfd = os.open(os.path.dirname(temp), os.O_RDONLY | getattr(os, "O_DIRECTORY", 0))
    try:
        os.fsync(dfd)
    finally:
        os.close(dfd)
except OSError:
    pass
before = os.stat(temp)
if not stat.S_ISREG(before.st_mode):
    raise SystemExit("RECEIVER-FAIL: staged path is not a regular file")
h = hashlib.sha256()
with open(temp, "rb") as f:
    while True:
        b = f.read(8 * 1024 * 1024)
        if not b:
            break
        h.update(b)
after = os.stat(temp)
if (before.st_dev, before.st_ino) != (after.st_dev, after.st_ino):
    raise SystemExit("RECEIVER-FAIL: staged path changed during hashing")
print("RECEIVER-OK %s %d %d %d" % (h.hexdigest(), after.st_size,
      getattr(after, "st_blocks", -1), written))
"""

PUBLISH = r"""
import os, sys, stat, hashlib, ctypes, secrets
AT_FDCWD = -100
RENAME_NOREPLACE = 1

def fail(msg, code):
    print("PUBLISH-FAIL: " + msg)
    sys.exit(code)

def renameat2(src, dst):
    libc = ctypes.CDLL(None, use_errno=True)
    fn = getattr(libc, "renameat2", None)
    if fn is not None:
        r = fn(AT_FDCWD, os.fsencode(src), AT_FDCWD, os.fsencode(dst),
               ctypes.c_uint(RENAME_NOREPLACE))
    else:
        libc.syscall.restype = ctypes.c_long
        r = libc.syscall(276, ctypes.c_int(AT_FDCWD), ctypes.c_char_p(os.fsencode(src)),
                         ctypes.c_int(AT_FDCWD), ctypes.c_char_p(os.fsencode(dst)),
                         ctypes.c_uint(RENAME_NOREPLACE))
    if r != 0:
        e = ctypes.get_errno()
        raise OSError(e, os.strerror(e), dst)

temp, final, expected, nominal, stage = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4]), sys.argv[5]
# ---- 1. path validation: no traversal, no substitution, no symlinked dirs ----
if not (os.path.isabs(temp) and os.path.isabs(final) and os.path.isabs(stage)):
    fail("non-absolute-path", 20)
if os.path.dirname(temp) != stage or os.path.dirname(final) != os.path.dirname(stage):
    fail("path-outside-configured-dirs", 21)
base = os.path.basename(temp)
if not (base.startswith("debian-root-") and base.endswith(".img.partial")):
    fail("bad-staging-filename", 22)
if os.path.basename(final) != "debian-root.img":
    fail("bad-final-filename", 23)
if os.path.islink(stage) or os.path.realpath(stage) != stage:
    fail("staging-dir-symlink", 24)
parent = os.path.dirname(final)
if os.path.islink(parent) or os.path.realpath(parent) != parent:
    fail("final-parent-symlink", 25)
sd = os.stat(stage)
if not stat.S_ISDIR(sd.st_mode):
    fail("staging-not-directory", 26)
if os.path.lexists(final):
    fail("final-exists", 27)

verify = os.path.join(parent, ".debian-root-verify-" + secrets.token_hex(8) + ".img")
moved = False
fd0 = None
try:
    # ---- 2. open the staged inode WITHOUT following symlinks and freeze it ----
    try:
        fd0 = os.open(temp, os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0) | os.O_CLOEXEC)
    except OSError as e:
        fail("staging-open-failed:%s" % e.strerror, 29)
    st0 = os.fstat(fd0)
    if not stat.S_ISREG(st0.st_mode):
        fail("staged-not-regular", 30)
    if st0.st_size != nominal:
        fail("size-mismatch:%d" % st0.st_size, 31)
    if st0.st_nlink != 1:
        fail("unexpected-hardlinks:%d" % st0.st_nlink, 32)
    if sd.st_uid != st0.st_uid:
        fail("staging-owner-mismatch", 33)
    # root-owned and 0600 BEFORE the content is moved/hashed/visible
    os.fchown(fd0, 0, 0)
    os.fchmod(fd0, 0o600)
    os.fsync(fd0)
    # ---- 3. atomic move into the root-owned directory (path substitution ends) ----
    try:
        renameat2(temp, verify)
    except OSError as e:
        fail("staging-move-failed:%s" % e.strerror, 28)
    moved = True
    # ---- 4. prove the moved entry is exactly the frozen inode we opened ----
    try:
        fd1 = os.open(verify, os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0) | os.O_CLOEXEC)
    except OSError as e:
        fail("verify-open-failed:%s" % e.strerror, 29)
    try:
        st = os.fstat(fd1)
        if not stat.S_ISREG(st.st_mode):
            fail("staged-not-regular", 30)
        if st.st_size != nominal:
            fail("size-mismatch:%d" % st.st_size, 31)
        if st.st_nlink != 1:
            fail("unexpected-hardlinks:%d" % st.st_nlink, 32)
        if (st.st_dev, st.st_ino) != (st0.st_dev, st0.st_ino):
            fail("staging-inode-substituted", 34)
        h = hashlib.sha256()
        off = 0
        while off < st.st_size:
            b = os.pread(fd1, 1 << 20, off)
            if not b:
                fail("short-read", 34)
            h.update(b)
            off += len(b)
        if h.hexdigest() != expected:
            fail("sha256-mismatch", 35)
    finally:
        os.close(fd1)
    # ---- 5. atomic no-replace publication ----
    try:
        renameat2(verify, final)
    except OSError as e:
        fail("final-rename-failed:%s" % e.strerror, 36)
    moved = False
    try:
        dfd = os.open(parent, os.O_RDONLY | getattr(os, "O_DIRECTORY", 0))
        try:
            os.fsync(dfd)
        finally:
            os.close(dfd)
    except OSError:
        pass
    try:
        os.sync()
    except AttributeError:
        pass
    # ---- 6. final state assertions ----
    stf = os.lstat(final)
    if not stat.S_ISREG(stf.st_mode):
        fail("final-not-regular", 37)
    if stf.st_size != nominal:
        fail("final-size-mismatch:%d" % stf.st_size, 38)
    if stf.st_uid != 0 or stf.st_gid != 0 or stat.S_IMODE(stf.st_mode) != 0o600:
        fail("final-metadata-mismatch:%d:%d:%o" % (stf.st_uid, stf.st_gid, stat.S_IMODE(stf.st_mode)), 39)
    if (stf.st_ino, stf.st_dev) != (st.st_ino, st.st_dev):
        fail("final-inode-mismatch", 40)
    sv = os.statvfs("/")
    print("PUBLISH-OK size=%d blocks=%d inode=%d uid=%d gid=%d mode=%o sha256=%s avail=%d" % (
        stf.st_size, getattr(stf, "st_blocks", -1), stf.st_ino, stf.st_uid, stf.st_gid,
        stat.S_IMODE(stf.st_mode), expected, sv.f_bavail * sv.f_frsize))
finally:
    if fd0 is not None:
        try:
            os.close(fd0)
        except OSError:
            pass
    if moved:
        # failure before publication: return the exact bytes to the staging name
        try:
            renameat2(verify, temp)
            print("PUBLISH-NOTE: staged file returned to %s" % temp)
        except OSError:
            print("PUBLISH-NOTE: staged bytes kept at %s" % verify)
"""

# Offline simulation only (not the device publisher): same receiver + a simple
# local input-hash/rename used by --simulate-local on non-root hosts.
FINALIZE = r"""
import os, sys
temp, final, nominal = sys.argv[1], sys.argv[2], int(sys.argv[3])
if not os.path.exists(temp):
    raise SystemExit("FINALIZE-FAIL: temp missing")
if os.path.lexists(final):
    raise SystemExit("FINALIZE-FAIL: final path already exists (refusing to overwrite)")
st = os.stat(temp)
if st.st_size != nominal:
    raise SystemExit("FINALIZE-FAIL: temp size %d != %d" % (st.st_size, nominal))
ino, dev = st.st_ino, st.st_dev
try:
    os.link(temp, final)          # offline no-clobber publish
except FileExistsError:
    raise SystemExit("FINALIZE-FAIL: final path appeared concurrently")
st2 = os.stat(final)
if (st2.st_ino, st2.st_dev) != (ino, dev):
    raise SystemExit("FINALIZE-FAIL: published inode mismatch")
os.unlink(temp)
try:
    os.sync()
except AttributeError:
    pass
st3 = os.stat(final)
print("FINALIZED %d %d %d" % (st3.st_size, getattr(st3, "st_blocks", -1), st3.st_ino))
"""

SETUP_SCRIPT = r"""
set -e
install -d -m 0755 /var/lib/debian
install -d -m 0750 -o pmos -g pmos /var/lib/debian/staging
echo "SETUP-OK"
ls -ld /var/lib/debian /var/lib/debian/staging
"""

RENAMEAT2_PROBE = (
    'import ctypes, os\n'
    'libc = ctypes.CDLL(None, use_errno=True)\n'
    'libc.syscall.restype = ctypes.c_long\n'
    'r = libc.syscall(276, ctypes.c_int(-100), ctypes.c_char_p(b"/nonexistent-gate1-a"),\n'
    '                 ctypes.c_int(-100), ctypes.c_char_p(b"/nonexistent-gate1-b"),\n'
    '                 ctypes.c_uint(1))\n'
    'e = ctypes.get_errno()\n'
    'print("RENAMEAT2=" + ("YES" if e in (2, 13, 20, 40) else "NO" if e == 38 else "ERR:" + str(e)))\n'
    'print("OPREAD=" + str(hasattr(os, "pread")))\n'
    'print("ONOFOLLOW=" + str(hasattr(os, "O_NOFOLLOW")))\n'
)


def die(msg, code=1):
    print("ERROR: " + msg, file=sys.stderr)
    sys.exit(code)


def human(n):
    return "%.3f GiB (%d B)" % (n / 1024.0 ** 3, n)


def ssh_base(args, tty=False):
    if tty:
        cmd = ["ssh", "-t", "-i", args.key,
               "-o", "StrictHostKeyChecking=yes",
               "-o", "UserKnownHostsFile=" + args.known_hosts,
               "-o", "ConnectTimeout=10"]
    else:
        cmd = ["ssh", "-i", args.key,
               "-o", "StrictHostKeyChecking=yes",
               "-o", "UserKnownHostsFile=" + args.known_hosts,
               "-o", "BatchMode=yes",
               "-o", "ConnectTimeout=10",
               "-o", "ServerAliveInterval=15",
               "-o", "Compression=no"]
    return cmd + [args.host]


def ssh_run(args, remote_script, timeout=60):
    cmd = ssh_base(args) + ["sh -c " + shlex.quote(remote_script)]
    p = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=timeout)
    return p.returncode, p.stdout.decode("utf-8", "replace"), p.stderr.decode("utf-8", "replace")


def ssh_sudo_interactive(args, remote_command):
    """Run one privileged command with a TTY so sudo can prompt; owner types password."""
    cmd = ssh_base(args, tty=True, batch=False) + ["sudo " + remote_command]
    print(">> ssh -t %s 'sudo ...'" % args.host)
    return subprocess.call(cmd)


def scan_image(path, expected_size, expected_sha, chunk):
    print("Scanning %s (%.2f GiB) for SHA-256 and sparse extents ..." %
          (path, expected_size / 1024.0 ** 3))
    h = hashlib.sha256()
    offsets = []
    zero = bytes(chunk)
    total = 0
    t0 = time.time()
    with open(path, "rb") as f:
        idx = 0
        while True:
            b = f.read(chunk)
            if not b:
                break
            h.update(b)
            if len(b) != chunk:
                die("final chunk is short; artifact size is not a multiple of the chunk size")
            if b != zero:
                offsets.append(idx)
            idx += 1
            total += len(b)
            if idx % 1024 == 0:
                print("  ... %5d MiB scanned (%.1f s)" % (total >> 20, time.time() - t0),
                      file=sys.stderr)
    if total != expected_size:
        die("local image size %d != frozen size %d" % (total, expected_size))
    digest = h.hexdigest()
    if digest != expected_sha:
        die("local image SHA-256 mismatch:\n  got      %s\n  expected %s" % (digest, expected_sha))
    print("  local SHA-256 OK: %s" % digest)
    print("  non-zero 1 MiB chunks: %d of %d (max %.3f MiB written; holes preserved)" %
          (len(offsets), idx, len(offsets) * chunk / 1024.0 ** 2))
    return digest, offsets


def parse_kv(text):
    out = {}
    for line in text.splitlines():
        if "=" in line and not line.startswith(" ") and not line.startswith("/"):
            k, v = line.split("=", 1)
            out[k.strip()] = v.strip()
    return out


def preflight_remote(args, need_bytes, execute):
    stage, final = args.stage_dir, args.final_path
    script = (
        'echo "AVAIL=$(df -B1 / | awk \'NR==2{print $4}\')"\n'
        'echo "FSINODES=$(df -i / | awk \'NR==2{print $4}\')"\n'
        'if command -v python3 >/dev/null 2>&1; then echo "PYTHON3=YES"; else echo "PYTHON3=NO"; fi\n'
        'if command -v sha256sum >/dev/null 2>&1; then echo "SHA256SUM=YES"; else echo "SHA256SUM=NO"; fi\n'
        'python3 -c \'import os,sys; print("PYVER="+sys.version.split()[0]); '
        'print("OSLINK="+str(hasattr(os,"link"))); print("OSDIR="+str(hasattr(os,"O_DIRECTORY"))); '
        'print("OPREAD="+str(hasattr(os,"pread"))); print("ONOFOLLOW="+str(hasattr(os,"O_NOFOLLOW")))\' 2>&1 || true\n'
        'python3 -c ' + shlex.quote(RENAMEAT2_PROBE) + ' 2>&1 || true\n'
        'if [ -d %s ]; then echo "STAGING=EXISTS"; if [ -w %s ]; then echo "STAGING_WRITABLE=YES"; '
        'else echo "STAGING_WRITABLE=NO"; fi; '
        'if [ -L %s ]; then echo "STAGING_SYMLINK=YES"; else echo "STAGING_SYMLINK=NO"; fi; '
        'echo "STAGING_REAL=$(readlink -f %s 2>/dev/null)"; '
        'else echo "STAGING=ABSENT"; echo "STAGING_SYMLINK=NO"; fi\n'
        'if [ -d "$(dirname %s)" ]; then echo "PARENT=EXISTS"; '
        'if [ -L "$(dirname %s)" ]; then echo "PARENT_SYMLINK=YES"; else echo "PARENT_SYMLINK=NO"; fi; '
        'if [ -e %s ]; then echo "FINAL=EXISTS"; else echo "FINAL=ABSENT"; fi; '
        'else echo "PARENT=ABSENT"; echo "PARENT_SYMLINK=NO"; echo "FINAL=ABSENT"; fi\n'
        'findmnt -T /var/lib -o TARGET,SOURCE,FSTYPE,OPTIONS -n 2>/dev/null || true\n'
        'df -B1 / | tail -1\n'
        'df -i / | tail -1\n'
    ) % (stage, stage, stage, stage, final, final, final)
    rc, out, err = ssh_run(args, script, timeout=60)
    if rc != 0:
        die("read-only device preflight failed (rc=%d):\n%s\n%s" % (rc, out, err))
    print("Device preflight (read-only):\n" + out.rstrip())
    kv = parse_kv(out)
    if kv.get("FINAL") == "EXISTS":
        die("refusing: final path %s already exists (never overwrite)" % final)
    if kv.get("FINAL") != "ABSENT":
        die("refusing: cannot establish that the final path is absent")
    if kv.get("PYTHON3") != "YES":
        die("refusing: python3 not available on the device")
    if kv.get("SHA256SUM") != "YES":
        die("refusing: sha256sum not available on the device")
    if kv.get("OPREAD") != "True" or kv.get("ONOFOLLOW") != "True":
        die("refusing: device python3 lacks os.pread/os.O_NOFOLLOW")
    if kv.get("RENAMEAT2") != "YES":
        die("refusing: renameat2(RENAME_NOREPLACE) is not available on the device kernel")
    if kv.get("STAGING") != "EXISTS":
        if execute:
            die("refusing: staging directory %s does not exist.\n"
                "  Owner must run --setup once (privileged, interactive) after GATE-1 approval." % stage)
        print("NOTICE: staging directory %s is absent; the owner --setup step is required"
              " before a real transfer." % stage)
    else:
        if kv.get("STAGING_SYMLINK") != "NO":
            die("refusing: staging directory is a symlink")
        if kv.get("STAGING_WRITABLE") != "YES":
            if execute:
                die("refusing: staging directory %s is not writable by the transfer user" % stage)
            print("NOTICE: staging directory is not writable by the transfer user; check --setup")
    if kv.get("PARENT_SYMLINK") == "YES":
        die("refusing: the final path's parent directory is a symlink")
    avail = int(kv.get("AVAIL", "0"))
    print("Available on / before transfer: %s" % human(avail))
    print("Upper bound of bytes to write:  %s" % human(need_bytes))
    if avail - need_bytes < args.reserve + args.margin:
        die("refusing: transfer would break the safety reserve\n"
            "  available=%s  needed=%s  reserve=%s  margin=%s" %
            (human(avail), human(need_bytes), human(args.reserve), human(args.margin)))
    return avail


def transfer(args, offsets, chunk, nominal, temp_path):
    cmd = ssh_base(args) + ["python3", "-u", "-c", RECEIVER, temp_path, str(nominal)]
    print("Starting sparse stream to %s ..." % temp_path)
    p = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                         stderr=subprocess.PIPE)
    sent = 0
    broken = None
    try:
        with open(args.image, "rb") as src:
            p.stdin.write(struct.pack("<Q", nominal))
            for i, off_idx in enumerate(offsets):
                src.seek(off_idx * chunk)
                data = src.read(chunk)
                p.stdin.write(struct.pack("<QII", off_idx * chunk, len(data), 0))
                p.stdin.write(data)
                sent += len(data)
                if i % 50 == 0:
                    print("  ... %5.1f MiB streamed (%.1f%%)" %
                          (sent / 1024.0 ** 2, 100.0 * (i + 1) / max(1, len(offsets))),
                          file=sys.stderr)
            p.stdin.write(struct.pack("<QII", 0xFFFFFFFFFFFFFFFF, 0, 0))
            p.stdin.close()
    except BrokenPipeError:
        broken = "receiver closed the stream early (device-side failure)"
    finally:
        try:
            p.stdin.close()
        except Exception:
            pass
    out = p.stdout.read().decode("utf-8", "replace")
    err = p.stderr.read().decode("utf-8", "replace")
    rc = p.wait()
    print(out.rstrip())
    if err.strip():
        print(err.rstrip(), file=sys.stderr)
    if broken:
        die("%s; the staging file (if any) must be cleaned up" % broken)
    if rc != 0:
        die("receiver failed (rc=%d); re-stage from the beginning" % rc)
    m = re.search(r"RECEIVER-OK ([0-9a-f]{64}) (\d+) (-?\d+) (\d+)", out)
    if not m:
        die("receiver output did not contain a verification line")
    return m.group(1), int(m.group(2)), int(m.group(3)), int(m.group(4))


def publish_remote(args, temp_path, sha):
    remote = ("python3 -u -c " + shlex.quote(PUBLISH) + " " +
              " ".join(shlex.quote(x) for x in
                       (temp_path, args.final_path, sha, str(args.expected_size), args.stage_dir)))
    print("Privileged publish: sudo python3 -u -c <publisher> <temp> <final> <sha> <size> <stage>")
    return ssh_sudo_interactive(args, remote)


def local_simulate(args, offsets, chunk, nominal, expected_sha):
    sim_dir = os.path.abspath(args.simulate_local)
    os.makedirs(sim_dir, exist_ok=True)
    temp = os.path.join(sim_dir, "debian-root-" + expected_sha[:8] + "-sim.partial")
    final = os.path.join(sim_dir, "debian-root.img")
    for f in (temp, final):
        if os.path.exists(f):
            os.unlink(f)
    print("[simulate-local] receiving into %s" % temp)
    receiver_py = sys.executable or "python"
    p = subprocess.Popen([receiver_py, "-u", "-c", RECEIVER, temp, str(nominal)],
                         stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    broken = None
    try:
        with open(args.image, "rb") as src:
            p.stdin.write(struct.pack("<Q", nominal))
            for off_idx in offsets:
                src.seek(off_idx * chunk)
                data = src.read(chunk)
                p.stdin.write(struct.pack("<QII", off_idx * chunk, len(data), 0))
                p.stdin.write(data)
            p.stdin.write(struct.pack("<QII", 0xFFFFFFFFFFFFFFFF, 0, 0))
            p.stdin.close()
    except BrokenPipeError:
        broken = "local receiver closed the stream early"
    finally:
        try:
            p.stdin.close()
        except Exception:
            pass
    out = p.stdout.read().decode(); err = p.stderr.read().decode()
    rc = p.wait()
    print(out.rstrip())
    if broken:
        die("%s: %s %s" % (broken, out.strip(), err.strip()))
    if rc != 0:
        die("local receiver failed: %s" % err)
    m = re.search(r"RECEIVER-OK ([0-9a-f]{64}) (\d+) (-?\d+) (\d+)", out)
    if not m or m.group(1) != expected_sha:
        die("local receiver hash mismatch")
    print("[simulate-local] received SHA-256 OK, size=%s" % m.group(2))
    fcmd = [receiver_py, "-u", "-c", FINALIZE, temp, final, str(nominal)]
    p2 = subprocess.run(fcmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    print(p2.stdout.decode().rstrip())
    if p2.returncode != 0:
        die("local finalize failed: %s" % p2.stderr.decode())
    h = hashlib.sha256()
    with open(final, "rb") as f:
        while True:
            b = f.read(8 * 1024 * 1024)
            if not b:
                break
            h.update(b)
    if h.hexdigest() != expected_sha:
        die("local published-file hash mismatch")
    print("[simulate-local] received + local no-clobber publish OK. The real"
          " privileged publisher is exercised in the offline ext4 lab.")
    return True


def verify_remote(args):
    final = args.final_path
    script = (
        'if [ -e %s ]; then echo "FINAL=PRESENT"; '
        'stat -c "final_size=%%s final_blocks=%%b final_mode=%%a final_uid=%%u final_gid=%%g" %s; '
        'else echo "FINAL=ABSENT"; fi\n'
        'df -B1 / | tail -1\n'
        'df -i / | tail -1\n'
        'echo "note: full sha256sum of the final image requires a TTY sudo, see the procedure"\n'
    ) % (final, final)
    rc, out, err = ssh_run(args, script)
    print(out.rstrip())
    if rc != 0:
        die("verify failed (rc=%d): %s" % (rc, err))
    return 0


def main():
    ap = argparse.ArgumentParser(description="GATE-1 sparse-preserving image transfer (owner-executed)")
    ap.add_argument("--image", default=IMAGE_DEFAULT)
    ap.add_argument("--expected-sha", default=SHA_DEFAULT)
    ap.add_argument("--expected-size", type=int, default=SIZE_DEFAULT)
    ap.add_argument("--chunk", type=int, default=CHUNK_DEFAULT)
    ap.add_argument("--host", default="pmos@172.16.42.1")
    ap.add_argument("--key", default=r".sshwork/id_ed25519")
    ap.add_argument("--known-hosts", default=r".sshwork/known_hosts.usb")
    ap.add_argument("--stage-dir", default=STAGE_DEFAULT)
    ap.add_argument("--final-path", default=FINAL_DEFAULT)
    ap.add_argument("--reserve", type=int, default=RESERVE_DEFAULT)
    ap.add_argument("--margin", type=int, default=MARGIN_DEFAULT)
    ap.add_argument("--setup", action="store_true",
                    help="OWNER, privileged: create /var/lib/debian and staging (interactive sudo)")
    ap.add_argument("--execute", action="store_true",
                    help="actually transfer to staging (requires separate GATE-1 approval)")
    ap.add_argument("--publish-only", default=None, metavar="TEMP_PATH",
                    help="OWNER: publish an already verified staging *.partial file (interactive sudo)")
    ap.add_argument("--verify", action="store_true", help="read-only final-state check")
    ap.add_argument("--simulate-local", default=None, metavar="DIR",
                    help="offline receiver self-test into DIR; no SSH and no device access")
    args = ap.parse_args()

    if args.simulate_local:
        digest, offsets = scan_image(args.image, args.expected_size, args.expected_sha, args.chunk)
        local_simulate(args, offsets, args.chunk, args.expected_size, digest)
        return 0

    if args.setup:
        print("GATE-1 privileged setup (owner interactive; creates /var/lib/debian and staging)")
        rc = ssh_sudo_interactive(args, "sh -c " + shlex.quote(SETUP_SCRIPT))
        if rc != 0:
            die("setup step returned %d" % rc)
        print("SETUP COMPLETED — next separate step: --execute")
        return 0

    if args.publish_only:
        print("GATE-1 privileged publish of an already verified staging file (owner interactive sudo)")
        print("  staging file  : %s" % args.publish_only)
        print("  expected SHA  : %s" % args.expected_sha)
        rc = publish_remote(args, args.publish_only, args.expected_sha)
        if rc != 0:
            die("publish step returned %d — inspect staging/final state before retrying" % rc)
        print("PUBLISH COMPLETED — next separate step: --verify")
        return 0

    if args.verify:
        return verify_remote(args)

    if not os.path.isfile(args.image):
        die("image not found: %s" % args.image)
    if args.chunk <= 0 or args.chunk % 4096 != 0:
        die("--chunk must be a positive multiple of 4096")
    size = os.path.getsize(args.image)
    if size != args.expected_size:
        die("image size %d != frozen size %d" % (size, args.expected_size))

    print("=" * 78)
    print("GATE-1 SPARSE TRANSFER — %s" %
          ("EXECUTE (DEVICE WRITE)" if args.execute else "DRY-RUN (read-only)"))
    print("=" * 78)
    print("image      : %s" % args.image)
    print("frozen size: %d B (%.2f GiB)" % (size, size / 1024.0 ** 3))
    print("frozen sha : %s" % args.expected_sha)
    print("stage dir  : %s" % args.stage_dir)
    print("final path : %s" % args.final_path)
    print("target     : %s" % args.host)

    digest, offsets = scan_image(args.image, args.expected_size, args.expected_sha, args.chunk)
    need = len(offsets) * args.chunk
    print("Transfer plan: %d non-zero chunks of %d B = %s to write (holes remain holes)" %
          (len(offsets), args.chunk, human(need)))

    avail = preflight_remote(args, need, args.execute)
    if not args.execute:
        print("\nDRY-RUN ONLY — no device write was attempted.")
        print("Owner sequence after separate GATE-1 approval (each step separate):")
        print("  1) python %s --setup" % os.path.basename(__file__))
        print("  2) python %s --execute" % os.path.basename(__file__))
        print("  3) python %s --publish-only <the printed staging path>"
              % os.path.basename(__file__))
        print("  4) python %s --verify" % os.path.basename(__file__))
        return 0

    stamp = time.strftime("%Y%m%dT%H%M%SZ", time.gmtime())
    temp_path = "%s/debian-root-%s-%s.img.partial" % (args.stage_dir, digest[:8], stamp)
    print("Unique staging path: %s" % temp_path)

    rec_sha, rec_size, rec_blocks, rec_written = transfer(
        args, offsets, args.chunk, args.expected_size, temp_path)
    print("Receiver SHA-256 : %s" % rec_sha)
    print("Receiver size    : %d B, blocks=%d, data written=%d B" % (rec_size, rec_blocks, rec_written))
    if rec_sha != digest:
        die("DEVICE SHA-256 MISMATCH — NOT publishing. Staging file left for cleanup.")
    if rec_size != args.expected_size:
        die("DEVICE SIZE MISMATCH — NOT publishing.")
    print("\nTRANSFER VERIFIED. The image is at a *.partial staging path and is NOT")
    print("visible to the boot wrapper.")
    print("Cleanup after an interrupted/failed run (exact file only):")
    print("  ssh %s 'rm -f %s'" % (args.host, temp_path))
    print("\nNEXT SEPARATE OWNER STEP (privileged, interactive):")
    print("  python %s --publish-only %s" % (os.path.basename(__file__), temp_path))
    return 0


if __name__ == "__main__":
    sys.exit(main())
