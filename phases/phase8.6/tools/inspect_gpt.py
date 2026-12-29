#!/usr/bin/env python3
import struct, zlib, os, sys

def crc(b): return zlib.crc32(b) & 0xffffffff

def inspect(dev):
    with open(dev, 'rb') as f:
        def rd(off, n):
            f.seek(off); return f.read(n)
        ph = rd(4096, 4096)
        if ph[:8] != b'EFI PART':
            print(dev, 'no primary sig'); return
        hs, hcrc, res, cur, bak = struct.unpack_from('<IIIQQ', ph, 12)
        elba, nent, esz, ecrc = struct.unpack_from('<QIII', ph, 72)
        ph_calc = crc(ph[:hs][:16] + b'\0\0\0\0' + ph[:hs][20:])
        pt = rd(elba * 4096, nent * esz)
        sh = rd(bak * 4096, 4096)
        sh_hs, sh_hcrc, _, sh_cur, sh_bak = struct.unpack_from('<IIIQQ', sh, 12)
        sh_elba, sh_nent, sh_esz, sh_ecrc = struct.unpack_from('<QIII', sh, 72)
        sh_calc = crc(sh[:sh_hs][:16] + b'\0\0\0\0' + sh[:sh_hs][20:])
        st = rd(sh_elba * 4096, sh_nent * sh_esz)
        print(f"== {dev}: primary header_crc stored={hcrc:#x} calc={ph_calc:#x} ok={hcrc==ph_calc} entries stored={ecrc:#x} calc={crc(pt):#x} ok={ecrc==crc(pt)} cur={cur} bak={bak} elba={elba} n={nent} esz={esz}")
        print(f"   secondary header at lba {bak}: hs={sh_hs} crc stored={sh_hcrc:#x} calc={sh_calc:#x} ok={sh_hcrc==sh_calc} entries stored={sh_ecrc:#x} calc={crc(st):#x} ok={sh_ecrc==crc(st)} cur={sh_cur} bak={sh_bak} elba={sh_elba} n={sh_nent} esz={sh_esz}")
        print(f"   tables_equal={pt==st} len={len(pt)},{len(st)}")
        if pt != st:
            for i in range(nent):
                a=pt[i*esz:(i+1)*esz]; b=st[i*esz:(i+1)*esz]
                if a != b:
                    def nm(e): return e[56:128].decode('utf-16le').rstrip('\0')
                    print('   diff entry',i,nm(a), 'ptype',a[:16].hex()[:8],'stype',b[:16].hex()[:8], 'pattr54',a[54], 'sattr54',b[54])

for x in sys.argv[1:]: inspect(x)
