#!/usr/bin/env python3
"""Regression test with locally retained (not distributed) stock ROM fixtures."""
import hashlib
import importlib.util
import json
from pathlib import Path
import struct
import sys

root=Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location('gen',root/'tools/generate-native.py')
gen=importlib.util.module_from_spec(spec)
spec.loader.exec_module(gen)
loc=gen.loc
lr=json.loads((root/'tools/native-locator-recipe.json').read_text())
gr=json.loads((root/'tools/native-generator-recipe.json').read_text())

def sha(d): return hashlib.sha256(d).hexdigest()

def reject(d):
    try: gen.generate(d,lr,gr)
    except (loc.Reject, ValueError, struct.error): return
    raise AssertionError('unexpected acceptance')

def main():
    paths=list(map(Path,sys.argv[1:]))
    assert len(paths)==3, 'November, December 11, December 18 stock inputs required'
    expected=['cfdec62853fa825fb429a11c70f29fa104373a06f73c83ba379b6a00e27fc676',
              'a9e49c56b41c87f0a79912695df4e3546302c267aa33f655ccd37b878a2bc5e4',
              '718dc638a60177bba118973889d7218d5c51867cee4ca4b9c7be0ead92c4e707']
    for path,want in zip(paths,expected):
        d=path.read_bytes(); result=gen.generate(d,lr,gr)
        assert sha(result)==want and path.read_bytes()==d
        print('PASS exact output',path.name,want)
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
    for name,off in [('PHDR padding',p['table']),('build ID',e.section('.note.gnu.build-id')[4]+16),
                     ('setter',plan['functions']['setter']['offset']+16),
                     ('send',plan['functions']['send']['offset']),
                     ('rodata',e.section('.rodata')[4]+128),('RW data',e.section('.data')[4]+16),
                     ('ELF machine',18),('original PHDR',64+8)]:
        bad=bytearray(d);bad[off]^=1;reject(bytes(bad));print('PASS reject',name)
    reject(result);reject(d[:63]);print('PASS reject patched/truncated inputs')

if __name__=='__main__':main()
