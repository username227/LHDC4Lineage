import pathlib, json, struct, hashlib, subprocess, zipfile
import sys
P=pathlib.Path; root=P(sys.argv[1]).resolve(); new_path=P(sys.argv[2]).resolve(); out=root/'module'; out.mkdir(exist_ok=True)
sha=lambda b:hashlib.sha256(b).hexdigest()
old=(root/'original.so').read_bytes(); new=new_path.read_bytes(); p=json.loads((root/'source/stock-to-test5.json').read_text())
assert sha(old)==p['original_sha256']; assert sha(new)=='1d10e5d43cda3231e1b2eb67284e367b3d2898ee63f9f4e46e590b4d3697621b'
origpatch=zipfile.ZipFile(root/'packages/LHDCv5-Quality-Adaptive-v0.3.0-test5.zip').read('payload/libbluetooth_jni.so'); assert sha(origpatch)==p['patched_sha256']
# Assemble controller with precisely relocated addresses.
asm=root/'source/adaptive/test5.S'; obj=root/'controller.o'; subprocess.run(['clang','--target=aarch64-linux-gnu','-c',str(asm),'-o',str(obj)],check=True)
def build_code(cave,delta,log):
 ld=root/'controller.ld'; ld.write_text(f'SECTIONS {{ .text {cave:#x} : {{ *(.text) }} /DISCARD/ : {{ *(.comment) *(.note*) }} }}\n')
 syms={'native_setter':0x39433c,'log_print':log,'return_to_send':0x924290+delta,'original_cond':0x92412c+delta,'globals_page':0xe2f000,'resume_packet':0x924080+delta,'original_packet':0x923fc4+delta,'resume_reject':0x9240f4+delta,'original_reject':0x9240b0+delta}
 elf=root/'controller.elf'; raw=root/'controller.bin'; cmd=['ld.lld','-T',str(ld)]+[f'--defsym={k}={v:#x}' for k,v in syms.items()]+['-e','entry',str(obj),'-o',str(elf)]; subprocess.run(cmd,check=True); subprocess.run(['llvm-objcopy','-O','binary','--only-section=.text',str(elf),str(raw)],check=True)
 return raw.read_bytes()
def branch(src,dst):
 d=dst-src; assert d%4==0 and -(1<<27)<=d<(1<<27); return struct.pack('<I',0x14000000|((d//4)&0x3ffffff))
codeold=build_code(0xdaa010,0,0xda8770); assert origpatch[0xdaa010:0xdaa010+len(codeold)]==codeold
cave=0xdaa080; code=build_code(cave,0x60,0xda87e0); assert len(code)==len(codeold) and cave+len(code)<0xdab000 and not any(new[cave:0xdab000]); d=bytearray(new)
for c in p['changes']:
 i=c['offset']; before=bytes.fromhex(c['before']); after=bytes.fromhex(c['after'])
 if i<0x1000 or i>=0xdaa010 or any(h<=i<h+4 for h in (0x923fc0,0x9240ac,0x924128)): continue
 k=i+(0 if i<0x160000 else 4 if i<0x200000 else 0xf88c0 if i<0x900000 else 0x60)
 assert d[k:k+len(before)]==before,hex(i); d[k:k+len(after)]=after
for h,t in [(0x923fc0,0x278),(0x9240ac,0x294),(0x924128,0)]:
 k=h+0x60; assert new[k:k+4]==old[h:h+4]; d[k:k+4]=branch(k,cave+t)
# The historical packet/reject offsets must match actual assembler symbol offsets.
syms=subprocess.check_output(['nm','-n',str(root/'controller.elf')],text=True)
for name,offset in [('entry',0),('packet_hook',0x278),('reject_hook',0x294)]:
 assert any(int(l.split()[0],16)==cave+offset and l.split()[-1]==name for l in syms.splitlines() if len(l.split())==3),name
ph=64+2*56; assert struct.unpack_from('<IIQQQQQQ',new,ph)==(1,5,0x315000,0x315000,0x315000,0xa95080,0xa95080,0x1000)
struct.pack_into('<QQ',d,ph+32,cave+len(code)-0x315000,cave+len(code)-0x315000); d[cave:cave+len(code)]=code
for off,maxrate in [(0x109644,900),(0x109680,900),(0x1096bc,1000)]: assert struct.unpack_from('<10I',d,off)==(64,256,320,400,500,600,700,800,900,maxrate)
assert d[0x1096f8:0x109734]==new[0x1096f8:0x109734]
(root/'new-patched.so').write_bytes(d)
# Guard the layout, linking metadata, read-only constants, relevant executable
# functions, complete PLT and writable initializers. The file is never replaced
# by a previous build; only a checked copy is modified. Debug/unwind metadata and
# unrelated text may differ. Unknown relocated layouts need review.
def ranges(b,delta,common,rxend):
 return [(0,40,'ELF identity'),(48,0x2a8-48,'ELF program headers'),(0x2f8,0x181c74-0x2f8,'link metadata and read-only constants'),(0x3852c8,0x3944f8-0x3852c8,'Rust LHDC encoder'),(common,0x418,'A2dpCodecConfig user config'),(0x91d71c+delta,0x9254b8-0x91d71c,'LHDC native codec and encoder'),(rxend-0x1980,0x1980,'PLT'),(rxend,0xdab000-rxend,'unused executable padding'),(0xdab000,0x3a490,'TLS and dynamic data'),(0xde6000,0x4588,'writable initializers')]
def profile(name,b,v,delta,common,rxend):
 folder=out/'profiles'/name; folder.mkdir(parents=True,exist_ok=True)
 guard=ranges(b,delta,common,rxend); lines=[]
 for off,n,label in guard:
  assert off+n<=len(b) and n>0; lines.append(f'{off} {n} {sha(b[off:off+n])} {label}')
 (folder/'guards').write_text('\n'.join(lines)+'\n')
 # Merge differences across small gaps; include original/modified bytes.
 edits=[]
 for i,(a,z) in enumerate(zip(b,v)):
  if a!=z:
   if edits and i-edits[-1][1]<=8: edits[-1][1]=i+1
   else: edits.append([i,i+1])
 for lo,hi in edits: assert any(s<=lo and hi<=s+n for s,n,_ in guard),hex(lo)
 (folder/'edits').write_text(''.join(f'{lo} {b[lo:hi].hex()} {v[lo:hi].hex()}\n' for lo,hi in edits))
 (folder/'reference').write_text(f'{sha(b)} {sha(v)}\n')
 print(name, 'edits',len(edits),'changed bytes',sum(a!=z for a,z in zip(b,v)), 'source',sha(b),'output',sha(v))
profile('202611',old,origpatch,0,0x801744,0xdaa010)
profile('20261211',new,d,0x60,0x8fa004,0xdaa080)
