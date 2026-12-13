#!/usr/bin/env python3
"""Offline exact-build generator. Does not touch ADB or the phone.
Usage: python3 build-lhdcv5-400-900-v0.2.0-test1.py ORIGINAL.so V0.1.1.zip OUTPUT.zip
"""
import hashlib
import pathlib
import struct
import sys
import zipfile

ORIGINAL = '09a611a604769e60b4ae7f4b22c567b0d50098912d6594f15d311329599eae0c'
BASELINE = '84a99ed31c0c88d947dc8396f82c4d7582cf198ac891bcbd862d382158c7dcc3'
PAYLOAD = 'payload/libbluetooth_jni.so'

def sha(data):
    return hashlib.sha256(data).hexdigest()

def patch(data, offset, before, after):
    assert len(before) == len(after)
    if data[offset:offset+len(before)] != before:
        raise ValueError(f'Unexpected bytes at {offset:#x}')
    data[offset:offset+len(after)] = after

def word(n):
    return struct.pack('<I', n)

def replace_once(s, old, new):
    if s.count(old) != 1:
        raise ValueError(f'Unexpected script content: {old}')
    return s.replace(old, new)

def main(original_path, baseline_path, output_path):
    original = pathlib.Path(original_path).read_bytes()
    if sha(original) != ORIGINAL:
        raise ValueError('Original library SHA256 mismatch')
    with zipfile.ZipFile(baseline_path) as z:
        if z.testzip() is not None:
            raise ValueError('Baseline archive CRC failure')
        files = {i.filename: z.read(i) for i in z.infolist()}
    baseline = files[PAYLOAD]
    if sha(baseline) != BASELINE:
        raise ValueError('Known-good v0.1.1 payload SHA256 mismatch')
    # Independently reconstruct and confirm all four v0.1.1 modifications.
    checked = bytearray(original)
    for off, a, b in [
        (0x10969c, word(900), word(800)),
        (0x801ad4, bytes.fromhex('60f00736'), bytes.fromhex('83ffff17')),
        (0x92146c, bytes.fromhex('f58f4639'), bytes.fromhex('15068052')),
        (0x921760, bytes.fromhex('2a019052'), bytes.fromhex('ea009052')),
    ]:
        patch(checked, off, a, b)
    if checked != baseline:
        raise ValueError('Unexpected differences in known-good payload')
    # 48 kHz table: indices 3..8. Preserve all other rate tables and sentinel values.
    data = bytearray(baseline)
    for index, before, after in [(3,256,400),(4,320,500),(5,400,600),(6,500,700),(8,1000,900)]:
        patch(data, 0x109680+4*index, word(before), word(after))
    # Allow native quality index 8 through the previously 900-capped negotiation.
    # Shared C++ logic: other sample rates are NOT validated for this experiment.
    patch(data, 0x9219a8, word(0x72a0e0ca), word(0x72a100ca)) # movk w10, #0x806, lsl #16 (max map 0x30->8)
    patch(data, 0x921b68, word(0x52805fe9), word(0x52807fe9)) # low-rate allowed mask 0x2ff->0x3ff
    patch(data, 0x16093c, b'\x00', b'\x08') # low-rate quality remapping table: 8->8, not 0
    patch(data, 0x9223cc, word(0x528000e8), word(0x52800108)) # negotiated max extractor 0x30->8
    final = sha(data)
    files[PAYLOAD] = bytes(data)
    prop = files['module.prop'].decode()
    prop = replace_once(prop, 'name=LHDCv5 Quality 500/800 (Moto G84)', 'name=LHDCv5 Quality 400-900 EXPERIMENTAL (Moto G84)')
    prop = replace_once(prop, 'version=0.1.1', 'version=0.2.0-test1')
    prop = replace_once(prop, 'versionCode=2', 'versionCode=3')
    prop = replace_once(prop, 'description=Exact-build native LHDCv5 500/800 kbps trial, persistent at boot. Requires existing LHDC audio policy and LSPosed LHDC Quality Test v3 for live switching.', 'description=EXPERIMENTAL 48 kHz six fixed quality modes. ABR and other sample rates unvalidated; 900 may stutter. Requires existing LHDC audio policy and LSPosed Quality Test v3. Reboot after install.')
    files['module.prop'] = prop.encode()
    apply = files['apply.sh'].decode()
    apply = replace_once(apply, f'final={BASELINE}', f'previous={BASELINE}\nfinal={final}')
    apply = replace_once(apply, '"$orig"|"$prior"|"$final"', '"$orig"|"$prior"|"$previous"|"$final"')
    apply = replace_once(apply, '"$orig"|"$prior")', '"$orig"|"$prior"|"$previous")')
    apply = replace_once(apply, 'previously tested binary', 'experimental binary')
    apply = replace_once(apply, 'packaged, tested payload', 'packaged experimental payload')
    files['apply.sh'] = apply.encode()
    customize = files['customize.sh'].decode()
    customize = replace_once(customize, '500/800 patch', '400-900 EXPERIMENTAL patch (48 kHz only)')
    customize = replace_once(customize, 'Includes checksum-verified known-working native binary', 'Includes checksum-verified EXPERIMENTAL native binary; not device-tested')
    customize += 'ui_print \'- 900 may stutter; ABR and other sample rates are unvalidated\'\n'
    files['customize.sh'] = customize.encode()
    out = pathlib.Path(output_path)
    with zipfile.ZipFile(out, 'w', zipfile.ZIP_DEFLATED, compresslevel=9) as z:
        for name, content in files.items():
            info = zipfile.ZipInfo(name)
            info.create_system = 3
            info.external_attr = (0o100755 if name.endswith('.sh') else 0o100600 if name == PAYLOAD else 0o100644) << 16
            z.writestr(info, content, compress_type=zipfile.ZIP_DEFLATED, compresslevel=9)
    with zipfile.ZipFile(out) as z:
        if z.testzip() is not None or sha(z.read(PAYLOAD)) != final:
            raise ValueError('Output verification failed')
    print('Original:', ORIGINAL)
    print('Baseline:', BASELINE)
    print('Payload: ', final)
    print('48 kHz table:', struct.unpack_from('<15I', data, 0x109680))
    print('Output:', out, sha(out.read_bytes()))

if __name__ == '__main__':
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    main(*sys.argv[1:])
