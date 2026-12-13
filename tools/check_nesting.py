#!/usr/bin/env python3
"""Catch a function swallowed by a missing `end`.

A missing `end` plus a stray one later still parses, but every function in between becomes a
local of the one above it and is never defined (build 45's ProfileService: nobody could spawn).
StyLua re-indents from the real syntax tree, so this formats a copy of src and tests and compares
the number of top-level function definitions in each file. Usage: check_nesting.py path/to/stylua
"""
import glob, os, re, shutil, subprocess, sys, tempfile

stylua = sys.argv[1] if len(sys.argv) > 1 else "stylua"
root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TOP = re.compile(r"(local )?function |[A-Za-z_][\w.]* = function")
tmp = tempfile.mkdtemp()
try:
    for d in ("src", "tests"):
        shutil.copytree(os.path.join(root, d), os.path.join(tmp, d))
    shutil.copy(os.path.join(root, "stylua.toml"), tmp)
    subprocess.run([stylua, "src", "tests"], cwd=tmp, check=True)
    bad = 0
    for f in sorted(glob.glob("src/**/*.luau", root_dir=root, recursive=True) + glob.glob("tests/*.luau", root_dir=root)):
        count = lambda p: sum(1 for line in open(p, encoding="utf-8") if TOP.match(line))
        a, b = count(os.path.join(root, f)), count(os.path.join(tmp, f))
        if a != b:
            print(f"{f}: {a - b} top-level function(s) are really nested inside another (a missing `end`?)")
            bad += 1
    print("nesting OK" if bad == 0 else f"nesting problems in {bad} file(s)")
    sys.exit(1 if bad else 0)
finally:
    shutil.rmtree(tmp)
