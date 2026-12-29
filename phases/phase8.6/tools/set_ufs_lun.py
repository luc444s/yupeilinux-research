#!/usr/bin/env python3
# Diagnóstico UFS BSG para YupeiLinux: leer o fijar BOOT_LU_EN (1=A, 2=B).
# Mismo protocolo validado por yupei-boot (SG_IO 0x2285, UPIU query attr 0).
import ctypes, fcntl, os, struct, sys

class SgIoV4(ctypes.Structure):
    _fields_ = [
        ("guard", ctypes.c_int32), ("protocol", ctypes.c_uint32), ("subprotocol", ctypes.c_uint32),
        ("request_len", ctypes.c_uint32), ("request", ctypes.c_uint64), ("request_tag", ctypes.c_uint64),
        ("request_attr", ctypes.c_uint32), ("request_priority", ctypes.c_uint32), ("request_extra", ctypes.c_uint32),
        ("max_response_len", ctypes.c_uint32), ("response", ctypes.c_uint64),
        ("dout_iovec_count", ctypes.c_uint32), ("dout_xfer_len", ctypes.c_uint32),
        ("din_iovec_count", ctypes.c_uint32), ("din_xfer_len", ctypes.c_uint32),
        ("dout_xferp", ctypes.c_uint64), ("din_xferp", ctypes.c_uint64),
        ("timeout", ctypes.c_uint32), ("flags", ctypes.c_uint32), ("usr_ptr", ctypes.c_uint64),
        ("spare_in", ctypes.c_uint32), ("driver_status", ctypes.c_uint32), ("transport_status", ctypes.c_uint32),
        ("device_status", ctypes.c_uint32), ("retry_delay", ctypes.c_uint32), ("info", ctypes.c_uint32),
        ("duration", ctypes.c_uint32), ("response_len", ctypes.c_uint32), ("din_resid", ctypes.c_int32),
        ("dout_resid", ctypes.c_int32), ("generated_tag", ctypes.c_uint64), ("spare_out", ctypes.c_uint32),
        ("padding", ctypes.c_uint32),
    ]

def find_dev():
    for p in ["/dev/ufs-bsg", "/dev/ufs-bsg0", "/dev/bsg/ufs-bsg", "/dev/bsg/ufs-bsg0"]:
        if os.path.exists(p):
            return p
    for d in ["/dev", "/dev/bsg"]:
        for n in sorted(os.listdir(d)):
            if "ufs-bsg" in n:
                return os.path.join(d, n)
    raise SystemExit("ufs-bsg no encontrado")

def query(value, write):
    req = bytearray(36); rsp = bytearray(40)
    req[0:4] = struct.pack("=I", 0x16)
    req[4] = 0x16
    req[9] = 0x81 if write else 0x01
    req[16] = 0x04 if write else 0x03
    req[17] = 0x00
    req[24:28] = struct.pack(">I", value)
    req_buf = (ctypes.c_ubyte * 36).from_buffer(req)
    rsp_buf = (ctypes.c_ubyte * 40).from_buffer(rsp)
    sg = SgIoV4()
    sg.guard = ord('Q'); sg.protocol = 0; sg.subprotocol = 2
    sg.request_len = 36; sg.request = ctypes.addressof(req_buf)
    sg.response = ctypes.addressof(rsp_buf); sg.max_response_len = 40; sg.timeout = 15000
    path = find_dev()
    fd = os.open(path, os.O_RDWR if write else os.O_RDONLY)
    try:
        fcntl.ioctl(fd, 0x2285, sg)
    finally:
        os.close(fd)
    res = struct.unpack_from("=i", rsp, 0)[0]
    if sg.info or res or sg.device_status or sg.transport_status or sg.driver_status:
        raise SystemExit(f"UFS BSG error info={sg.info} res={res} dev={sg.device_status} trans={sg.transport_status} drv={sg.driver_status}")
    return struct.unpack_from(">I", rsp, 28)[0]

if __name__ == "__main__":
    if len(sys.argv) == 1 or sys.argv[1] == "get":
        print(query(0, False))
    elif sys.argv[1] == "set" and len(sys.argv) == 3:
        v = int(sys.argv[2]); query(v, True); print(query(0, False))
    else:
        raise SystemExit("uso: set_ufs_lun.py [get|set 1|2]")
