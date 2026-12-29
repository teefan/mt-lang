"""Exact WorkspaceEdit control checks shared across swap suites."""

def strict_changes(frame, expected_edits, label):
    if "error" in frame:
        raise AssertionError(f"{label}: unexpected error: {frame}")
    if "result" not in frame:
        raise AssertionError(f"{label}: missing result: {frame}")
    result = frame["result"]
    if not isinstance(result, dict):
        raise AssertionError(f"{label}: result not object: {frame}")
    if set(result.keys()) != {"changes"}:
        raise AssertionError(f"{label}: extra/missing result keys: {sorted(result.keys())}")
    changes = result["changes"]
    if not isinstance(changes, dict):
        raise AssertionError(f"{label}: changes not object")
    if set(changes) != {e[0] for e in expected_edits}:
        raise AssertionError(f"{label}: wrong URI set")
    actual = []
    seen = set()
    for uri, edits in changes.items():
        if not isinstance(uri, str) or not uri.startswith("file://"):
            raise AssertionError(f"{label}: bad uri key: {uri!r}")
        if not isinstance(edits, list):
            raise AssertionError(f"{label}: edits not list for {uri}")
        for e in edits:
            if not isinstance(e, dict) or set(e.keys()) != {"range", "newText"}:
                raise AssertionError(f"{label}: bad edit shape: {e}")
            rg = e["range"]
            if not isinstance(rg, dict) or set(rg.keys()) != {"start", "end"}:
                raise AssertionError(f"{label}: bad range shape: {rg}")
            st = rg["start"]; en = rg["end"]
            for p, name in ((st, "start"), (en, "end")):
                if not isinstance(p, dict) or set(p.keys()) != {"line", "character"}:
                    raise AssertionError(f"{label}: bad {name}: {p}")
                if type(p["line"]) is not int or type(p["character"]) is not int:
                    raise AssertionError(f"{label}: non-int position: {p}")
            if not isinstance(e["newText"], str):
                raise AssertionError(f"{label}: bad newText: {e}")
            item = (uri, st["line"], st["character"], en["line"], en["character"], e["newText"])
            if item in seen:
                raise AssertionError(f"{label}: duplicate edit: {item}")
            seen.add(item)
            actual.append(item)
    expected_norm = sorted(expected_edits)
    if sorted(actual) != expected_norm:
        raise AssertionError(f"{label}: edits mismatch\nexpected={expected_norm}\nactual={sorted(actual)}")
    return changes
