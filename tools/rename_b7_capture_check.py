#!/usr/bin/env python3
"""Permanent B7 P0 callable-capture regression suite (30 core cases + controls).

Drives the real `mtc lsp --stdio` server over the reviewer's capture fixture:
a provider `left.mt` co-locates free `BONUS()` and `Other.BONUS()`, while
`main.mt` imports `left as a`.  The receiver in `other_extra()` is varied over
`t`, `(t)` and `((t))`, and an optional second method `Other.REWARD()` is
added.  Renaming `BONUS` to `REWARD` must never rebind `(t).BONUS()` to the
free function or to `Other.REWARD()` (the 11 -> 105 silent corruption).

For every origin (all three free origins and both method origins) and every
case this suite checks definition, hover signature and declaration parity,
prepareRename, references with and without declaration, and the exact
WorkspaceEdit (exact URIs/spans, no duplicates, no documentChanges), applies
the edit set, compiles and requires runtime 11.  A method-origin collision
with `Other.REWARD` must refuse atomically with the repository's destination
collision reason and zero edit payload.

Usage: python3 tools/rename_b7_capture_check.py /absolute/path/to/mtc
"""

import json
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

if len(sys.argv) < 2:
    print("usage: rename_b7_capture_check.py /absolute/path/to/mtc", file=sys.stderr)
    sys.exit(2)

EXE = Path(sys.argv[1]).resolve()

sys.path.insert(0, str(ROOT / "tools"))
_saved_argv = list(sys.argv)
sys.argv = [_saved_argv[0], str(EXE)]
import rename_memory_check as rmc  # noqa: E402

sys.argv = _saved_argv
rmc.EXE = EXE

import rename_b7_callers_check as b  # noqa: E402

COLLISION_REASON = (
    "the destination name cannot be bound safely: it is already declared "
    "in the target owner/namespace"
)


def span(uri, rng):
    st, en = rng["start"], rng["end"]
    return (uri, st["line"], st["character"], en["line"], en["character"])


def definition_spans(result):
    if isinstance(result, dict) and "uri" in result and "range" in result:
        return [span(result["uri"], result["range"])]
    if isinstance(result, list):
        return [span(x["uri"], x["range"]) for x in result]
    return []


def hover_signature(result):
    if not isinstance(result, dict):
        return None
    contents = result.get("contents")
    value = contents.get("value") if isinstance(contents, dict) else contents
    if not isinstance(value, str):
        return None
    in_code = False
    for raw in value.splitlines():
        ln = raw.strip()
        if ln.startswith("```"):
            if in_code:
                break
            in_code = True
            continue
        if in_code:
            return ln
    return value.splitlines()[0] if value else None


def normalize_changes(changes):
    assert isinstance(changes, dict)
    out = []
    for uri, edits in changes.items():
        assert isinstance(edits, list)
        for ed in edits:
            out.append((span(uri, ed["range"]), ed["newText"]))
    return sorted(out)


def expected_edits(root, spans, new_name="REWARD"):
    return sorted(
        (((root / fn).as_uri(), sl, sc, sl, sc + len("BONUS")), new_name)
        for fn, sl, sc in spans
    )


def check_case(receiver, occupied, reward_body="99", expected_runtime=11):
    """Return (results_count, failures) for one (receiver, occupied) cell."""
    files = b.ownership_files()
    files["left.mt"] = files["left.mt"].replace("t.BONUS()", receiver + ".BONUS()")
    if occupied:
        files["left.mt"] += (
            "\n    function REWARD() -> int:\n        return " + reward_body + "\n"
        )
    col = 12 + len(receiver)
    free = [("left.mt", 0, 16), ("left.mt", 4, 11), ("main.mt", 3, 13)]
    method = [("left.mt", 14, 13), ("left.mt", 8, col)]
    free_decl = ("left.mt", 0, 16, 0, 21)
    method_decl = ("left.mt", 14, 13, 14, 18)
    failures = []
    results = 0

    with tempfile.TemporaryDirectory() as td:
        root = Path(td)
        for n, t in files.items():
            (root / n).write_text(t)
        before = b.run_app(root)
        if before != expected_runtime:
            # Count the invalid-fixture case in the reported total.
            return 1, [
                f"invalid baseline for {receiver!r} occupied={occupied}: {before!r}"
            ]

        srv = rmc.Server(str(root))
        try:
            srv.send(
                "initialize",
                dict(rootUri=root.as_uri(), capabilities={}, processId=None),
            )
            srv.send("initialized", {}, False)
            for n, t in files.items():
                srv.send(
                    "textDocument/didOpen",
                    dict(
                        textDocument=dict(
                            uri=(root / n).as_uri(),
                            version=1,
                            languageId="milktea",
                            text=t,
                        )
                    ),
                    False,
                )

            for targets, decl, expect_collision in [
                (free, free_decl, False),
                (method, method_decl, occupied),
            ]:
                expected_decl_span = (root / decl[0]).as_uri(), *decl[1:]
                expected_refs = sorted(
                    ((root / fn).as_uri(), sl, sc, sl, sc + 5) for fn, sl, sc in targets
                )
                for fn, line, char in targets:
                    results += 1
                    tag = f"{receiver!r} occupied={occupied} {'method' if expect_collision or decl is method_decl else 'free'} {fn} ({line},{char})"
                    params = dict(
                        textDocument=dict(uri=(root / fn).as_uri()),
                        position=dict(line=line, character=char),
                    )
                    responses = {}
                    for key, method_name, extra in [
                        ("definition", "definition", {}),
                        ("hover", "hover", {}),
                        ("prepareRename", "prepareRename", {}),
                        (
                            "references:with",
                            "references",
                            dict(context=dict(includeDeclaration=True)),
                        ),
                        (
                            "references:without",
                            "references",
                            dict(context=dict(includeDeclaration=False)),
                        ),
                        ("rename", "rename", dict(newName="REWARD")),
                    ]:
                        responses[key] = srv.send(
                            "textDocument/" + method_name, dict(**params, **extra)
                        )

                    def_spans = definition_spans(responses["definition"].get("result"))
                    if def_spans != [expected_decl_span]:
                        failures.append(
                            f"{tag} definition {def_spans} != {[expected_decl_span]}"
                        )

                    refs_with = responses["references:with"].get("result")
                    refs_without = responses["references:without"].get("result")
                    got_with = sorted(
                        span(x["uri"], x["range"])
                        for x in (refs_with if isinstance(refs_with, list) else [])
                    )
                    got_without = sorted(
                        span(x["uri"], x["range"])
                        for x in (
                            refs_without if isinstance(refs_without, list) else []
                        )
                    )
                    if got_with != expected_refs:
                        failures.append(
                            f"{tag} references+ {got_with} != {expected_refs}"
                        )
                    if got_without != [
                        s for s in expected_refs if s != expected_decl_span
                    ]:
                        failures.append(f"{tag} references- {got_without}")

                    prep = responses["prepareRename"].get("result")
                    prep_span = (
                        span(params["textDocument"]["uri"], prep["range"])
                        if isinstance(prep, dict) and "range" in prep
                        else None
                    )
                    if prep_span != (
                        params["textDocument"]["uri"],
                        line,
                        char,
                        line,
                        char + 5,
                    ):
                        failures.append(f"{tag} prepareRename {prep_span}")

                    hover_sig = hover_signature(responses["hover"].get("result"))
                    if hover_sig != "function BONUS() -> int":
                        failures.append(f"{tag} hover {hover_sig!r}")

                    rename = responses["rename"]
                    changes = (rename.get("result") or {}).get("changes", {})
                    if expect_collision:
                        err = (rename.get("error") or {}).get("message", "")
                        if (
                            "error" not in rename
                            or rename.get("result") is not None
                            or changes
                            or COLLISION_REASON not in err
                        ):
                            failures.append(
                                f"{tag} expected collision refusal, got {str(rename)[:280]}"
                            )
                        continue
                    if "error" in rename or "documentChanges" in (
                        rename.get("result") or {}
                    ):
                        failures.append(f"{tag} unexpected refusal {str(rename)[:280]}")
                        continue
                    got_edits = normalize_changes(changes)
                    want = expected_edits(root, targets)
                    if got_edits != want:
                        failures.append(f"{tag} edits {got_edits} != {want}")
                        continue
                    # Duplicate check on raw edit arrays.
                    for uri, edits in changes.items():
                        raw = [span(uri, e["range"]) for e in edits]
                        if len(raw) != len(set(raw)):
                            failures.append(f"{tag} duplicate edits in {uri}")
                    after = b._apply_owner_changes(root, files, changes)
                    if after != expected_runtime:
                        failures.append(
                            f"{tag} runtime after rename {after!r} != {expected_runtime}"
                        )
        finally:
            srv.close()
    return results, failures


def main():
    failures = []
    total = 0
    # 3 receivers * 2 occupied states = 6 core cells * 5 origins (3 free + 2 method) = 30
    core_cells = 0
    for receiver in ("t", "(t)", "((t))"):
        for occupied in (False, True):
            core_cells += 1
            count, bad = check_case(receiver, occupied)
            total += count
            failures.extend(bad)
            if not bad:
                print(
                    f"PASS {receiver} occupied={occupied} ({count} origins/checks)",
                    flush=True,
                )
            else:
                print(
                    f"FAIL {receiver} occupied={occupied} ({len(bad)} failures, {count} origins)",
                    flush=True,
                )
                for line in bad[:12]:
                    print("   ", line, flush=True)
    # Equal-return wrong-binding control: Other.REWARD returns this.base, so a
    # wrong plan that captures (t).BONUS() into Other.REWARD() still produces
    # runtime 11.  Exact identity/edit/definition assertions must still reject it.
    # 2 controls * 5 origins = 10
    control_cells = 0
    for receiver in ("(t)", "((t))"):
        control_cells += 1
        count, bad = check_case(
            receiver, True, reward_body="this.base", expected_runtime=11
        )
        total += count
        failures.extend(bad)
        print(
            ("PASS" if not bad else "FAIL")
            + f" equal-return control {receiver} ({count} origins/checks)",
            flush=True,
        )
        if bad:
            for line in bad[:12]:
                print("   ", line, flush=True)
    expected_total = 30 + 10
    if core_cells != 6 or control_cells != 2 or total != expected_total:
        failures.append(
            f"completeness mismatch: core_cells={core_cells} control_cells={control_cells} total={total} expected={expected_total}"
        )
    print(
        f"capture checks: {total} origins checked ({core_cells} core cells + {control_cells} controls), {len(failures)} assertion failures",
        flush=True,
    )
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    main()
