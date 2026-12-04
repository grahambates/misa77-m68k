; misa77 - test/profile stub for Arnaud Carre's lz4-68k decompressor (lz4_normal.asm).
; SPDX-License-Identifier: MIT (lz4-68k (c) Arnaud Carre; https://github.com/arnaud-carre/lz4-68k)
;
; Baseline for comparing misa77's 68000 decoders against LZ4 - the established
; "fastest decode" codec. lz4_normal.asm is bundled here in test/ and included via -I.
; Convention:
;   a0 = packed block, a1 = output, d0 = LZ4 packed block size.
;   Returns a1 = end of output; trashes registers; no length in d0.
;
; Build-time defines (vasm -D): OUT_MAX = output buffer size.

        ifnd    OUT_MAX
OUT_MAX     equ 1048576
        endif

        section code,code
start:
        move.w  #$7fff,$dff09a      ; disable all interrupts
        move.w  #$7fff,$dff096      ; disable all DMA (blank display: clean CPU timing)
        lea     packed,a0           ; packed block
        lea     output,a1           ; output buffer
        move.l  #packed_end-packed,d0 ; block size
        bsr     lz4_depack
decoded:                            ; timing endpoint (measure lz4_depack..decoded)
        illegal
.hang:  bra.s   .hang

        include "lz4_normal.asm"

        section data,data
        cnop    0,4
packed:
        incbin  "sample.stream"
packed_end:

        section bss,bss
        cnop    0,4
output: ds.b    OUT_MAX
