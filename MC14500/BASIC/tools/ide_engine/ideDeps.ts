// Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
// ============================================================================
// ideDeps.ts -- v1.0
//
// WHAT: lists the files the 8bitworkshop IDE would send to its tools for a
//   Verilog project, using the IDE's own dependency scan (resolveDependencies
//   with the Verilog include patterns: `include "x", $readmemh("x", ...), ...).
//   Files in the project folder that the scan does not reach are NOT available
//   to the IDE's Verilator or simulator, so the headless runners delete them
//   from their project copy (runset.py).
// USAGE: node ideDeps.cjs <project dir> <main file>
// OUTPUT: one line of JSON: the main file name followed by the discovered
//   file names, in the IDE's order. Exit status 0.
// The IDE sources are imported through the alias IDE (see setup.sh).
//
// HISTORY
//   v1.0 -- first version (the earlier runners fed every file in the folder, which
//           hid the top v0.5 bug: a $readmemh file named through a macro is not
//           found by the IDE's scan).
// ============================================================================
import { resolveDependencies } from "IDE/common/projectcore";
import { getToolForFilename_verilog } from "IDE/common/toolselect";
const fs = require('fs'), path = require('path');

async function main() {
  const [proj, mainPath] = process.argv.slice(2);
  const fp = {
    readFile: async (p: string) => {
      const f = path.join(proj, p);
      return fs.existsSync(f) ? fs.readFileSync(f, 'utf8') : null;
    },
  };
  const text = fs.readFileSync(path.join(proj, mainPath), 'utf8');
  const deps = await resolveDependencies(fp, mainPath, text, 'verilog', getToolForFilename_verilog);
  console.log(JSON.stringify([mainPath].concat(deps.map((d: any) => d.filename))));
}
main();
