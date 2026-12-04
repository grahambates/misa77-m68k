********************************************************************************
; misa77 - Heavy-format decoder, SIZE-optimised (68000, vasm Motorola syntax)
; SPDX-License-Identifier: MIT
********************************************************************************

        include "misa77.i"

M77_HEAVY_SUPPORT_A_TABLE = 1                   ; misa77_heavy_tables.i guards each table on these
M77_HEAVY_SUPPORT_S_TABLE = 1                   ; (size variant supports both codebooks)

********************************************************************************
; Decodes a raw misa77 *heavy* stream (level 6).
; Reference hot loop: the misa77 repo's src/decompressor_zoo/heavy_unsafe_dimpl.h
; (and docs/format.md).
;
; TRUSTING decoder: assumes a well-formed stream, no corrupt-input validation.
;
; The stream is a header then back-to-back blocks; each block has three streams
; (command / offset / literal) and the decoder stops once n output bytes exist, so
; the compressed size is NOT needed. A repeat distance persists across blocks.
; Command c indexes a 256-entry table giving (len, lit, offset_bytes):
;   len==0            -> L: literals only, no match
;   len>0, ob==0      -> R: match at the current repeat distance
;   len>0, ob>0       -> S/N/F: read `ob` LE offset bytes, set repeat distance
; dis is always >= 33, but runs can have len > dis, so matches are copied byte by
; byte (overlap-correct) in this size variant.
;-------------------------------------------------------------------------------
;   IN : a0 = source (raw heavy stream; must be word-aligned / even)
;        a1 = destination buffer (>= n bytes)
;   OUT: d0 = number of bytes written (== n)
;-------------------------------------------------------------------------------
Misa77Decode:
        M77_LDLE32 a0,d1                        ; d1 = n (low 32 bits of the size field)

        ; select codebook table from the flags byte (bit 2: 0 = A, 1 = S)
        lea     heavy_table_a(pc),a5
        btst    #2,7(a0)
        beq.s   .gota
        lea     heavy_table_s(pc),a5
.gota:
        move.l  a1,a3                           ; out = dst

        moveq   #M77_SMALL_LIM,d0
        cmp.l   d0,d1
        bhi.s   .big
; small mode: copy n raw bytes from src+8 
        move.l  d1,d0                           ; return value = n (sets Z)
        beq.s   .ret                            ; n == 0 (empty stream)
        lea     M77_HDR_SIZE(a0),a4
        subq.w  #1,d1                           ; n-1 for dbf (n <= SMALL_LIM fits a word)
.sm:    move.b  (a4)+,(a3)+
        dbf     d1,.sm
.ret:
        rts

.big:
        lea     (a1,d1.l),a6                    ; out_end = dst + n
        move.l  d1,-(sp)                        ; save n for the return value
        lea     M77_HDR_SIZE(a0),a4             ; a4 = first block (src+8)
        ; repeat distance (d4) needs no init: a valid stream sets it via an
        ; S/N/F command before the first R command reads it.

;======================================================================
; Block loop
;======================================================================
.blockloop:
        cmpa.l  a6,a3
        bcc     .done                           ; out >= out_end -> finished

        M77_LD24 0,a4,d7                        ; tok_cnt
        M77_LD24 3,a4,d5                        ; off_cnt
        M77_LD24 6,a4,d6                        ; lit_cnt

        lea     9(a4),a0                        ; cmd stream
        lea     (a0,d7.l),a1                    ; off stream = cmd + tok_cnt
        lea     (a1,d5.l),a2                    ; lit stream = off + off_cnt
        lea     (a2,d6.l),a4                    ; lit_end = lit + lit_cnt  (= next block)
        move.l  a4,-(sp)                        ; save lit_end (a4 is reused as match scratch)

        tst.l   d7
        beq     .notoks                         ; empty block (no tokens)

; token loop (d7 = remaining tokens) 
.tok:
        moveq   #0,d0
        move.b  (a0)+,d0                        ; command c
        lsl.w   #3,d0                           ; c * 8 (record size)
        move.l  (a5,d0.w),d1                    ; len
        moveq   #0,d2
        move.w  4(a5,d0.w),d2                   ; lit (sets Z = lit==0)

        ; literals
        beq.s   .nolit
.litc:  move.b  (a2)+,(a3)+
        subq.l  #1,d2
        bne.s   .litc
.nolit:

        ; match
        tst.l   d1
        beq     .tokend                         ; L: no match
        moveq   #0,d3
        move.b  6(a5,d0.w),d3                   ; offset bytes
        beq.s   .domatch                        ; R: reuse repeat distance

        ; read `ob` little-endian offset bytes -> v (d5), then dis = v + MIN_DIS
        moveq   #0,d5
        move.b  (a1)+,d5                        ; byte 0 (low)
        subq.b  #1,d3
        beq.s   .obset
        moveq   #0,d6
        move.b  (a1)+,d6
        lsl.w   #8,d6
        or.w    d6,d5                           ; byte 1
        subq.b  #1,d3
        beq.s   .obset
        moveq   #0,d6
        move.b  (a1)+,d6
        swap    d6
        or.l    d6,d5                           ; byte 2
.obset:
        move.l  d5,d4
        add.l   #M77_MIN_DIS,d4                 ; d4 = dis = v + 33
.domatch:
        move.l  a3,a4
        sub.l   d4,a4                           ; src = out - dis
.matchc:
        move.b  (a4)+,(a3)+
        subq.l  #1,d1
        bne.s   .matchc
.tokend:
        subq.l  #1,d7
        bne     .tok

.notoks:
        move.l  (sp)+,a4                        ; a4 = lit_end (and next block)
        ; trailing literals: copy (lit_end - lit_ptr) bytes 
        move.l  a4,d6
        sub.l   a2,d6
        beq.s   .notrail
.trail: move.b  (a2)+,(a3)+
        subq.l  #1,d6
        bne.s   .trail
.notrail:
        bra     .blockloop

.done:
        move.l  (sp)+,d0                        ; n
        rts

        include "misa77_heavy_tables.i"
        even
