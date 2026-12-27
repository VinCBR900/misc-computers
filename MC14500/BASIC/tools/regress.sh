#!/bin/bash
# Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
# regress.sh -- v1.16
# Usage: MC14500_ROOT=<MC14500 dir> regress.sh [outdir]
#   Runs every validated test (see HANDOVER.md, "Tests") and compares the
#   transmitted bytes (+hex mode) with the expected hex. Prints PASS/FAIL
#   per test and a total; exit status is the number of failures.
#   superseded dispatch_test.asm is deliberately not run.
#   Env: RUNSIM (default runsim.sh) selects the runner: RUNSIM=runsim_c.sh runs
#   the same tests on the C simulator (sim14500.c) instead of Verilator.
#   PY (default python3) names the Python interpreter, e.g. PY=python on Windows.
#   QUICK=1 stops after the first 15 tests (the programs up to ram_preload_test, a few
#   minutes on Verilator); used by hwvariants.sh. The summary line is the same.
# Outputs: per-test output files in outdir (default a temp dir).
# Clobbers: build products next to each test source.
#
# History:
#   v1.16 -- QUICK=1 runs only the first 15 tests (for hwvariants.sh); no change to the tests.
#           Old version in archive/regress_v1.15.sh.
#   v1.15 -- 29 tests: added sim_bas (tools/simbascheck.py: sim14500 --bas preload of a BASIC
#           text file against the interpreter's program store format; sim14500 v1.4 fixed
#           lines being stored without the length byte). Old version in archive/regress_v1.14.sh.
#   v1.14 -- 28 tests: added asm_opt (tools/asmoptcheck.py: assembler options, the RR lint,
#           Tholin's programs built every way, differential fuzz; always runs on the C simulator
#           sim14500, built with gcc when missing). Old version in archive/regress_v1.13.sh.
#   v1.13 -- 27 tests: added interp_hint (set hint: the GOTO hint of mcbasic v1.4,
#           interp_test.py v1.11). The old version is in archive/regress_v1.12.sh.
#   v1.12 -- 26 tests: added rset_test (the assembler's rset directive on the
#           hardware model: 256-cell page dump against rset_test.expect) and
#           rset_errors (tools/rsetcheck.py: bad rset lines, determinism, size).
#   v1.11 -- RUNSIM env selects runsim.sh (Verilator, default) or runsim_c.sh
#           (C simulator); PY env names the Python interpreter (default python3);
#           no other change to the tests.
#   v1.10 -- 24 tests: added slot_call_test (calls name,H,L / return H,L).
#   v1.9 -- 23 tests: added macro_size_test (eqli and the _nz inc/dec/adi/sui
#           macros on the gate-level model; needs a long run, 800M clocks).
#   v1.8 -- 22 tests: added interp_ask (set ask: ASK reads the next typed line).
#   v1.0 -- initial version: 11 tests.
#   v1.1 -- call runsim.sh through bash (zip does not keep executable bits).
#   v1.7 -- 21 tests: added interp_paren and interp_stress (stack-depth check
#           through tb +ramdump=).
#   v1.6 -- 18 tests: added interp_arith (set arith: * / <); show idle limit 20M.
#   v1.5 -- 17 tests: ram_preload_test (tb +ram=), and the interpreter run as
#           four transcripts (imm, prog, oom, show) against interp_test.py; the
#           last two use the demo build (interp/mk_demo.py) + RAM images.
#   v1.4 -- added the interpreter transcript test (interp/mcbasic.asm fed by
#           interp/interp_test.py); 13 tests.
#   v1.3 -- added expr_test (12 tests); pnum_test is v1.1 (same output).
#   v1.2 -- create outdir and make it absolute (an outdir that did not exist
#           made every test report FAIL).
HERE=$(cd "$(dirname "$0")" && pwd)
RUNSIM=${RUNSIM:-runsim.sh}
PY=${PY:-python3}
OUT=${1:-$(mktemp -d)}
mkdir -p "$OUT" && OUT=$(cd "$OUT" && pwd)   # absolute: runsim.sh changes directory
pass=0; fail=0
run() { # name expected-hex [extra plusargs...]
  local name=$1 exp=$2; shift 2
  WALLCAP=${WALLCAP:-120} bash "$HERE/$RUNSIM" test_pgms/$name.asm "$OUT/$name.out" +hex +idleclks=400000 +maxclks=30000000 "$@" >/dev/null 2>&1
  local got; got=$(tr -s ' \n' ' ' < "$OUT/$name.out" 2>/dev/null | sed 's/ $//')
  if [ "$got" == "$exp" ]; then echo "PASS $name"; pass=$((pass+1)); else echo "FAIL $name: got [$got] want [$exp]"; fail=$((fail+1)); fi
}
run page_test "41 5a"
run sub16_test "bc 02"
run addneg16_test "d4 fe c2 01"
run rx_test "42" +rxhex=42
run echo_loop_test "42 4b" +rxhex=424b
run repl_line_test "3e 20 48 49 0d 0a 3e 20" +rxhex=48490d
run dispatch_test2 "3e 20 50 3d 50 3d 0d 0a 3e 20 50 52 50 52 0d 0a 3e 20 58 3d 58 3d 0d 0a 3e 20" +rxhex=503d0d50520d583d0d
run slot_call_test "61 62 42 41 61 62 42 4d 62 42 5a"
run stack_test "61 62 63 43 42 41 2a 2a 2a 2a 2a 23 23 23 23 23 4d fa"
run varstore_test "d2 04 e7 03 11 22 33 44 ee ee fa"
run page_ptr_test "57 58 59 5a 02 03 30 31 32 33 34 35 36 37 45 fa"
run pnum_test "00 00 55 00 07 55 30 39 59 ff ff 59 00 00 59 86 9f 59 00 63 56 00 00 54 01 03 57 00 05 55 00 05 55 00 2a 58"
run expr_test "00 05 55 00 00 03 57 00 00 07 58 00 ff f9 58 00 01 36 57 00 ff fb 56 00 00 04 5b 00 00 06 5d 00 ff ff 57 00 00 00 57 00 ff ff 58 00 ff ff 59 00 00 00 59 00 ff f6 56 00 00 00 5b 00 00 05 56 00 00 01 57 00 00 00 55 01 00 05 5a 00 02 58 5f 00 03 e7 5a 00 ea 60 5f 00 12 34 55 00 12 35 57 00 00 00 54 01 00 00 54 01 00 00 54 01 00 00 56 01 00 09 5b 00 00 00 57 00 00 00 56 00 ff 00 58 00 80 00 5b 00 fe de 57 00 03 84 59 00 00 0a 55 00 ff ff 55 00 00 00 59 00 00 00 59 00 ff ff 59 00 fa"
# macro_size_test: ~11 KB of output, so a longer idle/clock limit than run() gives
WALLCAP=300 bash "$HERE/$RUNSIM" test_pgms/macro_size_test.asm "$OUT/macro_size_test.out" +hex +idleclks=5000000 +maxclks=800000000 >/dev/null 2>&1
got=$(tr -s ' \n' ' ' < "$OUT/macro_size_test.out" 2>/dev/null | sed 's/ $//')
exp=$(tr -s ' \n' ' ' < "$MC14500_ROOT/ASM/test_pgms/macro_size_test.expect" | sed 's/ $//')
if [ "$got" == "$exp" ]; then echo "PASS macro_size_test"; pass=$((pass+1)); else echo "FAIL macro_size_test"; fail=$((fail+1)); fi
run ram_preload_test "11 22 33 44 a5 55 00" +ram="$MC14500_ROOT/ASM/test_pgms/ram_preload_test.hex"
if [ -n "$QUICK" ]; then echo "passed=$pass failed=$fail"; exit $fail; fi
# rset_test: 256 bytes (all of RAM page 1) out, so a longer clock limit than run() gives
WALLCAP=300 bash "$HERE/$RUNSIM" test_pgms/rset_test.asm "$OUT/rset_test.out" +hex +idleclks=2000000 +maxclks=200000000 >/dev/null 2>&1
got=$(tr -s ' \n' ' ' < "$OUT/rset_test.out" 2>/dev/null | sed 's/ $//')
exp=$(tr -s ' \n' ' ' < "$MC14500_ROOT/ASM/test_pgms/rset_test.expect" | sed 's/ $//')
if [ "$got" == "$exp" ]; then echo "PASS rset_test"; pass=$((pass+1)); else echo "FAIL rset_test"; fail=$((fail+1)); fi
# rset_errors: assembler-only checks of the rset directive (needs asm14500)
if "$PY" "$HERE/rsetcheck.py" >"$OUT/rset_errors.out" 2>&1; then echo "PASS rset_errors"; pass=$((pass+1)); else echo "FAIL rset_errors (see $OUT/rset_errors.out)"; fail=$((fail+1)); fi
# asm_opt: assembler options / lint / Tholin's programs / fuzz (needs asm14500, gcc or sim14500)
if "$PY" "$HERE/asmoptcheck.py" "$MC14500_ROOT" >"$OUT/asm_opt.out" 2>&1; then echo "PASS asm_opt"; pass=$((pass+1)); else echo "FAIL asm_opt (see $OUT/asm_opt.out)"; fail=$((fail+1)); fi
# sim_bas: sim14500 --bas preload against the interpreter (needs asm14500, gcc)
if "$PY" "$HERE/simbascheck.py" "$MC14500_ROOT" >"$OUT/sim_bas.out" 2>&1; then echo "PASS sim_bas"; pass=$((pass+1)); else echo "FAIL sim_bas (see $OUT/sim_bas.out)"; fail=$((fail+1)); fi
# interpreter: typed lines in, full transcript out, against the Python model
# interp NAME SET ASM [IDLECLKS] [+ram=file]
interp() {
  local name=$1 set=$2 asm=$3 idle=$4; shift 4
  local rx exp got
  rx=$("$PY" "$MC14500_ROOT/ASM/interp/interp_test.py" $set rx)
  exp=$("$PY" "$MC14500_ROOT/ASM/interp/interp_test.py" $set expect)
  WALLCAP=300 bash "$HERE/$RUNSIM" $asm "$OUT/$name.out" +hex +idleclks=$idle +maxclks=800000000 +rxhex=$rx "$@" >/dev/null 2>&1
  got=$(tr -s ' \n' ' ' < "$OUT/$name.out" 2>/dev/null | sed 's/ $//')
  if [ "$got" == "$exp" ]; then echo "PASS $name"; pass=$((pass+1)); else echo "FAIL $name"; fail=$((fail+1)); fi
}
mkdir -p "$MC14500_ROOT/ASM/interp/gen"
"$PY" "$MC14500_ROOT/ASM/interp/mk_demo.py" "$MC14500_ROOT/ASM/interp/mcbasic.asm" "$MC14500_ROOT/ASM/interp/gen/mcbasic_demo.asm"
"$PY" "$MC14500_ROOT/ASM/interp/interp_test.py" oom ram > "$OUT/oom.hex"
"$PY" "$MC14500_ROOT/ASM/interp/interp_test.py" show ram > "$OUT/show.hex"
interp interp_transcript imm interp/mcbasic.asm 3000000
interp interp_prog prog interp/mcbasic.asm 3000000
interp interp_hint hint interp/mcbasic.asm 3000000
interp interp_arith arith interp/mcbasic.asm 3000000
interp interp_paren paren interp/mcbasic.asm 3000000
interp interp_ask ask interp/mcbasic.asm 3000000
"$PY" "$MC14500_ROOT/ASM/interp/interp_test.py" stress ram > "$OUT/stress.hex"
interp interp_stress stress interp/mcbasic.asm 3000000 +ram="$OUT/stress.hex" +ramdump="$OUT/stress.dump"
if "$PY" "$MC14500_ROOT/ASM/interp/interp_test.py" stress check "$OUT/stress.dump" >/dev/null; then echo "PASS interp_stack"; pass=$((pass+1)); else echo "FAIL interp_stack"; fail=$((fail+1)); fi
interp interp_oom oom interp/gen/mcbasic_demo.asm 3000000 +ram="$OUT/oom.hex"
interp interp_show show interp/gen/mcbasic_demo.asm 20000000 +ram="$OUT/show.hex"
echo "passed=$pass failed=$fail"
exit $fail
