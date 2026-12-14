#!/usr/bin/env python3
"""Exercise the Android Go generator compiled for the host against the Python oracle."""
import importlib.util
import binascii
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
        # Every block is preflighted, including a later block in a multi-block
        # stream. Recalculate the header CRC to exercise dictionary validation,
        # not just checksum failure. The wrapper must never be invoked on a
        # malformed stream; on valid input it permits only direct xz -dc.
        debug = e.section('.gnu_debugdata')[4]
        stream = dec[debug:debug+e.section('.gnu_debugdata')[5]]
        footer = stream[-12:]
        index_size = (struct.unpack_from('<I',footer,4)[0]+1)*4
        index = stream[-12-index_size:-16]
        pos = 1
        def vli():
            nonlocal pos
            n = shift = 0
            while True:
                b = index[pos]; pos += 1
                n |= (b & 127) << shift
                if b < 128: return n
                shift += 7
        count = vli()
        blocks = []
        block = debug+12
        for _ in range(count):
            unpadded, size = vli(), vli()
            blocks.append((block, unpadded))
            block += (unpadded+3)&~3
        assert len(blocks)>1
        called = w/'decoder-called'
        wrapper = w/'decoder-wrapper'
        wrapper.write_text('#!/bin/sh\n' + 'touch '+str(called)+'\n' +
                           '[ "$#" = 2 ] && [ "$1" = xz ] && [ "$2" = -dc ] || exit 99\n' +
                           'exec '+bb+' "$@"\n')
        wrapper.chmod(0o755)
        src.write_bytes(dec)
        command = [str(exe),str(src),str(out),str(wrapper)]
        result = subprocess.run(command,capture_output=True,timeout=15)
        assert result.returncode==0 and called.exists() and out.read_bytes()==expected, result.stderr
        out.unlink();called.unlink()
        print('PASS direct BusyBox invocation without shell or virtual limit')
        for label,offset in [('first',blocks[0][0]),('last',blocks[-1][0])]:
            # Known fixtures have a single LZMA2 filter and no optional sizes.
            assert dec[offset+1:offset+4]==b'\x00\x21\x01'
            for prop in (29,40,255):
                bad=bytearray(dec);bad[offset+4]=prop
                header=(bad[offset]+1)*4
                struct.pack_into('<I',bad,offset+header-4,binascii.crc32(bad[offset:offset+header-4]))
                src.write_bytes(bad)
                result=subprocess.run(command,capture_output=True,timeout=15)
                assert result.returncode!=0 and b'XZ dictionary' in result.stderr and not called.exists() and not out.exists(),result.stderr
            print('PASS reject oversized/invalid '+label+' XZ block dictionary before decoding')
        offset, unpadded = blocks[0]
        bad=bytearray(dec);header=(bad[offset]+1)*4
        bad[offset+header]=0 # premature end marker; would disagree with index
        src.write_bytes(bad)
        result=subprocess.run(command,capture_output=True,timeout=15)
        assert result.returncode!=0 and b'end marker disagrees' in result.stderr and not called.exists() and not out.exists(),result.stderr
        print('PASS reject dishonest block boundary before decoding')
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
