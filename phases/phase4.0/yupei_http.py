#!/usr/bin/env python3
"""Serve the Phase 4 RAM rootfs and receive recovery logs/snapshots."""
import hashlib
import os
import tempfile
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

ROOT = os.environ.get("YUPEI_HTTP_ROOT", "/tmp/opencode/phase4/http")
LOGDIR = os.environ.get("YUPEI_HTTP_LOGDIR", "/tmp/opencode/phase4/run")
os.makedirs(ROOT, exist_ok=True)
os.makedirs(LOGDIR, exist_ok=True)


class Handler(BaseHTTPRequestHandler):
    def log_message(self, fmt, *args):
        with open(os.path.join(LOGDIR, "httpd.log"), "a") as log:
            log.write(f"{self.address_string()} {fmt % args}\n")

    def _serve(self, head=False):
        name = os.path.basename(self.path.split("?", 1)[0])
        path = os.path.join(ROOT, name)
        if not os.path.isfile(path):
            self.send_error(404)
            return
        self.send_response(200)
        self.send_header("Content-Length", str(os.path.getsize(path)))
        self.end_headers()
        if head:
            return
        with open(path, "rb") as source:
            while chunk := source.read(1 << 20):
                self.wfile.write(chunk)

    def do_HEAD(self):
        self._serve(head=True)

    def do_GET(self):
        self._serve()

    def do_POST(self):
        if self.path.split("?", 1)[0] != "/log":
            self.send_error(404)
            return
        size = int(self.headers.get("Content-Length", "0"))
        body = self.rfile.read(size)
        with open(os.path.join(LOGDIR, "device-initramfs.log"), "ab") as log:
            stage = self.headers.get("X-Yupei-Stage", "").encode()
            log.write(b"\n=== POST /log " + stage + b" ===\n" + body)
        self.send_response(200)
        self.end_headers()

    def do_PUT(self):
        name = os.path.basename(self.path.split("?", 1)[0])
        if name != "rootfs.tar.gz":
            self.send_error(403)
            return
        size = int(self.headers.get("Content-Length", "0"))
        fd, temporary = tempfile.mkstemp(dir=ROOT, prefix=".upload-")
        digest = hashlib.sha256()
        received = 0
        with os.fdopen(fd, "wb") as output:
            while received < size:
                chunk = self.rfile.read(min(1 << 20, size - received))
                if not chunk:
                    break
                output.write(chunk)
                digest.update(chunk)
                received += len(chunk)
        if received != size:
            os.unlink(temporary)
            self.send_error(400)
            return
        os.replace(temporary, os.path.join(ROOT, name))
        response = f"OK {received} {digest.hexdigest()}\n".encode()
        self.send_response(200)
        self.send_header("Content-Length", str(len(response)))
        self.end_headers()
        self.wfile.write(response)


if __name__ == "__main__":
    import sys
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8000
    ThreadingHTTPServer(("0.0.0.0", port), Handler).serve_forever()
