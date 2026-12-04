********************************************************************************
; misa77 - shared constants & macros
; 68000, vasm Motorola syntax
; SPDX-License-Identifier: MIT
********************************************************************************

M77_MIN_DIS = 33                                ; hashtab_lag(32) + 1 ; dis = v + MIN_DIS
M77_MATCH_BIAS = 3                              ; min_match_len(4) - 1 ; match_len = (token & $1F) + MATCH_BIAS
M77_LIT_LIM = 7                                 ; lit_len field == 7  => extended length bytes follow
M77_EXT_FULL = 255                              ; extended-length continuation marker
M77_SMALL_LIM = 32                              ; n <= SMALL_LIM => stream is just the raw bytes
M77_HDR_SIZE = 8                                ; header is an LE u64 (size | flags<<56)

; Load a little-endian 32-bit value into a data register.
; \1 = base address register (An) pointing at the 4 LE bytes
; \2 = destination data register (Dn), fully overwritten
M77_LDLE32 macro
        move.l  (\1),\2
        rol.w   #8,\2
        swap    \2
        rol.w   #8,\2
        endm

; Load a little-endian 24-bit value into a data register.
; \1 = base address register (An) pointing at the 3 LE bytes
; \2 = destination data register (Dn), fully overwritten
M77_LD24 macro
        moveq   #0,\3
        move.b  \1+2(\2),\3
        swap    \3
        move.b  \1+1(\2),-(sp)                  ; lsl #8 trick
        move.w  (sp)+,\3
        move.b  \1+0(\2),\3
        endm

; Load a little-endian 16-bit value into a data register.
; \1 = base address register (An) pointing at the 2 LE bytes
; \2 = destination data register (Dn), fully overwritten
M77_LD16 macro
        moveq   #0,\3                           ; clear high word (lea (..,\3.l) uses the full reg)
        move.b  \1+1(\2),-(sp)                  ; lsl #8 trick
        move.w  (sp)+,\3
        move.b  \1+0(\2),\3
        endm
