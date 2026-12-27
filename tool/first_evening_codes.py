#!/usr/bin/env python3
"""Gives the test of #79 what it cannot know by itself. Started by first_evening.sh.

  GET /code?to=<address>   the newest sign-in code of an address, once
  GET /launch              which launch of the app this is: 1, 2 or 3

A web page may not read the mail catcher, which allows no other origin. It listens on
this machine only and answers for the addresses of the run only. It prints nothing.

  first_evening_codes.py <port> <mail catcher> <launch file> <address>...
"""
import json
import re
import sys
import time
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

port, mail, launch, *addresses = sys.argv[1:]
given = set()


def code(address):
    query = urllib.parse.urlencode({"query": f"to:{address}", "limit": 5})
    for _ in range(20):
        with urllib.request.urlopen(f"{mail}/api/v1/search?{query}", timeout=5) as answer:
            messages = json.load(answer)["messages"]
        # Newest first. One given before is from an earlier sign-in.
        for message in messages[:1]:
            found = re.search(r"\b\d{8}\b", message["Snippet"])
            if found and message["ID"] not in given:
                given.add(message["ID"])
                return found.group()
        time.sleep(0.25)
    return None


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        url = urllib.parse.urlsplit(self.path)
        address = urllib.parse.parse_qs(url.query).get("to", [""])[0]
        body = None
        if url.path == "/launch":
            with open(launch) as file:
                body = {"launch": int(file.read())}
        elif url.path == "/code" and address in addresses:
            found = code(address)
            body = found and {"code": found}
        self.send_response(200 if body else 404)
        self.send_header("Access-Control-Allow-Origin", "*")
        self.end_headers()
        self.wfile.write(json.dumps(body).encode())

    def log_message(self, *_):
        pass


ThreadingHTTPServer(("127.0.0.1", int(port)), Handler).serve_forever()
