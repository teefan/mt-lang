import json, os, subprocess, sys, tempfile, select, shutil

exe = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else "./build/stage2/mtc")

def send(p, msg):
    b = json.dumps(msg).encode()
    p.stdin.write(b"Content-Length: " + str(len(b)).encode() + b"\r\n\r\n" + b)
    p.stdin.flush()

def read_msg(p, timeout_s=10):
    fd = p.stdout.fileno()
    headers = b""
    while b"\r\n\r\n" not in headers:
        r, _, _ = select.select([fd], [], [], timeout_s)
        if not r:
            return None
        ch = os.read(fd, 1)
        if not ch:
            return None
        headers += ch
    length = 0
    for line in headers.decode().split("\r\n"):
        if line.lower().startswith("content-length:"):
            length = int(line.split(":", 1)[1].strip())
    body = b""
    while len(body) < length:
        r, _, _ = select.select([fd], [], [], timeout_s)
        if not r:
            return None
        chunk = os.read(fd, length - len(body))
        if not chunk:
            return None
        body += chunk
    return json.loads(body.decode())

def make_client(root):
    p = subprocess.Popen([exe, "lsp", "--stdio"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    state = {"id": 300}
    def _respond(msg):
        mid = msg.get("id"); method = msg.get("method")
        if method == "workspace/configuration":
            params = msg.get("params", {}); items = params if isinstance(params, list) else params.get("items", [])
            send(p, {"jsonrpc": "2.0", "id": mid, "result": [None for _ in items]})
        elif method in ("client/registerCapability", "window/workDoneProgress/create"):
            send(p, {"jsonrpc": "2.0", "id": mid, "result": None})
        else:
            send(p, {"jsonrpc": "2.0", "id": mid, "result": None})
    def req(method, params, timeout_s=15):
        state["id"] += 1; rid = state["id"]
        send(p, {"jsonrpc": "2.0", "id": rid, "method": method, "params": params})
        while True:
            msg = read_msg(p, timeout_s)
            if msg is None: return None
            if "method" in msg and "id" in msg:
                _respond(msg); continue
            if msg.get("id") == rid: return msg
    def notif(method, params):
        send(p, {"jsonrpc": "2.0", "method": method, "params": params})
    return p, req, notif

def shutdown(p, req, notif):
    try:
        req("shutdown", {}); notif("exit", {})
    except Exception:
        pass
    try:
        p.wait(timeout=5)
    except Exception:
        try: p.kill()
        except Exception: pass

def expect(cond, label):
    if not cond:
        print("FAIL", label); sys.exit(1)

def uri_for(path):
    return "file://" + path

GOOD_TOOLS = "public function add(a: int) -> int:\n    return a + 1\n"
BAD_TOOLS = "public function add(a: int ->\n"
SCORE = (
    "import tools as t\n"
    "\n"
    "function main() -> int:\n"
    "    let total = t.add(1)\n"
    "    let text = f\"🍵 #{total}\"\n"
    "    return total\n"
)

def prepare_has_range(res):
    return res is not None and isinstance(res.get("result"), dict) and isinstance(res["result"].get("range"), dict)

def rename_has_edits(res):
    return res is not None and "error" not in res and isinstance(res.get("result"), dict) and len((res.get("result") or {}).get("changes", {})) > 0

def rename_refused(res):
    if res is None: return False
    if "error" in res: return True
    r = res.get("result")
    return r is None or (isinstance(r, dict) and len(r.get("changes", {})) == 0)

def utf16_col(s, byte_idx):
    col = 0
    for c in s[:byte_idx]:
        col += 2 if ord(c) > 0xFFFF else 1
    return col

def main():
    with tempfile.TemporaryDirectory() as td:
        root = os.path.realpath(td)
        src = os.path.join(root, "src"); os.makedirs(src)
        with open(os.path.join(root, "package.toml"), "w") as f:
            f.write('source_root="src"\nkind="library"\nname="scorelib"\nversion="0.1.0"\n')
        with open(os.path.join(src, "tools.mt"), "w") as f: f.write(GOOD_TOOLS)
        with open(os.path.join(src, "score.mt"), "w") as f: f.write(SCORE)
        score_before = open(os.path.join(src, "score.mt"), "rb").read()
        tools_before = open(os.path.join(src, "tools.mt"), "rb").read()
        p, req, notif = make_client(root)
        try:
            req("initialize", {"processId": None, "rootUri": uri_for(root), "capabilities": {}})
            notif("initialized", {})
            score_uri = uri_for(os.path.join(src, "score.mt"))
            tools_uri = uri_for(os.path.join(src, "tools.mt"))
            notif("textDocument/didOpen", {"textDocument": {"uri": tools_uri, "languageId": "milktea", "version": 1, "text": GOOD_TOOLS}})
            notif("textDocument/didOpen", {"textDocument": {"uri": score_uri, "languageId": "milktea", "version": 1, "text": SCORE}})

            decl = (3, 8)
            use = (5, 11)
            interp_line = "    let text = f\"🍵 #{total}\""
            interp = (4, utf16_col(interp_line, interp_line.find("total")))

            # good: prepare ranges and rename edits
            for name, (line, ch) in [("decl", decl), ("use", use), ("interp", interp)]:
                pr = req("textDocument/prepareRename", {"textDocument": {"uri": score_uri}, "position": {"line": line, "character": ch}})
                rn = req("textDocument/rename", {"textDocument": {"uri": score_uri}, "position": {"line": line, "character": ch}, "newName": "sum"})
                expect(prepare_has_range(pr), name + " good prepare range")
                expect(rename_has_edits(rn), name + " good rename edits")

            # bad dep
            notif("textDocument/didChange", {"textDocument": {"uri": tools_uri, "version": 2}, "contentChanges": [{"text": BAD_TOOLS}]})
            for name, (line, ch) in [("decl", decl), ("use", use), ("interp", interp)]:
                pr = req("textDocument/prepareRename", {"textDocument": {"uri": score_uri}, "position": {"line": line, "character": ch}})
                rn = req("textDocument/rename", {"textDocument": {"uri": score_uri}, "position": {"line": line, "character": ch}, "newName": "sum"})
                expect(pr is not None and pr.get("result") is None, name + " bad-dep prepare null")
                expect(rename_refused(rn), name + " bad-dep rename refused")
            expect(open(os.path.join(src, "score.mt"), "rb").read() == score_before, "score disk unchanged")
            expect(open(os.path.join(src, "tools.mt"), "rb").read() == tools_before, "tools disk unchanged")

            # repair
            notif("textDocument/didChange", {"textDocument": {"uri": tools_uri, "version": 3}, "contentChanges": [{"text": GOOD_TOOLS}]})
            for name, (line, ch) in [("decl", decl), ("use", use), ("interp", interp)]:
                pr = req("textDocument/prepareRename", {"textDocument": {"uri": score_uri}, "position": {"line": line, "character": ch}})
                rn = req("textDocument/rename", {"textDocument": {"uri": score_uri}, "position": {"line": line, "character": ch}, "newName": "sum"})
                expect(prepare_has_range(pr), name + " repaired prepare range")
                expect(rename_has_edits(rn), name + " repaired rename edits")
            print("RESULT PASS")
        finally:
            shutdown(p, req, notif)

if __name__ == "__main__":
    main()
