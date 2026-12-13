#!/usr/bin/env python3
"""Regression checks: NOV STOCK DEC STOCK [OTHER DEC STOCK ...].
Historical test12 edit files and hashes are used only as the test oracle.
Optional --toolchain also compares against independently linked assembly.
"""
import argparse
import copy
import importlib.util
import json
from pathlib import Path
import struct
import subprocess
import sys
import tempfile

ROOT=Path(__file__).resolve().parents[1]
TOOLS=ROOT/'tools'
spec=importlib.util.spec_from_file_location('gen',TOOLS/'generate-native.py')
gen=importlib.util.module_from_spec(spec); spec.loader.exec_module(gen)
loc=gen.loc
lr=json.loads((TOOLS/'native-locator-recipe.json').read_text())
gr=json.loads((TOOLS/'native-generator-recipe.json').read_text())


def reference(data,profile):
    folder=ROOT/'module/profiles'/profile
    source,patched=(folder/'reference').read_text().split()
    assert gen.digest(data)==source,'unexpected stock fixture'
    expected=bytearray(data)
    for row in (folder/'edits.list').read_text().splitlines():
        off,n,key=row.split(); off=int(off); n=int(n)
        before=(folder/(key+'.before')).read_bytes()
        after=(folder/(key+'.after')).read_bytes()
        assert len(before)==len(after)==n and data[off:off+n]==before
        expected[off:off+n]=after
    assert gen.digest(expected)==patched,'historical oracle mismatch'
    return bytes(expected)


def flip(data,off):
    return data[:off]+bytes([data[off]^1])+data[off+1:]


def reject(label,call,contains=None):
    try: call()
    except (loc.Reject,loc.lzma.LZMAError,struct.error) as e:
        if contains: assert contains in str(e),(label,e)
        print('PASS reject',label,':',e)
    else: raise AssertionError('unexpected acceptance '+label)


def toolchain_test():
    # Deliberately vary all external addresses, including crossing a page.
    # The actual known ABI/return offsets are not being reapproved here;
    # only the relocation encoder is tested on synthetic addresses.
    with tempfile.TemporaryDirectory() as td:
        d=Path(td); obj=d/'controller.o'; linked=d/'controller.elf'; out=d/'controller.bin'
        source=ROOT/'source/adaptive/test5.S'
        subprocess.run(['clang','--target=aarch64-linux-gnu','-c',str(source),'-o',str(obj)],check=True)
        for cave,shift in [(0xdaa010,0),(0xdacff0,0x31000),(0x601ff0,-0x17000)]:
            dest={'native_setter':0x39433c+shift,'log_print':0xda8770+shift,
                  'globals_page':0xe2f000+shift,'return_to_send':0x924290+shift,
                  'original_cond':0x92412c+shift,'resume_packet':0x924080+shift,
                  'original_packet':0x923fc4+shift,'resume_reject':0x9240f4+shift,
                  'original_reject':0x9240b0+shift}
            script=d/'controller.ld'; script.write_text(f'SECTIONS {{ .text {cave:#x} : {{ *(.text) }} /DISCARD/ : {{ *(.comment) *(.note*) }} }}\n')
            subprocess.run(['ld.lld','-T',str(script),*[f'--defsym={k}={v:#x}' for k,v in dest.items()],'-e','entry',str(obj),'-o',str(linked)],check=True)
            subprocess.run(['llvm-objcopy','-O','binary','--only-section=.text',str(linked),str(out)],check=True)
            assert gen.relocate_controller(gr,cave,dest)==out.read_bytes()
            print('PASS independent assembly link at',hex(cave))


def main():
    p=argparse.ArgumentParser(description=__doc__); p.add_argument('--toolchain',action='store_true'); p.add_argument('inputs',nargs='+',type=Path); args=p.parse_args()
    assert len(args.inputs)>=2
    dec=None
    for i,path in enumerate(args.inputs):
        data=path.read_bytes(); before=gen.digest(data)
        expected=reference(data,'202611' if i==0 else '20261211')
        e=loc.Elf(data); plan=loc.locate(data,lr)
        historic=(ROOT/'module/profiles'/('202611' if i==0 else '20261211')/'guards').read_text().splitlines()
        assert gen.guard_regions(data,e,plan)==[tuple(map(int,row.split()[:2])) for row in historic]
        actual=gen.generate(data,lr,gr)
        assert actual==expected and gen.digest(path.read_bytes())==before
        print('PASS exact output',path.name,gen.digest(actual))
        if i==1: dec=data
    r=loc.locate(dec,lr); e=loc.Elf(dec); fn=r['functions']
    wrong_geometry=copy.deepcopy(r); wrong_geometry['dependencies']['globals_page_candidate']+=4096
    reject('changed discovered dependency geometry',lambda:gen.authorize(dec,e,wrong_geometry,gr),'dependency geometry')
    # Mutations deliberately outside the short locator signatures. The wider
    # historical guards must reject even though candidate discovery succeeds.
    mutations=[('send prologue',fn['send']['offset']),('negotiation prologue',fn['negotiation']['offset']),
               ('Rust setter body',fn['setter']['offset']+16),('user function body',fn['user']['offset']),
               ('read-only data',e.section('.rodata')[4]+128),('writable initializers',e.section('.data')[4]+16),
               ('unused PLT entry',e.section('.plt')[4]+8)]
    for label,off in mutations:
        bad=flip(dec,off)
        assert loc.locate(bad,lr)['status']=='candidate-only',label
        reject(label,lambda:gen.generate(bad,lr,gr),'dependency guards')
    for label,off in [('hook instruction',r['edits']['chunk25']['offset']),('occupied cave',r['controller']['offset']),
                      ('debug data',e.section('.gnu_debugdata')[4])]:
        reject(label,lambda:gen.generate(flip(dec,off),lr,gr))
    reject('truncation',lambda:gen.generate(dec[:63],lr,gr))
    reject('already patched',lambda:gen.generate(reference(dec,'20261211'),lr,gr))
    # Build-ID is outside the reviewed guard regions: no whole-file allowlist.
    bid=e.section('.note.gnu.build-id')[4]+16
    modified=flip(dec,bid); assert gen.generate(modified,lr,gr)==flip(reference(dec,'20261211'),bid)
    print('PASS unrelated build ID change preserved')
    assert gen.branch(0, (1<<27)-4)==0x15ffffff
    assert gen.branch(1<<27,0)==0x16000000
    reject('branch too far',lambda:gen.branch(0,1<<27)); reject('unaligned branch',lambda:gen.branch(0,3))
    for pc,target in [(0x1000,0x2000),(0x9000,0x1000),(0x1ffc,0x2000)]:
        assert loc.adrp(gen.page_address(pc,target,8),pc,8)==target
    reject('ADRP too far',lambda:gen.page_address(0,1<<32,8))
    # CLI does not create output for rejected input or overwrite any file.
    with tempfile.TemporaryDirectory() as td:
        d=Path(td); src=d/'stock.so'; dst=d/'out.so'; src.write_bytes(dec)
        cmd=[sys.executable,str(TOOLS/'generate-native.py'),str(src),str(dst)]
        dst.write_bytes(b'keep'); assert subprocess.run(cmd,capture_output=True).returncode!=0 and dst.read_bytes()==b'keep'
        dst.unlink(); src.write_bytes(dec[:63]); assert subprocess.run(cmd,capture_output=True).returncode!=0 and not dst.exists()
        src.write_bytes(dec); assert subprocess.run(cmd,capture_output=True).returncode==0 and dst.read_bytes()==reference(dec,'20261211') and src.read_bytes()==dec
        assert subprocess.run([*cmd[:-1],str(src)],capture_output=True).returncode!=0 and src.read_bytes()==dec
    print('PASS CLI output isolation')
    if args.toolchain: toolchain_test()
    print('PASS all generator tests (desktop only)')

if __name__=='__main__': main()
