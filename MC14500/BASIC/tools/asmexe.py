#!/usr/bin/env python3
# Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
# asmexe.py -- v1.0
#
# Usage: imported by the Python checkers in this folder:
#     from asmexe import asm_path
#     exe = asm_path(mc14500_root)        # path of the native assembler, built if needed
#   asm_path returns env ASMEXE when set, else <MC14500 dir>/../asm14500 (asm14500.exe
#   on Windows). When that file is missing or older than ASM/asm14500.c it is built
#   with $CC $CFLAGS (default gcc -O2; use CFLAGS= with tcc).
# Outputs: the path (str); exits with status 3 and a message when the build fails.
# Clobbers: the asm14500 binary when it is (re)built.
#
# History:
#   v1.0 -- initial version (replaces the mono asm.exe lookup of the individual checkers).
import os, shlex, subprocess, sys

def asm_path(root):
    """Returns the path of the asm14500 executable for the MC14500 dir `root`, building it
    from ASM/asm14500.c when missing or out of date. Inputs: root. Outputs: absolute path.
    Clobbers: the executable (rebuilt)."""
    env = os.environ.get('ASMEXE')
    if env:
        return os.path.abspath(env)
    root = os.path.abspath(root)
    exe = os.path.join(os.path.dirname(root), 'asm14500' + ('.exe' if sys.platform.startswith(('win', 'cygwin', 'msys')) else ''))
    src = os.path.join(root, 'ASM', 'asm14500.c')
    if not os.path.exists(exe) or os.path.getmtime(src) > os.path.getmtime(exe):
        cmd = shlex.split(os.environ.get('CC', 'gcc')) + shlex.split(os.environ.get('CFLAGS', '-O2')) + ['-o', exe, src]
        if subprocess.call(cmd) != 0:
            print('BUILD FAILED: ' + ' '.join(cmd))
            sys.exit(3)
    return exe
