#!/usr/bin/env python3
"""Write only allocated extents of the validated sparse ext4 to /dev/sda35."""
import json, os, urllib.request

DEV='/dev/sda35'
EXPECTED_SIZE=204933672960
BASE='http://172.16.42.2:8770'
MANIFEST='/yupei-ext4-190g-sparse.extents.json'
IMAGE='/yupei-ext4-190g-sparse.img'
CHUNK=8*1024*1024

def get_range(start,length):
    req=urllib.request.Request(BASE+IMAGE,headers={'Range':f'bytes={start}-{start+length-1}'})
    with urllib.request.urlopen(req,timeout=60) as r:
        if r.status != 206:
            raise RuntimeError(f'expected HTTP 206, got {r.status}')
        data=r.read()
    if len(data) != length:
        raise RuntimeError(f'short range {start}: {len(data)} != {length}')
    return data

def main():
    size=int(open('/sys/class/block/sda35/size').read())*512
    if size != EXPECTED_SIZE:
        raise SystemExit(f'target size mismatch: {size} != {EXPECTED_SIZE}')
    with urllib.request.urlopen(BASE+MANIFEST,timeout=30) as r:
        manifest=json.load(r)
    if manifest['size'] != EXPECTED_SIZE:
        raise SystemExit('manifest size mismatch')
    fd=os.open(DEV,os.O_WRONLY)
    total=sum(n for _,n in manifest['extents'])
    done=0
    try:
        for idx,(start,length) in enumerate(manifest['extents']):
            pos=0
            while pos<length:
                n=min(CHUNK,length-pos)
                os.pwrite(fd,get_range(start+pos,n),start+pos)
                pos+=n; done+=n
                if done % (64*1024*1024) < CHUNK or done==total:
                    print(f'WRITTEN {done}/{total} bytes',flush=True)
            if idx % 100 == 0:
                print(f'EXTENT {idx+1}/{len(manifest["extents"])}',flush=True)
        os.fsync(fd)
    finally:
        os.close(fd)
    print(f'ROOTFS_WRITE_OK {done} bytes',flush=True)
if __name__=='__main__': main()
