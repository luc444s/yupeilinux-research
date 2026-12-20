#!/usr/bin/env python3
"""Fetch a host tarball in short HTTP ranges and place it in an existing ext4."""
import os, socket
HOST='172.16.42.2'; PORT=8767; PATH='/rootfs-phase7.2-charger-fast-v1.tar.gz'
DEV='/dev/sda35'; MAX=635804905; CHUNK=2097152
fd=os.open(DEV,os.O_WRONLY)
off=0
try:
    while off < MAX:
        start=off; end=min(off+CHUNK-1,MAX-1); expected=end-start+1
        s=socket.create_connection((HOST,PORT),5); s.settimeout(25)
        s.sendall(f'GET {PATH} HTTP/1.0\r\nHost: {HOST}\r\nRange: bytes={start}-{end}\r\n\r\n'.encode())
        f=s.makefile('rb'); status=f.readline()
        if b' 200 ' not in status: raise RuntimeError(f'HTTP range not supported: {status!r}')
        hdr={}
        while True:
            line=f.readline()
            if line in (b'\r\n',b'\n',b''): break
            k,v=line.decode().split(':',1); hdr[k.lower()]=v.strip()
        if int(hdr['content-length']) != expected: raise RuntimeError(f'wrong range length {hdr}')
        got=0
        while got < expected:
            data=f.read(min(262144,expected-got))
            if not data: break
            os.pwrite(fd,data,start+got); got+=len(data)
        s.close(); off=start+got
        if got != expected: raise RuntimeError(f'short range at {off}/{MAX}: {got}/{expected}')
        if off % (32*1048576)==0 or off==MAX: print(f'OFFSET {off}/{MAX}',flush=True)
finally:
    os.fsync(fd); os.close(fd)
print('DOWNLOAD_OK',off,flush=True)
