#!/usr/bin/env python3
"""Experimental desktop-only LHDC patch generator; not an Android installer."""
import argparse
import hashlib
import importlib.util
import json
import lzma
from pathlib import Path
import struct
import sys

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location('native_locator', HERE/'locate-native.py')
loc = importlib.util.module_from_spec(spec)
spec.loader.exec_module(loc)
require = loc.require

# External relocations of source/adaptive/test5.S, independently obtained from
# clang's AArch64 relocatable object (.rela.text). All internal branches and
# ADRs are already position-relative within the controller.
FIXUPS = (
    (0x220, 'bl', 'native_setter'), (0x244, 'bl', 'log_print'),
    (0x264, 'b', 'return_to_send'), (0x274, 'b', 'original_cond'),
    (0x278, 'adrp', 'globals_page'), (0x288, 'b', 'resume_packet'),
    (0x290, 'b', 'original_packet'), (0x294, 'adrp', 'globals_page'),
    (0x2a4, 'b', 'resume_reject'), (0x2ac, 'b', 'original_reject'),
)
GUARD_NAMES = ('ELF identity', 'program headers', 'link metadata and rodata',
               'Rust encoder', 'user configuration', 'native codec and encoder',
               'PLT', 'RX tail', 'TLS and dynamic data', 'writable initializers',
               'PHDR destination padding')


def digest(data):
    return hashlib.sha256(data).hexdigest()


def word(data, off):
    return struct.unpack('<I', loc.span(data, off, 4))[0]


def branch(pc, target, link=False):
    delta = target-pc
    require(pc % 4 == 0 and target % 4 == 0 and -(1<<27) <= delta < (1<<27),
            'branch out of range or unaligned')
    return (0x94000000 if link else 0x14000000) | ((delta//4)&0x3ffffff)


def page_address(pc, target, reg):
    pages = ((target & ~4095)-(pc & ~4095))//4096
    require(-(1<<20) <= pages < (1<<20) and 0 <= reg < 31, 'ADRP out of range')
    imm = pages & 0x1fffff
    return 0x90000000 | ((imm & 3)<<29) | ((imm>>2)<<5) | reg


def offset_va(elf, off, size, flags):
    matches = [s for s in elf.loads if s[1] == flags and s[2] <= off and off+size <= s[2]+s[4]]
    require(len(matches)==1, 'invalid reverse mapping')
    s = matches[0]
    return s[3]+off-s[2]


def guard_regions(data, elf, plan):
    """Locate the original broad guard regions relative to ELF anchors."""
    fn=plan['functions']; ro=elf.section('.rodata'); dyn=elf.section('.dynsym')
    plt=elf.section('.plt'); cave=plan['controller']; rw=sorted(s for s in elf.loads if s[1]==6)
    require(len(rw)==2 and len(elf.loads)==4, 'unreviewed load geometry')
    # In test12 the complete PHDR/NOTE boundary and ELF header tail are guarded.
    note=elf.section('.note.android.ident'); phoff=struct.unpack_from('<Q',data,32)[0]
    phnum=struct.unpack_from('<H',data,56)[0]
    require(note[4]==phoff+56*phnum and note[4]>=48, 'unexpected header boundary')
    regions=[(0,40),(48,note[4]-48),(dyn[4],ro[4]+ro[5]-dyn[4]),
             (fn['setter']['offset']-61556,62000),(fn['user']['offset'],fn['user']['size']),
             (fn['negotiation']['offset']-12388,32156),(plt[4],plt[5]),
             (cave['offset'],cave['capacity']),(rw[0][2],rw[0][4]),(rw[1][2],rw[1][4])]
    if 'dedicated' in plan:
        # Guard the original RX tail as before, plus the actual on-disk
        # destination of the relocated program table. The appended RX segment
        # has no original bytes to hash.
        first,rx=elf.loads[:2]
        rx_end=rx[2]+rx[4]
        next_off=min(s[2] for s in elf.loads if s[2]>=rx_end and s!=rx)
        regions[7]=(rx_end,next_off-rx_end)
        ro_end=first[2]+first[4]
        regions.append((ro_end,rx[2]-ro_end))
        table=plan['dedicated']['table']; size=plan['dedicated']['table_size']
        require(ro_end<=table and table+size<=rx[2], 'unguarded program header destination')
    return regions


def geometry_digest(elf, plan, regions):
    # An authorization fingerprint, never an address source. Bind the guard
    # bytes to the reviewed locations and mappings: the same PC-relative
    # bytes copied elsewhere need not mean the same thing. Include section
    # header semantics (not the file's section table location or build ID).
    # Nonallocated debug/string sections may vary without changing runtime.
    mapped=[(n.decode(),s[1:]) for n,s in zip(elf.names,elf.sections) if s[2]&2]
    layout={'regions':regions,'functions':plan['functions'],'edits':plan['edits'],
            'controller':plan['controller'],'dependencies':plan['dependencies'],
            'allocated_sections':mapped}
    if 'dedicated' in plan:
        # The appended file offset is deliberately not an authorization key:
        # verified nonallocated debug data or trailing bytes may change file
        # length. The actual append location is re-derived and validated.
        layout['controller']={**plan['controller'],'offset':0}
        layout['dedicated']={k:plan['dedicated'][k] for k in ('table','table_size')}
    return digest(json.dumps(layout,sort_keys=True,separators=(',',':')).encode())


def authorize(data, elf, plan, recipe):
    """Preserve the complete test12 region guards, expressed via ELF anchors.

    This deliberately does NOT authorize an unseen dependency layout. Guard
    sets must match coherently, including program headers and geometry. There
    is no date, input-file SHA allowlist or absolute patch address selection.
    """
    regions=guard_regions(data,elf,plan)
    fn=plan['functions']; rw=sorted(s for s in elf.loads if s[1]==6)
    observed=[digest(loc.span(data,off,size)) for off,size in regions]
    candidates=[g for g in recipe['guard_sets'] if observed==g['digests']]
    require(candidates, 'dependency guards do not match one reviewed layout (candidate only): '+
            ', '.join(name for i,name in enumerate(GUARD_NAMES[:len(observed)])
                      if all(i>=len(g['digests']) or g['digests'][i]!=observed[i] for g in recipe['guard_sets'])))
    require(any(g['geometry']==geometry_digest(elf,plan,regions) for g in candidates),
            'dependency geometry does not match a reviewed layout')
    # All historical edit sites must lie in the corresponding guarded region,
    # with full instruction coverage, not just individual changed bytes.
    for key,e in plan['edits'].items():
        n=int(key[5:]); region=1 if n==0 else 2 if n<=7 else 4 if n==8 else 5 if n<=27 else 7
        off,size=regions[region]
        require(off<=e['offset'] and e['offset']+e['size']<=off+size, 'unguarded edit '+key)
    for key,f in fn.items():
        region=3 if key=='setter' else 4 if key=='user' else 5
        off,size=regions[region]
        require(off<=f['offset'] and f['offset']+f['size']<=off+size,'unguarded function '+key)
    # The globals page is derived from the original send routine. The
    # baseline controller uses existing encoder state in zero-filled .bss.
    # Guarded native and Rust code preserve the reviewed field offsets and
    # state access paths; this is not a fresh proof for arbitrary code.
    gp=plan['dependencies']['globals_page_candidate']; bss=elf.section('.bss')
    require(bss[1]==8 and bss[2]&7==3 and rw[1][3]+rw[1][4]<=bss[3]
            and bss[3]+bss[5]==rw[1][3]+rw[1][5]
            and bss[3]<=gp+0xbd4 and gp+0xc90<=bss[3]+bss[5], 'unexpected globals storage')
    return regions


def relocate_controller(recipe, cave_va, destinations):
    require(cave_va%4==0,'unaligned controller')
    controller=bytearray.fromhex(recipe['controller_template'])
    require(len(controller)==loc.CONTROLLER_SIZE,'controller size')
    for off,kind,name in FIXUPS:
        pc=cave_va+off; target=destinations[name]
        if kind=='adrp':
            require(word(controller,off)==0x90000008,'bad controller ADRP template')
            value=page_address(pc,target,8)
            require(loc.adrp(value,pc,8)==target,'ADRP verification')
        else:
            require(word(controller,off)==(0x94000000 if kind=='bl' else 0x14000000),'bad branch template')
            value=branch(pc,target,kind=='bl')
            require(pc+loc.sign(value&0x3ffffff,26)*4==target,'branch verification')
        struct.pack_into('<I',controller,off,value)
    return bytes(controller)


def add_executable_segment(patched, elf, placement, controller):
    # Preserve the original table (now inert) and all existing LOAD addresses.
    d=elf.data; phoff=struct.unpack_from('<Q',d,32)[0]; phnum=struct.unpack_from('<H',d,56)[0]
    table=placement['table']; table_size=placement['table_size']; off=placement['offset']; va=placement['va']
    headers=[list(struct.unpack_from('<II6Q',d,phoff+i*56)) for i in range(phnum)]
    headers[0][2:7]=[table,table,table,table_size,table_size]
    ro=elf.loads[0]; ri=(ro[0]-phoff)//56
    headers[ri][5:7]=[table+table_size,table+table_size]
    last=(elf.loads[-1][0]-phoff)//56
    headers.insert(last+1,[1,5,off,va,va,len(controller),len(controller),4096])
    table_bytes=b''.join(struct.pack('<II6Q',*a) for a in headers)
    require(len(table_bytes)==table_size,'PHDR count mismatch')
    out=bytearray(patched); struct.pack_into('<Q',out,32,table); struct.pack_into('<H',out,56,len(headers))
    out[table:table+table_size]=table_bytes
    out.extend(bytes(off-len(out))); out.extend(controller)
    pe=loc.Elf(out)
    require(len(pe.loads)==5 and pe.programs[0]==(6,table,table,table_size,table_size)
            and pe.mapping(table,table_size,4)==table and pe.mapping(va,len(controller),5)==off,
            'invalid dedicated mappings')
    for i,(before,after) in enumerate(zip(elf.loads,pe.loads)):
        require(before[1:4]==after[1:4] and before[6]==after[6] and
                (after[4:6]==(table+table_size,)*2 if i==0 else before[4:6]==after[4:6]),
                'original load changed')
    reverse=bytearray(out[:len(d)])
    for a,b in [(32,40),(56,58),(table,table+table_size)]: reverse[a:b]=patched[a:b]
    require(bytes(reverse)==patched and not any(out[len(d):off]) and out[off:]==controller,'dedicated reverse delta')
    return bytes(out)


def generate(data, locator_recipe, recipe):
    require(len(data)<=loc.MAX_FILE, 'input too large')
    plan=loc.locate(data,locator_recipe)
    elf=loc.Elf(data)
    authorize(data,elf,plan,recipe)
    edits=plan['edits']; deps=plan['dependencies']; send=plan['functions']['send']; cave=plan['controller']
    # Return destinations are offsets within the guarded send_frames body.
    destinations={'native_setter':deps['native_setter_va'],'log_print':deps['log_print_va'],
                  'globals_page':deps['globals_page_candidate']}
    for name,rel in [('return_to_send',0xaf4),('original_cond',0x990),('resume_packet',0x8e4),
                     ('original_packet',0x828),('resume_reject',0x958),('original_reject',0x914)]:
        require(rel%4==0 and rel+4<=send['size'],'bad return site')
        destinations[name]=send['va']+rel
        require(elf.mapping(destinations[name],4,5)==send['offset']+rel,'return mapping')
    controller=relocate_controller(recipe,cave['va'],destinations)
    require(len(controller)==cave['size'] and len(controller)<=cave['capacity'],'controller capacity')
    replacements={k:bytes.fromhex(v) for k,v in recipe['static_edits'].items()}
    require(set(replacements)=={f'chunk{i:02d}' for i in range(1,25) if i!=17},'invalid fixed recipe')
    # Recreate the patched diagnostic ADRP/ADD x12 pair from the uniquely
    # located replacement string. Historical chunk17 omitted the unchanged
    # eighth byte; verify the entire instruction pair before writing.
    site=edits['chunk17']['offset']; pc=offset_va(elf,site,8,5)
    a,b=word(data,site),word(data,site+4)
    original=loc.adrp(a,pc,12)+((b>>10)&4095)
    require(b&0xffc003ff==0x9100018c,'unexpected diagnostic ADD')
    original_off=elf.mapping(original,1,4)
    require(loc.cstring(data,original_off)==b'LOW 0 (64 Kbps)', 'unexpected original diagnostic')
    needle=b'HIGH (900 Kbps)\0'; string_off=loc.unique(data,needle,'replacement diagnostic')
    ro=elf.section('.rodata'); require(ro[4]<=string_off and string_off+len(needle)<=ro[4]+ro[5],'diagnostic outside rodata')
    target=offset_va(elf,string_off,len(needle),4)
    encoded=struct.pack('<II',page_address(pc,target,12),0x9100018c|((target&4095)<<10))
    require(encoded[7]==data[site+7],'unexpected diagnostic trailing byte')
    replacements['chunk17']=encoded[:7]
    for key,entry in [('chunk25',0x278),('chunk26',0x294),('chunk27',0)]:
        pc=offset_va(elf,edits[key]['offset'],4,5)
        replacements[key]=struct.pack('<I',branch(pc,cave['va']+entry))
    rx=[s for s in elf.loads if s[1]==5][0]
    if 'dedicated' not in plan:
        require(edits['chunk00']['offset']==rx[0]+32 and rx[4]==rx[5] and rx[2]+rx[4]==cave['offset'],'bad segment extent')
        new_size=rx[4]+len(controller)
        replacements['chunk00']=struct.pack('<QQ',new_size,new_size)
        replacements['chunk28']=bytes(controller)
    require(set(replacements)==set(edits),'incomplete replacements')
    out=bytearray(data)
    ranges=[]
    for key,repl in replacements.items():
        e=edits[key]; off=e['offset']; require(len(repl)==e['size'],'replacement size mismatch '+key)
        out[off:off+len(repl)]=repl; ranges.append((off,off+len(repl)))
    result=bytes(out)
    require(len(result)==len(data) and result!=data,'unexpected output size or no change')
    previous=0; reverse=bytearray(result)
    for lo,hi in sorted(ranges):
        require(previous<=lo and data[previous:lo]==result[previous:lo],'unexpected diff')
        reverse[lo:hi]=data[lo:hi]; previous=hi
    require(data[previous:]==result[previous:] and bytes(reverse)==data,'reverse delta mismatch')
    if 'dedicated' in plan:
        result = add_executable_segment(result, elf, plan['dedicated'], controller)
    patched_elf=loc.Elf(result)
    require(patched_elf.sections==elf.sections and patched_elf.mapping(cave['va'],len(controller),5)==cave['offset'], 'invalid generated ELF')
    for i,key in enumerate(('chunk01','chunk02','chunk03')):
        start=edits[key]['offset']-4
        require(struct.unpack_from('<10I',result,start)==(64,256,320,400,500,600,700,800,900,1000 if i==2 else 900),'bad output bitrate table')
    return result


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('library',type=Path); parser.add_argument('output',type=Path)
    args=parser.parse_args()
    try:
        require(args.library.resolve()!=args.output.resolve(),'input and output must differ')
        with args.library.open('rb') as f: data=f.read(loc.MAX_FILE+1)
        lr=json.loads((HERE/'native-locator-recipe.json').read_text())
        gr=json.loads((HERE/'native-generator-recipe.json').read_text())
        result=generate(data,lr,gr)
        # Never overwrite an existing path, including symlinks or hardlinks.
        with args.output.open('xb') as f:
            try:
                f.write(result)
            except BaseException:
                args.output.unlink()
                raise
        print('SOURCE='+digest(data)); print('PATCHED='+digest(result))
        print('Desktop output only; not authorized for installation on unfamiliar devices.')
    except (loc.Reject,OSError,struct.error,lzma.LZMAError) as e:
        print('REJECT: '+str(e),file=sys.stderr); return 1
    return 0

if __name__=='__main__':
    sys.exit(main())

