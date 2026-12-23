import struct,sys,collections
def load(f):
    d=open(f,'rb').read()
    if d[:4]==b'\xca\xfe\xba\xbe':
        for i in range(struct.unpack_from('>I',d,4)[0]):
            c,s,o,z,a=struct.unpack_from('>IIIII',d,8+20*i)
            if s&0xffffff==2: return d[o:o+z]
    return d
def cmds(d):
    n=struct.unpack_from('<I',d,16)[0];o=32
    for _ in range(n):
        c,s=struct.unpack_from('<II',d,o);yield c,o,s;o+=s
def fix(f):
    d=load(f);segs=[];secs=[];ch=None
    for c,o,s in cmds(d):
        if c==0x19:
            va,vs,fo,fs=struct.unpack_from('<4Q',d,o+24);segs.append((va,vs,fo,fs));
            for i in range(struct.unpack_from('<I',d,o+64)[0]):
                p=o+72+80*i;a,z=struct.unpack_from('<QQ',d,p+32);secs.append((a,a+z,d[p:p+16].strip(b'\0').decode()))
        if c==0x80000034: ch=struct.unpack_from('<I',d,o+8)[0]
    v,so,io,sy,ic,fmt,sf=struct.unpack_from('<7I',d,ch)
    imps=[]
    for i in range(ic):
        x=struct.unpack_from('<I',d,ch+io+4*i)[0];q=ch+sy+(x>>9);imps.append((d[q:d.index(b'\0',q)].decode(),x&255))
    out=collections.Counter();ns=struct.unpack_from('<I',d,ch+so)[0]
    for i in range(ns):
        q=struct.unpack_from('<I',d,ch+so+4+4*i)[0]
        if not q: continue
        q+=ch+so;_,ps,pf,sfo,mx,pc=struct.unpack_from('<IHHQIH',d,q)
        for k in range(pc):
            st=struct.unpack_from('<H',d,q+22+2*k)[0]
            if st==0xffff: continue
            a=segs[i][2]+k*ps+st
            while 1:
                r=struct.unpack_from('<Q',d,a)[0];va=a-segs[i][2]+segs[i][0]
                sec=next(n for l,h,n in secs if l<=va<h)
                au=r>>63;b=r>>62&1;nx=r>>51&0x7ff
                name=imps[r&(0xffffff if pf==12 else 0xffff)][0] if b else ''
                nm=name if name.startswith(('__NSC','___CFC','__objc_e')) else ('bind' if b else 'rebase')
                if name.startswith('_OBJC_'): nm='class bind'
                key=('IA','IB','DA','DB')[r>>49&3] if au else '-'
                out[(sec,nm,key,hex(r>>32&0xffff) if au else '',(r>>48&1) if au else '')]+=1
                if not nx: break
                a+=nx*8
    return pf,ic,out
def sig(f):
    d=load(f)
    for c,o,s in cmds(d):
        if c==0x1d:
            p,z=struct.unpack_from('<II',d,o+8);m,l,n=struct.unpack_from('>III',d,p)
            for i in range(n):
                t,q=struct.unpack_from('>II',d,p+12+8*i);mm,ll=struct.unpack_from('>II',d,p+q)
                e=''
                if mm==0xfade0c02: 
                    e=struct.unpack_from('>IIIIIIIBBBB',d,p+q+8); io=e[3]; e=(hex(e[0]),hex(e[1]),'nsp',e[4],'code',e[5],hex(e[6]),e[7:],d[p+q+io:d.index(b'\0',p+q+io)])
                print(hex(t),hex(mm),ll,e)
if __name__=='__main__':
    for f in sys.argv[1:]:
        print('==',f)
        pf,ic,o=fix(f);print('ptrformat',pf,'imports',ic)
        for k,v in sorted(o.items()):print('  ',k,v)
        sig(f)
