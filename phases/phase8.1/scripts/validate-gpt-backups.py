#!/usr/bin/env python3
import argparse, binascii, json, struct, uuid
from pathlib import Path

SECTOR = 4096
EDGE = 1024 * 1024

def guid_le(raw):
    return str(uuid.UUID(bytes_le=raw))

def parse_header(blob, offset):
    fields = struct.unpack_from('<8sIIIIQQQQ16sQIII', blob, offset)
    keys = ('signature','revision','header_size','header_crc32','reserved',
            'current_lba','backup_lba','first_usable_lba','last_usable_lba',
            'disk_guid','entries_lba','entries_count','entry_size','entries_crc32')
    h = dict(zip(keys, fields))
    h['signature'] = h['signature'].decode('ascii', 'replace')
    h['disk_guid'] = guid_le(h['disk_guid'])
    raw = bytearray(blob[offset:offset+h['header_size']])
    struct.pack_into('<I', raw, 16, 0)
    h['computed_header_crc32'] = binascii.crc32(raw) & 0xffffffff
    h['header_crc_valid'] = h['computed_header_crc32'] == h['header_crc32']
    return h

def slice_absolute(primary, secondary, disk_bytes, absolute, length):
    if absolute + length <= len(primary):
        return primary[absolute:absolute+length]
    base = disk_bytes - len(secondary)
    if absolute >= base and absolute + length <= disk_bytes:
        start = absolute - base
        return secondary[start:start+length]
    raise ValueError(f'range {absolute}+{length} not present in edge backups')

def validate(directory, lun):
    primary = (directory / f'{lun}-primary-1MiB.bin').read_bytes()
    secondary = (directory / f'{lun}-secondary-1MiB.bin').read_bytes()
    if len(primary) != EDGE or len(secondary) != EDGE:
        raise ValueError('edge backup is not exactly 1 MiB')
    ph = parse_header(primary, SECTOR)
    disk_bytes = (ph['backup_lba'] + 1) * SECTOR
    sh_offset = len(secondary) - SECTOR
    sh = parse_header(secondary, sh_offset)
    for h in (ph, sh):
        n = h['entries_count'] * h['entry_size']
        table = slice_absolute(primary, secondary, disk_bytes, h['entries_lba'] * SECTOR, n)
        h['computed_entries_crc32'] = binascii.crc32(table) & 0xffffffff
        h['entries_crc_valid'] = h['computed_entries_crc32'] == h['entries_crc32']
    reciprocal = (ph['current_lba'] == sh['backup_lba'] and
                  ph['backup_lba'] == sh['current_lba'])
    return {
        'lun': lun, 'sector_size': SECTOR, 'disk_bytes': disk_bytes,
        'primary': ph, 'secondary': sh,
        'disk_guid_match': ph['disk_guid'] == sh['disk_guid'],
        'reciprocal_lbas': reciprocal,
        'valid': all((ph['signature'] == 'EFI PART', sh['signature'] == 'EFI PART',
                     ph['header_crc_valid'], sh['header_crc_valid'],
                     ph['entries_crc_valid'], sh['entries_crc_valid'],
                     ph['disk_guid'] == sh['disk_guid'], reciprocal))
    }

ap = argparse.ArgumentParser()
ap.add_argument('directory', type=Path)
args = ap.parse_args()
results = [validate(args.directory, lun) for lun in ('sda','sdb','sdc','sdd','sde','sdf')]
print(json.dumps(results, indent=2))
raise SystemExit(0 if all(x['valid'] for x in results) else 1)
