"""The test plug-in's service: a web page behind a login. Usage: web.py PORT USER PASSWORD"""

import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs

PORT, USER, PASSWORD = int(sys.argv[1]), sys.argv[2], sys.argv[3]
PAGE = '<!doctype html><meta name="viewport" content="width=device-width"><title>Test plug-in</title>'
FORM = """<h1>Test plug-in</h1><p>MESSAGE</p><form method="post">
<input name="user" placeholder="User name" autocomplete="username"><br>
<input name="password" type="password" placeholder="Password" autocomplete="current-password"><br>
<button id="go" disabled>Sign in</button></form>
<script>
// Reason: like most web apps, it notices text only through input events
const fields = [...document.querySelectorAll("input")]
fields.forEach(f => f.addEventListener("input", () => { go.disabled = !fields.every(f => f.value) }))
</script>"""


class Handler(BaseHTTPRequestHandler):
    def do_GET(self) -> None:
        self.reply(200, FORM.replace("MESSAGE", ""))

    def do_POST(self) -> None:
        form = parse_qs(self.rfile.read(int(self.headers["Content-Length"])).decode())
        if form.get("user") == [USER] and form.get("password") == [PASSWORD]:
            self.reply(200, "<h1>Welcome to the test plug-in</h1>")
        else:
            self.reply(401, FORM.replace("MESSAGE", "Wrong user name or password."))

    def reply(self, status: int, body: str) -> None:
        self.send_response(status)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.end_headers()
        self.wfile.write((PAGE + body).encode())


ThreadingHTTPServer(("0.0.0.0", PORT), Handler).serve_forever()
