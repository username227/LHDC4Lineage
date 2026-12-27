#!/usr/bin/env python3
"""Read-only candidate locator for the test12 AArch64 LHDC patch recipe.
Not a compatibility approval or a patch generator. Python standard library only.
"""
import argparse
import json
import lzma
import struct
import sys
from pathlib import Path

MAX_FILE = 128 * 1024 * 1024
MAX_DEBUG = 64 * 1024 * 1024
CONTROLLER_SIZE = 748

class Reject(ValueError):
    pass


def require(condition, reason):
    if not condition:
        raise Reject(reason)


def span(data, offset, size):
    require(0 <= offset <= len(data) and 0 <= size <= len(data)-offset,
            'ELF range outside file')
    return data[offset:offset+size]


def cstring(data, offset):
    require(0 <= offset < len(data), 'invalid string offset')
    end = data.find(b'\0', offset)
    require(end >= 0, 'unterminated ELF string')
    return data[offset:end]


class Elf:
    def __init__(self, data, mini=False):
        self.data = data
        require(data[:7] == b'\x7fELF\x02\x01\x01', 'not ELF64 little endian')
        (_, kind, machine, version, _, phoff, shoff, _, ehsize, phsize,
         phnum, shsize, shnum, shstr) = struct.unpack('<16sHHIQQQIHHHHHH', span(data,0,64))
        require((kind,machine,version,ehsize,phsize,shsize)==(3,183,1,64,56,64), 'unsupported ELF header')
        require(0 < shnum <= 4096 and 0 < shstr < shnum and shoff >= 64, 'unsupported section table')
        span(data,shoff,shnum*64)
        self.shoff = shoff
        self.sections = [struct.unpack_from('<IIQQQQIIQQ',data,shoff+i*64) for i in range(shnum)]
        for s in self.sections:
            if s[1] != 8:
                span(data,s[4],s[5])
        st = self.sections[shstr]
        require(st[1]==3, 'invalid section names table')
        names = self.section_data(st)
        self.names = [cstring(names,s[0]) for s in self.sections]
        self.loads = []
        self.programs = []
        require((mini and phnum == 0) or (not mini and 0 < phnum <= 256 and phoff >=64), 'unsupported program table')
        span(data,phoff,phnum*56)
        for i in range(phnum):
            pos = phoff+i*56
            typ,flags,off,va,_,fs,ms,align = struct.unpack_from('<IIQQQQQQ',data,pos)
            self.programs.append((typ,off,va,fs,ms))
            if typ != 1:
                continue
            span(data,off,fs)
            require(fs <= ms and va+ms <= 1<<64 and align and not align&(align-1) and off%align==va%align, 'invalid load segment')
            self.loads.append((pos,flags,off,va,fs,ms,align))
        for i,a in enumerate(self.loads):
            for b in self.loads[i+1:]:
                require(not overlaps(a[2],a[4],b[2],b[4]) and not overlaps(a[3],a[5],b[3],b[5]), 'overlapping load segments')

    def section_data(self,s):
        require(s[1]!=8,'NOBITS has no file data')
        return span(self.data,s[4],s[5])

    def section(self,name):
        found=[s for s,n in zip(self.sections,self.names) if n==name.encode()]
        require(len(found)==1, 'missing or ambiguous section '+name)
        return found[0]

    def mapping(self,va,size,flags):
        found=[s for s in self.loads if s[1]==flags and s[3]<=va and va+size<=s[3]+s[4]]
        require(len(found)==1,'invalid load mapping at '+hex(va))
        s=found[0]
        return s[2]+va-s[3]

    def symbols(self,table):
        s=self.section(table)
        require(s[1]==(2 if table=='.symtab' else 11) and s[9]==24 and s[5]%24==0 and 0<s[6]<len(self.sections),'invalid symbol table')
        st=self.sections[s[6]]
        require(st[1]==3,'invalid symbol string table')
        strings=self.section_data(st)
        return [(cstring(strings,n),info,idx,va,size) for n,info,other,idx,va,size in struct.iter_unpack('<IBBHQQ',self.section_data(s))]


def overlaps(a,n,b,m):
    return n>0 and m>0 and a<b+m and b<a+n


def unique(data,needle,label):
    p=data.find(needle)
    require(p>=0 and data.find(needle,p+1)<0,'missing or ambiguous signature: '+label)
    return p


def sign(v,bits):
    return v-(1<<bits) if v & (1<<(bits-1)) else v


def adrp(word,pc,reg):
    require(word & 0x9f00001f == 0x90000000|reg,'unexpected ADRP instruction')
    imm=((word>>5)&0x7ffff)<<2 | ((word>>29)&3)
    return (pc & ~4095)+(sign(imm,21)<<12)


def dedicated_placement(elf):
    """Plan a new RX mapping without moving existing code/data or changing W^X.
    Relocate PHDR into verified zero padding within the first R-only LOAD.
    Restrict this experimental path to the reviewed 4 KiB ELF layout class.
    """
    d=elf.data
    require(len(elf.loads)==4 and [a[1] for a in elf.loads]==[4,5,6,6]
            and all(a[6]==4096 and a[2]%4096==a[3]%4096==0 for a in elf.loads),
            'unsupported dedicated load geometry')
    ro,rx,*_=elf.loads
    require(ro[2]==ro[3]==0 and ro[4]==ro[5] and rx[2]==rx[3], 'unsupported header mapping')
    phoff=struct.unpack_from('<Q',d,32)[0]; phnum=struct.unpack_from('<H',d,56)[0]
    require(phoff==64 and phnum<256 and elf.programs[0]==(6,phoff,phoff,phnum*56,phnum*56)
            and sum(a[0]==6 for a in elf.programs)==1, 'unsupported PHDR')
    align=lambda x,a:(x+a-1)&~(a-1)
    table=align(ro[4],8); size=(phnum+1)*56; end=table+size
    require(end<=rx[2] and end<=rx[3] and end<=align(ro[4],4096)
            and not any(span(d,ro[4],rx[2]-ro[4])), 'no safe PHDR padding')
    for a in elf.sections:
        require(a[1]==8 or not overlaps(ro[4],end-ro[4],a[4],a[5]), 'PHDR overlaps section')
        require(not a[2]&2 or not overlaps(ro[4],end-ro[4],a[3],a[5]), 'PHDR overlaps allocated section')
    for _,o,v,fs,ms in elf.programs:
        require(not overlaps(ro[4],end-ro[4],o,fs) and not overlaps(ro[4],end-ro[4],v,ms), 'PHDR overlaps segment')
    require(not overlaps(ro[4],end-ro[4],elf.shoff,len(elf.sections)*64), 'PHDR overlaps section table')
    off=align(len(d),4096); va=align(max(a[3]+a[5] for a in elf.loads),4096)
    require(off+CONTROLLER_SIZE<=MAX_FILE and va+CONTROLLER_SIZE<1<<48, 'dedicated segment out of bounds')
    return {'table':table,'table_size':size,'offset':off,'va':va}


def locate(data,recipe):
    elf=Elf(data)
    sec=elf.section('.gnu_debugdata')
    require(sec[1]==1 and not sec[2]&2 and 0<sec[5]<=MAX_DEBUG,'invalid mini debug section')
    dec=lzma.LZMADecompressor(format=lzma.FORMAT_XZ,memlimit=MAX_DEBUG)
    mini_bytes=dec.decompress(elf.section_data(sec),max_length=MAX_DEBUG+1)
    require(dec.eof and not dec.unused_data and len(mini_bytes)<=MAX_DEBUG,'invalid or oversized mini debug stream')
    mini=Elf(mini_bytes,mini=True)
    symbols=mini.symbols('.symtab')
    text=elf.section('.text')
    mt=mini.section('.text')
    require(mt[1]==8 and mt[3]==text[3] and mt[5]==text[5], 'mini debug text does not match outer ELF')
    require(text[1]==1 and text[2]&6==6 and elf.mapping(text[3],text[5],5)==text[4],'invalid executable text')
    functions={}
    edits={}
    for key,desc in recipe['functions'].items():
        found=[s for s in symbols if s[0]==desc['symbol'].encode()]
        require(len(found)==1,'missing or ambiguous symbol '+key)
        _,info,idx,va,size=found[0]
        require(info&15==2 and 0<idx<len(mini.sections) and mini.names[idx]==b'.text' and va%4==0 and size==desc['size'] and text[3]<=va and va+size<=text[3]+text[5],'unexpected function layout '+key)
        off=elf.mapping(va,size,5)
        functions[key]={'va':va,'offset':off,'size':size}
        for chunk,rel,expected in desc['edits']:
            before=bytes.fromhex(expected)
            require(0<=rel and rel+len(before)<=size and span(data,off+rel,len(before))==before,'instruction signature mismatch: '+chunk)
            edits[chunk]={'offset':off+rel,'size':len(before)}
    # All read-only data anchors must be unique even outside rodata.
    ro=elf.section('.rodata')
    require(ro[1]==1 and ro[2]&7==2 and elf.mapping(ro[3],ro[5],4)==ro[4],'invalid rodata')
    for anchor in recipe['data']:
        needle=bytes.fromhex(anchor['signature'])
        off=unique(data,needle,anchor['name'])
        require(ro[4]<=off and off+len(needle)<=ro[4]+ro[5],'data signature outside rodata')
        for chunk,rel,size in anchor['edits']:
            require(0<=rel and rel+size<=len(needle),'invalid data recipe')
            edits[chunk]={'offset':off+rel,'size':size}
    # Candidate controller cave at the executable PT_LOAD end, not an arbitrary zero run.
    rx=[s for s in elf.loads if s[1]==5]
    require(len(rx)==1,'ambiguous executable segment')
    pos,_,off,va,fs,ms,align=rx[0]
    cave=off+fs
    cave_va=va+fs
    require(fs==ms and cave%4==0 and cave_va%4==0 and align>=4096,'unsupported executable segment end')
    next_off=min([s[2] for s in elf.loads if s[2]>=cave and s!=rx[0]]+[len(data)])
    next_va=min([s[3] for s in elf.loads if s[3]>=cave_va and s!=rx[0]]+[1<<64])
    dedicated = None
    if next_off-cave < CONTROLLER_SIZE or next_va-cave_va < CONTROLLER_SIZE:
        dedicated = dedicated_placement(elf)
        cave,cave_va=dedicated['offset'],dedicated['va']
        capacity=CONTROLLER_SIZE
    else:
        require(next_off-cave>=CONTROLLER_SIZE and next_va-cave_va>=CONTROLLER_SIZE and next_off-cave<=align and next_off%align==0 and next_va%align==0,'insufficient or unexpected executable padding')
        require(not any(span(data,cave,next_off-cave)),'executable padding occupied')
        for s in elf.sections:
            require(s[1]==8 or not overlaps(cave,CONTROLLER_SIZE,s[4],s[5]),'controller overlaps file section')
            require(not s[2]&2 or not overlaps(cave_va,CONTROLLER_SIZE,s[3],s[5]),'controller overlaps allocated section')
        for typ,po,pv,pfs,pms in elf.programs:
            require(not overlaps(cave,CONTROLLER_SIZE,po,pfs) and not overlaps(cave_va,CONTROLLER_SIZE,pv,pms), 'controller overlaps program segment')
        require(not overlaps(cave,CONTROLLER_SIZE,elf.shoff,len(elf.sections)*64),'controller overlaps section headers')
        edits['chunk00']={'offset':pos+32,'size':16} # both complete size fields, not historical diff span
        edits['chunk28']={'offset':cave,'size':CONTROLLER_SIZE}
        capacity=next_off-cave
    # Resolve log PLT stub using relocation index and verify the GOT target.
    rela=elf.section('.rela.plt'); plt=elf.section('.plt'); dyn=elf.symbols('.dynsym')
    require(rela[1]==4 and rela[9]==24 and rela[5]%24==0 and 0<rela[6]<len(elf.sections) and elf.sections[rela[6]]==elf.section('.dynsym'),'invalid PLT relocations')
    require(plt[1]==1 and plt[2]&6==6 and elf.mapping(plt[3],plt[5],5)==plt[4] and plt[5]==32+16*(rela[5]//24),'unexpected PLT layout')
    matches=[]
    for i,(got,info,addend) in enumerate(struct.iter_unpack('<QQq',elf.section_data(rela))):
        idx=info>>32
        require(idx<len(dyn),'bad relocation symbol')
        if dyn[idx][0]==b'__android_log_print':
            require(info&0xffffffff==1026 and addend==0,'unexpected log relocation')
            matches.append((i,got))
    require(len(matches)==1,'missing or ambiguous log relocation')
    i,got=matches[0]
    log_va=plt[3]+32+16*i
    log_off=elf.mapping(log_va,16,5)
    a,b,c,d=struct.unpack('<4I',span(data,log_off,16))
    page=adrp(a,log_va,16)
    require(b&0xffc003ff==0xf9400211 and c&0xffc003ff==0x91000210 and d==0xd61f0220 and page+((b>>10)&0xfff)*8==got and page+((c>>10)&0xfff)==got,'log PLT stub mismatch')
    elf.mapping(got,8,6)
    send=functions['send']; site=send['va']+0x980
    gpage=adrp(struct.unpack('<I',span(data,send['offset']+0x980,4))[0],site,20)
    require(any(s[1]==6 and s[3]<=gpage+0xbd4 and gpage+0xc90<=s[3]+s[5] for s in elf.loads),'globals candidate not writable')
    require(set(edits)=={f'chunk{i:02d}' for i in (range(1,28) if dedicated else range(29))},'incomplete edit plan')
    for i,(k,a) in enumerate(edits.items()):
        for l,b in list(edits.items())[i+1:]:
            require(not overlaps(a['offset'],a['size'],b['offset'],b['size']),'overlapping edits '+k+' '+l)
    result = {'status':'candidate-only','patch_authorized':False,'functions':functions,'edits':edits,
            'controller':{'offset':cave,'va':cave_va,'capacity':capacity,'size':CONTROLLER_SIZE},
            'dependencies':{'native_setter_va':functions['setter']['va'],'log_print_va':log_va,'globals_page_candidate':gpage},
            'unverified':['full control flow and instruction semantics','controller ABI, register liveness and internal field offsets','data cross-references and state storage','dynamic replacement encoding and ELF extension']}

    if dedicated: result['dedicated']=dedicated
    return result

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('library',type=Path)
    args=p.parse_args()
    try:
        with args.library.open('rb') as f:
            data=f.read(MAX_FILE+1)
        require(len(data)<=MAX_FILE,'input too large')
        recipe=json.loads(Path(__file__).with_name('native-locator-recipe.json').read_text())
        print(json.dumps(locate(data,recipe),indent=2,sort_keys=True))
    except (Reject,OSError,struct.error,lzma.LZMAError) as e:
        print('REJECT: '+str(e),file=sys.stderr)
        return 1
    return 0

if __name__=='__main__':
    sys.exit(main())

