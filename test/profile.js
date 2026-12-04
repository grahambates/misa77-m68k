#!/usr/bin/env node
// misa77 - cycle-accurate profiling of a 68000 light decoder under PUAE.
//
// Measures the exact elapsed time of the decode call (from the decoder entry to
// the `decoded` label in stub.asm) in colour clocks, and derives CPU cycles,
// cycles/byte and throughput at the PAL 68000 clock.
//
// Usage: profile.js <test.exe> <entry-symbol>
//   entry-symbol: _misa77_light_decode_size or _misa77_light_decode_speed
//   ROM env var (or ~/Documents/WinUAE/Kickstarts/Kick13.rom) selects the Kickstart.
// Prints one line of JSON.
const { puae } = require('puae-debugger/api');

const EXE = process.argv[2];
const ENTRY = process.argv[3];
// Optional known output size, for decoders that don't return the length in d0.
const KNOWN = process.argv[4] ? parseInt(process.argv[4], 10) : null;
const ROM = process.env.ROM || process.env.HOME + '/Documents/WinUAE/Kickstarts/Kick13.rom';
const CPU_HZ = 7093790;                 // PAL 68000
if (!EXE || !ENTRY) { console.error('usage: profile.js <test.exe> <entry-symbol>'); process.exit(2); }
const int = v => (typeof v === 'number' ? v : parseInt(v, 16));

(async () => {
    const amiga = await puae.launch({ program: EXE, kickstartRom: ROM });
    try {
        const cost = await amiga.timing.measure({ from: ENTRY, to: 'decoded', frames: 5000 });
        const { cpu } = await amiga.inspect();
        const len = KNOWN != null ? KNOWN : int(cpu.d0);
        const cc = Number(cost.colourClocks);
        const cycles = cc * 2;
        const sec = cycles / CPU_HZ;
        console.log(JSON.stringify({
            entry: ENTRY,
            outBytes: len,
            colourClocks: cc,
            cpuCycles: cycles,
            instructions: Number(cost.instructions),
            cyclesPerByte: +(cycles / len).toFixed(2),
            kbPerSec: +((len / 1024) / sec).toFixed(1),
        }));
    } finally {
        await amiga.close();
    }
})().catch(e => { console.error(e); process.exit(1); });
