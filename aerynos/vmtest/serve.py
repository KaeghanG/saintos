"""Test file server for the SaintOS test VM: GET serves www/, PUT /results/NAME saves to results/. Loopback only.
   python3 serve.py [PORT]   (default 8765; VirtualBox NAT shows the host to the VM as 10.0.2.2)"""
import http.server, os, re, sys
ROOT = os.path.dirname(os.path.abspath(__file__))
WWW, RES = os.path.join(ROOT, "www"), os.path.join(ROOT, "results")
os.makedirs(RES, exist_ok=True)

class H(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *a, **k):
        super().__init__(*a, directory=WWW, **k)
    def do_PUT(self):
        m = re.fullmatch(r"/results/([A-Za-z0-9._-]{1,64})", self.path)
        n = int(self.headers.get("Content-Length", "0"))
        if not m or n > 20_000_000:
            self.send_error(400); return
        with open(os.path.join(RES, m.group(1)), "wb") as f:
            f.write(self.rfile.read(n))
        self.send_response(201); self.end_headers()

http.server.ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1]) if len(sys.argv) > 1 else 8765), H).serve_forever()
