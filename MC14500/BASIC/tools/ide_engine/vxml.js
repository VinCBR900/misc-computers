// Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
// ============================================================================
// vxml.js -- v1.0
//
// WHAT: runs the 8bitworkshop IDE's own Verilator (4.205, WebAssembly) in node
//   on a project folder with the IDE's own arguments and writes the XML it
//   produces (the input of the IDE's HDL simulator).
// USAGE: node vxml.js <IDE src dir> <project dir> <main file> <out xml>
//   exit text: top=<module> rc=<verilator status> xml=<true|false>
//   (<out xml>.log holds the Verilator messages). See setup.sh.
// INPUTS/OUTPUTS: project folder files are copied into Verilator's file system;
//   output files: <out xml>, <out xml>.log. Clobbers nothing else.
//
// HISTORY
//   v1.0 -- first version.
// ============================================================================
const fs = require('fs'), path = require('path');
const [ideSrc, proj, main, outxml] = process.argv.slice(2);
const V = require(path.join(ideSrc, 'worker/wasm/verilator_bin.js'));
let out = [];
let mod;
mod = V({ noInitialRun: true, noExitRuntime: true,
  print: s => out.push(s), printErr: s => out.push(s),
  instantiateWasm: (imports, cb) => { WebAssembly.instantiate(fs.readFileSync(path.join(ideSrc, 'worker/wasm/verilator_bin.wasm')), imports).then(r => cb(r.instance, r.module)); return {}; },
  onRuntimeInitialized: () => setTimeout(runit, 0) });
function runit() {
const FS = mod.FS;
for (const f of fs.readdirSync(proj)) {
  const p = path.join(proj, f);
  if (fs.statSync(p).isFile()) FS.writeFile(f, fs.readFileSync(p));
}
const m = /^\s*module\s+(\w+?_top)/m.exec(fs.readFileSync(path.join(proj, main), 'utf8'));
const top = m ? m[1] : 'top';
const args = ["--cc", "-O3", "-DEXT_INLINE_ASM", "-DTOPMOD__" + top, "-D__8BITWORKSHOP__",
  "-Wall", "-Wno-fatal", "-Wno-DECLFILENAME", "-Wno-UNUSED", "-Wno-EOFNEWLINE", "-Wno-PROCASSWIRE",
  "--x-assign", "fast", "--noassert", "--pins-sc-biguint", "--debug-check", "--top-module", top, main];
let rc = 0;
try { mod.callMain(args); } catch (e) { rc = (e && e.status !== undefined) ? e.status : String(e); }
fs.writeFileSync(outxml + '.log', out.join('\n'));
let ok = false;
try { fs.writeFileSync(outxml, FS.readFile('obj_dir/V' + top + '.xml')); ok = true; } catch (e) {}
console.log('top=' + top + ' rc=' + rc + ' xml=' + ok + ' logLines=' + out.length);
}
