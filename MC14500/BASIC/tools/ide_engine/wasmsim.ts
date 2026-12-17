// Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
// ============================================================================
// wasmsim.ts -- v1.1
//
// WHAT: headless run of a project XML on the IDE's own WebAssembly HDL simulator, driven like src/platform/verilog.ts (100 reset ticks, randomised power-up, keycode/keystrobe, per-frame keycode refresh).
//   USAGE: node wasmsim.cjs <xml> <project dir> <ticks> <keyhex|-> <keygap> <out.ppm>
//   ENV: LOGTX=1 print each transmitted byte; KEYSYNC=1 type a key only when the key FIFO is empty; NOUPPER=1 do not upper-case keys;
//        SEED=n / NORAND=1 power-up randomisation; GLITCH=1 count within-eval glitches on the board's clock/strobe nets;
//        RXLOG=1 UART_rx edges; TRACEPC=n; HALFTRACE=n + HALFOUT=file; RAMDUMP=file; RANDRAM=1; LISTSTATE=1 (state names).
//   Writes the last video frame to <out.ppm> (use /dev/null to skip).
// The IDE sources are imported through the alias IDE (see setup.sh).
//
// HISTORY
//   v1.1 -- getFileData returns null for a missing file (the IDE then reports `no file ... for $readmem`).
//   v1.0 -- first version.
// ============================================================================
import { VerilogXMLParser } from "IDE/common/hdl/vxmlparser";
import { HDLModuleWASM } from "IDE/common/hdl/hdlwasm";
const fs = require('fs'), path = require('path');

function mulberry32(a: number) { return function() { a |= 0; a = a + 0x6D2B79F5 | 0; let t = Math.imul(a ^ a >>> 15, 1 | a); t = t + Math.imul(t ^ t >>> 7, 61 | t) ^ t; return ((t ^ t >>> 14) >>> 0) / 4294967296; } }
const GL_NAMES = ['board$DIA_plb','board$DIB_plb','board$mar_clk','board$dob_clk','board$dst_clk','board$ctr_clk','board$RAM_WEb','board$page_Eb','board$U4B_6','board$U4C_8','board$WR','board$FLAG_O','board$U22_dia$clock','board$U24_dib$clock','board$CLK1','board$CLK1_b','board$CLK2_b','board$mc14500$WE','board$mc14500$RTN_i','board$mc14500$JMP_i'];
const glcnt: any = {}, glfirst: any = {};
let GLITCH = false, glTop: any = null, glN = 0;
function gtick2(top: any, cycles: number) {
  if (!GLITCH) { top.tick2(cycles); return; }
  const st = top.state, ex = top.instance.exports;
  const keys = GL_NAMES.map(n => 'mc14500_top$' + n);
  for (let c = 0; c < cycles; c++) {
    for (let ph = 0; ph < 2; ph++) {
      st.clk ^= 1;
      const cur = keys.map(k => st[k]); const ch = keys.map(() => 0);
      for (let p = 0; p < 30; p++) {
        ex._eval(0);
        keys.forEach((k, i) => { const v = st[k]; if (v !== cur[i]) { ch[i]++; cur[i] = v; } });
        if (!ex._change_request(0)) break;
      }
      ch.forEach((x, i) => { if (x >= 2) { const n = GL_NAMES[i]; glcnt[n] = (glcnt[n] || 0) + 1; if (!glfirst[n]) glfirst[n] = `cycle ${glN + c}`; } });
    }
  }
  glN += cycles;
}
async function main() {
  if (process.env.SEED) Math.random = mulberry32(parseInt(process.env.SEED));
  const [xml, proj, ticksS, keyhex, gapS, outppm] = process.argv.slice(2);
  const ticks = parseInt(ticksS), gap = parseInt(gapS);
  const parser = new VerilogXMLParser();
  parser.parse(fs.readFileSync(xml, 'utf8'));
  const top: any = new HDLModuleWASM(parser.modules['TOP'], parser.modules['@CONST-POOL@']);
  top.getFileData = (fn: string) => { const f = path.join(proj, fn); return fs.existsSync(f) ? fs.readFileSync(f, 'utf8') : null; };
  await top.init();
  top.randomizeOnReset = !process.env.NORAND;
  top.powercycle();
  if (process.env.LISTSTATE) { console.log(Object.keys(top.state).join(' ')); }
  if (process.env.RANDRAM) { const m = top.state['mc14500_top$board$U21_ram$memory']; for (let i = 0; i < m.length; i++) m[i] = Math.floor(Math.random() * 256); }
  if (process.env.RANDVARS) { for (const k of process.env.RANDVARS.split(',')) { const v = top.state[k]; if (typeof v === 'number') top.state[k] = Math.floor(Math.random() * 4294967296); else for (let i = 0; i < v.length; i++) v[i] = Math.floor(Math.random() * 256); } }
  const dump = (tag: string) => { if (process.env.DUMPINIT) console.log(tag, ['rxfifo$cnt','rxfifo$wp','rxfifo$rp','txfifo$cnt','rxgen$busy','rxgen$bitn','rxgen$cnt','txcap$active','txcap$ctr','te','ks_wait','tx_tog','tx_tog_d','UART_rx'].map(k => k + '=' + top.state['mc14500_top$' + k]).join(' ')); };
  dump('after powercycle:');
  GLITCH = !!process.env.GLITCH;
  top.state.reset = 1;
  top.tick2(100);
  dump('after 100 reset ticks:');
  top.state.reset = 0;

  if (process.env.HALFTRACE) {
    const N = parseInt(process.env.HALFTRACE); const st = top.state;
    if (st.clk === 0) { top.tick(); }   // make sure we enter with clk=1, like the native loop
    const lines: string[] = [];
    for (let i = 0; i < N; i++) {
      for (let ph = 0; ph < 2; ph++) {
        top.tick();
        lines.push(`H ${i} ${st.clk} ${st['mc14500_top$board$PC']} ${st['mc14500_top$board$MAR']} ${st['mc14500_top$board$DOB']} ${st['mc14500_top$board$mar_clk']} ${st['mc14500_top$board$dob_clk']} ${st['mc14500_top$board$RAM_WEb']} ${st['mc14500_top$board$DATA']} ${st['mc14500_top$board$U22_dia$state']} ${st['mc14500_top$board$U24_dib$state']}`);
      }
    }
    fs.writeFileSync(process.env.HALFOUT, lines.join('\n') + '\n');
    return;
  }
  const keys: number[] = [];
  if (keyhex !== '-') for (let i = 0; i + 1 < keyhex.length; i += 2) keys.push(parseInt(keyhex.substr(i, 2), 16));
  let keycode = 0, ki = 0, nextkey = 400000, n = 0;
  const FR = 309 * 262, KEEP = 3 * FR;
  const rgbs = new Uint8Array(KEEP), vss = new Uint8Array(KEEP);
  const t0 = Date.now();
  const LOGTX = !!process.env.LOGTX;
  const PCN = parseInt(process.env.TRACEPC || '0');
  let prevtog = top.state['mc14500_top$tx_tog'];
  let prevclk = 0, edges = 0;
  while (n < ticks) {
    if (n % 80958 === 0 && !process.env.NOFRAMEKEY) top.state.keycode = keycode;   // platform: setGenInputs() once per frame
    if (keycode >= 128) {            // platform: check keystrobe after every cycle
      gtick2(top, 1); n++;
      if (top.state.keystrobe) { keycode &= 0x7f; top.state.keycode = keycode; nextkey = n + gap; }
    } else if (ki < keys.length && n >= nextkey && (!process.env.KEYSYNC || top.state['mc14500_top$rxfifo$cnt'] === 0)) {
      let c = keys[ki++]; if (c >= 0x61 && c <= 0x7a && !process.env.NOUPPER) c -= 32;   // platform upper-cases
      keycode = (c & 0x7f) | 0x80; top.state.keycode = keycode;
    } else if (LOGTX || n < PCN || process.env.RXLOG) {
      gtick2(top, 1); n++;
      const tg = top.state['mc14500_top$tx_tog'];
      if (tg !== prevtog) { prevtog = tg; console.log(`tick ${n} TX byte ${top.state['mc14500_top$tx_data'].toString(16)}`); }
      const uc = top.state['mc14500_top$UART_clk'];
      if (uc && !prevclk) edges++;
      prevclk = uc;
      if (process.env.RXLOG) { const rx = top.state['mc14500_top$UART_rx']; if (rx !== (globalThis as any).__prx) { (globalThis as any).__prx = rx; console.log(`tick ${n} UART_rx=${rx} PC=${top.state['mc14500_top$board$PC'].toString(16)} rom_val=${top.state['mc14500_top$rom_val'].toString(16)} CLK1=${top.state['mc14500_top$board$CLK1']} CLK2b=${top.state['mc14500_top$board$CLK2_b']}`); } }
      if (n < PCN) console.log(`n=${n} PC=${top.state['mc14500_top$board$PC']} rom_val=${top.state['mc14500_top$rom_val'].toString(16)} CLK1=${top.state['mc14500_top$board$CLK1']} ctr_clk=${top.state['mc14500_top$board$ctr_clk']} UART_clk=${uc} rx=${top.state["mc14500_top$UART_rx"]}`);
    } else {
      const chunk = Math.min(80958 - (n % 80958), ticks - n, (ki < keys.length && nextkey > n) ? nextkey - n : (ki < keys.length && process.env.KEYSYNC) ? 50 : 100000, 20000);
      if (ticks - n <= KEEP) {       // last three frames: sample every clock
        for (let i = 0; i < chunk; i++) { gtick2(top, 1); const idx = (n + i) % KEEP; rgbs[idx] = top.state.rgb; vss[idx] = top.state.vsync; }
      } else gtick2(top, chunk);
      n += chunk;
    }
  }
  if (process.env.RAMDUMP) { const m = top.state['mc14500_top$board$U21_ram$memory']; fs.writeFileSync(process.env.RAMDUMP, Array.from(m as any).map((v: any, i: number) => i + ' ' + v).join('\n') + '\n'); }
  const ms = Date.now() - t0;
  if (GLITCH) console.log('GLITCHES ' + (Object.keys(glcnt).length ? JSON.stringify(glcnt) + ' first ' + JSON.stringify(glfirst) : 'none'));
  console.log(`UART_clk rising edges seen: ${edges}`);
  console.log(`ticks=${n} wall=${ms}ms (${(n / ms / 1000).toFixed(2)} Mticks/s) keys typed=${ki}/${keys.length}`);
  // build last complete frame from vsync rising edge
  let rise = -1;
  for (let k = KEEP - 1; k >= 1; k--) {
    const i = (n - KEEP + k); const a = vss[((n - KEEP + k) % KEEP + KEEP) % KEEP], b = vss[((n - KEEP + k - 1) % KEEP + KEEP) % KEEP];
    if (a && !b) { rise = k; break; }
  }
  if (rise < 0) { console.log('no vsync edge found'); return; }
  const start = rise - (254 * 309 + 1);   // frame start index (hpos=0,vpos=0), within the KEEP window
  const s0 = start >= 0 ? start : start + FR;
  const ppm = Buffer.alloc(256 * 240 * 3);
  let green = 0;
  for (let y = 0; y < 240; y++) for (let x = 0; x < 256; x++) {
    const k = s0 + y * 309 + x; const idx = ((n - KEEP + k) % KEEP + KEEP) % KEEP;
    const g = (rgbs[idx] & 2) ? 255 : 0; green += g ? 1 : 0;
    ppm[(y * 256 + x) * 3 + 1] = g;
  }
  fs.writeFileSync(outppm, Buffer.concat([Buffer.from('P6\n256 240\n255\n'), ppm]));
  console.log('green pixels in frame: ' + green);
}
main().catch(e => { console.log('ERROR', e && e.message ? e.message : e, e && e.stack ? e.stack.split('\n').slice(0, 6).join('\n') : ''); process.exit(1); });
