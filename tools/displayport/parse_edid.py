import sys
b=bytes.fromhex(open(r'C:\AI\phone-to-desk\artifacts\displayport\20261122-dp\edid.bin','rb').read().hex())
def dtd(d, off):
    pclk=(d[off+1]<<8)|d[off]
    if pclk==0: return None
    ha=d[off+2]|((d[off+4]&0xF0)<<4); hb=d[off+3]|((d[off+4]&0x0F)<<8)
    va=d[off+5]|((d[off+7]&0xF0)<<4); vb=d[off+6]|((d[off+7]&0x0F)<<8)
    hso=d[off+8]|(((d[off+11]>>6)&3)<<8); hsw=d[off+9]|(((d[off+11]>>4)&3)<<8)
    vso=(d[off+10]>>4)|(((d[off+11]>>2)&3)<<4); vsw=d[off+10]&0x0F|((d[off+11]&3)<<4)
    h=ha+hb; v=va+vb
    return f"{ha}x{va}@{round(pclk*10000/h/v)} pclk={pclk*10}kHz htot={h} vtot={v} hso={hso} hsw={hsw} vso={vso} vsw={vsw}"
print("base DTDs:")
for k in range(4):
    r=dtd(b,54+18*k)
    if r: print(" ",r)
print("extensions:", b[126], "checksum ok:", sum(b[:128])%256==0)
off=128
for e in range(b[126]):
    blk=b[off:off+128]; off+=128
    print(f"ext{e} tag={blk[0]:#x} rev={blk[1]}")
    if blk[0]==2:
        sdt=blk[2]
        if sdt: 
            for k in range(min(sdt,4)):
                r=dtd(blk,2+18*k)
                if r: print("  DTD:",r)
        # CEA data blocks
        p=4; end=127 if sdt==0 else 2+18*sdt
        p=4 if sdt==0 else 2+18*sdt
        while p<end:
            tagh=blk[p]; ln=tagh&0x1f
            if ln==0: break
            if (tagh>>5)==2 and p+1<end:
                svd=[v&0x7f for v in blk[p+1:p+1+ln]]
                print("  Video SVDs:",svd)
            if (tagh>>5)==3 and p+1<end:
                oui=blk[p+1:p+4]
                if oui==b'\x03\x0c\x00': print("  HDMI VSDB")
            p+=1+ln
