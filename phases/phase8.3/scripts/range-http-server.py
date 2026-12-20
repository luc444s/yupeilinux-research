#!/usr/bin/env python3
"""Minimal read-only HTTP server with byte ranges for the recovery link."""
import argparse, os, re
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

ap=argparse.ArgumentParser(); ap.add_argument('--root',required=True); ap.add_argument('--port',type=int,required=True)
args=ap.parse_args()
root=os.path.realpath(args.root)
class H(BaseHTTPRequestHandler):
    def do_GET(self):
        path=os.path.realpath(os.path.join(root,self.path.lstrip('/')))
        if not path.startswith(root+os.sep) or not os.path.isfile(path): self.send_error(404); return
        size=os.path.getsize(path); start=0; end=size-1; partial=False
        rng=self.headers.get('Range')
        if rng:
            m=re.fullmatch(r'bytes=(\d+)-(\d*)',rng)
            if not m: self.send_error(416); return
            start=int(m.group(1)); end=int(m.group(2)) if m.group(2) else size-1
            if start>end or end>=size: self.send_error(416); return
            partial=True
        self.send_response(206 if partial else 200)
        self.send_header('Content-Type','application/octet-stream')
        self.send_header('Content-Length',str(end-start+1))
        self.send_header('Accept-Ranges','bytes')
        if partial: self.send_header('Content-Range',f'bytes {start}-{end}/{size}')
        self.end_headers()
        try:
            with open(path,'rb') as f:
                f.seek(start); left=end-start+1
                while left:
                    data=f.read(min(left,262144))
                    if not data: break
                    self.wfile.write(data); left-=len(data)
        except (BrokenPipeError,ConnectionResetError): pass
ThreadingHTTPServer(('0.0.0.0',args.port),H).serve_forever()
