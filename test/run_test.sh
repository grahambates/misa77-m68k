#!/usr/bin/env bash
# misa77 - build a PUAE round-trip test executable for a 68000 decoder.
#
# Usage: run_test.sh <sample-file> [size|speed] [level]
#   sample-file : an input file to compress and then decode on the Amiga side
#   variant     : "size" (default) or "speed" - size- vs speed-optimised decoder
#   level       : misa77 level; 1..5 use the light decoder, 6 uses the heavy decoder
#                 (default 3). The decoder is chosen from the level automatically.
#   ("heavy"/"heavys" are accepted as aliases for "size 6" / "speed 6".)
#
# Produces, in the work dir (printed at the end):
#   sample.orig    : a copy of the original input (host-side expected output)
#   sample.stream  : the raw misa77 light stream (CLI container header stripped)
#   test.exe       : Amiga hunk executable (stub + chosen decoder)
#   meta.txt       : original size, stream size, OUT_MAX, variant
#
# Then (unless NO_VERIFY=1) it runs test.exe on a cycle-exact 68000 via test/verify.js
# and byte-compares the decoded output against the original.
#
# Tools are found on PATH (or set AMIGA_BIN=<dir>, MISA=<path>, ROM=<kickstart>).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"         # repo root (parent of test/)
TESTDIR="$ROOT/test"
AMIGA_BIN="${AMIGA_BIN:-}"                        # dir holding vasmm68k_mot/vlink, else they're found on PATH
VASM="${VASM:-${AMIGA_BIN:+$AMIGA_BIN/}vasmm68k_mot}"
VLINK="${VLINK:-${AMIGA_BIN:+$AMIGA_BIN/}vlink}"
MISA="${MISA:-misa}"                             # misa77 CLI (compressor); override with MISA=/path/to/misa
WORK="${WORK:-/tmp/misa_m68k_test}"

SAMPLE="${1:?usage: run_test.sh <sample-file> [size|speed] [level]}"
VARIANT="${2:-size}"
LEVEL="${3:-3}"

for t in "$VASM" "$VLINK" "$MISA"; do
    command -v "$t" >/dev/null 2>&1 || { echo "missing tool: $t (set AMIGA_BIN=<dir>, MISA=<path>, or add to PATH)" >&2; exit 1; }
done

# Back-compat aliases: "heavy"/"heavys" mean size/speed at level 6.
case "$VARIANT" in
    heavy)  VARIANT=size;  LEVEL=6 ;;
    heavys) VARIANT=speed; LEVEL=6 ;;
esac

# The format (and so the decoder) is determined by the level: 6 = heavy, 1..5 = light.
# The variant only chooses size- vs speed-optimised.
case "$LEVEL" in
    6)
        case "$VARIANT" in
            speed) DEF_SPEED="-DUSE_HEAVY -DM77_HEAVY_FAST=1" ;;
            *)     DEF_SPEED="-DUSE_HEAVY -DM77_HEAVY_FAST=0" ;;
        esac ;;
    [1-5])
        case "$VARIANT" in
            speed) DEF_SPEED="-DM77_LIGHT_FAST=1" ;;
            *)     DEF_SPEED="-DM77_LIGHT_FAST=0" ;;
        esac ;;
    *)
        echo "no 68000 decoder for level $LEVEL (light = 1..5, heavy = 6; entropy 11..13 unsupported)" >&2
        exit 1 ;;
esac

mkdir -p "$WORK"
cp "$SAMPLE" "$WORK/sample.orig"
ORIG_SIZE=$(wc -c < "$WORK/sample.orig" | tr -d ' ')

# compress at the chosen level and strip the 6-byte CLI container header -> raw stream
"$MISA" compress -l "$LEVEL" "$WORK/sample.orig" -o "$WORK/sample.misa77" -f
tail -c +7 "$WORK/sample.misa77" > "$WORK/sample.stream"
STREAM_SIZE=$(wc -c < "$WORK/sample.stream" | tr -d ' ')

OUT_MAX=$(( ORIG_SIZE + 64 ))

# assemble (cwd = WORK so incbin finds sample.stream; -I for includes)
( cd "$WORK" && "$VASM" -m68000 -Fhunk $DEF_SPEED -DOUT_MAX=$OUT_MAX \
      -I"$ROOT" -I"$TESTDIR" -o "$WORK/stub.o" "$TESTDIR/stub.asm" )

"$VLINK" -bamigahunk -o "$WORK/test.exe" "$WORK/stub.o"

cat > "$WORK/meta.txt" <<EOF
variant=$VARIANT
level=$LEVEL
orig_size=$ORIG_SIZE
stream_size=$STREAM_SIZE
out_max=$OUT_MAX
EOF

echo "----------------------------------------------------------------"
echo "work dir : $WORK"
echo "exe      : $WORK/test.exe"
echo "expected : $WORK/sample.orig  ($ORIG_SIZE bytes)"
echo "stream   : $WORK/sample.stream ($STREAM_SIZE bytes)"
echo "variant  : $VARIANT   level: $LEVEL   OUT_MAX: $OUT_MAX"
echo "----------------------------------------------------------------"

# End-to-end verification on the emulated 68000 via the puae-debugger JS API.
# Set NO_VERIFY=1 to skip (e.g. to just produce the exe). ROM selects the Kickstart.
TESTDIR="$(cd "$(dirname "$0")" && pwd)"
if [ "${NO_VERIFY:-0}" = "1" ] || ! command -v node >/dev/null 2>&1; then
    echo "Skipping emulator verification. To verify manually:"
    echo "  (cd $TESTDIR && npm install) && node $TESTDIR/verify.js $WORK/test.exe $WORK/sample.orig"
    exit 0
fi
[ -d "$TESTDIR/node_modules/puae-debugger" ] || ( cd "$TESTDIR" && npm install --silent )
exec node "$TESTDIR/verify.js" "$WORK/test.exe" "$WORK/sample.orig" "$WORK/out.bin"
