// misa77 - generate the 68000 heavy decode tables from the misa77 codebook.h.
// Point -I at the misa77 source tree (the dir containing codebook.h):
//   c++ -std=c++20 -I/path/to/misa77/src gen_heavy_tables.cpp -o gen && ./gen > misa77_heavy_tables.i
// Emits two 256-entry tables (codebook A and S). Each record is 8 bytes:
//   +0 dc.l len   (match length, 0 for an L / literals-only command)
//   +4 dc.w lit   (literal count)
//   +6 dc.b ob,0  (offset bytes: 0 for L/R, 1/2/3 for S/N/F; then pad)
// Each table is wrapped in `ifne M77_HEAVY_SUPPORT_?_TABLE` so a build can drop the
// codebook it doesn't decode (saves ~2 KB each).
#include "codebook.h"

#include <cstdio>

using namespace misa77::heavy;

static int ob(kind k)
{
    return k == kind::S ? 1 : k == kind::N ? 2 : k == kind::F ? 3 : 0;
}

static void emit(const char* name, const char* flag, const entry (&cb)[codebook_size])
{
    printf("\tifne\t%s\n", flag);
    printf("%s:\n", name);
    for (unsigned c = 0; c < codebook_size; ++c)
        printf("\tdc.l %u\n\tdc.w %u\n\tdc.b %d,0\n", (unsigned)cb[c].len, (unsigned)cb[c].lit, ob(cb[c].k));
    printf("\tendc\n");
}

int main()
{
    printf("; misa77 heavy decode tables - generated from src/codebook.h, do not edit.\n");
    printf("; record = dc.l len ; dc.w lit ; dc.b offset_bytes,0  (8 bytes)\n");
    emit("heavy_table_a", "M77_HEAVY_SUPPORT_A_TABLE", codebook_a);
    emit("heavy_table_s", "M77_HEAVY_SUPPORT_S_TABLE", codebook_s);
    return 0;
}
