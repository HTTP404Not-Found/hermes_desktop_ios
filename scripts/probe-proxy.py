#!/usr/bin/env python3
"""Log what the app actually sends, then forward to the real gateway.

The app's own idea of "authenticated" and the gateway's never agreed, and the
only way to know which side was wrong is to look at the bytes. This proxy
prints the method, path and the auth headers of every request, and forwards it
to the real backend unchanged.
"""
import http.server
import json
import os
import sys
import urllib.error
import urllib.request

LISTEN = int(os.environ.get("LISTEN", "8898"))
TARGET = os.environ.get("TARGET", "http://127.0.0.1:8899")
LOG = os.environ.get("PROXY_LOG", "/tmp/hermes-proxy.log")


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *_args):
        pass

    def _proxy(self):
        length = int(self.headers.get("Content-Length") or 0)
        body = self.rfile.read(length) if length else None
        url = TARGET + self.path
        headers = {}
        for key in ("Content-Type", "Accept", "Authorization", "X-Hermes-Session-Token"):
            value = self.headers.get(key)
            if value:
                headers[key] = value
        request = urllib.request.Request(url, data=body, headers=headers, method=self.command)
        try:
            with urllib.request.urlopen(request, timeout=30) as response:
                payload = response.read()
                status = response.status
                content_type = response.headers.get("Content-Type", "application/json")
        except urllib.error.HTTPError as error:
            payload = error.read()
            status = error.code
            content_type = error.headers.get("Content-Type", "application/json")
        except Exception as error:  # noqa: BLE001 - the log is the point
            payload = json.dumps({"proxy_error": str(error)}).encode()
            status = 502
            content_type = "application/json"

        with open(LOG, "a", encoding="utf-8") as handle:
            handle.write(json.dumps({
                "method": self.command,
                "path": self.path,
                "status": status,
                "auth": {k: v for k, v in headers.items()
                         if k in ("Authorization", "X-Hermes-Session-Token")},
            }, ensure_ascii=False) + "\n")

        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)

    do_GET = do_POST = do_PUT = do_PATCH = do_DELETE = _proxy


if __name__ == "__main__":
    open(LOG, "w", encoding="utf-8").close()
    server = http.server.ThreadingHTTPServer(("127.0.0.1", LISTEN), Handler)
    print(f"proxy {LISTEN} -> {TARGET}, log {LOG}", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        sys.exit(0)
