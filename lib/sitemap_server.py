#!/usr/bin/env python3
"""ATL4SAPP — servidor local do mapa do site (opcional, `atl4sapp sitemap --serve`).

Só escuta em 127.0.0.1; serve apenas 3 arquivos fixos; POST /api/edits grava sitemap-edits.tsv
(validado, atômico, com backup) e dispara a reconstrução do mapa. Autenticação por cookie + token.
Uso interno: python3 -I sitemap_server.py --dir DIR --token T -- <comando de rebuild...>
"""
import argparse, hmac, os, re, secrets, subprocess, sys, tempfile, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit, parse_qs

FILES = {"/": "index.html", "/index.html": "index.html", "/sitemap-data.js": "sitemap-data.js", "/sitemap-edits.tsv": "sitemap-edits.tsv"}
TYPES = {".html": "text/html; charset=utf-8", ".js": "application/javascript; charset=utf-8", ".tsv": "text/tab-separated-values; charset=utf-8"}
MAXBODY = 1_000_000
URL_RE = re.compile(r"^https?://[^\s\x00-\x1f]+$")


def valid_edits(text):
    n = 0
    for line in text.split("\n"):
        line = line.rstrip("\r")
        if not line or line.startswith("#"):
            continue
        f = line.split("\t")
        if f[0] not in ("ADD", "DEL", "TREE", "NOTE") or len(f) < 2 or not URL_RE.match(f[1]) or len(f) > 3:
            return False, "linha inválida: " + line[:80]
        n += 1
        if n > 20000:
            return False, "linhas demais"
    return True, ""


def make(args):
    d = os.path.realpath(args.dir)
    state = {"timer": None}
    lock = threading.Lock()

    run_lock = threading.Lock()

    def run(extra=()):
        with run_lock:   # uma execução por vez (rebuild e validação não se sobrepõem)
            try:
                return subprocess.run(list(args.cmd) + list(extra), stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=900).returncode == 0
            except Exception:
                return False

    def rebuild():
        run()

    def schedule():
        with lock:
            if state["timer"]:
                state["timer"].cancel()
            state["timer"] = threading.Timer(1.5, rebuild)
            state["timer"].start()

    class H(BaseHTTPRequestHandler):
        server_version = "atl4s-sitemap"
        protocol_version = "HTTP/1.0"

        def log_message(self, *a):
            pass

        def _hdr(self, code, ctype, length, extra=()):
            self.send_response(code)
            self.send_header("Content-Type", ctype)
            self.send_header("Content-Length", str(length))
            self.send_header("Cache-Control", "no-store")
            self.send_header("X-Content-Type-Options", "nosniff")
            self.send_header("Referrer-Policy", "no-referrer")
            self.send_header("Cross-Origin-Resource-Policy", "same-origin")
            for k, v in extra:
                self.send_header(k, v)
            self.end_headers()

        def _send(self, code, body, ctype="text/plain; charset=utf-8", extra=()):
            if isinstance(body, str):
                body = body.encode()
            self._hdr(code, ctype, len(body), extra)
            self.wfile.write(body)

        def _host_ok(self):
            return self.headers.get("Host", "") in ("127.0.0.1:%d" % self.server.server_port, "localhost:%d" % self.server.server_port)

        def _cookie_ok(self):
            for part in self.headers.get("Cookie", "").split(";"):
                k, _, v = part.strip().partition("=")
                if k == "atl4s" and hmac.compare_digest(v, args.token):
                    return True
            return False

        def do_GET(self):
            if not self._host_ok():
                return self._send(403, "host")
            u = urlsplit(self.path)
            q = parse_qs(u.query)
            extra = ()
            if u.path in ("/", "/index.html") and q.get("t", [""])[0] and hmac.compare_digest(q["t"][0], args.token):
                extra = (("Set-Cookie", "atl4s=%s; HttpOnly; SameSite=Strict; Path=/" % args.token),)
            elif not self._cookie_ok():
                return self._send(401, "abra pelo endereço impresso no terminal")
            name = FILES.get(u.path)
            if not name:
                return self._send(404, "não encontrado")
            fp = os.path.join(d, name)
            try:
                if os.path.islink(fp):
                    return self._send(404, "não encontrado")
                with open(fp, "rb") as fh:
                    data = fh.read()
            except OSError:
                return self._send(404, "não encontrado")
            self._send(200, data, TYPES[os.path.splitext(name)[1]], extra)

        def do_POST(self):
            route = self.path.split("?")[0]
            if not self._host_ok() or route not in ("/api/edits", "/api/check"):
                return self._send(403, "{}", "application/json")
            origin = self.headers.get("Origin")
            if origin and origin not in ("http://127.0.0.1:%d" % self.server.server_port, "http://localhost:%d" % self.server.server_port):
                return self._send(403, '{"ok":false,"error":"origem"}', "application/json")
            if not self._cookie_ok() or not hmac.compare_digest(self.headers.get("X-Atl4s-Token", ""), args.token):
                return self._send(401, '{"ok":false,"error":"não autorizado"}', "application/json")
            try:
                n = int(self.headers.get("Content-Length", "0"))
            except ValueError:
                n = -1
            if n < 0 or n > MAXBODY:
                return self._send(413, '{"ok":false,"error":"tamanho"}', "application/json")
            try:
                text = self.rfile.read(n).decode("utf-8")
            except UnicodeDecodeError:
                return self._send(400, '{"ok":false,"error":"utf-8"}', "application/json")
            if route == "/api/check":
                urls = [u.strip() for u in text.split("\n") if u.strip()]
                if not urls or len(urls) > 500 or not all(URL_RE.match(u) for u in urls):
                    return self._send(400, '{"ok":false,"error":"URLs inválidas (máx. 500)"}', "application/json")
                extra = []
                for u in urls:
                    extra += ["--verify", u]
                good = run(extra)
                return self._send(200 if good else 500, '{"ok":%s}' % ("true" if good else "false"), "application/json")
            ok, why = valid_edits(text)
            if not ok:
                return self._send(400, '{"ok":false,"error":%s}' % repr(why).replace("'", '"'), "application/json")
            target = os.path.join(d, "sitemap-edits.tsv")
            if os.path.islink(target):
                return self._send(500, '{"ok":false,"error":"symlink"}', "application/json")
            if os.path.exists(target):
                try:
                    os.replace(target, os.path.join(d, "sitemap-edits.%s.bak" % time.strftime("%Y%m%d-%H%M%S")))
                except OSError:
                    pass
            fd, tmp = tempfile.mkstemp(dir=d, prefix=".edits.")
            with os.fdopen(fd, "w", encoding="utf-8") as fh:
                fh.write(text)
            os.chmod(tmp, 0o640)
            os.replace(tmp, target)
            schedule()
            self._send(200, '{"ok":true}', "application/json")

    return H


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--dir", required=True)
    ap.add_argument("--token", required=True)
    ap.add_argument("--port", type=int, default=0)
    ap.add_argument("cmd", nargs=argparse.REMAINDER)
    args = ap.parse_args()
    args.cmd = [c for c in args.cmd if c != "--"] if args.cmd and args.cmd[0] == "--" else args.cmd
    srv = ThreadingHTTPServer(("127.0.0.1", args.port), make(args))
    print("Abra no navegador: http://127.0.0.1:%d/?t=%s" % (srv.server_port, args.token), flush=True)
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
