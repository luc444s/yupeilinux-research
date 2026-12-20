#!/usr/bin/env python3
"""Receive YupeiLinux rootfs backup via HTTP PUT; never overwrite an existing file."""
import argparse, hashlib, os, sys
from http.server import BaseHTTPRequestHandler, HTTPServer

ap=argparse.ArgumentParser()
ap.add_argument('--destination', required=True)
ap.add_argument('--port', type=int, default=8000)
a=ap.parse_args()
dst=os.path.abspath(a.destination)
if os.path.exists(dst): raise SystemExit(f'refusing to overwrite {dst}')
os.makedirs(os.path.dirname(dst), exist_ok=True)
tmp=dst+'.part'

class Handler(BaseHTTPRequestHandler):
    def do_PUT(self):
        length=int(self.headers.get('Content-Length','0'))
        expected=self.headers.get('X-Yupei-Sha256','')
        h=hashlib.sha256(); got=0
        with open(tmp,'wb') as f:
            while got < length:
                chunk=self.rfile.read(min(1024*1024,length-got))
                if not chunk: break
                f.write(chunk); h.update(chunk); got+=len(chunk)
            f.flush(); os.fsync(f.fileno())
        actual=h.hexdigest()
        if got != length or (expected and actual != expected):
            self.send_response(500); self.end_headers(); self.wfile.write(b'backup verification failed\n'); return
        os.rename(tmp,dst)
        os.chmod(dst,0o644)
        print(f'BACKUP_OK size={got} sha256={actual} path={dst}',flush=True)
        self.send_response(200); self.end_headers(); self.wfile.write(f'OK {actual}\n'.encode())
    def log_message(self,*args): pass

print(f'listening :{a.port} -> {dst}',flush=True)
HTTPServer(('0.0.0.0',a.port),Handler).serve_forever()
