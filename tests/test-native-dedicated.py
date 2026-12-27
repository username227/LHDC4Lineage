#!/usr/bin/env python3
"""Regression test with locally retained (not distributed) stock ROM fixtures."""
import hashlib
import importlib.util
import json
from pathlib import Path
import struct
import sys
import os
import subprocess
import tempfile

root=Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location('gen',root/'tools/generate-native.py')
gen=importlib.util.module_from_spec(spec)
spec.loader.exec_module(gen)
loc=gen.loc
lr=json.loads((root/'tools/native-locator-recipe.json').read_text())
gr=json.loads((root/'tools/native-generator-recipe.json').read_text())

def sha(d): return hashlib.sha256(d).hexdigest()

def native_result(d, expect):
    helper=os.getenv('LHDC_NATIVE_PATCHER')
    if not helper:
        return
    bb=os.environ['BUSYBOX']
    with tempfile.TemporaryDirectory() as td:
        src=Path(td)/'input.so'; dst=Path(td)/'output.so'
        src.write_bytes(d)
        r=subprocess.run([helper,str(src),str(dst),bb],capture_output=True,timeout=15)
        if expect is None:
            assert r.returncode!=0 and not dst.exists(),r.stderr
        else:
            assert r.returncode==0 and dst.read_bytes()==expect,r.stderr
        assert src.read_bytes()==d

def accept(d):
    result=gen.generate(d,lr,gr)
    native_result(d,result)
    return result

def reject(d):
    try: gen.generate(d,lr,gr)
    except (loc.Reject, ValueError, struct.error):
        native_result(d,None)
        return
    raise AssertionError('unexpected acceptance')

def main():
    paths=list(map(Path,sys.argv[1:]))
    assert len(paths)==3, 'November, December 11, December 18 stock inputs required'
    expected=['cfdec62853fa825fb429a11c70f29fa104373a06f73c83ba379b6a00e27fc676',
              'a9e49c56b41c87f0a79912695df4e3546302c267aa33f655ccd37b878a2bc5e4',
              '718dc638a60177bba118973889d7218d5c51867cee4ca4b9c7be0ead92c4e707']
    for path,want in zip(paths,expected):
        d=path.read_bytes(); result=accept(d)
        assert sha(result)==want and path.read_bytes()==d
        print('PASS exact output',path.name,want)
        # The old paths and new dedicated path must all accept unrelated
        # build ID changes, producing exactly the same change in the output.
        bid=loc.Elf(d).section('.note.gnu.build-id')[4]+16
        bad=bytearray(d);bad[bid]^=1
        expected_build=bytearray(result);expected_build[bid]^=1
        assert accept(bytes(bad))==bytes(expected_build)
        print('PASS accepts unrelated build ID change',path.name)
    e=loc.Elf(d); plan=loc.locate(d,lr); p=plan['dedicated']; pe=loc.Elf(result)
    assert len(pe.loads)==5 and pe.mapping(p['va'],748,5)==p['offset']
    assert pe.mapping(p['table'],p['table_size'],4)==p['table']
    assert pe.sections==e.sections and pe.loads[1][1:]==e.loads[1][1:]
    assert pe.loads[2][1:]==e.loads[2][1:] and pe.loads[3][1:]==e.loads[3][1:]
    assert len(result)==p['offset']+748
    for key,entry in (('chunk25',0x278),('chunk26',0x294),('chunk27',0)):
        pc=plan['edits'][key]['offset']
        w=gen.word(result,pc)
        assert (w&0xfc000000)==0x14000000 and pc+loc.sign(w&0x3ffffff,26)*4==p['va']+entry
    print('PASS RX mapping, unchanged original code/data addresses, hook destinations')
    for name,off in [('PHDR padding',p['table']),('RX tail',e.loads[1][2]+e.loads[1][4]),
                     ('setter',plan['functions']['setter']['offset']+16),
                     ('send',plan['functions']['send']['offset']),
                     ('rodata',e.section('.rodata')[4]+128),('RW data',e.section('.data')[4]+16),
                     ('ELF machine',18),('original PHDR',64+8)]:
        bad=bytearray(d);bad[off]^=1;reject(bytes(bad));print('PASS reject',name)
    reject(result);reject(d[:63]);print('PASS reject patched/truncated inputs')
    # The new RX file offset may move if only nonallocated bytes change.
    # Validate that no original bytes are lost and the controller still maps.
    extended=d+b'nonallocated trailer'+bytes(8192)
    extended_result=accept(extended)
    extended_plan=loc.locate(extended,lr)
    ep=extended_plan['dedicated']
    assert ep['offset']>p['offset'] and ep['va']==p['va']
    assert extended_result[len(d):len(extended)]==extended[len(d):]
    assert loc.Elf(extended_result).mapping(ep['va'],748,5)==ep['offset']
    assert extended_result[ep['offset']:]==result[p['offset']:]
    print('PASS accepts changed nonallocated file length with relocated file offset')
    # A change to allocated section metadata is not covered by the raw
    # region checks alone; the geometry guard must still reject it.
    changed=bytearray(d); idx=e.sections.index(e.section('.text'))
    struct.pack_into('<Q',changed,e.shoff+idx*64+48,32)
    reject(bytes(changed));print('PASS rejects changed allocated-section geometry')

if __name__=='__main__':main()
