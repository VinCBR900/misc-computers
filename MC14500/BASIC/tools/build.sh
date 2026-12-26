#!/bin/bash
# Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
# build.sh -- v1.2
# Usage: build.sh <MC14500 dir of the repository>
#   Builds the C assembler ASM/asm14500.c with $CC $CFLAGS (default gcc -O2) into
#   $ASMEXE (default <MC14500 dir>/../asm14500) and the Verilator model via the
#   repo's own VerilogImpl/computer/build.sh. Needs: a C compiler, verilator,
#   a C++ toolchain.  (apt-get update first, then apt-get install -y gcc verilator)
# Outputs: asm14500 and VerilogImpl/computer/obj_dir/Vtb.
# Clobbers: those two build products.
#
# History:
#   v1.2 -- builds the C assembler asm14500.c instead of the C# one (no mono needed).
#           Old version in archive/build_v1.1.sh.
#   v1.0 -- initial version.
#   v1.1 -- run the repo build.sh through bash (upstream does not set its
#           executable bit; found by unpacking into a fresh clone).
set -e
R=$(cd "$1" && pwd)
ASMEXE=${ASMEXE:-$R/../asm14500}
${CC:-gcc} ${CFLAGS--O2} -o "$ASMEXE" "$R/ASM/asm14500.c"
echo "assembler: $ASMEXE"
cd "$R/VerilogImpl/computer" && bash ./build.sh > /dev/null   # upstream build.sh is not marked executable
echo "simulator: $R/VerilogImpl/computer/obj_dir/Vtb"
