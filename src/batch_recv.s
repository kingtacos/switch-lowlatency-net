
.text
.global patched_recv_batch
patched_recv_batch:
    // Fast path for all normal Switch apps (bit 30 == 0): 2 insns, tail-call stock sys_recvfrom
    ldr     w8, [x1, #24]
    tbnz    w8, #30, .Lbatch
    b       sys_recvfrom

.Lbatch:
    stp     x29, x30, [sp, #-80]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]
    stp     x23, x24, [sp, #48]
    stp     x25, x26, [sp, #64]

    mov     x19, x0                 // x19 = td (struct thread*)
    mov     x20, x1                 // x20 = uap (struct recvfrom_args*)
    and     w21, w8, #~0x40000000   // w21 = base_flags (packet 0)
    orr     w25, w21, #0x80         // w25 = base_flags | MSG_DONTWAIT (packets 1..N)
    ldp     x22, x23, [x20, #8]     // x22 = base_buf, x23 = total_len
    mov     x24, xzr                // x24 = used bytes

    cbz     x22, .Leinval
    cmp     x23, #0x800             // require >= 2048B buffer so a full MTU datagram fits
    b.lo    .Leinval

    str     w21, [x20, #24]         // packet 0 uses caller base_flags (blocking w/ SO_RCVTIMEO)

.Lloop:
    sub     x8, x23, x24            // remaining = total_len - used
    cmp     x8, #0x800              // stop if < 2048B left (never truncate next MTU datagram)
    b.lo    .Ldone
    sub     x8, x8, #2              // cap = remaining - 2
    mov     w9, #0xffff
    cmp     x8, x9
    csel    x8, x9, x8, hi          // cap = min(cap, 0xffff)

    add     x26, x22, x24           // x26 = slot = base_buf + used
    add     x9, x26, #2             // payload ptr = slot + 2
    stp     x9, x8, [x20, #8]       // uap->buf = slot + 2; uap->len = cap
    str     xzr, [x19, #208]        // td->td_retval[0] = 0

    mov     x0, x19
    mov     x1, x20
    bl      sys_recvfrom
    cbnz    w0, .Lerr

    ldr     x8, [x19, #208]         // n = td->td_retval[0]
    mov     w9, #0xffff
    cmp     x8, x9
    b.hi    .Ldone

    // Alignment-safe little-endian uint16_t length prefix at slot[0..1]
    strb    w8, [x26]
    lsr     w9, w8, #8
    strb    w9, [x26, #1]

    add     x24, x24, x8
    add     x24, x24, #2            // used += 2 + n
    cbz     x8, .Ldone              // stop on 0-byte datagram / EOF

    str     w25, [x20, #24]         // packets 1..N: always MSG_DONTWAIT (0x80)
    b       .Lloop

.Lerr:
    cbnz    x24, .Ldone             // already packed >= 1 pkt -> return success with used bytes
    b       .Lret                   // packet 0 failed -> propagate exact errno in w0

.Leinval:
    mov     w0, #22                 // EINVAL
    b       .Lret

.Ldone:
    str     x24, [x19, #208]        // td->td_retval[0] = used
    mov     w0, wzr                 // return 0 (success)

.Lret:
    ldp     x25, x26, [sp, #64]
    ldp     x23, x24, [sp, #48]
    ldp     x21, x22, [sp, #32]
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #80
    ret
