// Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
// ============================================================================
// glitchscan.ts -- v1.0
//
// WHAT: count, per clock/strobe net, how many half-cycles had two or more value changes inside one eval (a glitch pulse) over a run from reset.
//   USAGE: node glitchscan.cjs <xml> <project dir> 0 <cycles> <out file> <sig,sig,...>
// The IDE sources are imported through the alias IDE (see setup.sh).
//
// HISTORY
//   v1.0 -- first version.
// ============================================================================
import { VerilogXMLParser } from "IDE/common/hdl/vxmlparser";
import { HDLModuleWASM } from "IDE/common/hdl/hdlwasm";
const fs = require('fs'), path = require('path');

async function main() {
  const [xml, proj, fromS, countS, outf, sigs] = process.argv.slice(2);
  const parser = new VerilogXMLParser();
  parser.parse(fs.readFileSync(xml, 'utf8'));
  const top: any = new HDLModuleWASM(parser.modules['TOP'], parser.modules['@CONST-POOL@']);
  top.getFileData = (fn: string) => fs.readFileSync(path.join(proj, fn), 'utf8');
  await top.init();
  top.randomizeOnReset = !process.env.NORAND;
  top.powercycle();
  top.state.reset = 1;
  top.tick2(100);
  top.state.reset = 0;
  const st = top.state, ex = top.instance.exports;
  if (st.clk === 0) top.tick();
  const from = parseInt(fromS), count = parseInt(countS);
  const names = (sigs || 'clk,board$CLK1,board$CLK2_b,board$Ux$state,board$DIA_plb,board$mar_clk,board$dob_clk,board$dst_clk,board$ctr_clk,board$WR,board$FLAG_O,board$RAM_WEb,board$MAR,board$DOB,board$DATA,board$RAM_DB,board$U22_dia$state,board$PC').split(',');
  const key = (n: string) => (n === 'clk' || n === 'reset') ? n : 'mc14500_top$' + n;
  for (let i = 0; i < from; i++) { top.tick(); top.tick(); }

  const first: any = {}, cnt: any = {};
  for (const n of names) { cnt[n] = 0; }
  for (let i = 0; i < count; i++) {
    for (let ph = 0; ph < 2; ph++) {
      st.clk ^= 1;
      const prev = names.map(n => st[key(n)]);
      const changes = names.map(() => 0);
      let cur = prev.slice();
      for (let p = 0; p < 30; p++) {
        ex._eval(0);
        names.forEach((n, k) => { const v = st[key(n)]; if (v !== cur[k]) { changes[k]++; cur[k] = v; } });
        if (!ex._change_request(0)) break;
      }
      names.forEach((n, k) => { if (changes[k] >= 2) { cnt[n]++; if (!first[n]) first[n] = `cycle ${from + i} half ${st.clk} PC=${st['mc14500_top$board$PC'].toString(16)}`; } });
    }
  }
  fs.writeFileSync(outf, names.map(n => `${n} glitches=${cnt[n]} first=${first[n] || '-'}`).join('\n') + '\n');
}
main().catch(e => { console.log('ERROR', e && e.message ? e.message : e); process.exit(1); });
