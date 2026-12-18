#!/usr/bin/env python3
# Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
# mk_demo.py -- v1.0
# Usage: python3 mk_demo.py <in.asm> <out.asm>
# Writes the "demo build" of mcbasic.asm: identical except that the cold-start
# `call newprog` (the one line marked COLD) is commented out, so program text
# and PE preloaded into RAM by the testbench (+ram=) survive start-up. The
# assembler has no conditional assembly, hence this one-line text transform.
# History:
#   v1.0 -- initial version.
import sys
src = open(sys.argv[1]).read().split('\n')
hits = [k for k, l in enumerate(src) if l.strip().startswith('call newprog') and 'COLD' in l]
if len(hits) != 1:
    sys.exit('mk_demo: expected exactly one COLD call newprog line, found %d' % len(hits))
src[hits[0]] = '\t; (demo build) call newprog removed: PE comes from the RAM image'
open(sys.argv[2], 'w').write('\n'.join(src))
