#!/bin/bash
# Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
# ============================================================================
# setup.sh -- v1.1
#
# WHAT: prepares the tools that run a project on the 8bitworkshop IDE's own
#   simulator headless (no browser): clones the IDE source (untrusted data, kept
#   in its own folder), installs binaryen@101 and esbuild with npm, and bundles
#   wasmsim.ts, passtrace.ts, glitchscan.ts and ideDeps.ts into <WORK>/bundle/*.cjs
#   (vxml.js is copied there too).
# USAGE: bash setup.sh [WORK]        WORK defaults to ${TMPDIR:-/tmp}/ide_engine
#   Needs node, npm, git and network access to github.com and the npm registry.
#   Then: python3 runset.py <WORK> SET TICKS [ENV=VAL ...]
# OUTPUTS: <WORK>/ide (IDE clone), <WORK>/node, <WORK>/bundle. Clobbers nothing else.
#
# HISTORY
#   v1.1 -- also bundles ideDeps.ts (the IDE's own dependency scan).
#   v1.0 -- first version.
# ============================================================================
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="${1:-${TMPDIR:-/tmp}/ide_engine}"
mkdir -p "$WORK/node" "$WORK/bundle"
[ -d "$WORK/ide/src" ] || git clone --depth 1 https://github.com/sehugg/8bitworkshop "$WORK/ide"
if [ ! -d "$WORK/node/node_modules/binaryen" ]; then
  ( cd "$WORK/node" && npm init -y >/dev/null && npm install binaryen@101 esbuild >/dev/null )
fi
for t in wasmsim passtrace glitchscan ideDeps; do
  "$WORK/node/node_modules/.bin/esbuild" "$HERE/$t.ts" --bundle --platform=node \
    --outfile="$WORK/bundle/$t.cjs" --alias:binaryen="$WORK/node/node_modules/binaryen" \
    --alias:IDE="$WORK/ide/src" --log-level=error
done
cp "$HERE/vxml.js" "$WORK/bundle/"
echo "ready: $WORK/bundle"
