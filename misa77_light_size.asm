********************************************************************************
; misa77 - Light-format decoder, SIZE-optimised (68000, vasm Motorola syntax)
; SPDX-License-Identifier: MIT
********************************************************************************

        include "misa77.i"

********************************************************************************
; Decodes a raw misa77 *light* stream (levels 1-5).
; Reference hot loop: the misa77 repo's src/decompressor_zoo/light_unsafe_dimpl.h
; (and docs/format.md).
;
; This is a TRUSTING decoder: it assumes a well-formed stream (the typical Amiga
; depacker use case) and performs no corrupt-input validation. All copies are
; exact-size, so it needs no over-read/over-write padding and writes exactly
; `n` bytes into the destination.
;
; Calling convention:
;   IN : a0 = source (raw light stream; must be word-aligned / even)
;        a1 = destination buffer (>= n bytes)
;        d0 = source size in bytes (the exact compressed length)
;   OUT: d0 = number of bytes written (== n)
;-------------------------------------------------------------------------------
Misa77Decode:
        move.l  d0,d7                           ; d7 = src_size
        M77_LDLE32 a0,d0                        ; d0 = n (low 32 bits of the LE u64 size)

        moveq   #M77_SMALL_LIM,d1
        cmp.l   d1,d0
        bhi.s   .big
;----------------------------------------------------------------------
; Small mode: output is simply the n raw bytes at src+8.
;----------------------------------------------------------------------
        move.l  d0,d1                           ; count = n (0..32)
        beq.s   .ret                            ; n == 0 -> nothing to copy
        move.l  a1,a2
        lea     M77_HDR_SIZE(a0),a3
        subq.l  #1,d1
.sm:    move.b  (a3)+,(a2)+
        dbf     d1,.sm
.ret:                                           ; d0 still = n
        rts

;----------------------------------------------------------------------
; Normal mode.
;----------------------------------------------------------------------
.big:
        move.l  a1,a5                           ; a5 = dst base (for final length)
        move.l  a1,a2                           ; a2 = out (moving)
        lea     M77_HDR_SIZE(a0),a3             ; -> literal_suffix_cnt field
        M77_LDLE32 a3,d6                        ; d6 = literal_suffix_cnt

        move.l  a0,a4                           ; litstart = src + src_size - suffix
        adda.l  d7,a4
        suba.l  d6,a4                           ; a4 = litstart (also the suffix source)
        move.l  a4,a1                           ; a1 = literals (moving, reverse)
        lea     16(a0),a0                       ; a0 = control (moving, forward)

; sequence loop: while control < literals 
.loop:
        cmpa.l  a1,a0
        bcc     .end                            ; control >= literals -> done

        moveq   #0,d0
        move.b  (a0)+,d0                        ; token
        moveq   #0,d1
        move.b  d0,d1
        lsr.w   #5,d1                           ; d1 = lit_len (0..7)
        and.w   #$1f,d0
        addq.w  #M77_MATCH_BIAS,d0              ; d0 = match_len (4..32)

        moveq   #0,d2                           ; offset v (little-endian 16-bit)
        move.b  1(a0),d2
        lsl.w   #8,d2
        move.b  (a0),d2
        addq.l  #2,a0
        add.l   #M77_MIN_DIS,d2                 ; d2 = dis = v + 33

; extended literal length 
        cmp.b   #M77_LIT_LIM,d1
        bne.s   .nolext
        moveq   #0,d3
        move.b  (a0)+,d3                        ; pot_add
        add.l   d3,d1
        cmp.b   #M77_EXT_FULL,d3
        bne.s   .nolext
.extl:  move.b  (a0)+,d3
        add.l   d3,d1                           ; += byte (255 continues, <255 terminates)
        cmp.b   #M77_EXT_FULL,d3
        beq.s   .extl
.nolext:

; literals: a1 -= lit_len, copy lit_len bytes forward 
        sub.l   d1,a1
        move.l  d1,d3
        beq.s   .nolit
        move.l  a1,a3
.lc:    move.b  (a3)+,(a2)+
        subq.l  #1,d3
        bne.s   .lc
.nolit:

; match: copy match_len bytes from (out - dis); dis >= 33 > len, no overlap 
        move.l  a2,a3
        sub.l   d2,a3
        move.w  d0,d3
        subq.w  #1,d3
.mc:    move.b  (a3)+,(a2)+
        dbf     d3,.mc
        bra     .loop

; append the literal suffix, then return bytes written 
.end:
        move.l  d6,d3
        beq.s   .fin
        move.l  a4,a3
.sc:    move.b  (a3)+,(a2)+
        subq.l  #1,d3
        bne.s   .sc
.fin:
        move.l  a2,d0
        sub.l   a5,d0                           ; d0 = out - dst = bytes written
        rts
