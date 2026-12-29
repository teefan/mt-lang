#!/usr/bin/env python3
"""Permanent negative controls for B7 WorkspaceEdit strictness."""
import copy, sys

from rename_b7_control import strict_changes
import rename_b7_provider_swap_late_check as late
import rename_b7_provider_swap_check as free
import rename_b7_provider_swap_method_check as method

u = "file:///fixture/left.mt"
edit = dict(range=dict(start=dict(line=0, character=16), end=dict(line=0, character=21)), newText="REWARD")
expected = [(u, 0, 16, 0, 21, "REWARD")]
ok = {"result": {"changes": {u: [edit]}}}

# Good input accepted by all suites.
for module in (late, free, method):
    strict_changes(copy.deepcopy(ok), expected, f"{module.__name__} good")

# Parse-level duplicate-key rejection retained.
try:
    late.parse_frames_and_tail(b'Content-Length: 2\r\n\r\n{}')
except Exception:
    pass
dup = b'Content-Length: 47\r\n\r\n{"jsonrpc":"2.0","id":1,"id":2,"result":null}'
try:
    late.parse_frames_and_tail(dup)
    print("ACCEPTED duplicate-json-key")
    sys.exit(1)
except AssertionError:
    print("rejected duplicate-json-key")

bad = 0
mutations = (
    "extra-empty-uri",
    "wrong-directory",
    "wrong-end",
    "second-representation",
    "simultaneous-error",
    "bool-line",
)
for module in (late, free, method):
    for mutation in mutations:
        fr = copy.deepcopy(ok)
        changes = fr["result"]["changes"]
        if mutation == "extra-empty-uri":
            changes["file:///extra.mt"] = []
        elif mutation == "wrong-directory":
            changes["file:///elsewhere/left.mt"] = changes.pop(u)
        elif mutation == "wrong-end":
            changes[u][0]["range"]["end"]["character"] = 22
        elif mutation == "second-representation":
            fr["result"]["documentChanges"] = []
        elif mutation == "simultaneous-error":
            fr["error"] = {}
        elif mutation == "bool-line":
            changes[u][0]["range"]["start"]["line"] = False
        try:
            strict_changes(fr, expected, f"{module.__name__} {mutation}")
        except AssertionError:
            print("rejected", module.__name__, mutation)
        else:
            print("ACCEPTED", module.__name__, mutation)
            bad += 1

print(f"malformed responses accepted: {bad} of 18")
sys.exit(int(bad != 0))
