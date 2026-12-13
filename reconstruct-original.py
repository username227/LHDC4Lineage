import pathlib,sys,hashlib,json,zipfile
r=pathlib.Path(sys.argv[1]);p=json.loads((r/'source/stock-to-test5.json').read_text()); b=bytearray(zipfile.ZipFile(r/'packages/LHDCv5-Quality-Adaptive-v0.3.0-test5.zip').read('payload/libbluetooth_jni.so')); assert hashlib.sha256(b).hexdigest()==p['patched_sha256']
for c in p['changes']:
 i=c['offset'];a=bytes.fromhex(c['before']);v=bytes.fromhex(c['after']);assert b[i:i+len(v)]==v;b[i:i+len(a)]=a
assert hashlib.sha256(b).hexdigest()==p['original_sha256'];(r/'original.so').write_bytes(b)
