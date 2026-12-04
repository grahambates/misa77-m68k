; misa77 - PUAE round-trip test stub (68000, vasm Motorola syntax)
; SPDX-License-Identifier: MIT
;
; Minimal Amiga executable that decodes an embedded light stream and then traps
; into the debugger so the result can be inspected.
;
; At the ILLEGAL instruction (deterministic breakpoint):
;   d0 = number of bytes written by the decoder (should equal the original size)
;   a2 = base address of the decompressed output buffer
; Read `d0` bytes from `a2` and compare against the original file on the host.
;
; Build-time defines (passed via vasm -D):
;   OUT_MAX         : size of the output buffer in bytes (>= original size)
;   USE_HEAVY       : link the heavy decoder; else light
;   M77_LIGHT_FAST  : 1 = light speed build (default), 0 = light size build
;   M77_HEAVY_FAST  : 1 = heavy speed build (default), 0 = heavy size build

        incdir  ..

        ifnd    OUT_MAX
OUT_MAX equ     1048576
        endif

        section code,code
start:
        move.w  #$7fff,$dff09a                  ; disable all interrupts
        move.w  #$7fff,$dff096                  ; disable all DMA (blank display: clean CPU timing)
        lea     output,a1                       ; destination
        move.l  a1,a2                           ; a2 is preserved across the call -> out base
        lea     packed,a0                       ; source (raw light stream)
        move.l  #packed_end-packed,d0           ; source size
        movem.l d2-a6,-(sp)                     ; preserve registers for the trap
        jsr     Misa77Decode
        movem.l (sp)+,d2-a6
decoded:                                        ; timing endpoint (measure misa_decode..decoded)
        illegal                                 ; trap: inspect d0 (len) and a2 (out base)
.hang:  bra.s   .hang

        ifd     USE_HEAVY
        include "misa77_heavy.asm"              ; size vs speed via -DM77_HEAVY_FAST=0/1
        else
        include "misa77_light.asm"              ; size vs speed via -DM77_LIGHT_FAST=0/1
        endif

        section data,data
        cnop    0,4
packed:
        incbin  "sample.stream"
packed_end:

        section bss,bss
output: ds.b    OUT_MAX
