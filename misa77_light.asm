********************************************************************************
; misa77 - Light-format decoder (68000, vasm Motorola syntax)
; SPDX-License-Identifier: MIT
********************************************************************************

        include "misa77.i"

;-------------------------------------------------------------------------------
; Build flags (set before including, or via vasm -D). Defaults = speed build.
;-------------------------------------------------------------------------------
        ifnd    M77_LIGHT_FAST
M77_LIGHT_FAST = 1                              ; 1 = speed (copy ladder + bulk copy, ~346 B)
        endc                                    ; 0 = size  (plain byte loops, ~178 B)
        ifnd    M77_LIGHT_MOVE_ALIGNED
M77_LIGHT_MOVE_ALIGNED = 1                      ; (FAST only) bulk copies use move.l 32-byte blocks when src/dst share parity
        endc

********************************************************************************
; Decodes a raw misa77 *light* stream (levels 1-5).
; Reference hot loop: the misa77 repo's src/decompressor_zoo/light_unsafe_dimpl.h
; (and docs/format.md).
;
; This is a TRUSTING decoder (no corrupt-input validation).
;-------------------------------------------------------------------------------
; Calling convention:
;   IN : a0 = source (raw light stream; must be word-aligned / even)
;        a1 = destination buffer (>= n bytes; +32 slack recommended for FAST)
;        d0 = source size in bytes (the exact compressed length)
;   OUT: d0 = number of bytes written (== n)
;-------------------------------------------------------------------------------
Misa77Decode:
        move.l  d0,d7                           ; d7 = src_size
        M77_LDLE32 a0,d0                        ; d0 = n

        moveq   #M77_SMALL_LIM,d1
        cmp.l   d1,d0
        bhi.s   .big
;----------------------------------------------------------------------
; Small mode: output is simply the n raw bytes at src+8.
;----------------------------------------------------------------------
        move.l  d0,d1
        beq.s   .ret
        move.l  a1,a2
        lea     M77_HDR_SIZE(a0),a3
        subq.l  #1,d1
.sm:    move.b  (a3)+,(a2)+
        dbf     d1,.sm
.ret:
        rts

;----------------------------------------------------------------------
; Normal mode.
;----------------------------------------------------------------------
.big:
        move.l  a1,a5                           ; a5 = dst base
        move.l  a1,a2                           ; a2 = out
        lea     M77_HDR_SIZE(a0),a3
        M77_LDLE32 a3,d6                        ; d6 = literal_suffix_cnt

        move.l  a0,a4                           ; litstart = src + src_size - suffix
        adda.l  d7,a4
        suba.l  d6,a4                           ; a4 = litstart (suffix source)
        move.l  a4,a1                           ; a1 = literals (moving, reverse)
        lea     16(a0),a0                       ; a0 = control (moving, forward)

        ifne    M77_LIGHT_FAST
        lea     cpy_ret(pc),a6                  ; a6 = base for computed-jump copies
        endc

.loop:
        cmpa.l  a1,a0
        bcc     .end

        moveq   #0,d0
        move.b  (a0)+,d0                        ; token
        moveq   #0,d1
        move.b  d0,d1
        lsr.w   #5,d1                           ; lit_len (0..7)
        and.w   #$1f,d0
        addq.w  #M77_MATCH_BIAS,d0              ; match_len (4..32)

        moveq   #0,d2                           ; offset v (little-endian 16-bit)
        ifne    M77_LIGHT_FAST
        move.b  1(a0),-(sp)                     ; high byte -> stack high byte (lsl #8 trick)
        move.w  (sp)+,d2                        ; d2 low word = b1<<8 | stale
        move.b  (a0),d2                         ; low byte = b0 (overwrites stale)
        else
        move.b  1(a0),d2                        ; high byte
        lsl.w   #8,d2
        move.b  (a0),d2                         ; low byte
        endc
        addq.l  #2,a0
        add.l   #M77_MIN_DIS,d2                 ; dis = v + 33

        cmp.b   #M77_LIT_LIM,d1
        bne.s   .nolext
        moveq   #0,d3
        move.b  (a0)+,d3
        add.l   d3,d1
        cmp.b   #M77_EXT_FULL,d3
        bne.s   .nolext
.extl:  move.b  (a0)+,d3
        add.l   d3,d1
        cmp.b   #M77_EXT_FULL,d3
        beq.s   .extl
.nolext:

;--- literals: a1 -= lit_len, copy forward ---
        sub.l   d1,a1
        move.l  a1,a3                           ; src = literal run
        ifne    M77_LIGHT_FAST
        cmp.l   #32,d1
        bhi.s   .biglit
        move.w  d1,d3                           ; small run (common): copy exactly lit_len
        add.w   d3,d3
        neg.w   d3
        jsr     (a6,d3.w)                       ; one computed-jump ladder entry
        bra.s   .match
.biglit:                                        ; long run: alignment-aware bulk copy
        bsr     bulkcopy                        ; copies d1 bytes (a3)->(a2), advances a2
        else
        move.l  d1,d3
        beq.s   .match                          ; no literals this token
.lc:    move.b  (a3)+,(a2)+
        subq.l  #1,d3
        bne.s   .lc
        endc

;--- match: copy match_len bytes from (out - dis); no overlap (dis >= 33 > 32) ---
.match:
        move.l  a2,a3
        sub.l   d2,a3                           ; src = out - dis
        move.w  d0,d3
        ifne    M77_LIGHT_FAST
        add.w   d3,d3                            ; match_len is always <= 32: direct ladder entry
        neg.w   d3
        jsr     (a6,d3.w)
        else
        subq.w  #1,d3
.mc:    move.b  (a3)+,(a2)+
        dbf     d3,.mc
        endc
        bra     .loop

;--- append literal suffix, return bytes written ---
.end:
        ifne    M77_LIGHT_FAST
        move.l  d6,d1                           ; count = literal_suffix_cnt
        move.l  a4,a3                           ; src = litstart
        bsr     bulkcopy
        else
        move.l  d6,d3
        beq.s   .fin
        move.l  a4,a3
.sc:    move.b  (a3)+,(a2)+
        subq.l  #1,d3
        bne.s   .sc
.fin:
        endc
        move.l  a2,d0
        sub.l   a5,d0
        rts

        ifne    M77_LIGHT_FAST
;----------------------------------------------------------------------
; Copy ladder. Enter at (cpy_ret - 2*N) to copy N bytes (0..32) from (a3)+ to
; (a2)+, then fall through to the rts. Reached via jsr (a6,d3.w) with a6 = cpy_ret
; and d3 = -2*N. Matches and small literals copy straight through here (no bsr),
; so the hot, always-short match path keeps its minimal jsr/rts overhead.
;----------------------------------------------------------------------
        rept    32
        move.b  (a3)+,(a2)+
        endr
cpy_ret:
        rts

;----------------------------------------------------------------------
; bulkcopy: copy d1 bytes from (a3) to (a2), advancing both pointers (exact).
; Used for long literal runs and the trailing suffix. Large same-parity runs go
; through move.l 32-byte blocks (M77_LIGHT_MOVE_ALIGNED); everything else (short
; runs, or differing parity) uses the move.b ladder in 32-byte bursts - never
; slower than the ladder, much faster when the aligned path applies.
; Clobbers d1/d3/d4 and a2/a3; preserves d0/d2/d6 (dis in d2 survives for the
; match after a literal copy) and a0/a1/a4/a5/a6 (a6 must still be cpy_ret).
;----------------------------------------------------------------------
BULK_MIN equ    64                              ; below this the ladder wins (no parity setup)
bulkcopy:
        tst.l   d1
        beq.s   .ret
        ifne    M77_LIGHT_MOVE_ALIGNED
        cmp.l   #BULK_MIN,d1
        blo.s   .ladder
        move.l  a2,d3                           ; same parity? (bit 0 of a2+a3)
        add.l   a3,d3
        btst    #0,d3
        bne.s   .ladder                         ; differing parity -> ladder
        move.l  a2,d3                           ; align dst (and src) to even
        btst    #0,d3
        beq.s   .mblk
        move.b  (a3)+,(a2)+
        subq.l  #1,d1
.mblk:  moveq   #32,d3
        cmp.l   d3,d1
        blo.s   .ladder                         ; < 32 left -> ladder tail
        rept    32/4
        move.l  (a3)+,(a2)+                     ; 8 longs = 32 bytes
        endr
        sub.l   d3,d1
        bra.s   .mblk
        endif
;   copy d1 remaining bytes via 32-byte ladder bursts + remainder
.ladder:
        cmp.l   #32,d1
        bls.s   .ldr
        moveq   #32,d3                          ; burst size in a reg (survives jsr)
.ldl:   jsr     -64(a6)                         ; copy 32 (constant offset into the ladder)
        sub.l   d3,d1
        cmp.l   d3,d1
        bhi.s   .ldl
.ldr:   move.w  d1,d3
        add.w   d3,d3
        neg.w   d3
        jsr     (a6,d3.w)
.ret:   rts
        endc
