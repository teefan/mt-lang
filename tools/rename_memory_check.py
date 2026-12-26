#!/usr/bin/env python3
"""Permanent rename memory/ownership regression test (M5.1.14, hardened M5.1.15).

Drives the real `mtc lsp --stdio` server and hammers textDocument/rename
previews that are never applied, sampling VmRSS from /proc.  The M5.1.13
speculative-analysis path leaked candidate source/AST/analysis allocations
outside any region: 1,000 unchanged previews grew RSS from ~15 MiB to ~53 MiB.
The request-owned candidate region (M5.1.14) bounds that lifetime.

Scenarios, each in a fresh server process:
  * success memory: unchanged const-document previews, N+1 edits every time,
    with definition + diagnostics interspersed; every response is asserted to
    carry the exact BONUS->newName ranges and newText, and no error;
  * shorter replacement: BONUS -> X (negative prefix deltas), exact edits;
  * early-refusal (collision) memory: a local renamed onto an in-scope binding
    is refused by the validated engine with rename/incomplete, no result and
    zero edits, for the full request count.  This is seam-free: it uses a normal
    source-level collision, not the removed MTC_TEST_INJECT_BAD_PLAN env var.
    The injected candidate-analysis refusal + live cache isolation is covered
    in-process by tools/rename_cache_isolation.mt via the explicit
    handle_rename_test_inject_bad_plan entry point;
  * definition control: textDocument/definition only (no candidate work);
  * larger document: n=120 uses, longer replacement name.

The RSS ceiling is tight (2 MiB) and the refusal window runs the full count, so
the pre-fix leak rate (~38.5 KiB/req, ~34 MiB over 900 requests on the success
path that enters the same candidate region) cannot pass silently.

Linux-only (VmRSS); skips cleanly elsewhere.

Usage: python3 tools/rename_memory_check.py /absolute/path/to/mtc [count]
"""
import sys, os, json, time, signal, tempfile, subprocess, statistics
import threading
from pathlib import Path

if not sys.platform.startswith("linux"):
    print("rename_memory_check: skipped (Linux VmRSS only)")
    sys.exit(0)

EXE = Path(sys.argv[1]).resolve()
COUNT = int(sys.argv[2]) if len(sys.argv) > 2 else 1000
# Post-fix measured growth is ~12-44 KiB over 1000 requests.  A 2 MiB ceiling
# is tight enough that the pre-fix ~38.5 KiB/req candidate-region leak would
# fail loudly even on a partial window, while tolerating allocator/page noise.
MAX_GROWTH_KIB = 2048
SESSIONS = 3

ORIGINAL_NAME = "BONUS"

# A local `x` renamed to `bonus` collides with the in-scope parameter `bonus`.
# The validated engine refuses this before any identity/candidate work; the
# LSP handler surfaces it as a rename/incomplete error with no WorkspaceEdit.
COLLISION_SRC = (
    "function f(bonus: int) -> int:\n"
    "    let x = 1\n"
    "    return bonus + x\n"
)
# Cursor is the `x` in `    let x = 1` (line 1, 0-based; char 8 = the identifier).
COLLISION_POS = dict(line=1, character=8)


class Server:
    def __init__(self, td):
        self.td = td
        env = os.environ.copy()
        self.p = subprocess.Popen(
            [str(EXE), "lsp", "--stdio"], cwd=td,
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, env=env)
        self._id = 0

    def send(self, method, params, want_reply=True):
        self._id += 1
        i = self._id
        msg = dict(jsonrpc="2.0", method=method, params=params)
        if want_reply:
            msg["id"] = i
        b = json.dumps(msg).encode()
        self.p.stdin.write(b"Content-Length: %d\r\n\r\n" % len(b) + b)
        self.p.stdin.flush()
        if not want_reply:
            return None
        while True:
            headers = {}
            while True:
                line = self.p.stdout.readline()
                assert line, "server closed stdout"
                if not line.strip():
                    break
                k, v = line.decode().split(":", 1)
                headers[k.lower()] = v.strip()
            n = int(headers["content-length"])
            r = json.loads(self.p.stdout.read(n))
            if r.get("id") == i:
                return r

    def rss_kib(self):
        for line in Path(f"/proc/{self.p.pid}/status").read_text().splitlines():
            if line.startswith("VmRSS:"):
                return int(line.split()[1])
        raise AssertionError("VmRSS not found")

    def close(self):
        try:
            self.send("shutdown", None)
            self.send("exit", None, want_reply=False)
            self.p.stdin.close()
            self.p.wait(timeout=10)
        except Exception:
            self.p.kill()


def open_const_doc(n, td):
    f = Path(td) / "main.mt"
    src = ("const BONUS: int = 3\n\nfunction main() -> int:\n"
           "    var total: int = 0\n" + "    total += BONUS\n" * n +
           "    return total\n")
    f.write_text(src)
    return f, src


def initialize(srv, f, src):
    srv.send("initialize", dict(processId=None, rootUri=f.parent.as_uri(),
                               capabilities={}), 1)
    srv.send("initialized", {}, want_reply=False)
    doc = {"uri": f.as_uri()}
    srv.send("textDocument/didOpen", dict(textDocument=dict(
        **doc, languageId="milktea", version=1, text=src)), want_reply=False)
    return doc


def expected_name_ranges(src, name=ORIGINAL_NAME):
    """Exact (line, start_char, end_char) of every whole-word `name` occurrence."""
    out = []
    for li, line in enumerate(src.splitlines()):
        start = 0
        while True:
            idx = line.find(name, start)
            if idx < 0:
                break
            before = line[idx - 1] if idx > 0 else ""
            after_idx = idx + len(name)
            after = line[after_idx] if after_idx < len(line) else ""
            if not (before.isalnum() or before == "_") and not (
                after.isalnum() or after == "_"
            ):
                out.append((li, idx, idx + len(name)))
            start = idx + 1
    return sorted(out)


def assert_exact_edits(r, uri, expected_ranges, new_name, n_edits, label, j):
    assert "error" not in r, (label, j, r.get("error"))
    result = r.get("result")
    assert result is not None, (label, j, "missing result", r)
    all_changes = result.get("changes")
    assert isinstance(all_changes, dict), (label, j, "missing WorkspaceEdit changes", result)
    assert set(all_changes.keys()) == {uri}, (
        label, j, "unexpected edited document set", sorted(all_changes.keys()),
        "expected only", uri)
    changes = all_changes[uri]
    assert len(changes) == n_edits, (label, j, len(changes), n_edits)
    actual = []
    for e in changes:
        rng = e["range"]
        start = rng["start"]
        end = rng["end"]
        for point in (start, end):
            assert isinstance(point, dict) and "line" in point and "character" in point, (
                label, j, "edit range missing start/end endpoint", e)
        assert start["line"] == end["line"], (label, j, "multiline edit", e)
        assert e["newText"] == new_name, (label, j, "newText", e)
        actual.append((start["line"], start["character"], end["character"]))
    assert sorted(actual) == expected_ranges, (
        label, j, "ranges mismatch", sorted(actual), expected_ranges)


def pull_diagnostic_report(srv, doc, label, j):
    """Validate a textDocument/diagnostic full report and return its items.

    Fail closed: an RPC error, missing/malformed result, or absent items array
    is a failure rather than a silently skipped assertion.  The old helper read
    result.diagnostics while the pull-diagnostics server emits result.items and
    tolerated a missing result, so a real severity-1 report was accepted.
    """
    diag = srv.send("textDocument/diagnostic", dict(textDocument=doc))
    assert isinstance(diag, dict), (label, j, "no diagnostic response", diag)
    assert "error" not in diag, (label, j, "diagnostic request failed", diag.get("error"))
    result = diag.get("result")
    assert isinstance(result, dict), (label, j, "missing diagnostic result", diag)
    assert result.get("kind") == "full", (
        label, j, "expected a full pull-diagnostics report (result.kind=full)", result)
    items = result.get("items")
    assert isinstance(items, list), (
        label, j, "expected a full pull-diagnostics report with an items array", result)
    for it in items:
        rng = it.get("range") or {}
        start = rng.get("start") or {}
        end = rng.get("end") or {}
        assert all(k in start for k in ("line", "character")) and all(
            k in end for k in ("line", "character")), (
            label, j, "diagnostic range missing both endpoints", it)
    return items


def _error_ranges(items):
    return {
        (d["range"]["start"]["line"], d["range"]["start"]["character"],
         d["range"]["end"]["line"], d["range"]["end"]["character"], d.get("message"))
        for d in items if d.get("severity") == 1
    }


def assert_no_error_diagnostics(srv, doc, label, j, before=None):
    items = pull_diagnostic_report(srv, doc, label, j)
    if before is not None:
        new_errors = _error_ranges(items) - _error_ranges(before)
        assert not new_errors, (
            label, j, "new error diagnostics after preview", sorted(new_errors))
    errors = [d for d in items if d.get("severity") == 1]
    assert not errors, (label, j, "error diagnostics", errors)
    return items


def check_success_session(n, count, label, new_name="REWARD", intersperse=False):
    with tempfile.TemporaryDirectory() as td:
        f, src = open_const_doc(n, td)
        expected = expected_name_ranges(src)
        assert len(expected) == n + 1, (label, len(expected), n + 1)
        srv = Server(td)
        try:
            doc = initialize(srv, f, src)
            baseline_diags = pull_diagnostic_report(srv, doc, label, 0) if intersperse else None
            positions = [100, 300, count]
            samples = {}
            times = []
            for j in range(1, count + 1):
                t = time.monotonic()
                r = srv.send("textDocument/rename", dict(
                    textDocument=doc,
                    position=dict(line=0, character=6),
                    newName=new_name))
                times.append((time.monotonic() - t) * 1000)
                assert_exact_edits(
                    r, f.as_uri(), expected, new_name, n + 1, label, j)
                if intersperse and j == 50:
                    d = srv.send("textDocument/definition", dict(
                        textDocument=doc,
                        position=dict(line=4, character=14)))
                    assert d.get("result"), d
                    assert_no_error_diagnostics(
                        srv, doc, label, j, before=baseline_diags)
                    r2 = srv.send("textDocument/rename", dict(
                        textDocument=doc,
                        position=dict(line=0, character=6),
                        newName=new_name))
                    assert_exact_edits(
                        r2, f.as_uri(), expected, new_name, n + 1, label, j)
                if j in positions:
                    samples[j] = srv.rss_kib()
            growth = samples[count] - samples[100]
            med = statistics.median(times)
            print(f"{label}: n={n} count={count} rss100={samples[100]} "
                  f"rss300={samples.get(300)} rss{count}={samples[count]} "
                  f"growth={growth} KiB median={med:.2f} ms")
            assert growth < MAX_GROWTH_KIB, (
                f"{label}: RSS grew {growth} KiB from 100 to {count} "
                f"(limit {MAX_GROWTH_KIB})")
            return samples
        finally:
            srv.close()


def check_collision_refusal_memory(count):
    """Seam-free early engine refusal: local x -> bonus collides with a param."""
    with tempfile.TemporaryDirectory() as td:
        f = Path(td) / "main.mt"
        f.write_text(COLLISION_SRC)
        srv = Server(td)
        try:
            doc = initialize(srv, f, COLLISION_SRC)
            samples = {}
            for j in range(1, count + 1):
                r = srv.send("textDocument/rename", dict(
                    textDocument=doc,
                    position=COLLISION_POS,
                    newName="bonus"))
                assert "error" in r, (j, "expected refusal error", r)
                message = r["error"].get("message", "")
                assert "rename/incomplete" in message, (j, message)
                assert "result" not in r, (j, "refusal must carry no result", r)
                if j in (100, 300, count):
                    samples[j] = srv.rss_kib()
            growth = samples[count] - samples[100]
            print(f"early-refusal-collision: count={count} "
                  f"rss100={samples[100]} rss300={samples.get(300)} "
                  f"rss{count}={samples[count]} growth={growth} KiB")
            assert growth < MAX_GROWTH_KIB, (
                f"collision refusal: RSS grew {growth} KiB (limit {MAX_GROWTH_KIB})")
        finally:
            srv.close()


def parse_lsp_frames(data):
    """Parse Content-Length framed JSON-RPC messages from a raw byte stream.

    The in-process refusal probe writes the same stdio framing as the live
    server (Content-Length headers, CRLF).  Returns one parsed object per
    frame; a malformed/truncated frame is returned as a {"_parse_error": ...}
    marker so callers fail closed instead of silently under-counting.
    """
    frames = []
    i = 0
    lower = data.lower()
    while True:
        j = lower.find(b"content-length:", i)
        if j < 0:
            break
        header_end = data.find(b"\r\n\r\n", j)
        sep = 4
        if header_end < 0:
            header_end = data.find(b"\n\n", j)
            sep = 2
        if header_end < 0:
            break
        length = None
        for raw in data[j:header_end].split(b"\n"):
            line = raw.strip().lower()
            if line.startswith(b"content-length:"):
                digits = line.split(b":", 1)[1].strip()
                try:
                    length = int(digits)
                except ValueError:
                    length = None
        if length is None:
            i = header_end + sep
            continue
        start = header_end + sep
        payload = data[start:start + length]
        if len(payload) < length:
            frames.append({"_parse_error": "truncated frame"})
            break
        try:
            frames.append(json.loads(payload.decode("utf-8")))
        except (ValueError, UnicodeDecodeError):
            frames.append({"_parse_error": payload[:120].decode("utf-8", "replace")})
        i = start + length
    return frames


def check_refusal_after_candidate_rss(exe):
    """In-process AFTER-candidate refusal loop (explicit inject entry point).

    The early-collision loop refuses before candidate verification.  This
    drives handle_rename_test_inject_bad_plan 1000 times: each request threads
    a malformed edit span below the early filters, enters
    candidate_binding_preserved's request-owned region, runs an isolated
    speculative analysis, refuses post-candidate (rename/incomplete, zero
    edits), and tears the region down via its deferred end/release_all.  The
    env injection seam is gone (MTC_TEST_INJECT_BAD_PLAN is ignored in
    production), so the trigger is the in-process --single-file probe; this
    function builds it, drains its error frames, samples the child VmRSS, and
    asserts bounded growth plus preserved live workspace (the probe's own exit
    code encodes cache/source/binding/diagnostic preservation).
    """
    root = Path(__file__).resolve().parent.parent
    tool = root / "tools" / "rename_refusal_rss.mt"
    with tempfile.TemporaryDirectory() as td:
        bin_path = Path(td) / "rename_refusal_rss"
        build = [str(exe), "build", str(tool), "-I", ".", "-I", "projects/mtc/src",
                 "--single-file", "--no-cache", "-o", str(bin_path)]
        b = subprocess.run(build, cwd=root, capture_output=True, text=True, timeout=500)
        if b.returncode != 0:
            sys.stderr.write(b.stdout[-2000:] + "\n" + b.stderr[-3000:])
            raise AssertionError("failed to build rename_refusal_rss.mt")

        def cap_virtual_memory():
            # mtc-built C binary: cap address space (~20 GiB) against runaway,
            # matching the project sandbox convention.  Imported here so the
            # module-level non-Linux skip above never needs `resource`.
            try:
                import resource
                limit = 20 * 1024 * 1024 * 1024
                resource.setrlimit(resource.RLIMIT_AS, (limit, limit))
            except (ValueError, OSError, ImportError):
                pass

        proc = subprocess.Popen(
            [str(bin_path)], cwd=root, stdout=subprocess.PIPE,
            stderr=subprocess.PIPE, preexec_fn=cap_virtual_memory)
        out_chunks, err_chunks = [], []

        def drain(stream, chunks):
            while True:
                data = stream.read(4096)
                if not data:
                    break
                chunks.append(data)

        t_out = threading.Thread(target=drain, args=(proc.stdout, out_chunks), daemon=True)
        t_err = threading.Thread(target=drain, args=(proc.stderr, err_chunks), daemon=True)
        t_out.start()
        t_err.start()

        samples = []
        poll_deadline = time.monotonic() + 180.0
        while proc.poll() is None:
            if time.monotonic() > poll_deadline:
                proc.kill()
                proc.wait()
                raise AssertionError(
                    "refusal-after-candidate probe exceeded 180s poll deadline (possible hang)")
            try:
                for line in Path(f"/proc/{proc.pid}/status").read_text().splitlines():
                    if line.startswith("VmRSS:"):
                        samples.append(int(line.split()[1]))
                        break
            except (FileNotFoundError, ProcessLookupError, PermissionError):
                break
            time.sleep(0.05)
        try:
            proc.wait(timeout=180)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait()
            raise AssertionError("refusal-after-candidate probe timed out (possible hang)")
        t_out.join(timeout=5)
        t_err.join(timeout=5)
        out = b"".join(out_chunks)
        err = b"".join(err_chunks)
        rc = proc.returncode

    assert rc == 0, (
        f"refusal-rss probe exit {rc}; stderr tail: "
        f"{err.decode('utf-8', 'replace')[-800:]}")
    frames = parse_lsp_frames(out)
    assert len(frames) == 1000, (
        f"expected 1000 post-candidate refusal frames, got {len(frames)} "
        f"(markers={out.count(b'rename/incomplete')}, bytes={len(out)})")
    assert out.count(b"rename/incomplete") == len(frames), (
        "every refusal marker must belong to exactly one parsed frame")
    for fr in frames:
        assert isinstance(fr, dict) and "_parse_error" not in fr, ("malformed refusal frame", fr)
        fr_err = fr.get("error")
        assert isinstance(fr_err, dict) and "rename/incomplete" in fr_err.get("message", ""), (
            "frame is not a rename/incomplete post-candidate refusal", fr)
        assert "result" not in fr, (
            "post-candidate refusal must be an error frame with no result key "
            "(no changes, edits, documentChanges, {} or null result)", fr)
    if len(samples) >= 6:
        early = sorted(samples[2:5])[1]
        late = max(samples[-3:])
    elif len(samples) >= 2:
        early, late = samples[0], samples[-1]
    else:
        raise AssertionError(
            f"refusal-after-candidate: inconclusive, only {len(samples)} RSS "
            "samples; need >=2 to bound growth (refusing to report 0 KiB growth)")
    growth = late - early
    print(f"refusal-after-candidate: count=1000 rss_early={early} "
          f"rss_late={late} growth={growth} KiB frames={len(frames)}")
    assert growth < MAX_GROWTH_KIB, (
        f"after-candidate refusal RSS grew {growth} KiB (limit {MAX_GROWTH_KIB})")


def check_definition_control(count):
    with tempfile.TemporaryDirectory() as td:
        f, src = open_const_doc(12, td)
        srv = Server(td)
        try:
            doc = initialize(srv, f, src)
            samples = {}
            for j in range(1, count + 1):
                r = srv.send("textDocument/definition", dict(
                    textDocument=doc,
                    position=dict(line=4, character=14)))
                assert r.get("result"), r
                if j in (100, 300, count):
                    samples[j] = srv.rss_kib()
            growth = samples[count] - samples[100]
            print(f"definition-control: count={count} "
                  f"rss100={samples[100]} rss{count}={samples[count]} "
                  f"growth={growth} KiB")
            assert growth < MAX_GROWTH_KIB
        finally:
            srv.close()


def main():
    signal.alarm(900)
    print(f"exe={EXE} count={COUNT} sessions={SESSIONS} "
          f"max_growth={MAX_GROWTH_KIB} KiB")
    for s in range(1, SESSIONS + 1):
        check_success_session(12, COUNT, f"success-s{s}", intersperse=True)
    # Shorter replacement exercises negative prefix deltas and exact newText.
    check_success_session(12, 300, "success-shorter-X", new_name="X")
    # Full-count seam-free early refusal (collision), no env injection.
    check_collision_refusal_memory(COUNT)
    # After-candidate refusal loop: explicit in-process inject entry point,
    # 1000 post-candidate refusals with region teardown + RSS bound.  Both
    # refusal loops are intentionally kept (early local-collision AND
    # post-candidate speculative-verification refusal).
    check_refusal_after_candidate_rss(EXE)
    check_definition_control(min(COUNT, 300))
    # Realistic larger document, longer replacement, fewer requests.
    check_success_session(120, 300, "large-long-name", new_name="REWARDED_CONSTANT")
    print("rename_memory_check: PASS")


if __name__ == "__main__":
    main()
