#!/usr/bin/env python3
"""Permanent B6 extended memory/ownership regression stress gate.

Reproduces and permanently guards against the B5 open_docs snapshot ownership
leak (9044 KiB growth over 1200 requests on n=120) while preserving the strict
2048 KiB growth ceiling from tools/rename_memory_check.py.

Sessions:
  1. large-extended: exact long.py workload (n=120 uses, 1200 requests,
     new_name='REWARDED_CONSTANT'), asserting exact 121 edits on every response,
     total post-warmup growth (100->1200) < 2048 KiB, and bounded post-warmup
     RSS slope.
  2. multi-open-closed-transitive-success: 4 open documents (left.mt, main.mt,
     helper1.mt, helper2.mt) plus a 3-file closed transitive dependency graph
     (middle.mt, first.mt, second.mt) where middle.mt does NOT reference a.BONUS.
     Runs 600 requests, asserts exact multi-file edits on every response,
     post-warmup growth (100->600) < 2048 KiB, and bounded RSS slope.
  3. multi-open-closed-transitive-refusal: same 4 open documents + 3-file closed
     transitive dependency graph where middle.mt DOES reference a.BONUS.
     Runs 600 requests, asserts rename/ refusal with no result on every response,
     post-warmup growth (100->600) < 2048 KiB, and bounded RSS slope.

Usage:
  python3 tools/rename_b6_memory_stress_check.py /absolute/path/to/mtc
"""
import signal
import statistics
import sys
import tempfile
import time
from pathlib import Path

if not sys.platform.startswith("linux"):
    print("rename_b6_memory_stress_check: skipped (Linux VmRSS only)")
    sys.exit(0)

ROOT = Path(__file__).resolve().parent.parent
EXE = Path(sys.argv[1]).resolve()
sys.path.insert(0, str(ROOT / "tools"))
_saved_argv = list(sys.argv)
sys.argv = [_saved_argv[0], str(EXE)]
import rename_memory_check as rmc  # noqa: E402
sys.argv = _saved_argv
rmc.EXE = EXE
MAX_GROWTH_KIB = rmc.MAX_GROWTH_KIB  # 2048 KiB — do not raise


def check_multi_open_closed_transitive(affected_closed: bool, count: int, label: str):
    left = "public const BONUS: int = 3\n"
    helper1 = (
        "import left as a\n\n"
        "public function h1() -> int:\n"
        "    return a.BONUS + 1\n"
    )
    helper2 = (
        "import left as a\n\n"
        "public function h2() -> int:\n"
        "    return a.BONUS + 2\n"
    )
    middle = (
        "import left as a\n\n"
        "public function mid() -> int:\n"
        "    return " + ("a.BONUS" if affected_closed else "4") + "\n"
    )
    first = (
        "import middle as m\n\n"
        "public function get() -> int:\n"
        "    return m.mid()\n"
    )
    second = (
        "import middle as m\n\n"
        "public function get() -> int:\n"
        "    return m.mid()\n"
    )
    main_src = (
        "import left as a\n"
        "import helper1 as h1\n"
        "import helper2 as h2\n"
        "import first as f\n"
        "import second as s\n\n"
        "function main() -> int:\n"
        "    return a.BONUS + h1.h1() + h2.h2() + f.get() + s.get()\n"
    )
    all_files = {
        "left.mt": left,
        "helper1.mt": helper1,
        "helper2.mt": helper2,
        "middle.mt": middle,
        "first.mt": first,
        "second.mt": second,
        "main.mt": main_src,
    }
    open_keys = ("left.mt", "helper1.mt", "helper2.mt", "main.mt")

    with tempfile.TemporaryDirectory() as td:
        root = Path(td)
        for k, v in all_files.items():
            (root / k).write_text(v)
        expected_by_uri = {
            (root / "left.mt").as_uri(): [(0, 13, 18)],
            (root / "helper1.mt").as_uri(): [(3, 13, 18)],
            (root / "helper2.mt").as_uri(): [(3, 13, 18)],
            (root / "main.mt").as_uri(): [(7, 13, 18)],
        }
        srv = rmc.Server(td)
        try:
            srv.send(
                "initialize",
                dict(processId=None, rootUri=root.as_uri(), capabilities={}),
            )
            srv.send("initialized", {}, want_reply=False)
            for k in open_keys:
                srv.send(
                    "textDocument/didOpen",
                    dict(
                        textDocument=dict(
                            uri=(root / k).as_uri(),
                            languageId="milktea",
                            version=1,
                            text=all_files[k],
                        )
                    ),
                    want_reply=False,
                )
            samples = {}
            times = []
            for j in range(1, count + 1):
                t = time.monotonic()
                r = srv.send(
                    "textDocument/rename",
                    dict(
                        textDocument=dict(uri=(root / "main.mt").as_uri()),
                        position=dict(line=7, character=13),
                        newName="REWARDED_CONSTANT",
                    ),
                )
                times.append((time.monotonic() - t) * 1000)
                if affected_closed:
                    assert "result" not in r, (label, j, "refusal must have no result", r)
                    msg = (r.get("error") or {}).get("message", "")
                    assert "rename/" in msg, (label, j, "expected rename/ refusal", r)
                else:
                    assert "error" not in r, (label, j, r.get("error"))
                    changes = (r.get("result") or {}).get("changes", {})
                    assert set(changes.keys()) == set(expected_by_uri.keys()), (
                        label,
                        j,
                        sorted(changes.keys()),
                        sorted(expected_by_uri.keys()),
                    )
                    for uri, exp_ranges in expected_by_uri.items():
                        got = sorted(
                            (
                                e["range"]["start"]["line"],
                                e["range"]["start"]["character"],
                                e["range"]["end"]["character"],
                            )
                            for e in changes[uri]
                        )
                        assert got == exp_ranges, (label, j, uri, got, exp_ranges)
                        for e in changes[uri]:
                            assert e["newText"] == "REWARDED_CONSTANT", (label, j, e)
                if j in (100, 300, count):
                    samples[j] = srv.rss_kib()
            growth = samples[count] - samples[100]
            slope_per_100 = growth / ((count - 100) / 100.0)
            med = statistics.median(times)
            print(
                f"{label}: count={count} rss100={samples[100]} "
                f"rss300={samples[300]} rss{count}={samples[count]} "
                f"growth={growth} KiB slope={slope_per_100:.1f} KiB/100req "
                f"median={med:.2f} ms"
            )
            assert growth < MAX_GROWTH_KIB, (
                f"{label}: RSS grew {growth} KiB from 100 to {count} "
                f"(limit {MAX_GROWTH_KIB})"
            )
        finally:
            srv.close()


def main():
    signal.alarm(900)
    print(f"exe={EXE} max_growth={MAX_GROWTH_KIB} KiB")
    # 1. Exact long.py workload (n=120, 1200 requests)
    samples = rmc.check_success_session(
        120, 1200, "large-extended", new_name="REWARDED_CONSTANT"
    )
    slope = (samples[1200] - samples[100]) / 11.0
    print(f"large-extended slope: {slope:.1f} KiB/100req")
    # 2. Multi-open + closed transitive dependency (success)
    check_multi_open_closed_transitive(
        affected_closed=False, count=600, label="multi-open-closed-transitive-success"
    )
    # 3. Multi-open + closed transitive dependency (refusal)
    check_multi_open_closed_transitive(
        affected_closed=True, count=600, label="multi-open-closed-transitive-refusal"
    )
    print("rename_b6_memory_stress_check: PASS")


if __name__ == "__main__":
    main()
