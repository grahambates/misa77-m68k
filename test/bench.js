#!/usr/bin/env node
// misa77 - combined verify + cycle-accurate profile of a 68000 decoder, one launch.
//
// Measures the decode call (entry -> `decoded` label) in colour clocks, then checks
// the output bytes against the expected file. Runs in fast RAM (extraConfig) so large
// whole-file outputs fit and timing is uniform; the stub blanks DMA for a clean count.
//
// Usage: bench.js <test.exe> <expected-file> <entry-symbol> [knownLen|-] [outAddr|-]
//   knownLen : output size for decoders that don't return it in d0 (zx0/deflate)
//   outAddr  : output base (symbol/hex) for decoders that don't preserve a2
// Prints one JSON line; exit 0 on PASS.
const fs = require('fs');
const { puae } = require('puae-debugger/api');

const [, , EXE, EXP, ENTRY, KNOWN, OUTADDR] = process.argv;
const ROM = process.env.ROM || process.env.HOME + '/Documents/WinUAE/Kickstarts/kick13.rom';
const CPU_HZ = 7093790;                 // PAL 68000
const int = v => (typeof v === 'number' ? v : parseInt(v, 16));

(async () => {
    const a = await puae.launch({ program: EXE, kickstartRom: ROM, extraConfig: 'fastmem_size=2\n' });
    try {
        const cost = await a.timing.measure({ from: ENTRY, to: 'decoded', frames: 5000 });
        const { cpu } = await a.inspect();
        const exp = fs.readFileSync(EXP);
        const len = (KNOWN && KNOWN !== '-') ? parseInt(KNOWN, 10) : int(cpu.d0);
        const addr = (OUTADDR && OUTADDR !== '-') ? OUTADDR : cpu.a2;
        const got = len > 0 ? await a.memory.read(addr, len) : Buffer.alloc(0);
        let ok = len === exp.length, diff = -1;
        if (ok) for (let i = 0; i < exp.length; i++) if (got[i] !== exp[i]) { diff = i; ok = false; break; }
        const cyc = Number(cost.colourClocks) * 2;
        console.log(JSON.stringify({
            pass: ok, len, diff, cyc,
            cycB: +(cyc / len).toFixed(2),
            kbps: +((len / 1024) / (cyc / CPU_HZ)).toFixed(1),
        }));
        process.exit(ok ? 0 : 1);
    } finally {
        await a.close();
    }
})().catch(e => { console.error(String(e).split('\n')[0]); process.exit(2); });
