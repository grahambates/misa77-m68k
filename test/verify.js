#!/usr/bin/env node
// misa77 - verify a 68000 light decoder end-to-end under the PUAE emulator.
//
// Uses the puae-debugger JavaScript automation API (no MCP/child process): it
//   1. launches the test executable on a cycle-exact 68000 OCS machine,
//   2. runs until the stub's ILLEGAL trap,
//   3. reads the decoder's return length (d0) and output base (a2),
//   4. reads those bytes and byte-compares them against the expected original.
//
// Usage: verify.js <test.exe> <expected-file> [out.bin]
//   ROM env var (or ~/Documents/WinUAE/Kickstarts/kick13.rom) selects the Kickstart.
// Exit code 0 on PASS, non-zero otherwise.
const fs = require('fs');
const { puae } = require('puae-debugger/api');

const EXE = process.argv[2];
const EXPECT = process.argv[3];
const OUTBIN = process.argv[4];
const ROM = process.env.ROM || process.env.HOME + '/Documents/WinUAE/Kickstarts/kick13.rom';
if (!EXE || !EXPECT) {
    console.error('usage: verify.js <test.exe> <expected-file> [out.bin]');
    process.exit(2);
}
const int = v => (typeof v === 'number' ? v : parseInt(v, 16));

(async () => {
    const amiga = await puae.launch({ program: EXE, kickstartRom: ROM });
    try {
        const stop = await amiga.run({ frames: 500 });
        if (!/Illegal instruction/.test(stop.detail || '')) {
            console.log(`FAIL did not reach the ILLEGAL trap (reason=${stop.reason}):\n${stop.detail || ''}`);
            process.exit(3);
        }
        const { cpu } = await amiga.inspect();
        const exp = fs.readFileSync(EXPECT);
        // Default: length from d0, output base from a2 (misa convention).
        // OUT_ADDR (symbol or hex) overrides for decoders that preserve registers
        // and don't return a length (e.g. inflate); then read exp.length bytes there.
        const addr = process.env.OUT_ADDR || cpu.a2;
        const len = process.env.OUT_ADDR ? exp.length : int(cpu.d0);
        const got = len > 0 ? await amiga.memory.read(addr, len) : Buffer.alloc(0);
        if (OUTBIN) fs.writeFileSync(OUTBIN, got);

        let ok = len === exp.length, diff = -1;
        if (ok) { const n = Math.min(got.length, exp.length); for (let i = 0; i < n; i++) if (got[i] !== exp[i]) { diff = i; ok = false; break; } }
        if (ok) console.log(`PASS  len=${len}==${exp.length}, all bytes match`);
        else console.log(`FAIL  d0=${len} expected_len=${exp.length} firstDiff=${diff}`);
        process.exit(ok ? 0 : 1);
    } finally {
        await amiga.close();
    }
})().catch(e => { console.error(e); process.exit(1); });
