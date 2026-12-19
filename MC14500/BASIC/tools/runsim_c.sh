#!/bin/bash
# Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
# runsim_c.sh -- v1.1
# Usage: MC14500_ROOT=<MC14500 dir> runsim_c.sh <asm path relative to ASM/> <outfile> [Vtb plusargs...]
#   Drop-in for runsim.sh that runs the program on the C simulator (sim14500.c)
#   instead of the Verilator model, so regress.sh can use it unchanged:
#       RUNSIM=runsim_c.sh MC14500_ROOT=<MC14500 dir> bash regress.sh
#   Assembles one test with the real assembler, then runs sim14500 on the ROM
#   text file. The testbench plusargs are translated: +hex, +rxhex=, +ram=,
#   +ramdump=, +idleclks=, +maxclks=, +pctrace=. The RX/timing plusargs
#   (+bitclks, +rxdelay, +rxgap) are ignored: sim14500 traps serial I/O and
#   models no bit timing. Simulator stdout -> <outfile>, stderr -> <outfile>.err,
#   assembler log -> <outfile>.asm.log.
#   sim14500 is built from sim14500.c next to this script when missing or
#   older than the source, with $CC $CFLAGS (default gcc -O2).
#   Linux, and Windows from Git Bash/MSYS2: asm.exe runs through mono when mono
#   is installed, otherwise directly (native .NET on Windows); the simulator
#   gets a .exe suffix under MSYS/MinGW/Cygwin.
#   Env: ASMEXE (default $MC14500_ROOT/../asm.exe), SIM14500 (default
#   $MC14500_ROOT/../sim14500[.exe]), CC (gcc), CFLAGS (-O2; CFLAGS= for tcc),
#   WALLCAP seconds (default 120).
# Outputs: prints one summary line; exit 3 if assembly failed.
# Clobbers: <test>.bin/.lst/.txt next to the source, the three out files, and
#   the sim14500 binary when it is rebuilt.
#
# History:
#   v1.1 -- Windows (Git Bash/MSYS2) support: optional mono, .exe suffix, CC/CFLAGS,
#           portable file-size lookup (no GNU stat).
#   v1.0 -- initial version.
R=$(cd "${MC14500_ROOT:?set MC14500_ROOT}" && pwd)
HERE=$(cd "$(dirname "$0")" && pwd)
ASMEXE=${ASMEXE:-$R/../asm.exe}
EXE=; case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) EXE=.exe ;; esac
SIM=${SIM14500:-$R/../sim14500$EXE}
MONO=; command -v mono >/dev/null 2>&1 && MONO=mono
src=$1; out=$2; shift 2
base="${src%.asm}"
if [ ! -x "$SIM" ] || [ "$HERE/sim14500.c" -nt "$SIM" ]; then
  ${CC:-gcc} ${CFLAGS--O2} -o "$SIM" "$HERE/sim14500.c" || { echo "BUILD FAILED: sim14500.c"; exit 3; }
fi
args=()
for a in "$@"; do
  case "$a" in
    +hex)          args+=(--hex) ;;
    +rxhex=*)      args+=(--rxhex "${a#+rxhex=}") ;;
    +ram=*)        args+=(--ram "${a#+ram=}") ;;
    +ramdump=*)    args+=(--ramdump "${a#+ramdump=}") ;;
    +idleclks=*)   args+=(--idleclks "${a#+idleclks=}") ;;
    +maxclks=*)    args+=(--maxcycles "${a#+maxclks=}") ;;
    +pctrace=*)    args+=(--pctrace "${a#+pctrace=}") ;;
    +bitclks=*|+rxdelay=*|+rxgap=*) ;;           # serial timing: not modelled
    *) echo "runsim_c.sh: unsupported plusarg $a" >&2; exit 2 ;;
  esac
done
cd "$R/ASM" || exit 2
rm -f "$base.bin" "$base.txt" "$base.lst"          # never trust a stale build
$MONO "$ASMEXE" "$src" > "$out.asm.log" 2>&1
if [ ! -f "$base.bin" ]; then echo "ASSEMBLE FAILED: $src"; grep -i error "$out.asm.log"; exit 3; fi
timeout "${WALLCAP:-120}" "$SIM" "$R/ASM/$base.txt" "${args[@]}" > "$out" 2> "$out.err"
rc=$?
printf "%s: %s bytes ROM, sim exit %s, stdout: " "$(basename "$base")" "$(wc -c < "$R/ASM/$base.bin" | tr -d ' ')" "$rc"
od -An -c "$out" | tr -s ' \n' ' ' | head -c 300; echo
