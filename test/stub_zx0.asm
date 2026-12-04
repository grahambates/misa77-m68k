; misa77 - test/profile stub for the 68000 ZX0 decompressor (unzx0.asm).
; SPDX-License-Identifier: Zlib (unzx0.asm (c) Emmanuel Marty / Chris Hodges)
;
; Baseline for comparing misa77's 68000 decoders against ZX0. unzx0.asm is
; bundled here in test/ (zlib licence) and included via -I. Convention:
;   a0 = compressed data, a1 = output buffer. Trashes d0-d2/a2; no length returned
;   (we use the known original size).
;
; Build-time defines (vasm -D): OUT_MAX = output buffer size.

        ifnd    OUT_MAX
OUT_MAX     equ 1048576
        endif

        section code,code
start:
        move.w  #$7fff,$dff09a      ; disable all interrupts
        move.w  #$7fff,$dff096      ; disable all DMA (blank display: clean CPU timing)
        lea     packed,a0           ; compressed input
        lea     output,a1           ; output buffer
        bsr     zx0_decompress
decoded:                            ; timing endpoint (measure zx0_decompress..decoded)
        illegal
.hang:  bra.s   .hang

        include "unzx0.asm"

        section data,data
        cnop    0,4
packed:
        incbin  "sample.stream"
packed_end:

        section bss,bss
        cnop    0,4
output: ds.b    OUT_MAX
