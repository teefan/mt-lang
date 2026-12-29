#!/usr/bin/env python3
"""Permanent fixture for split-build global/constant span typedef collection (B7)."""
import os, subprocess, sys, tempfile
REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
def run(exe):
    with tempfile.TemporaryDirectory(prefix="mt_split_span_") as td:
        lib = os.path.join(td, "lib.mt")
        main = os.path.join(td, "main.mt")
        with open(lib,"w") as f:
            f.write("public struct Item:\n    value: int\n")
        # Global span-typed value of an imported struct is the only use of that span type.
        with open(main,"w") as f:
            f.write('import lib as lib\n\nvar ITEMS: span[lib.Item] = span[lib.Item]()\n\nfunction main() -> int:\n    return 0\n')
        for mode_name, mode in (("single-file", ["--single-file"]), ("split", ["--split","--jobs","2"])):
            out = os.path.join(td, "out_" + mode_name)
            b = subprocess.run([exe,"build",main,"-I",td] + mode + ["--no-cache","-o",out], capture_output=True, text=True, timeout=120)
            if b.returncode != 0:
                raise AssertionError(f"build failed ({mode_name}):\n{b.stdout}\n{b.stderr}")
            r = subprocess.run([out], capture_output=True, text=True, timeout=30)
            if r.returncode != 0:
                raise AssertionError(f"run failed ({mode_name}): rc={r.returncode} out={r.stdout!r} err={r.stderr!r}")
        print("PASS split global span typedef fixture (single-file+split)")
if __name__ == '__main__':
    if len(sys.argv) < 2:
        print('usage: split_global_span_check.py /abs/path/to/mtc', file=sys.stderr); sys.exit(2)
    run(sys.argv[1])
