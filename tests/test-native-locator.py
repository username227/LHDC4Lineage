#!/usr/bin/env python3
"""Test read-only discovery against externally supplied stock libraries.
Usage: python tests/test-native-locator.py NOV DEC [OTHER ...]
The November original can be reconstructed with the historical source tools.
"""
import hashlib
import importlib.util
import json
import lzma
from pathlib import Path
import struct
import sys

root=Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location('locator',root/'tools/locate-native.py')
loc=importlib.util.module_from_spec(spec)
spec.loader.exec_module(loc)
recipe=json.loads((root/'tools/native-locator-recipe.json').read_text())


def check(data, expected_profile):
    result=loc.locate(data,recipe)
    assert result['status']=='candidate-only' and result['patch_authorized'] is False
    for row in (root/'module/profiles'/expected_profile/'edits.list').read_text().splitlines():
        off,size,key=row.split()
        actual=result['edits'][key]
        assert actual['offset']==int(off), (key,actual,off)
        assert actual['size']==int(size) if key not in ('chunk00','chunk28') else actual['size']>=int(size)
    return result


def reject(data,label):
    try:
        loc.locate(data,recipe)
    except (loc.Reject,lzma.LZMAError,struct.error) as e:
        print('PASS reject',label,':',e)
    else:
        raise AssertionError('unexpected acceptance: '+label)


def change(data,off,value):
    return data[:off]+value+data[off+len(value):]


def main(paths):
    assert len(paths)>=2, __doc__
    inputs=[Path(p).read_bytes() for p in paths]
    nov,dec=inputs[:2]
    for path,data,profile in zip(paths,inputs,['202611']+['20261211']*(len(paths)-1)):
        before=hashlib.sha256(data).hexdigest()
        result=check(data,profile)
        assert hashlib.sha256(Path(path).read_bytes()).hexdigest()==before
        print('PASS all 29 candidate offsets',Path(path).name)
    r=check(dec,'20261211')
    elf=loc.Elf(dec)
    reject(dec[:63],'truncated header')
    reject(dec[:10000],'truncated ELF')
    reject(change(dec,18,b'\x3e\0'),'wrong machine')
    reject(change(dec,40,struct.pack('<Q',len(dec)+1)),'invalid section offset')
    debug=elf.section('.gnu_debugdata')
    reject(change(dec,debug[4],b'\0'*6),'bad debug compression')
    shstr=elf.sections[struct.unpack_from('<H',dec,62)[0]]
    reject(change(dec,shstr[4]+debug[0],b'X'),'missing debug section')
    p=r['edits']['chunk08']['offset']
    reject(change(dec,p,bytes([dec[p]^1])),'modified instruction')
    p=r['edits']['chunk04']['offset']
    reject(change(dec,p,bytes([dec[p]^1])),'modified data anchor')
    p=r['controller']['offset']
    reject(change(dec,p,b'\x01'),'occupied padding')
    p=r['dependencies']['log_print_va']
    reject(change(dec,p,b'\0'*4),'invalid PLT stub')
    needle=bytes.fromhex(recipe['data'][0]['signature'])
    reject(dec+needle,'duplicate data anchor')
    # Change an unrelated build-id byte: no whole-file hash gate.
    p=elf.section('.note.gnu.build-id')[4]+16
    check(change(dec,p,bytes([dec[p]^1])),'20261211')
    print('PASS unrelated build ID change')
    print('PASS all locator tests; candidates only, no patch authorization')

if __name__=='__main__':
    main(sys.argv[1:])
