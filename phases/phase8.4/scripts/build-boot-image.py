#!/usr/bin/env python3
import argparse, struct
from pathlib import Path

def align(x): return (x + 4095) & ~4095

def main():
    ap=argparse.ArgumentParser()
    ap.add_argument('--template',type=Path,required=True)
    ap.add_argument('--kernel',type=Path,required=True)
    ap.add_argument('--ramdisk',type=Path,required=True)
    ap.add_argument('--output',type=Path,required=True)
    ap.add_argument('--cmdline',required=True)
    a=ap.parse_args()
    if a.output.exists(): raise SystemExit(f'refusing to overwrite {a.output}')
    hdr=bytearray(a.template.read_bytes()[:4096])
    if hdr[:8] != b'ANDROID!': raise SystemExit('bad template')
    if struct.unpack_from('<I',hdr,40)[0] != 4: raise SystemExit('not boot header v4')
    kernel=a.kernel.read_bytes(); ramdisk=a.ramdisk.read_bytes()
    cmd=a.cmdline.encode()
    if len(cmd) >= 512: raise SystemExit('cmdline too long')
    struct.pack_into('<I',hdr,8,len(kernel))
    struct.pack_into('<I',hdr,12,len(ramdisk))
    hdr[44:556]=b'\0'*512
    hdr[44:44+len(cmd)]=cmd
    out=bytearray(hdr)
    out.extend(b'\0'*(4096-len(out)))
    out.extend(kernel); out.extend(b'\0'*(align(len(kernel))-len(kernel)))
    out.extend(ramdisk); out.extend(b'\0'*(align(len(ramdisk))-len(ramdisk)))
    a.output.parent.mkdir(parents=True,exist_ok=True)
    a.output.write_bytes(out)
    print(f'built {a.output} bytes={len(out)} kernel={len(kernel)} ramdisk={len(ramdisk)}')
if __name__=='__main__': main()
