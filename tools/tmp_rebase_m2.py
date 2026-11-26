import shutil
from pathlib import Path

# 1) M2 RMI4 reset patch -> patches/kernel/panel/0001...
panel_dir = Path('patches/kernel/panel')
panel_dir.mkdir(parents=True, exist_ok=True)
shutil.copyfile('tools/hardware/rmi-i2c-reset.patch',
                panel_dir / '0001-input-rmi4-add-i2c-reset-gpio.patch')

series = Path('patches/kernel/series')
lines = series.read_text(encoding='utf-8').splitlines()
entry = 'panel/0001-input-rmi4-add-i2c-reset-gpio.patch'
if entry not in lines:
    lines.append(entry)
    series.write_text('\n'.join(lines) + '\n', encoding='utf-8', newline='\n')
    print('series updated')

# 2) replace the base DTSI with the M2 SXMO DTB source (keep DP-2p one)
base = Path('dts/guacamoleb/base-working.dtsi')
if not Path('dts/guacamoleb/base-dp2p.dtsi').exists():
    shutil.copyfile(base, 'dts/guacamoleb/base-dp2p.dtsi')
    print('saved base-dp2p.dtsi')

dts = Path('dts/guacamoleb/base-m2-sxmo.dts').read_text(encoding='utf-8')
# strip the /dts-v1/; directive: this file becomes an include
lines = dts.splitlines()
out = []
for ln in lines:
    if ln.strip() == '/dts-v1/;':
        continue
    out.append(ln)
base.write_text('\n'.join(out) + '\n', encoding='utf-8', newline='\n')
print('base-working.dtsi replaced with M2 SXMO source,', len(out), 'lines')

# 3) point the DTB build baseline at the M2 DTB
bd = Path('tools/bringup/build_dtb.py')
t = bd.read_text(encoding='utf-8')
old = 'BASE_DTB = ROOT / "build" / "panel-dtb" / "sm8150-oneplus-guacamoleb-panel.dtb"'
new = 'BASE_DTB = ROOT / "build" / "m2-sxmo" / "dtb"'
if old in t:
    t = t.replace(old, new)
    bd.write_text(t, encoding='utf-8', newline='\n')
    print('build_dtb baseline -> M2 SXMO DTB')
elif new in t:
    print('build_dtb baseline already M2')
else:
    print('WARN: baseline line not found')
