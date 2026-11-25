import struct, sys
MAGIC=b"\xd0\x0d\xfe\xed"
class Fdt:
    def __init__(self,data):
        (magic,total,off_struct,off_strings,off_rsv,version,last_comp,boot_cpuid,size_strings,size_struct)=struct.unpack(">10I",data[:40])
        assert magic==0xD00DFEED
        self.struct=data[off_struct:off_struct+size_struct]
        self.strings=data[off_strings:off_strings+size_strings]
    def name_at(self,off):
        end=self.strings.find(b"\0",off); return self.strings[off:end].decode("ascii","replace")
    def nodes(self):
        stack=[];pos=0;s=self.struct;path=""
        while pos+4<=len(s):
            (tok,)=struct.unpack_from(">I",s,pos);pos+=4
            if tok==1:
                end=s.find(b"\0",pos);name=s[pos:end].decode("ascii","replace");pos=(end+4)&~3
                stack.append(name);path="/"+"/".join([p for p in stack if p]);yield path,{}
            elif tok==2:
                if stack:stack.pop()
            elif tok==3:
                ln,nameoff=struct.unpack_from(">II",s,pos);pos+=8
                val=s[pos:pos+ln];pos=(pos+ln+3)&~3;yield path,{self.name_at(nameoff):val}
            elif tok==4:continue
            elif tok==9:break
def collect(d):
    t={}
    for p,pr in Fdt(d).nodes(): t.setdefault(p,{}).update(pr)
    return t
def text(raw):
    if not raw: return ""
    if all(32<=b<127 or b==0 for b in raw): return raw.rstrip(b"\0").decode("ascii","replace").replace("\0",", ")
    if len(raw)%4==0: return " ".join("0x%08x"%w for w in struct.unpack(">%dI"%(len(raw)//4),raw))
    return raw.hex()
d=open(sys.argv[1],"rb").read()
t=collect(d)
print("nodes",len(t))
# find any node whose compatible mentions wcn3990
for p,pr in t.items():
    c=pr.get("compatible",b"")
    if b"wcn3990" in c or p.endswith("/bluetooth"):
        print("\n=== "+p)
        for k in sorted(pr): print("    %s = %s"%(k,text(pr[k])))
uart="/soc@0/geniqup@cc0000/serial@c8c000"
if uart in t:
    print("\n=== "+uart)
    for k in sorted(t[uart]): print("    %s = %s"%(k,text(t[uart][k])))
else:
    print("\nUART node %s not found; candidates:"%uart)
    for p in t:
        if "c8c000" in p or ("serial@" in p and "soc@0" in p): print("   ",p)
for p in t:
    if "qup-uart13" in p:
        print("\n=== "+p)
        for k in sorted(t[p]): print("    %s = %s"%(k,text(t[p][k])))
print("\n=== aliases")
for k in sorted(t.get("/aliases",{})): print("    %s = %s"%(k,text(t["/aliases"][k])))
