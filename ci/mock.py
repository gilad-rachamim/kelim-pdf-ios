# שרת דמה לבדיקות: להתאים את התשובות ל-API של האפליקציה. /limit מחזיר 429
import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


class H(BaseHTTPRequestHandler):
    def reply(self, code, body):
        data = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_POST(self):
        self.rfile.read(int(self.headers.get("Content-Length") or 0))
        if self.path.startswith("/limit"):
            return self.reply(429, {"error": "limit"})
        self.reply(200, {"ok": True})

    def do_GET(self):
        self.reply(200, {"ok": True})


ThreadingHTTPServer(("127.0.0.1", 8765), H).serve_forever()
