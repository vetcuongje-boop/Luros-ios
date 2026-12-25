import struct,hashlib,sys
from insp import cmds
src,dst,ident=sys.argv[1:]
d=bytearray(open(src,'rb').read());ident=ident.encode()+b'\0'
n,sz=struct.unpack_from('<II',d,16);first=1<<62;text=None;le=None
for c,o,s in cmds(d):
    assert c!=0x1d
    if c==0x19:
        name=bytes(d[o+8:o+24]).strip(b'\0')
        if name==b'__TEXT': text=struct.unpack_from('<Q',d,o+48)[0]
        if name==b'__LINKEDIT': le=o
        for i in range(struct.unpack_from('<I',d,o+64)[0]):
            f=struct.unpack_from('<I',d,o+72+80*i+48)[0]
            if f: first=min(first,f)
assert 32+sz+16<=first and not any(d[32+sz:32+sz+16])
d+=b'\0'*(-len(d)%16);limit=len(d)
req=struct.pack('>III',0xfade0c01,12,0)
pages=(limit+4095)//4096;hdr=88;io=hdr;ho=io+len(ident)+64;cdl=ho+32*pages;total=12+16+cdl+len(req);room=(total+15)//16*16
struct.pack_into('<4I',d,32+sz,0x1d,16,limit,room);struct.pack_into('<II',d,16,n+1,sz+16)
fo=struct.unpack_from('<Q',d,le+40)[0];fs=limit+room-fo
struct.pack_into('<Q',d,le+48,fs);struct.pack_into('<Q',d,le+32,(fs+16383)//16384*16384)
cd=struct.pack('>IIIIIIIIIBBBBIIIIQQQQ',0xfade0c02,cdl,0x20400,2,ho,io,2,pages,limit,32,2,0,12,0,0,0,0,0,0,text,0)
assert len(cd)==hdr,len(cd)
cd+=ident+b'\0'*32*1; cd=cd[:ho-64]+hashlib.sha256(req).digest()+b'\0'*32
for i in range(pages): cd+=hashlib.sha256(d[i*4096:min((i+1)*4096,limit)]).digest()
assert len(cd)==cdl
sb=struct.pack('>III',0xfade0cc0,total,2)+struct.pack('>IIII',0,28,2,28+cdl)+cd+req
d+=sb.ljust(room,b'\0');open(dst,'wb').write(d)
print('cdhash',hashlib.sha256(cd).hexdigest()[:40])
