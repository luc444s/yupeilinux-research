#!/usr/bin/env python3
"""Checkpoint 5.6 device upload/run/retrieve helper (USB or WLAN telnet).
Usage:
  phase56_remote.py run <script-file> [timeout] [host] [port]
  phase56_remote.py upload <local> <remote>
  phase56_remote.py get <remote> <local>
  phase56_remote.py getdir <remote-dir> <local-dir>
"""
import base64, json, os, socket, sys, time

USB_HOST, USB_PORT = "172.16.42.1", 23
WLAN_HOST, WLAN_PORT = "192.168.18.59", 2323

def _connect(host, port):
    s = socket.create_connection((host, port), timeout=8)
    deadline = time.time() + 6
    buf = b""
    s.settimeout(0.3)
    while time.time() < deadline:
        try:
            c = s.recv(65536)
            if not c:
                break
            buf += c
            if b"# " in buf or b"$ " in buf:
                return s, buf
        except socket.timeout:
            continue
    return s, buf

def run_script(script, timeout=60, host=USB_HOST, port=USB_PORT):
    s, _ = _connect(host, port)
    s.sendall(b"stty -echo; : > /tmp/_yupei.b64\n")
    time.sleep(0.1)
    try:
        while True:
            s.settimeout(0.1); s.recv(65536)
    except Exception:
        pass
    b64 = base64.b64encode(script.encode()).decode()
    for i in range(0, len(b64), 3000):
        s.sendall(("echo %s >> /tmp/_yupei.b64\n" % b64[i:i+3000]).encode())
        time.sleep(0.002)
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
    if idx >= 0:
        text = text[:idx]
    return text.replace("\r", "")

def upload(local, remote, timeout=60, host=USB_HOST, port=USB_PORT):
    data = base64.b64encode(open(local, "rb").read()).decode()
    scr = ": > /tmp/_up.b64\n"
    for i in range(0, len(data), 3000):
        scr += "echo %s >> /tmp/_up.b64\n" % data[i:i+3000]
    scr += "base64 -d /tmp/_up.b64 > %s && rm /tmp/_up.b64 && chmod +x %s && wc -c %s\n" % (remote, remote, remote)
    return run_script(scr, timeout=timeout, host=host, port=port)

def get(remote, local, timeout=120, host=USB_HOST, port=USB_PORT):
    sentinel = "__FILE_BEGIN__"
    sentinel2 = "__FILE_END__"
    out = run_script("echo %s; base64 %s; echo %s\n" % (sentinel, remote, sentinel2),
                     timeout=timeout, host=host, port=port)
    a = out.rfind(sentinel)
    b = out.rfind(sentinel2)
    if a < 0 or b < 0 or b <= a:
        raise RuntimeError("retrieve failed for %s: %r" % (remote, out[:200]))
    body = out[a+len(sentinel):b]
    raw = base64.b64decode("".join(body.split()))
    os.makedirs(os.path.dirname(os.path.abspath(local)), exist_ok=True)
    with open(local, "wb") as f:
        f.write(raw)
    return len(raw)

def getdir(remote_dir, local_dir, timeout=240, host=USB_HOST, port=USB_PORT):
    listing = run_script("find %s -maxdepth 2 -type f | sort\n" % remote_dir, timeout=30, host=host, port=port)
    files = []
    for line in listing.splitlines():
        line = line.strip()
        if line.startswith(remote_dir + "/"):
            files.append(line)
    os.makedirs(local_dir, exist_ok=True)
    for rf in files:
        rel = os.path.relpath(rf, remote_dir)
        dst = os.path.join(local_dir, rel)
        n = get(rf, dst, timeout=timeout, host=host, port=port)
        print("got %s -> %s (%d bytes)" % (rf, dst, n))
    return files

if __name__ == "__main__":
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    cmd = sys.argv[1]
    if cmd == "run":
        script = open(sys.argv[2]).read()
        timeout = float(sys.argv[3]) if len(sys.argv) > 3 else 60
        host = sys.argv[4] if len(sys.argv) > 4 else USB_HOST
        port = int(sys.argv[5]) if len(sys.argv) > 5 else USB_PORT
        sys.stdout.write(run_script(script, timeout=timeout, host=host, port=port))
    elif cmd == "upload":
        print(upload(sys.argv[2], sys.argv[3]))
    elif cmd == "get":
        print(get(sys.argv[2], sys.argv[3]))
    elif cmd == "getdir":
        host = sys.argv[5] if len(sys.argv) > 5 else USB_HOST
        port = int(sys.argv[6]) if len(sys.argv) > 6 else USB_PORT
        getdir(sys.argv[2], sys.argv[3], host=host, port=port)
    else:
        sys.exit(__doc__)
