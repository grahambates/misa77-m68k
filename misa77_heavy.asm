********************************************************************************
; misa77 - Heavy-format decoder (level 6) (68000, vasm Motorola syntax)
; SPDX-License-Identifier: MIT
********************************************************************************

        include "misa77.i"

;-------------------------------------------------------------------------------
; Build flags (set before including, or via vasm -D). Defaults = speed build.
;-------------------------------------------------------------------------------
        ifnd    M77_HEAVY_FAST
M77_HEAVY_FAST = 1                              ; 1 = speed (copy ladder/bursts), 0 = size (byte loops)
        endc
        ifnd    M77_HEAVY_MOVE_ALIGNED
M77_HEAVY_MOVE_ALIGNED = 1                      ; (FAST) move.l copy variant when src/dst aligned
        endc
        ifnd    M77_HEAVY_INLINE_CP
M77_HEAVY_INLINE_CP = 1                         ; (FAST) inline the 32-byte burst (avoids a bsr), ~+64 bytes
        endc
        ifnd    M77_HEAVY_WORD_ONLY
M77_HEAVY_WORD_ONLY = 1                         ; 16-bit tok_cnt + dbf loop (assumes <= 65535 tokens/block)
        endc
        ifnd    M77_HEAVY_SKIP_SMALL
M77_HEAVY_SKIP_SMALL = 0                        ; 1 drops the raw/small-input path
        endc
        ifnd    M77_HEAVY_SUPPORT_A_TABLE
M77_HEAVY_SUPPORT_A_TABLE = 1                   ; codebook A (large inputs / 3-byte offsets); drop to save ~2KB
        endc
        ifnd    M77_HEAVY_SUPPORT_S_TABLE
M77_HEAVY_SUPPORT_S_TABLE = 1                   ; codebook S (inputs < 256 KiB); drop to save ~2KB
        endc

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
; Command c indexes a 256-entry table giving (len, lit, offset_bytes). dis is
; always >= 33 > 32, so even long repeat runs copy forward in 32-byte chunks
; (FAST) or byte by byte (size) without a self-overlap within a chunk.
;-------------------------------------------------------------------------------
;   IN : a0 = source (raw heavy stream; must be word-aligned / even)
;        a1 = destination buffer (>= n bytes)
;   OUT: d0 = number of bytes written (== n)
;-------------------------------------------------------------------------------
Misa77Decode:
        M77_LDLE32 a0,d1                        ; d1 = n

        ifne    M77_HEAVY_SUPPORT_A_TABLE
        ifne    M77_HEAVY_SUPPORT_S_TABLE
        lea     heavy_table_a(pc),a5            ; both: select codebook from flags bit 2 (0=A, 1=S)
        btst    #2,7(a0)
        beq.s   .gota
        lea     heavy_table_s(pc),a5
.gota:
        else
        lea     heavy_table_a(pc),a5            ; A only
        endc
        else
        lea     heavy_table_s(pc),a5            ; S only (A unsupported)
        endc
        move.l  a1,a3                           ; out = dst

        ifeq    M77_HEAVY_SKIP_SMALL
        moveq   #M77_SMALL_LIM,d0
        cmp.l   d0,d1
        bhi.s   .big
; small mode
        move.l  d1,d0                           ; return value = n (sets Z)
        beq.s   .ret                            ; n == 0 (empty stream)
        lea     M77_HDR_SIZE(a0),a4
        subq.w  #1,d1                           ; n-1 for dbf (n <= SMALL_LIM fits a word)
.sm:    move.b  (a4)+,(a3)+
        dbf     d1,.sm
.ret:
        rts
        endc

.big:
        move.l  d1,a6                           ; store n (return value)
        lea     (a1,d1.l),a4
        move.l  a4,d0                           ; out_end = dst + n
        lea     M77_HDR_SIZE(a0),a4             ; first block

; Block loop  (out_end in d0, n in a6, lit_end at (sp))
.blockloop:
        cmpa.l  d0,a3                           ; out_end
        bcc     .done                           ; out >= out_end

        ifne    M77_HEAVY_WORD_ONLY
        M77_LD16 0,a4,d7                        ; tok_cnt (max 64k)
        else
        M77_LD24 0,a4,d7                        ; tok_cnt
        endc
        M77_LD24 3,a4,d1                        ; off_cnt
        M77_LD24 6,a4,d2                        ; lit_cnt
        lea     9(a4),a0                        ; cmd
        lea     (a0,d7.l),a1                    ; off = cmd + tok_cnt
        lea     (a1,d1.l),a2                    ; lit = off + off_cnt
        lea     (a2,d2.l),a4                    ; lit_end = lit + lit_cnt
        move.l  a4,-(sp)                        ; save lit_end

; token loop (d7 = tok_cnt)
        moveq   #0,d5
        ifne    M77_HEAVY_WORD_ONLY
        bra.s   .tokend
        else
        tst.l   d7
        beq     .notoks
        endc
.tok:
        moveq   #0,d3
        move.b  (a0)+,d3
        lsl.w   #3,d3                           ; c * 8
        lea     (a5,d3.w),a4
        move.l  (a4)+,d1                        ; len
        move.w  (a4)+,d5                        ; lit (sets Z = lit==0); a4 -> offset bytes

        ; literals: copy d5 bytes from lit stream (a2) to out (a3)
        beq.s   .nolit
        ifne    M77_HEAVY_FAST
        bsr     .docopy                         ; advances a2,a3; preserves d1,d4,d7
        else
.litc:  move.b  (a2)+,(a3)+
        subq.w  #1,d5                           ; lit is u16; word count ignores d5's stale high word
        bne.s   .litc
        endc
.nolit:

        ; match
        tst.l   d1
        beq     .tokend                         ; L: no match
        move.b  (a4),d3                         ; offset bytes
        beq.s   .domatch                        ; R: reuse distance
        ; read `ob` LE offset bytes -> v (d5)
        ifeq    M77_HEAVY_FAST
        moveq   #0,d5                           ; size path can carry a stale v; clear it
        endc
        move.b  (a1)+,d5                        ; byte 0 (low)
        subq.b  #1,d3
        beq.s   .obset
        ifne    M77_HEAVY_FAST
        move.b  (a1)+,-(sp)
        move.w  (sp)+,d6                        ; lsl #8 trick
        clr.b   d6
        or.w    d6,d5
        else
        moveq   #0,d6
        move.b  (a1)+,d6
        lsl.w   #8,d6
        or.w    d6,d5
        endc
        subq.b  #1,d3
        beq.s   .obset
        moveq   #0,d6
        move.b  (a1)+,d6
        swap    d6
        or.l    d6,d5
.obset:
        moveq   #M77_MIN_DIS,d4
        add.l   d5,d4                           ; dis = v + 33
.domatch:
        move.l  a3,a4
        sub.l   d4,a4                           ; src = out - dis
        ifne    M77_HEAVY_FAST
        move.l  d1,d5                           ; count = len
        exg     a4,a2
        bsr     .docopy                         ; advances a3 (a2 discarded)
        move.l  a4,a2
        else
.matchc:
        move.b  (a4)+,(a3)+
        subq.l  #1,d1
        bne.s   .matchc
        endc
.tokend:
        ifne    M77_HEAVY_WORD_ONLY
        dbf     d7,.tok
        else
        subq.l  #1,d7
        bne     .tok
        endc

.notoks:
        move.l  (sp)+,a4                        ; a4 = lit_end (next block)
        move.l  a4,d5
        sub.l   a2,d5                           ; trailing literal count
        beq.s   .notrail
        ifne    M77_HEAVY_FAST
        bsr     .docopy
        else
.trail: move.b  (a2)+,(a3)+
        subq.l  #1,d5
        bne.s   .trail
        endc
.notrail:
        bra     .blockloop

.done:
        move.l  a6,d0                           ; n
        rts

        ifne    M77_HEAVY_FAST
;----------------------------------------------------------------------
; .docopy: copy d5 bytes from (a2) to (a3), advancing both.
; Short/medium copies use the move.b ladder (<=32 one entry, else 32-byte bursts).
; Optional M77_HEAVY_MOVE_ALIGNED copies in longword chunks when src and dst share
; parity. Clobbers d2/d3/d5, advances a2/a3; preserves d0-d1/d4/d6/d7 (dis in d4
; and the token counter in d7 survive). Leaves d5 in 0..64 so the next offset-byte
; read (move.b into d5) sees clean upper bits.
;----------------------------------------------------------------------
.docopy:
        moveq   #32,d3
        sub.l   d3,d5                           ; d5 = count - 32
        bls     .last                           ; count <= 32: one ladder entry (common)

        ifne    M77_HEAVY_MOVE_ALIGNED
        move.l  a2,d2                           ; same parity? (bit 0 of a2+a3)
        add.l   a3,d2
        and.w   #1,d2
        bne.s   .burst                          ; differing parity -> bursts
;   same parity: move.l 32-byte blocks
        move.l  a2,d2                           ; starts on odd address?
        and.w   #1,d2
        beq.s   .burstL
        move.b  (a2)+,(a3)+                     ; align both to even
        subq.l  #1,d5
.burstL:
        rept    32/4
        move.l  (a2)+,(a3)+
        endr
        sub.l   d3,d5                           ; d5 < 32
        bhi.s   .burstL
        neg.l   d5                              ; long neg also clears the high word
        add.w   d5,d5
        jmp     .cpy_ret(pc,d5.w)
        endif
.burst:                                         ; copy 32
        ifeq    M77_HEAVY_INLINE_CP
        bsr.s   .cpy_ret
        else
        rept    32
        move.b  (a2)+,(a3)+
        endr
        endc
        sub.l   d3,d5
        bhi.s   .burst
.last:                                          ; copy remaining 0..32
        neg.l   d5                              ; long neg also clears the high word
        add.w   d5,d5
        jmp     .cpy_ret(pc,d5.w)

; Copy ladder: enter at (.cpy_ret + 64 - 2*N) to copy N bytes (0..32) from (a2)+ to
; (a3)+, then fall through to rts.
.cpy_ret:
        rept    32
        move.b  (a2)+,(a3)+
        endr
        rts
        endc

        include "misa77_heavy_tables.i"
        even
