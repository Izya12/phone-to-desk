import struct, sys, re
FDT_MAGIC=0xD00DFEED
def parse(path):
    b=open(path,'rb').read()
    magic,totalsize,off_struct,off_strings,off_rsv,ver,lc,cpuid,size_strings,size_struct=struct.unpack_from('>10I',b,0)
    strings=b[off_strings:off_strings+size_strings]
    pos=off_struct; stack=[]; nodes=[]
    cur=None
    while True:
        tok=struct.unpack_from('>I',b,pos)[0]; pos+=4
        if tok==1:
            end=b.index(b'\0',pos); name=b[pos:end].decode('utf-8','replace'); pos=(end+4)&~3
            path='' if not stack else stack[-1]
            if name: path=path+'/'+name
            stack.append(path); cur={'path':path,'props':{}}; nodes.append(cur)
        elif tok==2:
            stack.pop()
        elif tok==3:
            ln,noff=struct.unpack_from('>II',b,pos); pos+=8
            nend=strings.index(b'\0',noff); pname=strings[noff:nend].decode()
            val=b[pos:pos+ln]; pos=(pos+ln+3)&~3
            if cur is not None: cur['props'][pname]=val
        elif tok==4: pass
        elif tok==9: break
        else: raise SystemExit('bad token %d'%tok)
    return nodes
nodes=parse(sys.argv[1])
def s(v):
    if v is None: return None
    try: return v.rstrip(b'\0').decode('utf-8','replace')
    except: return v.hex()
def u32(v):
    return struct.unpack('>%dI'%(len(v)//4),v[:len(v)//4*4]) if len(v)>=4 else ()
pats=sys.argv[2:]
for n in nodes:
    p=n['path']
    if pats and not any(re.search(x,p) for x in pats): continue
    props=n['props']
    comp=s(props.get('compatible'))
    st=s(props.get('status'))
    ph=u32(props.get('phandle',b''))
    reg=props.get('reg')
    extra=''
    if comp: extra+=' compatible='+comp.replace('\0',',')
    if st: extra+=' status='+st
    if ph: extra+=' phandle=%d'%ph[0]
    if 'clock-frequency' in props: extra+=' cf=%d'%struct.unpack('>I',props['clock-frequency'][:4])[0]
    print(p+extra)
