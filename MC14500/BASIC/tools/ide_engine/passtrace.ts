// Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
// ============================================================================
// passtrace.ts -- v1.0
//
// WHAT: log chosen board signals after EVERY internal _eval() pass of the IDE's simulator (shows glitches that vanish by the end of the eval).
//   USAGE: node passtrace.cjs <xml> <project dir> <from cycle> <cycles> <out file> [sig,sig,...]  (signal names without the mc14500_top$ prefix)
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
  const lines: string[] = [];
  lines.push('# ' + names.join(' '));
  for (let i = 0; i < count; i++) {
    for (let ph = 0; ph < 2; ph++) {
      st.clk ^= 1;
      for (let p = 0; p < 30; p++) {
        ex._eval(0);
        lines.push(`c${from + i}.${st.clk}.p${p} ` + names.map(n => { const v = st[key(n)]; return (typeof v === 'number' ? v.toString(16) : '?'); }).join(' '));
        if (!ex._change_request(0)) break;
      }
    }
  }
  fs.writeFileSync(outf, lines.join('\n') + '\n');
}
main().catch(e => { console.log('ERROR', e && e.message ? e.message : e, e && e.stack ? e.stack.split('\n').slice(0, 6).join('\n') : ''); process.exit(1); });
