#!/usr/bin/env python3
"""Stands between the app and the disposable stack, to lose an answer (#50).
Started by real_journeys.sh. Everything passes through unchanged, until:

  GET /relay/hold      from now on, a confirmation reaches the server, and its answer
                       is held here: the app gives up by itself
  GET /relay/release   drops the held answers, and lets the next ones through

Both answer with the confirmations the server recorded since the last hold: the
session, and whether the server already had it. It listens on this machine only and
prints nothing.

  lost_answer.py <port> <API of the stack>
"""
import http.client
import json
import sys
import threading
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

port, api = sys.argv[1:]
server = urllib.parse.urlsplit(api).netloc
CONFIRM = "/rest/v1/rpc/confirm_watch_session"
# Of one connection, or written again below.
OWN = {"connection", "keep-alive", "transfer-encoding", "content-length", "host"}
through = threading.Event()
through.set()
confirmed = []


class Relay(BaseHTTPRequestHandler):
    def control(self):
        if self.path == "/relay/hold":
            confirmed.clear()
            through.clear()
        else:
            through.set()
        self.answer(200, [("Access-Control-Allow-Origin", "*")], json.dumps(confirmed).encode())

    def answer(self, status, headers, body):
        self.send_response_only(status)
        for name, value in headers:
            self.send_header(name, value)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def relay(self):
        if self.path in ("/relay/hold", "/relay/release"):
            return self.control()
        body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        headers = {k: v for k, v in self.headers.items() if k.lower() not in OWN}
        upstream = http.client.HTTPConnection(server, timeout=30)
        try:
            upstream.request(self.command, self.path, body, headers)
            got = upstream.getresponse()
            answer = got.read()
            kept = [(k, v) for k, v in got.getheaders() if k.lower() not in OWN]
        finally:
            upstream.close()
        if self.command == "POST" and self.path == CONFIRM and got.status == 200:
            row = json.loads(answer)[0]
            confirmed.append({"session": row["session_id"], "already": row["already_recorded"]})
            if not through.is_set():
                through.wait(60)
                return None  # Lost: the connection closes without an answer.
        return self.answer(got.status, kept, answer)

    do_GET = do_HEAD = do_POST = do_PATCH = do_PUT = do_DELETE = do_OPTIONS = relay

    def log_message(self, *_):
        pass


if __name__ == "__main__":
    ThreadingHTTPServer(("127.0.0.1", int(port)), Relay).serve_forever()
