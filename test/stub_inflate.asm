; misa77 - test/profile stub for Keir Fraser's 68000 inflate (deflate decoder).
; SPDX-License-Identifier: Unlicense (inflate.asm is public domain)
;
; Baseline for comparing misa77's 68000 decoders against DEFLATE. inflate.asm
; is bundled here in test/ (public domain) and included via -I. Convention:
;   a4 = output buffer, a5 = input (raw RFC1951 deflate), a6 = END of temp storage.
;   All registers preserved; no length returned (we use the known original size).
;
; Build-time defines (vasm -D): OUT_MAX = output buffer size.

        ifnd    OUT_MAX
OUT_MAX     equ 1048576
        endif
STORAGE     equ 4096            ; >= 2928 (all opts, incl. table lookup)

        section code,code
start:
        move.w  #$7fff,$dff09a      ; disable all interrupts
        move.w  #$7fff,$dff096      ; disable all DMA (blank display: clean CPU timing)
        lea     output,a4           ; output buffer
        lea     packed,a5           ; input: raw deflate stream
        lea     storage_end,a6      ; end of temp storage area
        bsr     inflate
decoded:                            ; timing endpoint (measure inflate..decoded)
        illegal
.hang:  bra.s   .hang

        include "inflate.asm"

        section data,data
        cnop    0,4
packed:
        incbin  "sample.stream"
packed_end:

        section bss,bss
        cnop    0,4
output:  ds.b   OUT_MAX
        cnop    0,4                 ; inflate's temp pointer (a6) must be word-aligned
storage: ds.b   STORAGE
storage_end:
