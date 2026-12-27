#!/bin/bash
# Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
# hwvariants.sh -- v1.0
# Usage: MC14500_ROOT=<MC14500 dir> hwvariants.sh [workdir] [variant ...]
#   Answers "what does it change if the Verilog follows the real chip or the KiCad sheet?".
#   For each variant it copies the MC14500 tree to <workdir>/<variant> (default workdir: a
#   temp dir), applies ONE small edit to the copy of computer.v or MC14500.v, rebuilds the
#   Verilator model and runs regress.sh there. The repository is never touched.
#   Variants (default: all):
#     base       no edit (control)
#     rtnskip    MC14500.v: RTN also skips the next instruction, as the datasheet says
#     dia_clk2   computer.v: DIA/DIB shift registers (U22, U24) clocked from CLK2, as on the
#                KiCad sheet, instead of /CLK2
#     cpu_phase  computer.v: the CPU's X2 driven from CLK1 instead of /CLK1 (the opposite
#                clock phase; X1 = ~X2 on a real chip is unconfirmed)
#   Env: FULL=1 runs all 29 regress tests (default: QUICK=1, the first 15), PY, WALLCAP as in
#   regress.sh. Needs verilator and gcc.
# Output: one line per variant, "<variant>: passed=N failed=M" (the regress.sh summary).
#   Exit status 0 when base and rtnskip pass everything and the others were built and run.
# Clobbers: <workdir> only.
#
# Expected (Verilator 5.020, Dec 2026): base 15/0 (29/0 with FULL=1), rtnskip 15/0 (29/0),
#   dia_clk2 0/15, cpu_phase 0/15. See VerilogImpl/computer/ARCHITECTURE.md, "Model,
#   schematic and silicon".
#
# History:
#   v1.0 -- initial version.

R=$(cd "${MC14500_ROOT:?set MC14500_ROOT}" && pwd)
WORK=${1:-$(mktemp -d)}; shift
VARS=${*:-base rtnskip dia_clk2 cpu_phase}
mkdir -p "$WORK" && WORK=$(cd "$WORK" && pwd)

# patch_one <file> <sed expression> <expected number of matching lines>
#   What: applies one sed substitution to a copy of a Verilog file and checks how many lines changed.
#   Inputs: file path, sed script, expected count. Outputs: none (exits the script on a mismatch).
#   Clobbers: <file>.
patch_one() {
  local f=$1 expr=$2 want=$3 n
  n=$(sed -n "${expr}p" "$f" | wc -l)           # lines the substitution matches
  [ "$n" -eq "$want" ] || { echo "PATCH FAILED: $f matches $n lines, want $want"; exit 3; }
  sed -i "$expr" "$f"
}

# apply <variant> <tree>
#   What: applies the edit of one variant to the tree copy.
#   Inputs: variant name, tree root (an MC14500 copy). Outputs: none.
#   Clobbers: computer.v or MC14500.v in the copy.
apply() {
  local v=$1 t=$2
  case $v in
    base) ;;
    rtnskip)   patch_one "$t/VerilogImpl/mc14500/MC14500.v" 's/skip  <= ~(SKZ_i | RR_l) | RST;/skip  <= ~(SKZ_i | RR_l) | ~RTN_i | RST;/' 1 ;;
    dia_clk2)  patch_one "$t/VerilogImpl/computer/computer.v" 's/\.CP(CLK2_b),/.CP(CLK2),/' 2 ;;
    cpu_phase) patch_one "$t/VerilogImpl/computer/computer.v" 's/\.X2(CLK1_b),/.X2(CLK1),/' 1 ;;
    *) echo "unknown variant: $v"; exit 2 ;;
  esac
}

# run_variant <variant>
#   What: copy, patch, build the Verilator model and run regress.sh on the copy.
#   Inputs: variant name. Outputs: prints "<variant>: <regress summary line>".
#   Clobbers: <workdir>/<variant>.
run_variant() {
  local v=$1 t="$WORK/$1/MC14500" line
  rm -rf "$WORK/$v"; mkdir -p "$WORK/$v"
  cp -r "$R" "$t"
  rm -rf "$t/VerilogImpl/computer/obj_dir"
  apply "$v" "$t"
  ( cd "$t/VerilogImpl/computer" && bash build.sh ) > "$WORK/$v.build.log" 2>&1 \
    || { echo "$v: BUILD FAILED (see $WORK/$v.build.log)"; return 3; }
  line=$(cd "$t/BASIC/tools" && MC14500_ROOT="$t" bash regress.sh "$WORK/$v.out" 2>&1 | tail -1)
  echo "$v: $line"
  echo "$line" > "$WORK/$v.summary"
}

for v in $VARS; do
  if [ -n "$FULL" ]; then
    ( unset QUICK; run_variant "$v" )
  else
    ( export QUICK=1; run_variant "$v" )
  fi
done

# base and rtnskip must pass everything
for v in base rtnskip; do
  case " $VARS " in *" $v "*) grep -q "failed=0" "$WORK/$v.summary" 2>/dev/null || exit 1 ;; esac
done
exit 0
