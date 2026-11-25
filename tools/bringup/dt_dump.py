import struct, sys, re
def parse(path):
    b=open(path,'rb').read()
    magic,totalsize,off_struct,off_strings,off_rsv,ver,lc,cpuid,size_strings,size_struct=struct.unpack_from('>10I',b,0)
    strings=b[off_strings:off_strings+size_strings]
    pos=off_struct; stack=[]; nodes=[]; cur=None
    while True:
        tok=struct.unpack_from('>I',b,pos)[0]; pos+=4
        if tok==1:
            end=b.index(b'\0',pos); name=b[pos:end].decode('utf-8','replace'); pos=(end+4)&~3
            path='' if not stack else stack[-1]
            if name: path=path+'/'+name
            stack.append(path); cur={'path':path,'props':{}}; nodes.append(cur)
        elif tok==2: stack.pop()
        elif tok==3:
            ln,noff=struct.unpack_from('>II',b,pos); pos+=8
            nend=strings.index(b'\0',noff); pname=strings[noff:nend].decode()
            val=b[pos:pos+ln]; pos=(pos+ln+3)&~3
            if cur is not None: cur['props'][pname]=val
        elif tok==4: pass
        elif tok==9: break
        else: raise SystemExit('bad token %d'%tok)
    return nodes
def fmt(v):
    if v is None: return None
    if not v: return '[]'
    try:
        t=v.rstrip(b'\0').decode('utf-8')
        if all(32<=ord(c)<127 or c in '\t\n' for c in t) and t: return repr(t)
    except: pass
    if len(v)%4==0 and len(v)<=64:
        return '<'+' '.join(str(x) for x in struct.unpack('>%dI'%(len(v)//4),v))+'>'
    return v.hex()
nodes=parse(sys.argv[1])
sel=sys.argv[2:]
for n in nodes:
    p=n['path']
    hit=any((x.startswith('=') and p==x[1:]) or (not x.startswith('=') and re.search(x,p)) for x in sel)
    if not hit: continue
    print('### '+p)
    for k,v in n['props'].items(): print('  %s = %s'%(k,fmt(v)))
