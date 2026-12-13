.section .text,"ax"
.global entry
entry:
    // Original x0 = monotonic ms; x8 = elapsed; x20 = globals page.
    ldr w9, [x20, #0xc04]
    cmp w9, #13
    b.ne original_stats
    cmp x8, #100
    b.lo finish
    ldrb w9, [x20, #0xbf0]
    cmp w9, #1
    b.ne original_stats
    ldr x9, [x20, #0xbe8]
    cbz x9, original_stats
    ldr w8, [x9, #0x17e0]
    cmp w8, #1
    b.ne original_stats
    // Exact supported sample rates; native table indices 3..8 or 3..9.
    ldr w8, [x9, #0x1794]
    mov w14, #8
    mov w10, #48000
    cmp w8, w10
    b.eq rate_ok
    mov w10, #44100
    cmp w8, w10
    b.eq rate_ok
    mov w10, #0x7700
    movk w10, #1, lsl #16  // 96000
    cmp w8, w10
    b.ne original_stats
    mov w14, #9
rate_ok:
    ldr w8, [x9, #0x17a4]
    cmp w8, #13
    b.ne original_stats
    ldr w8, [x9, #0x17a0]
    sub w8, w8, #400
    cmp w8, #600
    b.hi original_stats
    mov w10, #100
    udiv w11, w8, w10
    msub w10, w11, w10, w8
    cbnz w10, original_stats
    add w11, w11, #3
    cmp w11, w14
    b.hi original_stats
    // Saved registers available at this point in original send routine.
    mov x19, x0
    mov x21, x9
    mov w22, w11
    mov w23, w22
    ldr w24, [x20, #0xbd4]
    mov w26, #0
    // 16-byte state: six u16 timers, u16 packed tiers, i8 streak, u8 grace.
    ldr w8, [x20, #0xc7c]
    cmp w8, #5
    b.ne tick
    mov w8, #4
    str w8, [x20, #0xc7c]
    str xzr, [x20, #0xc80]
    str xzr, [x20, #0xc88]
tick:
    add x8, x20, #0xc80
    mov w10, #6
1:  ldrh w9, [x8]
    subs w9, w9, #1
    csel w9, w9, wzr, hs
    strh w9, [x8], #2
    subs w10, w10, #1
    b.ne 1b
    ldrb w25, [x20, #0xc8f]
    cbz w25, normal
    sub w8, w25, #1
    strb w8, [x20, #0xc8f]
    cmp w24, #26
    b.hs emergency_grace
    b clear_streak
normal:
    cmp w24, #16
    b.lo low_or_hold
    cmp w24, #20
    b.hs down
    ldrsb w8, [x20, #0xc8e]
    tbnz w8, #31, down
    mov w8, #-1
    b save_streak
low_or_hold:
    cmp w24, #4
    b.hi clear_streak
    ldrsb w8, [x20, #0xc8e]
    cmp w8, #0
    csel w8, w8, wzr, ge
    cmp w8, #50
    b.hs up_ready
    add w8, w8, #1
    strb w8, [x20, #0xc8e]
    cmp w8, #50
    b.lo done
up_ready:
    cmp w22, w14
    b.hs done
    sub w9, w22, #3
    add x8, x20, #0xc80
    ldrh w9, [x8, w9, uxtw #1]
    cbnz w9, done
    add w23, w22, #1
    b apply
down:
    cmp w22, #3
    b.ls clear_streak
    // Backoff only for the rate that just failed, not all upward moves.
    sub w9, w22, #4
    lsl w10, w9, #1
    ldrh w11, [x20, #0xc8c]
    lsr w12, w11, w10
    and w12, w12, #3
    cmp w12, #0
    mov w26, #600
    b.eq set_retry
    cmp w12, #1
    mov w26, #1200
    b.eq set_retry
    mov w26, #3000
set_retry:
    cmp w12, #3
    cinc w12, w12, lo
    mov w13, #3
    lsl w13, w13, w10
    bic w11, w11, w13
    lsl w12, w12, w10
    orr w11, w11, w12
    strh w11, [x20, #0xc8c]
    add x8, x20, #0xc80
    strh w26, [x8, w9, uxtw #1]
    // Outside grace, severe congestion retains two-step reduction.
    cmp w24, #24
    cset w8, hs
    b reduce
emergency_grace:
    cmp w22, #3
    b.ls clear_streak
    // Residual congestion is not evidence that intermediate rate failed.
    mov w8, #0
reduce:
    sub w23, w22, #1
    sub w23, w23, w8
    cmp w23, #3
    mov w8, #3
    csel w23, w23, w8, hs
    mov w8, #5
    strb w8, [x20, #0xc8f]
apply:
    strb wzr, [x20, #0xc8e]
    mov x0, x21
    mov w1, w23
    mov w2, #0
    bl native_setter
    // Log actual decision inputs after native setter; no per-tick spam.
    mov w0, #4
    adr x1, log_tag
    adr x2, log_fmt
    mov w3, w22
    mov w4, w23
    mov w5, w24
    mov w6, w25
    mov w7, w26
    bl log_print
    b done
clear_streak:
    mov w8, #0
save_streak:
    strb w8, [x20, #0xc8e]
done:
    str wzr, [x20, #0xc68]
    str wzr, [x20, #0xc54]
    str wzr, [x20, #0xc50]
    str x19, [x20, #0xc58]
finish:
    b return_to_send
original_stats:
    // Fixed modes retain the original timer, registers and statistics path.
    ldr x8, [x20, #0xc58]
    sub x8, x0, x8
    cmp x8, #1000
    b original_cond
// Preserve test4d's diagnostic suppression only for adaptive mode;
// fixed modes execute their original instructions and diagnostic paths.
.global packet_hook
packet_hook:
    adrp x8, globals_page
    ldr w8, [x8, #0xc04]
    cmp w8, #13
    b.ne 2f
    b resume_packet
2:
    ldr h0, [x27, #2]
    b original_packet
.global reject_hook
reject_hook:
    adrp x8, globals_page
    ldr w8, [x8, #0xc04]
    cmp w8, #13
    b.ne 3f
    b resume_reject
3:
    mov w8, #825
    b original_reject
.balign 4
log_tag: .asciz "LHDC ABR"
log_fmt: .asciz "index %u -> %u queue=%u/28 grace=%u retry_ticks=%u"
.balign 4
