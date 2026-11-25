import sys, hashlib, os
ok=bad=missing=0
for line in sys.stdin:
    line=line.strip()
    if not line: continue
    h,p=line.split(None,1)
    p=p.strip()
    if p.startswith('./'): p=p[2:]
    fp=os.path.join('/lib/firmware',p)
    try:
        d=hashlib.sha256()
        with open(fp,'rb') as f:
            for b in iter(lambda: f.read(1<<20), b''): d.update(b)
        if d.hexdigest()==h: ok+=1
        else: bad+=1; print('BAD',p,d.hexdigest(),h)
    except FileNotFoundError:
        missing+=1; print('MISSING',p)
print('DEVICE-FIRMWARE-CHECK ok=%d bad=%d missing=%d total=%d' % (ok,bad,missing,ok+bad+missing))