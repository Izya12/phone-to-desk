import gzip
import hashlib
import pathlib
import shutil
import tarfile

base = pathlib.Path("artifacts/anydesk")
base.mkdir(parents=True, exist_ok=True)

# 1) gzip the Debian rootfs tarball
raw = base / "debian-rootfs.tar"
gz = base / "debian-rootfs.tar.gz"
if not gz.exists() or gz.stat().st_size == 0:
    with raw.open("rb") as fi, gzip.open(gz, "wb", compresslevel=6) as fo:
        shutil.copyfileobj(fi, fo)
print("rootfs.tar.gz:", gz.stat().st_size, hashlib.sha256(gz.read_bytes()).hexdigest()[:16])

# 2) extract the AnyDesk binary from the official tarball
ad_tgz = base / "anydesk-8.1.1-arm64.tar.gz"
bundle = base / "bundle"
bundle.mkdir(exist_ok=True)
bin_out = bundle / "anydesk"
if not bin_out.exists():
    with tarfile.open(ad_tgz, "r:gz") as tf:
        member = next(m for m in tf.getmembers() if m.name.endswith("/anydesk") and m.isfile())
        with tf.extractfile(member) as src, bin_out.open("wb") as dst:
            shutil.copyfileobj(src, dst)
    bin_out.chmod(0o755)
print("anydesk binary:", bin_out.stat().st_size, hashlib.sha256(bin_out.read_bytes()).hexdigest()[:16])

# 3) copy rootfs gz into the bundle
shutil.copy2(gz, bundle / "debian-rootfs.tar.gz")

# 4) bundle tarball
out = base / "anydesk-bundle.tar.gz"
with tarfile.open(out, "w:gz") as tf:
    tf.add(bundle / "anydesk", arcname="anydesk-bundle/anydesk")
    tf.add(bundle / "debian-rootfs.tar.gz", arcname="anydesk-bundle/debian-rootfs.tar.gz")
data = out.read_bytes()
print("bundle:", out.stat().st_size, hashlib.sha256(data).hexdigest())
