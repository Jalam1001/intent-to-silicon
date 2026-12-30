#!/usr/bin/env python3
"""Local stand-in for github.com release downloads, for delivery tests only.

It serves the same two URL shapes run.sh uses on GitHub:
  /<owner>/<repo>/releases/latest            -> 302 to /<owner>/<repo>/releases/tag/<tag>
  /<owner>/<repo>/releases/download/<tag>/<file>
from a directory laid out as  <root>/<tag>/<file>, with the latest tag named in
<root>/LATEST. It exists because failure cases (a corrupt file, a dropped
connection) cannot be forced on github.com. The same run.sh is also tested
against the real GitHub release.

From v0.7 it also stands in for Hugging Face downloads (the chat models):
  /<org>/<repo>/resolve/<revision>/<file>   from <root>/hf/<org>/<repo>/<file>

Set <root>/CUT to "<tag>/<file> <bytes>" to make the server send only the first
<bytes> bytes of that file and then drop the connection.

Usage: release_server.py ROOT PORT
"""
import http.server
import os
import sys

ROOT = sys.argv[1]
PORT = int(sys.argv[2])


class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def do_GET(self):
        parts = self.path.split("?")[0].strip("/").split("/")
        if len(parts) == 4 and parts[2:] == ["releases", "latest"]:
            with open(os.path.join(ROOT, "LATEST")) as f:
                tag = f.read().strip()
            self.send_response(302)
            self.send_header("Location", "/%s/%s/releases/tag/%s" % (parts[0], parts[1], tag))
            self.end_headers()
            return
        if len(parts) == 5 and parts[2:4] == ["releases", "tag"]:
            self.send_response(200)
            self.send_header("Content-Length", "2")
            self.end_headers()
            self.wfile.write(b"ok")
            return
        if len(parts) == 5 and parts[2] == "resolve":
            org, repo, name = parts[0], parts[1], parts[4]
            path = os.path.join(ROOT, "hf", org, repo, name)
            if ".." in (org, repo, name) or not os.path.isfile(path):
                self.send_error(404)
                return
            with open(path, "rb") as f:
                data = f.read()
            self.send_response(200)
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)
            return
        if len(parts) == 6 and parts[2:4] == ["releases", "download"]:
            tag, name = parts[4], parts[5]
            path = os.path.join(ROOT, tag, name)
            if "/" in tag or "/" in name or ".." in (tag, name) or not os.path.isfile(path):
                self.send_error(404)
                return
            with open(path, "rb") as f:
                data = f.read()
            cut = None
            cp = os.path.join(ROOT, "CUT")
            if os.path.exists(cp):
                spec, n = open(cp).read().split()
                if spec == "%s/%s" % (tag, name):
                    cut = int(n)
            self.send_response(200)
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data if cut is None else data[:cut])
            if cut is not None:
                self.wfile.flush()
                self.connection.shutdown(2)
            return
        self.send_error(404)


http.server.ThreadingHTTPServer(("127.0.0.1", PORT), H).serve_forever()
