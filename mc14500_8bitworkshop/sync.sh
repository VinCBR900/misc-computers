#!/bin/bash
# Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
# ============================================================================
# sync.sh -- v1.5
#
# Keeps the 8bitworkshop project folder in step with the rest of the repo.
# 8bitworkshop imports ONE directory level (repo root or one top-level folder,
# no subfolders, default branch only), so this folder sits at the repo root and
# the board sources, the ROM images and the RAM preload images are copies or
# generated files; this script refreshes them (and `check` verifies they are
# current).
#   mcbasic.hex       production ROM (cold start empties the program store)
#   mcbasic_demo.hex  demo ROM (cold start keeps the RAM preload; mk_demo.py)
#   ram_pbasic.hex    RAM preload: pBASIC's showcase incl. Mandelbrot
#   ram_features.hex  RAM preload: this interpreter's feature showcase
#
# USAGE (from anywhere):
#   bash mc14500_8bitworkshop/sync.sh          copy board sources, assemble
#                                              ASM/interp/mcbasic.asm -> mcbasic.hex
#   bash mc14500_8bitworkshop/sync.sh check    exit 1 if any copy differs
#
# Needs the assembler asm14500 (<repo>/asm14500[.exe]; built from MC14500/ASM/asm14500.c
# with $CC $CFLAGS, default gcc -O2, when missing or older than the source). Override with
# ASMEXE=<path>. Not copied: tb.v, bench.cpp, build.sh (Verilator
# testbench files; the 8bitworkshop top level replaces them).
#
# HISTORY
#   v1.5 -- uses the native C assembler asm14500 (built on demand) instead of mono asm.exe.
#           Old version in archive/sync_v1.4.sh.
#   v1.0 -- first version.
#   v1.4 -- also copies the repository LICENSE into this folder (the files say
#           "see LICENSE"; the IDE ignores LICENSE files but a copy of the folder
#           keeps it). Old version in archive/sync_v1.3.sh.
#   v1.3 -- `check` also runs tb_8bw/check_ide_deps.py (the IDE must be able to find
#           every data file; top v0.4/v0.5 failed that). Old version in archive/.
#   v1.2 -- demo ROM and the two RAM preload images (the 8bitworkshop top loads
#           a showcase program at power-up).
#   v1.1 -- folder moved from MC14500/8bitworkshop to mc14500_8bitworkshop at the
#           repo root (the IDE imports only a single top-level folder).
# ============================================================================
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
MC="$REPO/MC14500"
SRC="$MC/VerilogImpl/computer"
CORE="$MC/VerilogImpl/mc14500/MC14500.v"
EXE=; case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) EXE=.exe ;; esac
ASMEXE="${ASMEXE:-$REPO/asm14500$EXE}"
if [ ! -x "$ASMEXE" ] || [ "$MC/ASM/asm14500.c" -nt "$ASMEXE" ]; then   # build when missing or older than its source
  ${CC:-gcc} ${CFLAGS--O2} -o "$ASMEXE" "$MC/ASM/asm14500.c"
fi
MODE="${1:-copy}"
FILES="computer.v HC00.v HC04.v HC08.v HC32.v HC74.v HC138.v HC163.v HC164.v HC165.v HC175.v HC244.v HC259.v HC4051.v HY6116A.v"

stale=0
for f in $FILES; do
  if [ "$MODE" = check ]; then cmp -s "$SRC/$f" "$HERE/$f" || { echo "differs: $f"; stale=1; }
  else cp "$SRC/$f" "$HERE/$f"; fi
done
if [ "$MODE" = check ]; then cmp -s "$CORE" "$HERE/MC14500.v" || { echo "differs: MC14500.v"; stale=1; }
else cp "$CORE" "$HERE/MC14500.v"; fi
if [ "$MODE" = check ]; then cmp -s "$REPO/LICENSE" "$HERE/LICENSE" || { echo "differs: LICENSE"; stale=1; }
else cp "$REPO/LICENSE" "$HERE/LICENSE"; fi

# ROM images: assembler output (one hex byte per line) of the interpreter and of
# its demo build; RAM preload images from the two showcase programs
TMP="$(mktemp -d)"
cp "$MC/ASM/interp/mcbasic.asm" "$TMP/"
python3 "$MC/ASM/interp/mk_demo.py" "$MC/ASM/interp/mcbasic.asm" "$TMP/mcbasic_demo.asm"
for n in mcbasic mcbasic_demo; do
  ( cd "$MC/ASM" && "$ASMEXE" "$TMP/$n.asm" >/dev/null )   # macros.txt is read from the ASM dir
  cp "$TMP/$n.txt" "$TMP/$n.hex"
done
python3 "$MC/BASIC/tools/mk_8bw_ram.py" "$MC/BASIC/optimisation/pbasic_showcase.bas" "$TMP/ram_pbasic.hex" >/dev/null
python3 "$MC/BASIC/tools/mk_8bw_ram.py" "$MC/ASM/interp/showcase.bas" "$TMP/ram_features.hex" >/dev/null
for n in mcbasic mcbasic_demo ram_pbasic ram_features; do
  if [ "$MODE" = check ]; then
    cmp -s "$TMP/$n.hex" "$HERE/$n.hex" || { echo "differs: $n.hex"; stale=1; }
  else
    cp "$TMP/$n.hex" "$HERE/$n.hex"
  fi
done
rm -rf "$TMP"
if [ "$MODE" = check ]; then
  python3 -I "$HERE/tb_8bw/check_ide_deps.py" "$HERE" | tail -1 | grep -qx OK || { echo "IDE cannot find a data file: run tb_8bw/check_ide_deps.py"; stale=1; }
  [ $stale = 0 ] && echo "up to date"; exit $stale
fi
echo "synced; ROM bytes: $(wc -l < "$HERE/mcbasic.hex")"
