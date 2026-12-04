/* misa77 - emit a raw LZ4 block (no frame/header) for the 68000 LZ4 benchmark.
 * Build: cc -O2 -I/opt/homebrew/include lz4_compress.c -L/opt/homebrew/lib -llz4 -o lz4raw
 * Usage: lz4raw <infile> <outfile>   (max-ratio HC compression, single block)
 */
#include <lz4.h>
#include <lz4hc.h>
#include <stdio.h>
#include <stdlib.h>

int main(int argc, char** argv)
{
    if (argc != 3) { fprintf(stderr, "usage: %s in out\n", argv[0]); return 2; }
    FILE* fi = fopen(argv[1], "rb");
    fseek(fi, 0, SEEK_END);
    long n = ftell(fi);
    fseek(fi, 0, SEEK_SET);
    char* in = malloc(n);
    if (fread(in, 1, n, fi) != (size_t)n) return 3;
    fclose(fi);

    int bound = LZ4_compressBound(n);
    char* out = malloc(bound);
    int csize = LZ4_compress_HC(in, out, n, bound, LZ4HC_CLEVEL_MAX);
    if (csize <= 0) { fprintf(stderr, "compress failed\n"); return 4; }

    FILE* fo = fopen(argv[2], "wb");
    fwrite(out, 1, csize, fo);
    fclose(fo);
    return 0;
}
