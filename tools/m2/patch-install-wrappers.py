import hashlib
import pathlib
import re

def sha(p):
    return hashlib.sha256(pathlib.Path(p).read_bytes()).hexdigest()

desktop_sh = sha("tools/m2/install-desktop-packages.sh")
any_sh = sha("tools/m2/install-anydesk-chroot.sh")
bundle = sha("artifacts/anydesk/anydesk-bundle.tar.gz")
print("desktop_sh =", desktop_sh)
print("any_sh     =", any_sh)
print("bundle     =", bundle)

p = pathlib.Path("tools/m2/install-desktop-packages.ps1")
t = p.read_text(encoding="utf-8")
t = re.sub(r'\$expected = "[0-9a-f]{64}"', f'$expected = "{desktop_sh}"', t, count=1)
p.write_text(t, encoding="utf-8")

p = pathlib.Path("tools/m2/install-anydesk-chroot.ps1")
t = p.read_text(encoding="utf-8")
t = re.sub(r'\$scriptSha = "[0-9a-f]{64}"', f'$scriptSha = "{any_sh}"', t, count=1)
t = re.sub(r'\$bundleSha = "[0-9a-f]{64}"', f'$bundleSha = "{bundle}"', t, count=1)
p.write_text(t, encoding="utf-8")
print("patched wrappers")
