#!/usr/bin/env python3
"""Offline reconstruction from the exact original stock library (Python 3 only).
Usage: python3 apply-stock-to-test5.py ORIGINAL.so OUTPUT.so [OUTPUT-MAGISK.zip]
Never modifies input or a phone. Refuses unsupported input and existing outputs.
"""
import hashlib, json, pathlib, sys, zipfile
here=pathlib.Path(__file__).resolve().parent
sha=lambda b:hashlib.sha256(b).hexdigest()
if len(sys.argv) not in (3,4): sys.exit(__doc__)
src,out=map(pathlib.Path,sys.argv[1:3]); destinations=[out]+([pathlib.Path(sys.argv[3])] if len(sys.argv)==4 else [])
if len({x.resolve() for x in [src]+destinations})!=1+len(destinations) or any(x.exists() for x in destinations): sys.exit('Use new, distinct output paths')
p=json.loads((here/'stock-to-test5.json').read_text()); b=src.read_bytes()
if len(b)!=p['size'] or sha(b)!=p['original_sha256']: sys.exit('Unsupported stock library; SHA256/size mismatch')
d=bytearray(b); end=0
for c in p['changes']:
    i=c['offset']; a=bytes.fromhex(c['before']); v=bytes.fromhex(c['after'])
    if len(a)!=len(v) or i<end or d[i:i+len(a)]!=a: sys.exit('Unexpected delta at '+hex(i))
    d[i:i+len(a)]=v; end=i+len(a)
if sha(d)!=p['patched_sha256']: sys.exit('Patched checksum mismatch')
with out.open('xb') as f:f.write(d)
if len(destinations)==2:
    with zipfile.ZipFile(destinations[1],'x',zipfile.ZIP_DEFLATED,compresslevel=9) as z:
        for f in sorted((here/'magisk-template').iterdir()):
            info=zipfile.ZipInfo(f.name);info.create_system=3;info.external_attr=(0o100755 if f.suffix=='.sh' else 0o100644)<<16
            z.writestr(info,f.read_bytes(),compress_type=zipfile.ZIP_DEFLATED,compresslevel=9)
        info=zipfile.ZipInfo('payload/libbluetooth_jni.so');info.create_system=3;info.external_attr=0o100600<<16
        z.writestr(info,d,compress_type=zipfile.ZIP_DEFLATED,compresslevel=9)
    with zipfile.ZipFile(destinations[1]) as z:
        if z.testzip() or sha(z.read('payload/libbluetooth_jni.so'))!=p['patched_sha256']:sys.exit('ZIP verification failed')
print('Patched SHA256:',sha(d))
