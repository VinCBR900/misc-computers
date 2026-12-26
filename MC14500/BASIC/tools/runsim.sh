#!/bin/bash
# Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
# runsim.sh -- v1.1
# Usage: MC14500_ROOT=<MC14500 dir> runsim.sh <asm path relative to ASM/> <outfile> [Vtb plusargs...]
#   Assembles one test with the real assembler and runs it in the Verilator
#   model with testbench v1.1 (tb.v). The ROM is passed with +rom= so the
#   shared test.txt is never touched. Simulator stdout -> <outfile>, stderr
#   -> <outfile>.err, assembler log -> <outfile>.asm.log.
#   Useful plusargs: +hex (print every TX byte as hex), +rxhex=<bytes> (serial
#   input), +idleclks=400000 +maxclks=30000000 (finish cleanly instead of
#   waiting for the wall-clock cap), see tb.v header for the rest.
#   Env: ASMEXE (default $MC14500_ROOT/../asm14500[.exe], built from ASM/asm14500.c with
#   $CC $CFLAGS (default gcc -O2) when missing or older than the source), WALLCAP seconds
#   (default 120).
# Outputs: prints one summary line; exit 3 if assembly failed.
# Clobbers: <test>.bin/.lst/.txt next to the source, the three out files.
#
# History:
#   v1.1 -- uses the native C assembler asm14500 (built on demand) instead of mono asm.exe.
#           Old version in archive/runsim_v1.0.sh.
#   v1.0 -- initial version.
R=$(cd "${MC14500_ROOT:?set MC14500_ROOT}" && pwd)
EXE=; case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) EXE=.exe ;; esac
ASMEXE=${ASMEXE:-$R/../asm14500$EXE}
if [ ! -x "$ASMEXE" ] || [ "$R/ASM/asm14500.c" -nt "$ASMEXE" ]; then   # build the assembler when missing or older than its source
  ${CC:-gcc} ${CFLAGS--O2} -o "$ASMEXE" "$R/ASM/asm14500.c" || { echo "BUILD FAILED: asm14500.c"; exit 3; }
fi
src=$1; out=$2; shift 2
base="${src%.asm}"
cd "$R/ASM" || exit 2
rm -f "$base.bin" "$base.txt" "$base.lst"          # never trust a stale build
"$ASMEXE" "$src" > "$out.asm.log" 2>&1
if [ ! -f "$base.bin" ]; then echo "ASSEMBLE FAILED: $src"; grep -i error "$out.asm.log"; exit 3; fi
cd "$R/VerilogImpl/computer/obj_dir" || exit 2
timeout "${WALLCAP:-120}" ./Vtb +rom="$R/ASM/$base.txt" "$@" > "$out" 2> "$out.err"
rc=$?
printf "%s: %s bytes ROM, sim exit %s, stdout: " "$(basename "$base")" "$(stat -c %s "$R/ASM/$base.bin")" "$rc"
od -An -c "$out" | tr -s ' \n' ' ' | head -c 300; echo
