# misa77 68000 decoders

Native Motorola 68000 decoders for [misa77](https://github.com/welcome-to-the-sunny-side/misa77) streams, for classic Amiga (and other 68000) targets. This directory implements the **light** format (levels 1-5) as a
single decoder with a size/speed build flag, and the **heavy** format (level 6).

| File                                             | What                                                          | Code size                 |
| ------------------------------------------------ | ------------------------------------------------------------- | ------------------------- |
| `misa77_light.asm`                               | Light decoder (levels 1-5); `M77_LIGHT_FAST` picks speed/size | 346 / 178 B (speed/size)  |
| `misa77_heavy.asm`                               | Heavy decoder (level 6); `M77_HEAVY_FAST` picks speed/size    | 424 / 234 B + 4 KB tables |
| `misa77.i`                                       | Shared constants + LE-load macros                             | —                         |
| `misa77_heavy_tables.i` / `gen_heavy_tables.cpp` | decode tables (generated) + their generator                   | —                         |

All are plain **68000** (A500/A600 compatible — no 020+ instructions), written
in **vasm Motorola syntax**.

> Status: light and heavy are each a single decoder with a size/speed build flag,
> implemented and verified. Entropy (levels 11-13) is not planned; see "Roadmap".

The light decoder is a single source with a build flag (set near the top, or via
`-D`): **`M77_LIGHT_FAST`** — `1` (default) builds the speed path (copy ladder +
aligned `move.l` bulk copy, 346 B); `0` builds the size path (plain byte loops,
178 B). `M77_LIGHT_FAST=1` also honours `M77_LIGHT_MOVE_ALIGNED` (default 1; the
`move.l` 32-byte bulk path, for large same-parity copies).

The heavy decoder supports both codebooks (A/S, selected from the flags byte),
3-byte offsets, and multi-block streams; the repeat distance persists across
blocks. Unlike light it does not need the compressed size (blocks self-terminate
at `n`), so its entry takes only `a0`=source, `a1`=dest and returns `d0`=n. Its
decode tables are generated from the misa77 source's `codebook.h` by `gen_heavy_tables.cpp`
(point `-I` at the misa77 `src` dir):
`c++ -std=c++20 -I/path/to/misa77/src gen_heavy_tables.cpp -o gen && ./gen > misa77_heavy_tables.i`.

`misa77_heavy.asm` has build-time flags (set near the top, or via `-D`) to trade
size/scope for speed; the defaults give the benchmark numbers below:

| Flag                        | Default | Effect                                                                                                                                                              |
| --------------------------- | ------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `M77_HEAVY_FAST`            | 1       | `1` = speed build (copy ladder/bursts, 424 B); `0` = size build (plain byte loops, 234 B). The flags below apply to the speed build                                 |
| `M77_HEAVY_MOVE_ALIGNED`    | 1       | `move.l` 32-byte bursts for large same-parity copies (else byte ladder)                                                                                             |
| `M77_HEAVY_INLINE_CP`       | 1       | inline the 32-byte burst (avoids a `bsr`), ~+64 bytes                                                                                                               |
| `M77_HEAVY_WORD_ONLY`       | 1       | 16-bit `tok_cnt` + `dbf` token loop. **Assumes ≤ 65535 tokens per block** — true for all realistic Amiga data but not every valid stream; set 0 for full generality |
| `M77_HEAVY_SKIP_SMALL`      | 0       | 1 drops the raw/small-input path                                                                                                                                    |
| `M77_HEAVY_SUPPORT_A_TABLE` | 1       | codebook A (inputs ≥ 256 KiB, 3-byte offsets); 0 drops it (~2 KB)                                                                                                   |
| `M77_HEAVY_SUPPORT_S_TABLE` | 1       | codebook S (inputs < 256 KiB); 0 drops it (~2 KB)                                                                                                                   |

A stream's codebook is fixed by the encoder (bit 2 of the flags byte), so dropping a
table only works if your pipeline never produces that codebook — e.g. S-table-only
for all-small inputs. Most inputs under 256 KiB use S, so don't drop S for them.

## What these decode

A _raw misa77 light stream_ — the payload produced by `misa77::compress` at levels
1-5. This is **not** the `.misa77` CLI container; strip its 6-byte header first (see the harness).

## Calling convention

Every variant exports the single entry `Misa77Decode` (link exactly one decoder per
build). Light and heavy differ only in whether they need the source size:

```
IN : a0 = source (raw stream; must be word-aligned / even)
     a1 = destination buffer
     d0 = source size in bytes          (LIGHT only; heavy ignores it)
OUT: d0 = number of bytes written (== decompressed size n)
```

Light needs `d0` (its literal stream is addressed from the end of the buffer); heavy
self-terminates at `n` and takes only `a0`/`a1`.

The source must be word-aligned (the header is read with `move.l`). This is always
true for AllocMem'd or executable-loaded data on Amiga.

These decoders **do not preserve registers** — they clobber `d0-d7`/`a0-a6`. The
caller saves and restores whatever it needs around the call (the test stub wraps the
call in `movem.l d2-a6,-(sp)` / `movem.l (sp)+,d2-a6`).

### Destination buffer size

- **size variant**: writes exactly `n` bytes. Allocate `n`.
- **speed variant**: uses unconditional (over-)copies, so round the buffer up —
  allocate `n + 32` bytes. (The over-writes land within that slack; the format's
  32-byte trailing `literal_suffix` guarantees the matching source over-reads are
  in-bounds.)

Get `n` without decoding from the 8-byte header: it is the little-endian 56-bit
value in bytes 0-6 (`decompressed_size` in the C API). On Amiga the low 32 bits
are what you need.

### Trusting decoders (important)

These are **trusting** decoders: they assume a well-formed stream (the usual Amiga
depacker scenario) and do **no** corrupt-input validation. Do not point them at
untrusted data. The C library's `misa77::decompress` is the safe/validating path.
`n == 0` (an empty stream) returns `d0 = 0`.

## Copy strategy (why mostly `move.b`, and when `move.l`)

The 68000 faults on odd-address word/long accesses, and LZ copies land on arbitrary
byte parity, so a general copy can't assume alignment. The speed variants (light and
heavy share one copy routine) therefore default to byte copies but remove the per-byte
_loop overhead_: a copy of `<= 32` bytes jumps into an unrolled ladder of
`move.b (a3)+,(a2)+` and runs exactly `len` of them (computed-jump, no branch per
byte); longer runs repeat the ladder in 32-byte bursts. Matches are overlap-free
because `min_dis` (33) > 32 >= the light small-match length (and heavy's long repeat
runs still have `dis >= 33 > 32`), so a plain forward byte copy is correct — no
replication handling.

The one case where wide copies _are_ usable is when source and dest share parity
(both even or both odd) — then one byte brings them both to even and `move.l` can run.
For a match, same parity means an **even distance**; for literals it's the run's
parity. So copies longer than 32 bytes test parity and take a `move.l` 32-byte-block
path when it applies, falling back to the byte-ladder bursts otherwise (differing
parity on a 68000 has no cheap wide copy — the misaligned long-merge needs slow 8-bit
shifts). A 68020+ build, with free unaligned `move.l`, could drop the parity
distinction. (An earlier version used `movem.l` 24-byte blocks here; per-file timing
showed plain `move.l` 32-byte bursts to be faster on this workload.)

## Testing (PUAE round-trip)

`test/run_test.sh` is a full round-trip: it compresses a sample with the misa CLI,
strips the container to get the raw stream, assembles+links the chosen decoder with
`test/stub.asm`, then runs it on a **cycle-exact 68000** under the `puae-debugger`
emulator and byte-compares the output against the original.

```sh
# builds build/misa first if needed; needs vasm/vlink and (for verification) node
m68k/test/run_test.sh <sample-file> [size|speed] [level]   # e.g. README.md speed 3
```

Verification (`test/verify.js`) uses the `puae-debugger` JavaScript automation API
directly (no MCP/child process); the harness `npm install`s it in `test/` on first
run. The Kickstart comes from `$ROM` (default `~/Documents/WinUAE/Kickstarts/kick13.rom`).
Set `NO_VERIFY=1` to only produce `test.exe`. The stub traps on `ILLEGAL` after
decoding; the verifier reads `d0` (length) and `a2` (output base) and compares the bytes.

Verified: levels 1-5, both variants, across small-mode, highly-compressible (long
matches), incompressible (long literal runs + extended lengths), and mixed inputs.

## Benchmarks

Cycle-exact decode throughput on a PAL 68000 (7.09 MHz), measured over the decode
call only with `test/bench.js` (display/DMA blanked). Measured on a real Amiga
demo/trackloader corpus (20 effect tracks = _code_, two audio sample banks =
_sample_, one LSP module = _music_) with the compressors each codec ships; figures
are size-weighted per category. Baselines: LZ4 (Arnaud Carré's `lz4-68k`), ZX0
(`unzx0.asm`, Marty/Hodges; `salvador` compressor) and DEFLATE (Keir Fraser's
`inflate.asm`, all optimisations). Code sizes: misa light 178 B (size) / 346 B
(speed); misa heavy 234 B (size) / 424 B (speed) + 4 KB tables (either codebook table
droppable at ~2 KB via build flags); lz4 180 B; zx0 172 B; deflate 968 B + ~2.9 KB
scratch. Only misa and lz4/zx0 need no scratch RAM.

Ratio (%) / decode KB/s, by data type. The misa rows are the speed variants unless
marked `(size)`; light is shown at level 3 (fastest-decode default) and level 5 (best
light ratio, same format and decoder); all baselines are at max compression effort.
The `(size)` rows have identical ratios (same encoder) and show the size variant's
throughput — measured at the same level as the speed row above them:

| Codec                | Code           | Sample         | Music          | All            |
| -------------------- | -------------- | -------------- | -------------- | -------------- |
| misa-heavy           | 21.0 / **331** | 90.4 / 336     | 25.5 / **294** | 24.8 / **331** |
| misa-heavy (size)    | 21.0 / 197     | 90.4 / 213     | 25.5 / 192     | 24.8 / 198     |
| misa-light -3        | 30.3 / 259     | 95.8 / **515** | 32.8 / 277     | 33.9 / 267     |
| misa-light -3 (size) | 30.3 / 207     | 95.8 / 222     | 32.8 / 213     | 33.9 / 208     |
| misa-light -5        | 27.2 / 255     | 89.9 / 258     | 30.7 / 264     | 30.7 / 256     |
| lz4                  | 22.2 / 235     | 89.2 / 215     | 26.2 / 227     | 25.8 / 234     |
| zx0                  | **18.6** / 192 | **82.1** / 114 | **19.5** / 181 | **22.1** / 185 |
| deflate              | 19.1 / 118     | 79.5 / 40      | 20.9 / 102     | 22.4 / 107     |

Takeaways:

- **misa-heavy (speed) is the best all-round choice on a 68000**: it's the fastest
  decoder overall (331 KB/s, well ahead of light-3's 267) _and_ has the best ratio of
  the fast decoders (24.8%, beating LZ4's 25.8%). It wins both axes on code and music.
  Why it out-decodes even light: heavy's richer commands and unbounded match length
  mean fewer tokens per output byte, so per-token overhead amortises over longer
  copies — and large same-parity copies (even match distances, same-parity literal
  runs) go through a wide `move.l` path rather than the byte ladder.
- **misa-light -3 leads on raw speed only for incompressible / sample data** (515 vs
  heavy's 336): there heavy and LZ4 are forced into short matches, while light's
  literal runs hit the wide same-parity copy path. So: heavy when ratio matters at
  all, light -3 for near-incompressible sample banks.
- **Light level is a ratio/speed dial within one decoder.** L5 shrinks output vs L3
  (33.9% -> 30.7% overall) nearly free on code/music, but halves throughput on sample
  data (515 -> 258) by turning fast literal runs into matches. Use L3 for
  incompressible data, L5 for compressible.
- **LZ4 / zx0 / deflate**: LZ4 is a solid all-rounder but now beaten by misa-heavy on
  both axes for compressible data; zx0 gives the best ratio of the fast decoders;
  deflate is the slowest and most data-dependent (118 KB/s on code, 40 on samples, as
  Huffman tree-walks dominate on high entropy). zx0/deflate need no 68020 and stay
  smallest.
- **The size variants are a narrow niche — for pure size-constrained use, prefer zx0
  or lz4.** They keep misa's ratio but at byte-loop speed (same streams, ~22% slower
  for light at 267 -> 208 KB/s / 168 B saved, ~43% for heavy at 331 -> 189 / 176 B),
  and that lands them in a weak spot against the baselines: zx0 (172 B) beats both on
  ratio at a similar code size, and lz4 (180 B) is smaller *and* faster than heavy-size
  — which, with its 4 KB tables, isn't really "small" at all. The size variants earn
  their place mainly when you're already committed to the misa format (sharing an
  encoder/pipeline with the speed decoders) or want the smallest self-contained,
  table/scratch-free decoder (light-size, 178 B, still a touch faster than zx0 but at a
  much worse ratio). Otherwise reach for a speed variant, or zx0/lz4.
- **Scalar vs SIMD**: on x86 misa decodes ~2x faster than LZ4 via wide (32-byte,
  overlap-free) vector copies; on a scalar 68000 everyone is a `move.b`-ladder
  decoder, so misa's lead narrows — it comes here from token structure (fewer, longer
  copies) and the wide `move.l` literal path, not SIMD.

Reproduce: `test/bench_corpus.sh <dir>` (CSV: ratio, pass, cyc/byte, KB/s per file and
codec; reference rows need the matching tool/source — see the script header). Single
file: `test/run_test.sh <file> speed 3` then
`node test/profile.js <workdir>/test.exe Misa77Decode`.

## Roadmap

- **68020+ fast paths**: the 020 allows unaligned `move.w`/`move.l`, which dissolves
  the parity restriction behind the `move.b` ladders and `move.l` paths — match/literal
  copies could move 4 bytes at a time at any alignment (~1.5-3x on the copy-bound
  paths). Plus scaled-index addressing for the heavy table and a barrel shifter.
- **Entropy** (levels 11-13): **not planned.** It is the one format whose design
  fights the 68000. The hot Huffman loop assumes twelve 64-bit bit accumulators,
  bit-scan (`CLZ`/`BFFFO`, absent on the 68000) and a 2 KiB (2^11) table, plus SIMD
  merge kernels — none of which a scalar 68000 has. It needs ~1.4 MB scratch (A1200/
  fast-RAM only; no stock A500), and a realistic estimate is ~30-80 KB/s — slower
  than deflate and 3-5x slower than misa-light, which defeats the reason to use misa
  on Amiga. Its better ratio is already matched closely by the far smaller/faster
  zx0 and deflate here. Use zx0/deflate when ratio matters; light/heavy otherwise.
