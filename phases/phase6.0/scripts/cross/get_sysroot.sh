#!/bin/bash
set -euo pipefail
dpkg --add-architecture arm64
apt-get update -qq
ROOT_PKGS="libc6-dev:arm64 libglib2.0-dev:arm64 libexpat1-dev:arm64 libdbus-1-dev:arm64 libpipewire-0.3-dev:arm64 libasound2-dev:arm64 libyaml-dev:arm64 libbsd-dev:arm64 liblzma-dev:arm64"
apt-cache depends --recurse --no-recommends --no-suggests --no-conflicts --no-breaks --no-replaces --no-enhances $ROOT_PKGS 2>/dev/null > /tmp/deps.txt
python3 - <<'PY' > /tmp/specs.txt
seen=set()
for line in open('/tmp/deps.txt'):
    s=line.strip()
    if not s or s.startswith('|') or ' ' in s:
        continue
    seen.add(s)
arm={x[:-6] for x in seen if x.endswith(':arm64')}
specs=sorted(x for x in seen if x.endswith(':arm64'))
# Bare entries whose base also has an :arm64 entry are just apt's native entry;
# bare entries without an arm64 sibling are architecture-independent packages.
specs += sorted(x for x in seen if ':' not in x and x not in arm)
print('\n'.join(specs))
PY
rm -rf /work/debs /work/sysroot
mkdir -p /work/debs /work/sysroot
cd /work/debs
mapfile -t specs < /tmp/specs.txt
echo "downloading ${#specs[@]} packages"
# Download in batches so a single missing candidate does not abort everything.
printf '%s\n' "${specs[@]}" | xargs -n 30 -d '\n' apt-get download > /work/debs-download.log 2>&1 || true
count=0; kept=0
for f in /work/debs/*.deb; do
    count=$((count+1))
    arch=$(dpkg-deb -f "$f" Architecture)
    if [ "$arch" = "arm64" ] || [ "$arch" = "all" ]; then
        dpkg-deb -x "$f" /work/sysroot
        kept=$((kept+1))
    fi
done
echo "debs=$count extracted=$kept"
ls /work/sysroot/usr/include/glib-2.0/glib.h /work/sysroot/usr/lib/aarch64-linux-gnu/pkgconfig/libpipewire-0.3.pc /work/sysroot/usr/aarch64-linux-gnu/lib/libc.so /work/sysroot/lib/aarch64-linux-gnu/libc.so.6 2>&1 || true
