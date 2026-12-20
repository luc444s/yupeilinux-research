#!/usr/bin/env python3
"""Build, but never apply, the exact 4 KiB GPT sectors for Phase 8.3."""
import argparse, binascii, json, struct, uuid
from pathlib import Path

S=4096; EDGE=1048576
USER_START=3649024; USER_END=14134783
LINUX_START=14135296; LINUX_END=64167930
LINUX_TYPE=uuid.UUID('0fc63daf-8483-4772-8e79-3d69d8477de4')

def header(buf, off):
    f=struct.unpack_from('<8sIIIIQQQQ16sQIII',buf,off)
    return dict(zip(('sig','rev','hsz','hcrc','res','cur','bak','first','last','guid','elba','n','esz','ecrc'),f))
def set_entry(table, idx, typ, unique, first, last, attrs, name):
    off=idx*128
    raw=struct.pack('<16s16sQQQ72s',typ.bytes_le,unique.bytes_le,first,last,attrs,name.encode('utf-16le').ljust(72,b'\0'))
    table[off:off+128]=raw
def fix_header(raw, entries_crc):
    h=header(raw,0); struct.pack_into('<I',raw,88,entries_crc); struct.pack_into('<I',raw,16,0)
    struct.pack_into('<I',raw,16,binascii.crc32(raw[:h['hsz']])&0xffffffff)
def main():
    ap=argparse.ArgumentParser(); ap.add_argument('backup',type=Path); ap.add_argument('output',type=Path)
    a=ap.parse_args(); p=(a.backup/'sda-primary-1MiB.bin').read_bytes(); q=(a.backup/'sda-secondary-1MiB.bin').read_bytes()
    ph=header(p,S); sh=header(q,EDGE-S)
    assert ph['sig']==sh['sig']==b'EFI PART' and ph['last']==LINUX_END and ph['n']==64 and ph['esz']==128
    table=bytearray(p[ph['elba']*S:ph['elba']*S+ph['n']*ph['esz']])
    e34=struct.unpack_from('<16s16sQQQ72s',table,33*128)
    assert e34[2]==USER_START and e34[3]==LINUX_END and e34[5].decode('utf-16le').rstrip('\0')=='userdata'
    linux_uuid=uuid.uuid4()
    set_entry(table,33,uuid.UUID(bytes_le=e34[0]),uuid.UUID(bytes_le=e34[1]),USER_START,USER_END,e34[4],'userdata')
    set_entry(table,34,LINUX_TYPE,linux_uuid,LINUX_START,LINUX_END,0,'yupeilinux')
    crc=binascii.crc32(table)&0xffffffff
    phraw=bytearray(p[S:2*S]); shraw=bytearray(q[EDGE-S:EDGE]); fix_header(phraw,crc); fix_header(shraw,crc)
    a.output.mkdir(parents=True,exist_ok=False)
    (a.output/'primary-header-and-array.bin').write_bytes(phraw+table)
    (a.output/'secondary-array.bin').write_bytes(table)
    (a.output/'secondary-header.bin').write_bytes(shraw)
    plan={'sector_size':S,'userdata':{'number':34,'start':USER_START,'end':USER_END,'bytes':40*1024**3,'uuid':str(uuid.UUID(bytes_le=e34[1]))},'yupeilinux':{'number':35,'start':LINUX_START,'end':LINUX_END,'bytes':(LINUX_END-LINUX_START+1)*S,'uuid':str(linux_uuid)},'entries_crc32':f'{crc:08x}','primary_write':{'lba':1,'sectors':3},'secondary_array_write':{'lba':sh['elba'],'sectors':2},'secondary_header_write':{'lba':sh['cur'],'sectors':1}}
    (a.output/'PLAN.json').write_text(json.dumps(plan,indent=2)+'\n')
    print(json.dumps(plan,indent=2))
main()
