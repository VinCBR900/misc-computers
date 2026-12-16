#!/bin/bash
# ============================================================================
# sync.sh -- v1.1
#
# Keeps the 8bitworkshop project folder in step with the rest of the repo.
# 8bitworkshop imports ONE directory level (repo root or one top-level folder,
# no subfolders, default branch only), so this folder sits at the repo root and
# the board sources and the ROM image are copies; this script refreshes them
# (and `check` verifies they are current).
#
# USAGE (from anywhere):
#   bash mc14500_8bitworkshop/sync.sh          copy board sources, assemble
#                                              ASM/interp/mcbasic.asm -> mcbasic.hex
#   bash mc14500_8bitworkshop/sync.sh check    exit 1 if any copy differs
#
# Needs the assembler (asm.exe, built by BASIC/tools/build.sh) and mono.
# Override with ASMEXE=<path>. Not copied: tb.v, bench.cpp, build.sh (Verilator
# testbench files; the 8bitworkshop top level replaces them).
#
# HISTORY
#   v1.0 -- first version.
#   v1.1 -- folder moved from MC14500/8bitworkshop to mc14500_8bitworkshop at the
#           repo root (the IDE imports only a single top-level folder).
# ============================================================================
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
MC="$REPO/MC14500"
SRC="$MC/VerilogImpl/computer"
CORE="$MC/VerilogImpl/mc14500/MC14500.v"
ASMEXE="${ASMEXE:-$REPO/asm.exe}"
MODE="${1:-copy}"
FILES="computer.v HC00.v HC04.v HC08.v HC32.v HC74.v HC138.v HC163.v HC164.v HC165.v HC175.v HC244.v HC259.v HC4051.v HY6116A.v"

stale=0
for f in $FILES; do
  if [ "$MODE" = check ]; then cmp -s "$SRC/$f" "$HERE/$f" || { echo "differs: $f"; stale=1; }
  else cp "$SRC/$f" "$HERE/$f"; fi
done
if [ "$MODE" = check ]; then cmp -s "$CORE" "$HERE/MC14500.v" || { echo "differs: MC14500.v"; stale=1; }
else cp "$CORE" "$HERE/MC14500.v"; fi

# ROM image: assembler output (one hex byte per line) of the interpreter
TMP="$(mktemp -d)"
cp "$MC/ASM/interp/mcbasic.asm" "$TMP/"
( cd "$MC/ASM" && mono "$ASMEXE" "$TMP/mcbasic.asm" >/dev/null )   # macros.txt is read from the ASM dir
if [ "$MODE" = check ]; then
  cmp -s "$TMP/mcbasic.txt" "$HERE/mcbasic.hex" || { echo "differs: mcbasic.hex"; stale=1; }
else
  cp "$TMP/mcbasic.txt" "$HERE/mcbasic.hex"
fi
rm -rf "$TMP"
[ "$MODE" = check ] && { [ $stale = 0 ] && echo "up to date"; exit $stale; }
echo "synced; ROM bytes: $(wc -l < "$HERE/mcbasic.hex")"
