#!/usr/bin/env python3
"""B7 cross-module same-position provider regression (32 rows).

Two independent public providers export the same callable name at the same
source position. A separate variant uses two public Box types with a BONUS
method at identical positions. Both import orders, both providers, declaration
and use origins, and an offset control (one comment above right's declaration)
form 32 rows. The original runtime is 8.

For every row this checks definition, hover, prepareRename, references with and
without declaration, and the exact WorkspaceEdit (exact URIs/start/end
coordinates/replacements, no duplicates, no documentChanges) before applying.
After apply it asserts runtime 8, the untouched provider is byte-identical, and
there are no duplicate edits.

Usage: python3 tools/rename_b7_providers_check.py /absolute/path/to/mtc
"""

import json
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
if len(sys.argv) < 2:
    print("usage: rename_b7_providers_check.py /absolute/path/to/mtc", file=sys.stderr)
    sys.exit(2)
EXE = Path(sys.argv[1]).resolve()
sys.path.insert(0, str(ROOT / "tools"))
sys.argv = [sys.argv[0], str(EXE)]
import rename_memory_check as rmc  # noqa: E402
import rename_b7_callers_check as b  # noqa: E402
rmc.EXE = EXE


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
    return out


def build_files(method, reverse, shifted):
    imports = ["import left as a", "import right as b"]
    if reverse:
        imports.reverse()
    src = "public function BONUS() -> int:\n    return 3\n"
    main = "    return a.BONUS() + b.BONUS()\n"
    if method:
        src = (
            "public struct Box:\n"
            "    base: int\n\n"
            "extending Box:\n"
            "    public function BONUS() -> int:\n"
            "        return this.base\n"
        )
        main = (
            "    let x = a.Box(base = 3)\n"
            "    let y = b.Box(base = 5)\n"
            "    return x.BONUS() + y.BONUS()\n"
        )
    right_src = ("# offset\n" if shifted else "") + src.replace("return 3", "return 5")
    files = {
        "left.mt": src,
        "right.mt": right_src,
        "main.mt": "\n".join(imports) + "\n\nfunction main() -> int:\n" + main,
    }
    return files


def targets(method, shifted):
    # (provider_name, (decl_line, decl_col), (use_line, use_col))
    # left is never shifted; right is shifted by 1 line when shifted.
    if method:
        left_decl = (4, 20)
        right_decl = (4 + (1 if shifted else 0), 20)
        left_use = (6, 13)
        right_use = (6, 25)
    else:
        left_decl = (0, 16)
        right_decl = (0 + (1 if shifted else 0), 16)
        left_use = (4, 13)
        right_use = (4, 25)
    return [
        ("left.mt", left_decl, left_use),
        ("right.mt", right_decl, right_use),
    ]


def check_row(method, reverse, shifted, provider_name, origin_kind):
    files = build_files(method, reverse, shifted)
    failures = []
    with tempfile.TemporaryDirectory() as td:
        root = Path(td)
        for n, t in files.items():
            (root / n).write_text(t)
        baseline = b.run_app(root)
        if baseline != 8:
            return [f"baseline exit {baseline!r} != 8"]

        targs = dict((name, (decl, use)) for name, decl, use in targets(method, shifted))
        decl, use = targs[provider_name]
        origin = decl if origin_kind == "decl" else use
        other = "right.mt" if provider_name == "left.mt" else "left.mt"
        other_before = files[other]

        expected_decl_span = (
            (root / provider_name).as_uri(),
            decl[0], decl[1], decl[0], decl[1] + 5,
        )
        expected_refs = sorted([
            ((root / provider_name).as_uri(), decl[0], decl[1], decl[0], decl[1] + 5),
            ((root / "main.mt").as_uri(), use[0], use[1], use[0], use[1] + 5),
        ])
        expected_edits = sorted(
            ((uri, sl, sc, el, ec), "REWARD")
            for uri, sl, sc, el, ec in expected_refs
        )

        srv = rmc.Server(str(root))
        try:
            srv.send("initialize", dict(rootUri=root.as_uri(), capabilities={}, processId=None))
            srv.send("initialized", {}, False)
            for n, t in files.items():
                srv.send(
                    "textDocument/didOpen",
                    dict(textDocument=dict(
                        uri=(root / n).as_uri(), version=1,
                        languageId="milktea", text=t,
                    )),
                    False,
                )

            fn, line, char = (provider_name, origin[0], origin[1]) if origin_kind == "decl" else ("main.mt", origin[0], origin[1])
            params = dict(
                textDocument=dict(uri=(root / fn).as_uri()),
                position=dict(line=line, character=char),
            )
            responses = {}
            for key, method_name, extra in [
                ("definition", "definition", {}),
                ("hover", "hover", {}),
                ("prepareRename", "prepareRename", {}),
                ("references:with", "references", dict(context=dict(includeDeclaration=True))),
                ("references:without", "references", dict(context=dict(includeDeclaration=False))),
                ("rename", "rename", dict(newName="REWARD")),
            ]:
                responses[key] = srv.send("textDocument/" + method_name, dict(**params, **extra))

            tag = (
                f"{'method' if method else 'free'} reverse={reverse} shift={shifted} "
                f"provider={provider_name} origin={origin_kind} at {fn}:{line}:{char}"
            )

            def_spans = definition_spans(responses["definition"].get("result"))
            if def_spans != [expected_decl_span]:
                failures.append(f"{tag} definition {def_spans} != {[expected_decl_span]}")

            refs_with = responses["references:with"].get("result")
            refs_without = responses["references:without"].get("result")
            got_with = sorted(span(x["uri"], x["range"]) for x in (refs_with if isinstance(refs_with, list) else []))
            got_without = sorted(span(x["uri"], x["range"]) for x in (refs_without if isinstance(refs_without, list) else []))
            if got_with != expected_refs:
                failures.append(f"{tag} references+ {got_with} != {expected_refs}")
            if got_without != [s for s in expected_refs if s != expected_decl_span]:
                failures.append(f"{tag} references- {got_without}")

            prep = responses["prepareRename"].get("result")
            prep_span = (
                span(params["textDocument"]["uri"], prep["range"])
                if isinstance(prep, dict) and "range" in prep
                else None
            )
            if prep_span != ((root / fn).as_uri(), line, char, line, char + 5):
                failures.append(f"{tag} prepareRename {prep_span}")

            hover_sig = hover_signature(responses["hover"].get("result"))
            if hover_sig != "function BONUS() -> int":
                failures.append(f"{tag} hover {hover_sig!r}")

            rename = responses["rename"]
            if "error" in rename:
                failures.append(f"{tag} rename error {rename.get('error')}")
                return failures
            result = rename.get("result") or {}
            changes = result.get("changes", {})
            if "documentChanges" in result:
                failures.append(f"{tag} unexpected documentChanges")
            # Compare exact URIs/start/end coordinates and replacements before applying.
            got_edits = sorted(normalize_changes(changes))
            if got_edits != expected_edits:
                failures.append(f"{tag} edits {got_edits} != {expected_edits}")
            # no duplicate edits
            if len(got_edits) != len(set(got_edits)):
                failures.append(f"{tag} duplicate edits {got_edits}")
            # only the two expected documents touched
            touched = sorted(changes.keys())
            expected_touched = sorted([(root / provider_name).as_uri(), (root / "main.mt").as_uri()])
            if touched != expected_touched:
                failures.append(f"{tag} touched docs {touched} != {expected_touched}")

            # Apply and verify runtime + untouched other provider.
            after = b._apply_owner_changes(root, files, changes)
            if after != 8:
                failures.append(f"{tag} runtime {after!r} != 8")
            other_after = (root / other).read_text()
            if other_after != other_before:
                failures.append(f"{tag} untouched provider {other} was modified")
        finally:
            srv.close()
    return failures


def main():
    failures = []
    results = 0
    for method in (False, True):
        for reverse in (False, True):
            for shifted in (False, True):
                for provider_name in ("left.mt", "right.mt"):
                    for origin_kind in ("decl", "use"):
                        results += 1
                        failures.extend(
                            check_row(method, reverse, shifted, provider_name, origin_kind)
                        )
    if failures:
        for f in failures:
            print("FAIL", f)
        print(f"failed {len(failures)} checks across {results} rows")
        return 1
    print(f"ok {results} rows")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())