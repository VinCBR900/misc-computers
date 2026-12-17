#!/bin/bash
# Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
# ============================================================================
# build.sh (tb_8bw) -- v1.3
#
# Builds the plain-Verilator model of the 8bitworkshop top level
# (sim_top, a wrapper of mc14500_top) together with sim_8bw.cpp. Usage: bash build.sh
# Output: obj_dir/Vsim_top. Run it from the mc14500_8bitworkshop folder (the ROM
# image mcbasic.hex is read from the current directory).
# No --timing and no -D defines on purpose: that is closest to what the
# 8bitworkshop IDE compiles.
#
# HISTORY
#   v1.0 -- first version.
#   v1.1 -- top module is sim_top (wrapper with debug outputs); no --public-flat-rw.
#   v1.2 -- comments: project folder moved to the repo root.
#   v1.3 -- -DNO_SHOWCASE by default (top v0.4 preloads a showcase otherwise);
#           SHOWCASE=1 builds with the preload (use OBJ=obj_show).
# ============================================================================
set -e
cd "$(dirname "$0")"
# the checks use the production ROM and an empty program store; SHOWCASE=1 builds
# the project as the IDE gets it (demo ROM + preloaded showcase)
DEFS=-DNO_SHOWCASE
[ -n "$SHOWCASE" ] && DEFS=""
verilator $DEFS $VFLAGS -Wno-fatal -Wno-lint -Wno-style --top-module sim_top \
  -Mdir ${OBJ:-obj_dir} -I.. -cc -exe --build -j 4 \
  sim_8bw.cpp sim_top.v ../mc14500_top.v 2>&1 | grep -v "^%Warning" | tail -20
echo "built: $(pwd)/${OBJ:-obj_dir}/Vsim_top"
