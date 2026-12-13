#!/usr/bin/env python3
"""Offline incremental build. Usage: python3 build-lhdcv5-256-1000-v0.2.0-test3.py TEST2.zip OUTPUT.zip
No ADB, phone changes, or external dependencies. Exact Moto G84 build only.
"""
import hashlib, pathlib, struct, sys, zipfile
PAYLOAD='payload/libbluetooth_jni.so'
BASE='9a392a4362660d34c88e3e9cd015c2ca78bbf0920a03021d03627f45a03ad07c'
def sha(b): return hashlib.sha256(b).hexdigest()
def replace(s,a,b):
    if s.count(a)!=1: raise ValueError(f'Unexpected text: {a}')
    return s.replace(a,b)
def patch(data,off,old,new,fmt='<I'):
    if struct.unpack_from(fmt,data,off)[0]!=old: raise ValueError(f'Unexpected data at {off:#x}')
    struct.pack_into(fmt,data,off,new)
def movw(rd,imm): return 0x52800000|(imm<<5)|rd
def movkw16(rd,imm): return 0x72a00000|(imm<<5)|rd
def branch(pc,target):
    delta=target-pc
    assert delta%4==0 and -(1<<27)<=delta<(1<<27)
    return 0x14000000|((delta//4)&0x3ffffff)
def main(src,dst):
    if pathlib.Path(src).resolve()==pathlib.Path(dst).resolve(): raise ValueError('Preserve input ZIP')
    with zipfile.ZipFile(src) as z:
        if z.testzip(): raise ValueError('Input CRC failure')
        entries=[(i,z.read(i)) for i in z.infolist()]
    files={i.filename:b for i,b in entries}
    d=bytearray(files[PAYLOAD]); assert sha(d)==BASE, 'Wrong baseline payload'
    # Encoder init at 0x388cc0 selects 44.1, 96, 192 or 48 kHz table.
    # 88.2 kHz is rejected by both sample-rate decoder and encoder validation.
    tables={44100:(0x109644,(64,160,192,240,320,400,480,900,1000,1100,1200,1300,1400,99999,1536000)),
            48000:(0x109680,(64,160,192,400,500,600,700,800,900,1100,1200,1300,1400,99999,1536000)),
            96000:(0x1096bc,(64,160,192,256,320,400,500,900,1000,1100,1200,1300,1400,99999,1536000))}
    untouched_192=bytes(d[0x1096f8:0x109734])
    for rate,(off,old) in tables.items():
        target=(64,256,320,400,500,600,700,800,900,1000 if rate==96000 else 900)+old[10:]
        assert struct.unpack_from('<15I',d,off)==old
        for idx,(a,b) in enumerate(zip(old,target)):
            if a!=b: patch(d,off+idx*4,a,b)
    # Move config quality 0 -> native AUTO (13); 9 -> native fixed 9.
    # This table was also used for max/min extraction. Those extractors already
    # return native index 0..8 (now 0..9), so bypass their identity lookup only.
    for off,a,b in [(0x16095c,0,13),(0x160980,13,9),
                    (0x922d50,0xb8687a88,0xd503201f),(0x922d74,0xb8687a88,0xd503201f),
                    (0x921944,0x7100257f,0x7100017f), # bypass config clamps for AUTO=0
                    (0x92198c,0x52800129,movw(9,0)), # ABR config log index
                    (0x923104,0x52800128,movw(8,0))]: # untagged fallback still native AUTO
        patch(d,off,a,b)
    # Config diagnostic only: selector 9 must no longer use the ABR log branch.
    # Reuse old index-0 case, label it using existing 'HIGH (900 Kbps)' text;
    # native encoder numeric bitrate, not this legacy string, is authoritative.
    patch(d,0x1608de,0,0xa9,'<H')
    # 0x921c20 ADRP x12, 0x4f000; ADD x12,x12,#0x742 (same 15-byte string length).
    def adrp(rd,pc,target):
        imm=((target&~0xfff)-(pc&~0xfff))//4096
        return 0x90000000|((imm&3)<<29)|(((imm>>2)&0x7ffff)<<5)|rd
    patch(d,0x921c20,0xf0ffbb4c,adrp(12,0x921c20,0x4f742))
    patch(d,0x921c24,0x9118e58c,0x91000000|(0x742<<10)|(12<<5)|12)
    patch(d,0x921c34,0x2a1f03e9,movw(9,9))
    # 96 kHz negotiated flag 0x00 (1000); lower rates preserve test2 flag 0x30
    # (900). Both ceilings use index 9, whose low-rate table entry is 900.
    # Existing code/logging space only: no new executable sections/trampolines.
    # The original code logs the selected max flag after this block.
    for off,a,b in [(0x92146c,0x52800615,0x7100137f), # cmp w27,#4 (96 kHz)
                    (0x921470,0xb24002c8,0x52800615), # mov w21,#0x30
                    (0x921474,0x139512ba,0x1a9503f5), # csel w21,wzr,w21,eq
                    (0x92147c,0x7100075f,0x139512ba), # ror w26,w21,#4
                    (0x921480,0x540000cc,0xb24002c8), # orr x8,x22,#1
                    (0x921488,0x7100075f,branch(0x921488,0x921498)),
                    (0x9219a4,0x5280a10a,movw(10,0x509)),
                    (0x9219a8,0x72a100ca,movkw16(10,0x906)),
                    (0x9223cc,0x52800108,movw(8,9)),
                    (0x9223d4,0x52800108,movw(8,9))]:
        patch(d,off,a,b)
    # Enable selectors 1 and 2 (256/320). Lower both C++ min paths to 1 for
    # the 256/400 advertised minimum flags. Keep high-rate low-index clamp
    # for 192 kHz, bypass it for 96 kHz. ABR algorithm/table is not modified.
    for off in (0x921a44,0x921a4c,0x922554,0x922564): patch(d,off,0x52800068,movw(8,1))
    patch(d,0x921acc,0x7a441b64,0xd503201f) # preceding cmp w27,#1 retained
    assert bytes(d[0x1096f8:0x109734])==untouched_192
    final=sha(d); files[PAYLOAD]=bytes(d)
    prop=files['module.prop'].decode()
    prop=replace(prop,'name=LHDCv5 Quality 400-900 EXPERIMENTAL (Moto G84)','name=LHDCv5 Quality 256-1000 EXPERIMENTAL (Moto G84)')
    prop=replace(prop,'version=0.2.0-test2','version=0.2.0-test3')
    prop=replace(prop,'versionCode=4','versionCode=5')
    prop=replace(prop,'description=EXPERIMENTAL 48 kHz six fixed quality modes. ABR and other sample rates unvalidated; 900 may stutter. Requires existing LHDC audio policy and LSPosed Quality Test v3. Reboot after install.','description=EXPERIMENTAL 44.1/48/96 kHz fixed modes; 256-900 at low rates, up to 1000 at 96. ABR moved to option 1, not repaired. 192 kHz not supported by this patch; 88.2 kHz unavailable. Requires audio policy and LSPosed v3. Reboot.')
    files['module.prop']=prop.encode()
    s=files['apply.sh'].decode()
    s=replace(s,f'final={BASE}',f'test2={BASE}\nfinal={final}')
    s=replace(s,'"$orig"|"$prior"|"$previous"|"$test1"|"$final"','"$orig"|"$prior"|"$previous"|"$test1"|"$test2"|"$final"')
    s=replace(s,'"$orig"|"$prior"|"$previous"|"$test1")','"$orig"|"$prior"|"$previous"|"$test1"|"$test2")')
    files['apply.sh']=s.encode()
    s=files['customize.sh'].decode()
    s=replace(s,'400-900 EXPERIMENTAL patch (48 kHz only)','256-1000 EXPERIMENTAL patch (44.1/48/96 kHz only)')
    s=replace(s,'900 may stutter; ABR and other sample rates are unvalidated','900/1000 may stutter; ABR is not repaired; do not use 192 kHz')
    files['customize.sh']=s.encode()
    with zipfile.ZipFile(dst,'w',zipfile.ZIP_DEFLATED,compresslevel=9) as z:
        for i,_ in entries: z.writestr(i,files[i.filename],compress_type=zipfile.ZIP_DEFLATED,compresslevel=9)
    with zipfile.ZipFile(dst) as z:
        if z.testzip() or sha(z.read(PAYLOAD))!=final: raise ValueError('Output verification failed')
    print('Payload SHA256:',final)
    for rate,(off,_) in tables.items(): print(rate,struct.unpack_from('<15I',d,off))
    print('Archive SHA256:',sha(pathlib.Path(dst).read_bytes()))
if __name__=='__main__':
    if len(sys.argv)!=3: sys.exit(__doc__)
    main(*sys.argv[1:])
