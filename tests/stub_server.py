"""Local stand-in for the ddnss.de update API and the Supervisor options API (tests only).

Serves:
- GET /v4/upd.php and /v6/upd.php: answers like upd.php on ip4.ddnss.de / ip6.ddnss.de (bodies and headers as in
  packages/update-api/src/legacy-format.ts), including the anti-flooding block (more than 6 requests in 20 s per
  endpoint answer HTTP 503) and the TXT semantics of txtm=1 / txtm=2.
- GET /addons/self/options/config: the Supervisor answer bashio::config reads, built from the options file.
- GET /network/info: the Supervisor network info, from network.json next to the options file (no interfaces if
  that file is missing).
- POST /_mode?mode=good|flood|badauth|ucount|disabled|error500: forces an answer for all later update requests.
- GET /_state: requests seen so far and the TXT records per host, as JSON.

Usage: python3 stub_server.py <port> <options.json> <request log (JSONL)> [bind address, default 127.0.0.1]
"""

from __future__ import annotations

from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import sys
import time
from urllib.parse import parse_qs, urlsplit

KEY = "0123456789abcdef0123456789abcdef"
HOSTS = {"nas-zuhause.ddnss.de", "garten-cam.ddnss.de"}
FLOOD_LIMIT = 6
FLOOD_WINDOW = 20

BASE_HEADERS = [("Pragma", "no-cache"), ("Expires", "0"), ("Cache-Control", "no-cache, must-revalidate")]
SECURITY_HEADERS = [("X-Content-Type-Options", "nosniff"), ("X-Frame-Options", "deny")]
HTML = "text/html; charset=UTF-8"
GOOD = "Your hostname has been updated."
BADAUTH = "Invalid username or password. Authentication failed."


def page(content: str) -> str:
    return (
        '<head>\n<meta name="robots" content="noindex">\n'
        "<title>DDNSS - Kostenloser DynDNS Service : Re-ProutDNS v5.01v</title>\n</head>\n<body>\n"
        '<p><font face="Verdana" size="2"></font></p>\n'
        f"{content}\n</body>\n"
    )


def font(text: str) -> str:
    return f'<font face="Verdana" size="2">{text}</font>'


class State:
    def __init__(self, options_path: Path, log_path: Path) -> None:
        self.options_path = options_path
        self.log_path = log_path
        self.mode = "good"
        self.requests: list[dict] = []
        self.txt: dict[str, list[str]] = {}
        self.recent: dict[str, list[float]] = {}


class Handler(BaseHTTPRequestHandler):
    state: State
    protocol_version = "HTTP/1.1"

    def log_message(self, format: str, *args: object) -> None:  # noqa: A002
        pass

    def send(self, status: int, headers: list[tuple[str, str]], body: str) -> None:
        data = body.encode()
        self.send_response(status)
        for name, value in headers:
            self.send_header(name, value)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_POST(self) -> None:
        url = urlsplit(self.path)
        if url.path == "/_mode":
            self.state.mode = parse_qs(url.query).get("mode", ["good"])[0]
            self.state.recent.clear()
            self.send(200, [("Content-Type", "text/plain")], "ok\n")
        else:
            self.send(404, [], "")

    def do_GET(self) -> None:
        url = urlsplit(self.path)
        if url.path == "/addons/self/options/config":
            options = json.loads(self.state.options_path.read_text())
            self.send(200, [("Content-Type", "application/json")], json.dumps({"result": "ok", "data": options}))
        elif url.path == "/network/info":
            network_path = self.state.options_path.with_name("network.json")
            network = json.loads(network_path.read_text()) if network_path.exists() else {"interfaces": []}
            self.send(200, [("Content-Type", "application/json")], json.dumps({"result": "ok", "data": network}))
        elif url.path == "/_state":
            body = json.dumps({"requests": self.state.requests, "txt": self.state.txt})
            self.send(200, [("Content-Type", "application/json")], body)
        elif url.path in ("/v4/upd.php", "/v6/upd.php"):
            self.upd(url.path[1:3], parse_qs(url.query, keep_blank_values=True))
        else:
            self.send(404, [], "")

    def upd(self, family: str, params: dict[str, list[str]]) -> None:
        now = time.time()
        entry = {
            "t": round(now, 3),
            "family": family,
            "params": {k: v[0] for k, v in params.items()},
            "user_agent": self.headers.get("User-Agent"),
        }
        self.state.requests.append(entry)
        with self.state.log_path.open("a") as f:
            f.write(json.dumps(entry) + "\n")

        recent = [t for t in self.state.recent.get(family, []) if now - t < FLOOD_WINDOW] + [now]
        self.state.recent[family] = recent
        if self.state.mode == "flood" or len(recent) > FLOOD_LIMIT:
            self.send(
                503,
                [*BASE_HEADERS, *SECURITY_HEADERS, ("Connection", "close"), ("Content-Type", HTML)],
                "Sie wurden für kurze Zeit gesperrt, grund: flooding (too many requests).",
            )
            return
        if self.state.mode == "error500":
            self.send(500, [("Content-Type", HTML)], "911")
            return
        if self.state.mode == "ucount":
            body = page(
                f"<p>{font('Error Occurred While Processing Request :')}</p>\n"
                f"<blockquote>{font('- ucount : Maximum update count reached.')}</blockquote>"
            )
            self.send(200, [*BASE_HEADERS, *SECURITY_HEADERS, ("Content-Type", HTML)], body)
            return
        if self.state.mode == "disabled":
            body = page(
                f"<p>{font('Error Occurred While Processing Request :')}</p>\n"
                f"<blockquote>{font('- disabled : Invalid username or password.  Authentication failed.')}</blockquote>"
            )
            disabled = [
                ("DDNSS-Response", "disabled"),
                ("DDNSS-Message", "Account Disabled or Locked"),
                ("disabled", "Account Disabled or Locked"),
            ]
            self.send(200, [*BASE_HEADERS, *disabled, *SECURITY_HEADERS, ("Content-Type", HTML)], body)
            return

        key = params.get("key", [""])[0]
        hosts = [h.strip().lower() for h in ",".join(params.get("host", [])).split(",") if h.strip()]
        errors = []
        if self.state.mode == "badauth" or key.lower() != KEY:
            errors.append("badauth")
        if not hosts:
            errors.append("notfqdn")
        if errors:
            texts = {
                "badauth": "- badauth : Die Authorisation ist fehlgeschlagen. "
                "Die Parameter username und/oder password sind falsch.",
                "notfqdn": "- notfqdn : Hostname fehlt oder ist falsch.",
            }
            body = page(
                f"<p>{font('Error Occurred While Processing Request :')}</p>\n"
                f"<blockquote>{'<br>'.join(font(texts[e]) for e in errors)}</blockquote>"
            )
            last = errors[-1]
            header_text = BADAUTH if last == "badauth" else "The hostname you specified was not valid."
            headers = [*BASE_HEADERS, ("DDNSS-Response", last), ("DDNSS-Message", header_text)]
            self.send(200, [*headers, *SECURITY_HEADERS, ("Content-Type", HTML)], body)
            return

        found = sorted(HOSTS) if hosts == ["all"] else [h for h in hosts if h in HOSTS]
        if not found:
            body = page(
                f"<p>{font('Error Occurred While Processing Request :')}</p>\n"
                f"<blockquote>{font('- nohost : The specified hostname does not exist.')}</blockquote>"
            )
            self.send(200, [*BASE_HEADERS, *SECURITY_HEADERS, ("Content-Type", HTML)], body)
            return
        txtm = params.get("txtm", [""])[0]
        for host in found:
            if txtm == "1":
                self.state.txt[host] = [params.get("txt", [""])[0]]
            elif txtm == "2":
                self.state.txt[host] = []
        headers = [*BASE_HEADERS, ("DDNSS-Response", "good"), ("DDNSS-Message", GOOD), ("good", GOOD)]
        noun = "hostnames" if len(found) > 1 else "hostname"
        body = page(f"<p>{font(f'Updated {len(found)} {noun}.')}</p>")
        self.send(200, [*headers, *SECURITY_HEADERS, ("Content-Type", HTML)], body)


def main() -> None:
    port, options_path, log_path = int(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3])
    Handler.state = State(options_path, log_path)
    bind = sys.argv[4] if len(sys.argv) > 4 else "127.0.0.1"
    server = ThreadingHTTPServer((bind, port), Handler)
    server.serve_forever()


if __name__ == "__main__":
    main()
