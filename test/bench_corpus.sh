#!/usr/bin/env bash
# misa77 - benchmark every file in a directory across the 68000 decoders + references.
# For each file and codec: compress, build an Amiga exe, then verify+profile under PUAE.
# Emits CSV to stdout: file,category,codec,orig,stream,ratio,pass,cycB,kbps
#
# Usage: bench_corpus.sh <dir>
# Tools (via PATH, or env): AMIGA_BIN=<dir with vasmm68k_mot/vlink>, MISA=<misa CLI>,
#   SAL=<salvador, for zx0>, ROM=<kickstart>. The reference decoders are bundled in
#   test/ (inflate = public domain, unzx0 = zlib, lz4_normal = MIT). A codec row is
#   skipped if its tool (salvador/python3/cc) is missing.
set -uo pipefail

TEST="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$TEST/.." && pwd)"                   # repo root (parent of test/)
AMIGA_BIN="${AMIGA_BIN:-}"
VASM="${VASM:-${AMIGA_BIN:+$AMIGA_BIN/}vasmm68k_mot}"
VLINK="${VLINK:-${AMIGA_BIN:+$AMIGA_BIN/}vlink}"
MISA="${MISA:-misa}"
SAL="${SAL:-${AMIGA_BIN:+$AMIGA_BIN/}salvador}"
LIGHT_LEVEL="${LIGHT_LEVEL:-3}"                  # misa light level for the misa-light row (3 = fastest default)
DIR="${1:?usage: bench_corpus.sh <dir>}"

have() { command -v "$1" >/dev/null 2>&1; }
for t in "$VASM" "$VLINK" "$MISA" node; do
    have "$t" || { echo "missing tool: $t (set AMIGA_BIN/MISA or add to PATH)" >&2; exit 1; }
done
[ -d "$TEST/node_modules/puae-debugger" ] || ( cd "$TEST" && npm install --silent )

# Optional reference codecs: enabled only if their tool/source is available.
HAVE_ZX0=0; have "$SAL" && [ -f "$TEST/unzx0.asm" ] && HAVE_ZX0=1
HAVE_DEFLATE=0; have python3 && [ -f "$TEST/inflate.asm" ] && HAVE_DEFLATE=1
# lz4 row needs a host LZ4 compressor built from lz4_compress.c (needs liblz4;
# resolved via pkg-config, which covers Homebrew and Linux). Override LZ4_FLAGS if needed.
HAVE_LZ4=0
LZ4RAW="$TEST/lz4raw"
if [ -f "$TEST/lz4_normal.asm" ] && have cc; then
    LZ4_FLAGS="${LZ4_FLAGS:-$(pkg-config --cflags --libs liblz4 2>/dev/null)}"
    [ -x "$LZ4RAW" ] || cc -O2 "$TEST/lz4_compress.c" ${LZ4_FLAGS:--llz4} -o "$LZ4RAW" 2>/dev/null
    [ -x "$LZ4RAW" ] && HAVE_LZ4=1
fi

category() {
    case "$1" in
        *.trk) echo code ;;
        bank*.bin) echo sample ;;
        *.lsp) echo music ;;
        *) echo other ;;
    esac
}

asm() { # asm <workdir> <extra-def> <stub>
    ( cd "$1" && "$VASM" -m68000 -Fhunk $2 -DOUT_MAX=$OUT_MAX -I"$ROOT" -I"$TEST" \
          -o "$1/stub.o" "$TEST/$3" >/dev/null 2>&1 ) && "$VLINK" -bamigahunk -o "$1/test.exe" "$1/stub.o" >/dev/null 2>&1
}

row() { # row codec exe entry known outaddr stream
    local codec="$1" exe="$2" entry="$3" known="$4" outaddr="$5" stream="$6"
    local ratio j pass cycB kbps
    ratio=$(awk "BEGIN{printf \"%.1f\", $stream*100/$ORIG}")
    j=$(node "$TEST/bench.js" "$exe" "$ORIG_FILE" "$entry" "$known" "$outaddr" 2>/dev/null)
    pass=$(echo "$j" | grep -oE '"pass":(true|false)' | cut -d: -f2)
    cycB=$(echo "$j" | grep -oE '"cycB":[0-9.]*' | cut -d: -f2)
    kbps=$(echo "$j" | grep -oE '"kbps":[0-9.]*' | cut -d: -f2)
    echo "$NAME,$CAT,$codec,$ORIG,$stream,$ratio,${pass:-ERR},${cycB:-},${kbps:-}"
}

echo "file,category,codec,orig,stream,ratio,pass,cycB,kbps"
for F in "$DIR"/*; do
    [ -f "$F" ] || continue
    NAME="$(basename "$F")"; CAT="$(category "$NAME")"
    [ "$CAT" = other ] && continue
    ORIG_FILE="$F"
    ORIG=$(wc -c < "$F" | tr -d ' ')
    OUT_MAX=$(( ORIG + 64 ))
    W="/tmp/bench_$NAME"; rm -rf "$W"; mkdir -p "$W/ls" "$W/hv" "$W/zx" "$W/df" "$W/l4"

    # misa light, LIGHT_LEVEL (default 3): speed then size variant
    "$MISA" compress -l "$LIGHT_LEVEL" "$F" -o "$W/ls/c" -f >/dev/null 2>&1
    tail -c +7 "$W/ls/c" > "$W/ls/sample.stream"
    S=$(wc -c < "$W/ls/sample.stream" | tr -d ' ')
    asm "$W/ls" "-DM77_LIGHT_FAST=1" stub.asm && row "misa-light" "$W/ls/test.exe" Misa77Decode - - "$S"
    asm "$W/ls" "-DM77_LIGHT_FAST=0" stub.asm && row "misa-light-size" "$W/ls/test.exe" Misa77Decode - - "$S"

    # misa heavy, level 6: speed then size variant
    "$MISA" compress -l 6 "$F" -o "$W/hv/c" -f >/dev/null 2>&1
    tail -c +7 "$W/hv/c" > "$W/hv/sample.stream"
    S=$(wc -c < "$W/hv/sample.stream" | tr -d ' ')
    asm "$W/hv" "-DUSE_HEAVY -DM77_HEAVY_FAST=1" stub.asm && row "misa-heavy" "$W/hv/test.exe" Misa77Decode - - "$S"
    asm "$W/hv" "-DUSE_HEAVY -DM77_HEAVY_FAST=0" stub.asm && row "misa-heavy-size" "$W/hv/test.exe" Misa77Decode - - "$S"

    # zx0 (salvador, modern V2)
    if [ "$HAVE_ZX0" = 1 ]; then
        "$SAL" "$F" "$W/zx/sample.stream" >/dev/null 2>&1
        S=$(wc -c < "$W/zx/sample.stream" | tr -d ' ')
        asm "$W/zx" "" stub_zx0.asm && row "zx0" "$W/zx/test.exe" zx0_decompress "$ORIG" output "$S"
    fi

    # deflate (raw RFC1951, level 9)
    if [ "$HAVE_DEFLATE" = 1 ]; then
        python3 -c "import zlib;d=open('$F','rb').read();c=zlib.compressobj(9,zlib.DEFLATED,-15);open('$W/df/sample.stream','wb').write(c.compress(d)+c.flush())"
        S=$(wc -c < "$W/df/sample.stream" | tr -d ' ')
        asm "$W/df" "" stub_inflate.asm && row "deflate" "$W/df/test.exe" inflate "$ORIG" output "$S"
    fi

    # lz4 (Arnaud Carre's lz4-68k; raw HC block) - needs cc + liblz4 for the compressor
    if [ "$HAVE_LZ4" = 1 ]; then
        "$LZ4RAW" "$F" "$W/l4/sample.stream" >/dev/null 2>&1
        S=$(wc -c < "$W/l4/sample.stream" | tr -d ' ')
        asm "$W/l4" "" stub_lz4.asm && row "lz4" "$W/l4/test.exe" lz4_depack "$ORIG" output "$S"
    fi
done
