#!/usr/bin/env python3
"""Usage: python3 build-lhdcv5-400-900-v0.2.0-test2.py TEST1.zip OUTPUT.zip
Offline exact-build increment; does not touch phone or ADB.
"""
import hashlib, pathlib, struct, sys, zipfile
PAYLOAD='payload/libbluetooth_jni.so'
TEST1='b4de8a9ca333ab66146343c582df4e2ed0fa2a4baa519bbe84e5705845a83ad8'
def sha(b): return hashlib.sha256(b).hexdigest()
def replace(s,a,b):
    if s.count(a)!=1: raise ValueError(f'Unexpected script content: {a}')
    return s.replace(a,b)
def main(src,dst):
    with zipfile.ZipFile(src) as z:
        if z.testzip(): raise ValueError('Input CRC failure')
        entries=[(i,z.read(i)) for i in z.infolist()]
    files={i.filename:b for i,b in entries}
    data=bytearray(files[PAYLOAD])
    if sha(data)!=TEST1: raise ValueError('Unexpected test1 payload')
    # 0xc0 negotiated minimum (400 kbps): index 5 -> 3.
    # Both config selection clamp and encoder-facing minimum extractor.
    for off in (0x921a44,0x922554):
        if struct.unpack_from('<I',data,off)[0]!=0x528000a8: raise ValueError(f'Unexpected instruction at {off:#x}')
        struct.pack_into('<I',data,off,0x52800068)
    final=sha(data)
    files[PAYLOAD]=bytes(data)
    prop=files['module.prop'].decode()
    prop=replace(prop,'version=0.2.0-test1','version=0.2.0-test2')
    prop=replace(prop,'versionCode=3','versionCode=4')
    files['module.prop']=prop.encode()
    apply=files['apply.sh'].decode()
    apply=replace(apply,f'final={TEST1}',f'test1={TEST1}\nfinal={final}')
    apply=replace(apply,'"$orig"|"$prior"|"$previous"|"$final"','"$orig"|"$prior"|"$previous"|"$test1"|"$final"')
    apply=replace(apply,'"$orig"|"$prior"|"$previous")','"$orig"|"$prior"|"$previous"|"$test1")')
    files['apply.sh']=apply.encode()
    with zipfile.ZipFile(dst,'w',zipfile.ZIP_DEFLATED,compresslevel=9) as z:
        for i,_ in entries: z.writestr(i,files[i.filename],compress_type=zipfile.ZIP_DEFLATED,compresslevel=9)
    with zipfile.ZipFile(dst) as z:
        if z.testzip() or sha(z.read(PAYLOAD))!=final: raise ValueError('Output verification failed')
    print('Payload SHA256:',final)
    print('Archive SHA256:',sha(pathlib.Path(dst).read_bytes()))
if __name__=='__main__':
    if len(sys.argv)!=3: sys.exit(__doc__)
    main(*sys.argv[1:])
