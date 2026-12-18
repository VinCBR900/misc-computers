#!/usr/bin/env python3
# Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
# mk_demo.py -- v1.1
# Usage: python3 mk_demo.py <in.asm> <out.asm>
# Writes the "demo build" of mcbasic.asm: identical except that the cold-start
# lines marked COLD (the two `ldmi PELO/PEHI` that set PE = $0100 in v1.1; the
# single `call newprog` in v1.0) are commented out, so program text and PE
# preloaded into RAM by the testbench (+ram=) survive start-up. The assembler
# has no conditional assembly, hence this text transform.
# History:
#   v1.1 -- every line containing COLD is removed (v1.1 has two of them, one
#           per byte of PE); at least one is required.
#   v1.0 -- initial version.
import sys
src = open(sys.argv[1]).read().split('\n')
hits = [k for k, l in enumerate(src) if 'COLD' in l and l.strip() and not l.strip().startswith(';')]
if len(hits) < 1:
    sys.exit('mk_demo: no COLD line found')
for k in hits:
    src[k] = '\t; (demo build) removed: ' + src[k].strip().split(';')[0].strip()
open(sys.argv[2], 'w').write('\n'.join(src))
