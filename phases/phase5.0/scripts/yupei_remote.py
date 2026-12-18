#!/usr/bin/env python3
"""Run a script on the Xiaomi Pad 8 Debian rootfs over the USB-NCM telnet console.
Usage: yupei_remote.py <local-script> [timeout-seconds]
Prints the script's stdout/stderr (minus console transport noise)."""
import base64, socket, sys, time
HOST, PORT = "172.16.42.1", 23

def drain(s, t=0.4):
    s.settimeout(t)
    out = b""
    while True:
        try:
            c = s.recv(65536)
            if not c:
                break
            out += c
        except socket.timeout:
            break
        except OSError:
            break
    return out

def connect():
    s = socket.create_connection((HOST, PORT), timeout=8)
    deadline = time.time() + 6
    buf = b""
    while time.time() < deadline:
        buf += drain(s, 0.3)
        if b"# " in buf or b"$ " in buf:
            return s, buf
    return s, buf

def run_script(script, timeout=60):
    s, _ = connect()
    s.sendall(b"stty -echo; : > /tmp/_yupei.b64\n")
    drain(s, 0.3)
    b64 = base64.b64encode(script.encode()).decode()
    for i in range(0, len(b64), 3000):
        s.sendall(("echo %s >> /tmp/_yupei.b64\n" % b64[i:i+3000]).encode())
        time.sleep(0.005)
    sentinel = "__YUPEI_DONE_%d__" % int(time.time() * 1000)
    s.sendall(("base64 -d /tmp/_yupei.b64 > /tmp/_yupei.sh && sh /tmp/_yupei.sh 2>&1; echo %s\n" % sentinel).encode())
    out = b""
    deadline = time.time() + timeout
    s.settimeout(0.5)
    while time.time() < deadline:
        try:
            c = s.recv(65536)
            if not c:
                break
            out += c
            if sentinel.encode() in out:
                break
        except socket.timeout:
            continue
    try:
        s.sendall(b"stty echo\nexit\n")
    except OSError:
        pass
    s.close()
    text = out.decode(errors="replace")
    idx = text.rfind(sentinel)
    return text[:idx] if idx >= 0 else text

if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit("usage: yupei_remote.py <script> [timeout]")
    with open(sys.argv[1]) as f:
        script = f.read()
    timeout = float(sys.argv[2]) if len(sys.argv) > 2 else 60
    sys.stdout.write(run_script(script, timeout))
