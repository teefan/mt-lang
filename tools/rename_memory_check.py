#!/usr/bin/env python3
"""Permanent rename memory/ownership regression test (M5.1.14).

Drives the real `mtc lsp --stdio` server and hammers textDocument/rename
previews that are never applied, sampling VmRSS from /proc.  The M5.1.13
speculative-analysis path leaked candidate source/AST/analysis allocations
outside any region: 1,000 unchanged previews grew RSS from ~15 MiB to ~53 MiB.
The request-owned candidate region (M5.1.14) bounds that lifetime.

Scenarios, each in a fresh server process:
  * success memory: unchanged const-document previews, N+1 edits every time,
    with definition + diagnostics interspersed;
  * refusal-after-candidate memory: MTC_TEST_INJECT_BAD_PLAN=1 forces the
    test seam below the early filters so every preview runs an isolated
    candidate analysis and then refuses (rename/incomplete, no edits);
  * definition control: textDocument/definition only (no candidate work);
  * larger document: n=120 uses, longer replacement name.

Asserts RSS growth between request 100 and the final sample stays under a
measured platform limit.  Exits non-zero on any edit-count, refusal or RSS
failure.  Linux-only (VmRSS); skips cleanly elsewhere.

Usage: python3 tools/rename_memory_check.py /absolute/path/to/mtc [count]
"""
import sys, os, json, time, signal, tempfile, subprocess, statistics
from pathlib import Path

if not sys.platform.startswith("linux"):
    print("rename_memory_check: skipped (Linux VmRSS only)")
    sys.exit(0)

EXE = Path(sys.argv[1]).resolve()
COUNT = int(sys.argv[2]) if len(sys.argv) > 2 else 1000
# Debug-build control: pre-fix growth was ~35,000 KiB over 1000 requests;
# post-fix growth is ~0-200 KiB.  12 MiB headroom catches the regression
# without flaking on allocator/page noise.
MAX_GROWTH_KIB = 12000
SESSIONS = 3


class Server:
    def __init__(self, td, env_extra=None):
        self.td = td
        env = os.environ.copy()
        if env_extra:
            env.update(env_extra)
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


def open_const_doc(n, td, new_name="REWARD"):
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


def check_success_session(n, count, label, new_name="REWARD", intersperse=False):
    with tempfile.TemporaryDirectory() as td:
        f, src = open_const_doc(n, td, new_name)
        srv = Server(td)
        try:
            doc = initialize(srv, f, src)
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
                assert "error" not in r, (label, j, r.get("error"))
                changes = r["result"]["changes"][f.as_uri()]
                assert len(changes) == n + 1, (label, j, len(changes), n + 1)
                if intersperse and j == 50:
                    d = srv.send("textDocument/definition", dict(
                        textDocument=doc,
                        position=dict(line=4, character=14)))
                    assert d.get("result"), d
                    diag = srv.send("textDocument/diagnostic", dict(
                        textDocument=doc))
                    assert diag is not None
                    r2 = srv.send("textDocument/rename", dict(
                        textDocument=doc,
                        position=dict(line=0, character=6),
                        newName=new_name))
                    assert "error" not in r2, r2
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


def check_refusal_memory(count):
    with tempfile.TemporaryDirectory() as td:
        f, src = open_const_doc(12, td)
        srv = Server(td, env_extra={"MTC_TEST_INJECT_BAD_PLAN": "1"})
        try:
            doc = initialize(srv, f, src)
            samples = {}
            for j in range(1, count + 1):
                r = srv.send("textDocument/rename", dict(
                    textDocument=doc,
                    position=dict(line=0, character=6),
                    newName="REWARD"))
                # Injected malformed plan -> candidate analysis runs, refuses.
                assert r.get("error") or r.get("result") is None, (j, r)
                if j in (100, 300, count):
                    samples[j] = srv.rss_kib()
            growth = samples[count] - samples[100]
            print(f"refusal-after-candidate: count={count} "
                  f"rss100={samples[100]} rss{count}={samples[count]} "
                  f"growth={growth} KiB")
            assert growth < MAX_GROWTH_KIB, (
                f"refusal: RSS grew {growth} KiB (limit {MAX_GROWTH_KIB})")
        finally:
            srv.close()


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
    signal.alarm(600)
    print(f"exe={EXE} count={COUNT} sessions={SESSIONS} "
          f"max_growth={MAX_GROWTH_KIB} KiB")
    for s in range(1, SESSIONS + 1):
        check_success_session(12, COUNT, f"success-s{s}", intersperse=True)
    check_refusal_memory(min(COUNT, 300))
    check_definition_control(min(COUNT, 300))
    # Realistic larger document, longer replacement, fewer requests.
    check_success_session(120, 300, "large-long-name", new_name="REWARDED_CONSTANT")
    print("rename_memory_check: PASS")


if __name__ == "__main__":
    main()
