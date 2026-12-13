#!/usr/bin/env python3
"""Build exact-test3 Magisk and optional temporary manual ZIP. Offline, Python 3 only.
Usage: python3 build-lhdcv5-test5.py TEST3.zip MAGISK.zip [MANUAL.zip]
Embedded ARM64 code assembled with clang/ld.lld. To reproduce assembly, use
source and linker script in manual ZIP and the commands in build instructions.
"""
import hashlib, pathlib, struct, sys, zipfile
BASE = '5898e829df342be567a9039581f83342c3cc2ade1310a338425b9b9c2410c1a0'
CODE = bytes.fromhex('89064cb93f350071011300541f9101f1a312005489c26f393f0500716112005489f645f9291200b428e157b91f050071c1110054289557b90e0180520a7097521f010a6b200100548a8895521f010a6bc00000540ae08e522a00a0721f010a6b411000542e01805228a557b91f350071c10f005428a157b9084106511f610971480f00548a0c80520b09ca1a6aa10a1bca0e00356b0d00117f010e6b680e0054f30300aaf50309aaf6030b2af703162a98d64bb91a008052887e4cb91f150071a100005488008052887e0cb99f4206f99f4606f988023291ca008052090140792905007129219f1a092500784a05007161ffff54993e7239d900003428070051883e32391f6b007102070054500000141f430071e30000541f53007102030054883af239c802f83708008012490000141f130071c8080054883af2391f01007108a19f1a1fc90071a200005408050011883a32391fc90071e3070054df020e6ba2070054c90e0051880232910959697829070035d706001126000014df0e007169060054c91200512a791f538b1a59796c25ca1a8c0500129f0100711a4b8052a00000549f0500711a968052400000541a7781529f0d00718c258c1a6d008052ad21ca1a6b012d0a8c21ca1a6b010c2a8b1a1979880232911a5929781f630071e8379f1a04000014df0e00710903005408008052d7060051f702084bff0e007168008052f722881aa8008052883e32399f3a3239e00315aae103172a0200805243a8d797800080524104001062040030e303162ae403172ae503182ae603192ae7031a2a47f9ff970300001408008052883a32399f6a0cb99f560cb99f520cb9932e06f907e8ed17882e46f9080008cb1fa10ff1aae7ed17280400b008054cb91f350071410000547ae7ed176007407d49e7ed17280400b008054cb91f3500714100005490e7ed17286780527de7ed174c4844432041425200696e646578202575202d3e2025752071756575653d25752f32382067726163653d25752072657472795f7469636b733d257500')
ASM = '.section .text,"ax"\n.global entry\nentry:\n    // Original x0 = monotonic ms; x8 = elapsed; x20 = globals page.\n    ldr w9, [x20, #0xc04]\n    cmp w9, #13\n    b.ne original_stats\n    cmp x8, #100\n    b.lo finish\n    ldrb w9, [x20, #0xbf0]\n    cmp w9, #1\n    b.ne original_stats\n    ldr x9, [x20, #0xbe8]\n    cbz x9, original_stats\n    ldr w8, [x9, #0x17e0]\n    cmp w8, #1\n    b.ne original_stats\n    // Exact supported sample rates; native table indices 3..8 or 3..9.\n    ldr w8, [x9, #0x1794]\n    mov w14, #8\n    mov w10, #48000\n    cmp w8, w10\n    b.eq rate_ok\n    mov w10, #44100\n    cmp w8, w10\n    b.eq rate_ok\n    mov w10, #0x7700\n    movk w10, #1, lsl #16  // 96000\n    cmp w8, w10\n    b.ne original_stats\n    mov w14, #9\nrate_ok:\n    ldr w8, [x9, #0x17a4]\n    cmp w8, #13\n    b.ne original_stats\n    ldr w8, [x9, #0x17a0]\n    sub w8, w8, #400\n    cmp w8, #600\n    b.hi original_stats\n    mov w10, #100\n    udiv w11, w8, w10\n    msub w10, w11, w10, w8\n    cbnz w10, original_stats\n    add w11, w11, #3\n    cmp w11, w14\n    b.hi original_stats\n    // Saved registers available at this point in original send routine.\n    mov x19, x0\n    mov x21, x9\n    mov w22, w11\n    mov w23, w22\n    ldr w24, [x20, #0xbd4]\n    mov w26, #0\n    // 16-byte state: six u16 timers, u16 packed tiers, i8 streak, u8 grace.\n    ldr w8, [x20, #0xc7c]\n    cmp w8, #5\n    b.ne tick\n    mov w8, #4\n    str w8, [x20, #0xc7c]\n    str xzr, [x20, #0xc80]\n    str xzr, [x20, #0xc88]\ntick:\n    add x8, x20, #0xc80\n    mov w10, #6\n1:  ldrh w9, [x8]\n    subs w9, w9, #1\n    csel w9, w9, wzr, hs\n    strh w9, [x8], #2\n    subs w10, w10, #1\n    b.ne 1b\n    ldrb w25, [x20, #0xc8f]\n    cbz w25, normal\n    sub w8, w25, #1\n    strb w8, [x20, #0xc8f]\n    cmp w24, #26\n    b.hs emergency_grace\n    b clear_streak\nnormal:\n    cmp w24, #16\n    b.lo low_or_hold\n    cmp w24, #20\n    b.hs down\n    ldrsb w8, [x20, #0xc8e]\n    tbnz w8, #31, down\n    mov w8, #-1\n    b save_streak\nlow_or_hold:\n    cmp w24, #4\n    b.hi clear_streak\n    ldrsb w8, [x20, #0xc8e]\n    cmp w8, #0\n    csel w8, w8, wzr, ge\n    cmp w8, #50\n    b.hs up_ready\n    add w8, w8, #1\n    strb w8, [x20, #0xc8e]\n    cmp w8, #50\n    b.lo done\nup_ready:\n    cmp w22, w14\n    b.hs done\n    sub w9, w22, #3\n    add x8, x20, #0xc80\n    ldrh w9, [x8, w9, uxtw #1]\n    cbnz w9, done\n    add w23, w22, #1\n    b apply\ndown:\n    cmp w22, #3\n    b.ls clear_streak\n    // Backoff only for the rate that just failed, not all upward moves.\n    sub w9, w22, #4\n    lsl w10, w9, #1\n    ldrh w11, [x20, #0xc8c]\n    lsr w12, w11, w10\n    and w12, w12, #3\n    cmp w12, #0\n    mov w26, #600\n    b.eq set_retry\n    cmp w12, #1\n    mov w26, #1200\n    b.eq set_retry\n    mov w26, #3000\nset_retry:\n    cmp w12, #3\n    cinc w12, w12, lo\n    mov w13, #3\n    lsl w13, w13, w10\n    bic w11, w11, w13\n    lsl w12, w12, w10\n    orr w11, w11, w12\n    strh w11, [x20, #0xc8c]\n    add x8, x20, #0xc80\n    strh w26, [x8, w9, uxtw #1]\n    // Outside grace, severe congestion retains two-step reduction.\n    cmp w24, #24\n    cset w8, hs\n    b reduce\nemergency_grace:\n    cmp w22, #3\n    b.ls clear_streak\n    // Residual congestion is not evidence that intermediate rate failed.\n    mov w8, #0\nreduce:\n    sub w23, w22, #1\n    sub w23, w23, w8\n    cmp w23, #3\n    mov w8, #3\n    csel w23, w23, w8, hs\n    mov w8, #5\n    strb w8, [x20, #0xc8f]\napply:\n    strb wzr, [x20, #0xc8e]\n    mov x0, x21\n    mov w1, w23\n    mov w2, #0\n    bl native_setter\n    // Log actual decision inputs after native setter; no per-tick spam.\n    mov w0, #4\n    adr x1, log_tag\n    adr x2, log_fmt\n    mov w3, w22\n    mov w4, w23\n    mov w5, w24\n    mov w6, w25\n    mov w7, w26\n    bl log_print\n    b done\nclear_streak:\n    mov w8, #0\nsave_streak:\n    strb w8, [x20, #0xc8e]\ndone:\n    str wzr, [x20, #0xc68]\n    str wzr, [x20, #0xc54]\n    str wzr, [x20, #0xc50]\n    str x19, [x20, #0xc58]\nfinish:\n    b return_to_send\noriginal_stats:\n    // Fixed modes retain the original timer, registers and statistics path.\n    ldr x8, [x20, #0xc58]\n    sub x8, x0, x8\n    cmp x8, #1000\n    b original_cond\n// Preserve test4d\'s diagnostic suppression only for adaptive mode;\n// fixed modes execute their original instructions and diagnostic paths.\n.global packet_hook\npacket_hook:\n    adrp x8, globals_page\n    ldr w8, [x8, #0xc04]\n    cmp w8, #13\n    b.ne 2f\n    b resume_packet\n2:\n    ldr h0, [x27, #2]\n    b original_packet\n.global reject_hook\nreject_hook:\n    adrp x8, globals_page\n    ldr w8, [x8, #0xc04]\n    cmp w8, #13\n    b.ne 3f\n    b resume_reject\n3:\n    mov w8, #825\n    b original_reject\n.balign 4\nlog_tag: .asciz "LHDC ABR"\nlog_fmt: .asciz "index %u -> %u queue=%u/28 grace=%u retry_ticks=%u"\n.balign 4\n'
LINK = 'SECTIONS { .text 0xdaa010 : { *(.text) } /DISCARD/ : { *(.comment) *(.note*) } }\n'
SHELL = '#!/system/bin/sh\n# Manual, RAM-only test. No module installation, boot script, restart or retry.\nset -eu\nbb=/data/adb/magisk/busybox\nbase=/apex/com.android.bt/lib64/libbluetooth_jni.so\nalias=/apex/com.android.bt@370399999/lib64/libbluetooth_jni.so\nbaseline=@BASE@\nexperimental=@NEW@\npayload=${1:-/data/local/tmp/lhdc-test5.so}\nwork=/dev/lhdc-test5\nfile=$work/test5.so\nfail(){ echo "ERROR: $*" >&2; exit 1; }\n[ "$(id -u)" = 0 ] || fail \'Root required\'\n[ -x "$bb" ] || fail \'Magisk busybox missing\'\n[ -f "$payload" ] || fail \'Payload not found\'\n[ ! -e "$work" ] || fail \'Test already staged; reboot before retrying\'\n[ "$(settings get global bluetooth_on)" = 0 ] || fail \'Turn Bluetooth OFF before activating this test\'\nzyg=$(pidof zygote64 || true)\ncase "$zyg" in \'\'|*[!0-9]*) fail \'zygote64 not available\';; esac\nrun(){ "$bb" nsenter -t "$zyg" -m -- "$@"; }\ncheck(){ h=$(run "$bb" sha256sum "$1") || return 1; [ "${h%% *}" = "$2" ]; }\nprintf \'%s  %s\\n\' "$experimental" "$payload" | "$bb" sha256sum -c - || fail \'Payload checksum mismatch\'\nfor dst in "$base" "$alias"; do\n  check "$dst" "$baseline" || fail "Test3 is not active at $dst"\ndone\nmkdir -m 0700 "$work"\n"$bb" cp "$payload" "$file"\nchmod 0644 "$file"\nctx=$(run ls -Z "$base" | "$bb" awk \'{print $1}\')\ncase "$ctx" in u:object_r:*:s0) ;; *) fail \'Cannot determine library SELinux label\';; esac\nchcon "$ctx" "$file"\nprintf \'%s  %s\\n\' "$experimental" "$file" | run "$bb" sha256sum -c - || fail \'Staged payload is not visible or invalid\'\n# If alias and base refer to the same mount, the first bind may cover both.\nmounted=\'\'\nrollback(){ for d in $mounted; do run "$bb" umount "$d" || true; done; }\nfor dst in "$base" "$alias"; do\n  if check "$dst" "$experimental"; then continue; fi\n  if ! check "$dst" "$baseline"; then rollback; fail "Unexpected change at $dst; reboot"; fi\n  if ! run "$bb" mount -o bind "$file" "$dst"; then rollback; fail "Mount failed at $dst; reboot"; fi\n  mounted="$dst $mounted"\n  if ! check "$dst" "$experimental"; then rollback; fail "Verification failed at $dst; reboot"; fi\ndone\nif ! check "$base" "$experimental" || ! check "$alias" "$experimental"; then rollback; fail \'Final verification failed; reboot\'; fi\nprintf \'Test5 is staged only in zygote64 mount namespace.\\n\'\nprintf \'Expected loaded inode: %s\\n\' "$(run "$bb" stat -Lc \'%i\' "$file")"\nprintf \'No app was restarted. Turn Bluetooth on manually; verify actual loaded inode.\\n\'\nprintf \'Reboot to discard test5 and return to installed test3.\\n\'\n'
README = "LHDCv5 Quality + Adaptive v0.3.0-test5 (EXPERIMENTAL, exact Moto G84 build)\nRequires the existing LHDC audio policy configuration and LSPosed Quality Test v3.\nOption 1: adaptive 400–900 kbps at 44.1/48 kHz, 400–1000 at 96 kHz.\nOptions 2–10: identical to test3; 256, 320, 400, 500, 600, 700, 800, 900, 900/1000.\n88.2 and 192 kHz are not supported by this patch. 16/24-bit selection unchanged.\nAdaptive controller is test4e with rate-specific ceiling and a sixth per-rate timer.\nQueue checks ~100 ms active transmission; <=4 for 50 checks increases one step;\n16–19 twice or >=20 once reduces; >=24 outside grace reduces two steps.\nRecovery grace 5 checks, emergency reduction at >=26. Per-rate retry 600/1200/3000\nactive ticks; native reset clears state. LHDC ABR logs decisions; native success\nlogs confirm setter result. Grace field is the pre-decision value.\nNo new boot hooks, loops, daemons or automatic Bluetooth restarts. Persistent ZIP\nretains test3's bounded early/late mount mechanism, including existing readiness\nretry (maximum 90 checks, 2 seconds apart). Exact checksum guards remain in place.\nManual ZIP: do NOT flash; use only over active test3 after reboot. Reboot discards it.\nMagisk ZIP: same module ID as test3, install over it and reboot. If necessary,\ntoggle Bluetooth off/on and verify mapped inode against boot.log. If unstable,\ndisable lhdc_quality_800 and reboot; reinstall the saved test3 ZIP to roll back.\nUnverified: 44.1/96 adaptive on device, native thread safety, actual transmitted\nbitrate after dynamic adjustments, extended reconnect/codec switching regressions.\n900/1000 fixed modes can stutter on this hardware. No promise against boot loops.\n"

BUILD = """clang --target=aarch64-linux-gnu -c test5.S -o test5.o
ld.lld -T test5.ld --defsym=native_setter=0x39433c --defsym=log_print=0xda8770 --defsym=return_to_send=0x924290 --defsym=original_cond=0x92412c --defsym=globals_page=0xe2f000 --defsym=resume_packet=0x924080 --defsym=original_packet=0x923fc4 --defsym=resume_reject=0x9240f4 --defsym=original_reject=0x9240b0 -e entry test5.o -o test5.elf
llvm-objcopy -O binary --only-section=.text test5.elf test5.bin
"""
PAYLOAD='payload/libbluetooth_jni.so'
def sha(b): return hashlib.sha256(b).hexdigest()
def replace(s,a,b):
    if s.count(a)!=1: raise ValueError(f'Unexpected text: {a}')
    return s.replace(a,b)
def branch(src,dst):
    delta=dst-src
    if delta%4 or not -(1<<27)<=delta<(1<<27): raise ValueError('Branch range')
    return 0x14000000|((delta//4)&0x3ffffff)
def main(src,dst,manual=None):
    paths=[pathlib.Path(p).resolve() for p in [src,dst]+([manual] if manual else [])]
    if len(set(paths))!=len(paths): raise ValueError('Use distinct input/output paths')
    with zipfile.ZipFile(src) as z:
        if z.testzip(): raise ValueError('Bad input CRC')
        entries=[(i,z.read(i)) for i in z.infolist()]
    files={i.filename:b for i,b in entries}
    b=files[PAYLOAD]
    if sha(b)!=BASE: raise ValueError('Wrong test3 payload')
    d=bytearray(b)
    cave=0xdaa010; end=cave+len(CODE)
    if end>0xdab000 or any(b[cave:0xdab000]): raise ValueError('Unexpected RX padding')
    phoff=struct.unpack_from('<Q',b,32)[0]; es,n=struct.unpack_from('<HH',b,54)
    if (phoff,es,n)!=(64,56,11): raise ValueError('Unexpected ELF header')
    ph=phoff+2*es
    if struct.unpack_from('<IIQQQQQQ',b,ph)!=(1,5,0x315000,0x315000,0x315000,0xa95010,0xa95010,0x1000): raise ValueError('Unexpected RX segment')
    if struct.unpack_from('<IIQQQQQQ',b,ph+es)[:4]!=(1,6,0xdab000,0xdab000): raise ValueError('Unexpected next segment')
    struct.pack_into('<QQ',d,ph+32,end-0x315000,end-0x315000)
    d[cave:end]=CODE
    hooks=[(0x924128,0xf10fa11f,0xdaa010),(0x923fc0,0x7d400760,0xdaa288),(0x9240ac,0x52806728,0xdaa2a4)]
    for addr,expected,target in hooks:
        if struct.unpack_from('<I',d,addr)[0]!=expected: raise ValueError('Unexpected hook instruction')
        struct.pack_into('<I',d,addr,branch(addr,target))
    out=bytes(d)
    if len(out)!=len(b): raise ValueError('Changed file size')
    regions=sorted([(ph+32,ph+48),(cave,end)]+[(a,a+4) for a,_,_ in hooks])
    last=0
    for lo,hi in regions:
        if lo<last or out[last:lo]!=b[last:lo]: raise ValueError('Unexpected binary difference')
        last=hi
    if out[last:]!=b[last:]: raise ValueError('Unexpected trailing change')
    for off,maximum in [(0x109644,900),(0x109680,900),(0x1096bc,1000)]:
        if struct.unpack_from('<10I',out,off)!=(64,256,320,400,500,600,700,800,900,maximum): raise ValueError('Incorrect fixed bitrate table')
    digest=sha(out); files[PAYLOAD]=out
    prop=files['module.prop'].decode()
    prop=replace(prop,'name=LHDCv5 Quality 256-1000 EXPERIMENTAL (Moto G84)','name=LHDCv5 Quality + Adaptive EXPERIMENTAL (Moto G84)')
    prop=replace(prop,'version=0.2.0-test3','version=0.3.0-test5')
    prop=replace(prop,'versionCode=5','versionCode=6')
    prop=replace(prop,'description=EXPERIMENTAL 44.1/48/96 kHz fixed modes; 256-900 at low rates, up to 1000 at 96. ABR moved to option 1, not repaired. 192 kHz not supported by this patch; 88.2 kHz unavailable. Requires audio policy and LSPosed v3. Reboot.','description=EXPERIMENTAL 44.1/48/96 kHz fixed 256-900/1000 and adaptive option 1 (400-900/1000). Requires existing LHDC audio policy and LSPosed v3. Reboot. 88.2/192 kHz unsupported.')
    files['module.prop']=prop.encode()
    s=files['apply.sh'].decode()
    s=replace(s,f'final={BASE}',f'test3={BASE}\nfinal={digest}')
    s=replace(s,'"$orig"|"$prior"|"$previous"|"$test1"|"$test2"|"$final"','"$orig"|"$prior"|"$previous"|"$test1"|"$test2"|"$test3"|"$final"')
    s=replace(s,'"$orig"|"$prior"|"$previous"|"$test1"|"$test2")','"$orig"|"$prior"|"$previous"|"$test1"|"$test2"|"$test3")')
    files['apply.sh']=s.encode()
    s=files['customize.sh'].decode()
    s=replace(s,'256-1000 EXPERIMENTAL patch (44.1/48/96 kHz only)','256-1000 + adaptive EXPERIMENTAL patch (44.1/48/96 kHz only)')
    s=replace(s,'900/1000 may stutter; ABR is not repaired; do not use 192 kHz','900/1000 fixed may stutter; adaptive option 1; do not use 192 kHz')
    files['customize.sh']=s.encode()
    with zipfile.ZipFile(dst,'w',zipfile.ZIP_DEFLATED,compresslevel=9) as z:
        for i,_ in entries: z.writestr(i,files[i.filename],compress_type=zipfile.ZIP_DEFLATED,compresslevel=9)
        z.writestr('README.txt',README)
    with zipfile.ZipFile(dst) as z:
        if z.testzip() or sha(z.read(PAYLOAD))!=digest: raise ValueError('Bad Magisk ZIP')
    if manual:
        shell=SHELL.replace('@BASE@',BASE).replace('@NEW@',digest)
        with zipfile.ZipFile(manual,'w',zipfile.ZIP_DEFLATED,compresslevel=9) as z:
            z.writestr('lhdc-test5.so',out)
            z.writestr('activate-test5.sh',shell)
            z.writestr('test5.S',ASM)
            z.writestr('test5.ld',LINK)
            z.writestr('BUILD.txt',BUILD)
            z.writestr('README.txt','MANUAL TEST ONLY — do not install this ZIP in Magisk.\n'+README)
        with zipfile.ZipFile(manual) as z:
            if z.testzip() or sha(z.read('lhdc-test5.so'))!=digest: raise ValueError('Bad manual ZIP')
    print('Payload SHA256:',digest)
    print('Magisk ZIP SHA256:',sha(pathlib.Path(dst).read_bytes()))
    if manual: print('Manual ZIP SHA256:',sha(pathlib.Path(manual).read_bytes()))
    print('Changed bytes:',sum(a!=c for a,c in zip(b,out)))
if __name__=='__main__':
    if len(sys.argv) not in (3,4): sys.exit(__doc__)
    main(*sys.argv[1:])
