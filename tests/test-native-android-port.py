#!/usr/bin/env python3
"""Exercise the Android Go generator compiled for the host against the Python oracle."""
import importlib.util
import json
import os
from pathlib import Path
import shutil
import struct
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
TOOLS = ROOT / 'tools'
spec = importlib.util.spec_from_file_location('gen', TOOLS / 'generate-native.py')
gen = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gen)
loc = gen.loc
lr = json.loads((TOOLS / 'native-locator-recipe.json').read_text())
gr = json.loads((TOOLS / 'native-generator-recipe.json').read_text())

def flip(d, off):
    return d[:off] + bytes([d[off] ^ 1]) + d[off+1:]

def main():
    paths = [Path(p).resolve() for p in sys.argv[1:]]
    assert len(paths) >= 2, 'provide November and December stock files, then optional other stock samples'
    bb = shutil.which(os.environ.get('BUSYBOX', 'busybox'))
    assert bb and Path(bb).is_absolute()
    with tempfile.TemporaryDirectory() as work:
        w = Path(work)
        for p in (TOOLS/'native-patcher/main.go', TOOLS/'native-locator-recipe.json', TOOLS/'native-generator-recipe.json'):
            shutil.copy(p, w)
        exe = w/'native-patcher'
        subprocess.run(['go', 'build', '-trimpath', '-o', str(exe), 'main.go'], cwd=w, check=True)
        src, out = w/'input.so', w/'output.so'
        def invoke(path, expect, label):
            result = subprocess.run([str(exe), str(path), str(out), bb], capture_output=True, timeout=15)
            if expect is None:
                assert result.returncode != 0 and not out.exists(), (label, result.stderr)
            else:
                assert result.returncode == 0 and out.read_bytes() == expect, (label, result.stderr)
                out.unlink()
            print('PASS', label, flush=True)
        for path in paths:
            data = path.read_bytes()
            invoke(path, gen.generate(data, lr, gr), path.name)
            assert path.read_bytes() == data
        dec = paths[1].read_bytes()
        expected = gen.generate(dec, lr, gr)
        e = loc.Elf(dec)
        p = loc.locate(dec, lr)
        for label,off in [('send prologue',p['functions']['send']['offset']),
                          ('negotiation prologue',p['functions']['negotiation']['offset']),
                          ('Rust setter body',p['functions']['setter']['offset']+16),
                          ('user function body',p['functions']['user']['offset']),
                          ('read-only data',e.section('.rodata')[4]+128),
                          ('writable initializers',e.section('.data')[4]+16),
                          ('PLT',e.section('.plt')[4]+8),
                          ('hook instruction',p['edits']['chunk25']['offset']),
                          ('occupied cave',p['controller']['offset']),
                          ('debug stream',e.section('.gnu_debugdata')[4]),
                          ('wrong architecture',18)]:
            bad = flip(dec,off)
            src.write_bytes(bad)
            invoke(src,None,'reject '+label)
            assert src.read_bytes()==bad
        for label,bad in [('truncated ELF',dec[:63]),('already patched',expected)]:
            src.write_bytes(bad)
            invoke(src,None,'reject '+label)
        # Build-ID is outside the guarded runtime regions.
        bid=e.section('.note.gnu.build-id')[4]+16
        src.write_bytes(flip(dec,bid))
        invoke(src,flip(expected,bid),'accept unrelated build-ID edit')
        # Existing output must be left intact, including symlinks/hardlinks.
        src.write_bytes(dec);out.write_bytes(b'keep')
        cmd=[str(exe),str(src),str(out),bb]
        assert subprocess.run(cmd,capture_output=True).returncode!=0 and out.read_bytes()==b'keep'
        out.unlink();out.symlink_to(src)
        assert subprocess.run(cmd,capture_output=True).returncode!=0 and src.read_bytes()==dec
        out.unlink();os.link(src,out)
        assert subprocess.run(cmd,capture_output=True).returncode!=0 and src.read_bytes()==dec
        out.unlink();print('PASS output isolation')
        # Check XZ length boundary: append a byte inside the declared section by
        # extending its size. The footer/index checks must reject this.
        off=e.shoff+e.sections.index(e.section('.gnu_debugdata'))*64+32
        bad=bytearray(dec);struct.pack_into('<Q',bad,off,e.section('.gnu_debugdata')[5]+1)
        src.write_bytes(bad);invoke(src,None,'reject trailing XZ byte')
        # The dispatcher's explicit recovery marker is the only fallback.
        dispatch=w/'patch-dispatch.sh'
        dispatch.write_text((ROOT/'module/patch-dispatch.sh').read_text().replace('/system/bin/sh','/bin/sh'))
        legacy=w/'patch-library.sh';legacy.write_text('#!/bin/sh\nprintf legacy > "$2"\n')
        src.write_bytes(dec[:63]);d=[ '/bin/sh',str(dispatch),str(src),str(out),bb]
        assert subprocess.run(d,capture_output=True).returncode!=0 and not out.exists()
        (w/'legacy-patcher').touch()
        assert subprocess.run(d,capture_output=True).returncode==0 and out.read_bytes()==b'legacy'
        out.unlink();(w/'legacy-patcher').unlink()
        exe.unlink()
        assert subprocess.run(d,capture_output=True).returncode!=0 and not out.exists()
        print('PASS explicit recovery and no automatic fallback')
    print('All native-port regression tests passed (host execution only)')

if __name__=='__main__':
    main()
