#!/bin/bash
# Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
# build.sh -- v1.1
# Usage: build.sh <MC14500 dir of the repository>
#   Builds the C# assembler with Mono's mcs into $ASMEXE (default
#   <MC14500 dir>/../asm.exe) and the Verilator model via the repo's own
#   VerilogImpl/computer/build.sh. Needs: mono-mcs, mono-runtime, verilator,
#   a C++ toolchain.  (apt-get update first, then
#   apt-get install -y mono-mcs verilator)
# Outputs: asm.exe and VerilogImpl/computer/obj_dir/Vtb.
# Clobbers: those two build products.
#
# History:
#   v1.0 -- initial version.
#   v1.1 -- run the repo build.sh through bash (upstream does not set its
#           executable bit; found by unpacking into a fresh clone).
set -e
R=$(cd "$1" && pwd)
ASMEXE=${ASMEXE:-$R/../asm.exe}
mcs -out:"$ASMEXE" "$R/ASM/Program.cs"
echo "assembler: $ASMEXE"
cd "$R/VerilogImpl/computer" && bash ./build.sh > /dev/null   # upstream build.sh is not marked executable
echo "simulator: $R/VerilogImpl/computer/obj_dir/Vtb"
