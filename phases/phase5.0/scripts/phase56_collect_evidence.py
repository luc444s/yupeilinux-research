#!/usr/bin/env python3
"""Retrieve a device-side Checkpoint 5.6 result directory into evidence/.
Usage: phase56_collect_evidence.py <remote-dir> <other-prefix> [--json-prefix P]
  basename starts with phase5.6_: keep basename unless --json-prefix given
  other files: saved as <other-prefix><basename>
"""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import phase56_remote as r

BASE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
EV = os.path.join(BASE, "evidence")

def main():
    args = sys.argv[1:]
    if len(args) < 2:
        sys.exit(__doc__)
    remote_dir, other_prefix = args[0], args[1]
    json_prefix = None
    if "--json-prefix" in args:
        json_prefix = args[args.index("--json-prefix") + 1]
    listing = r.run_script("find %s -maxdepth 1 -type f | sort" % remote_dir, timeout=30)
    files = [x.strip() for x in listing.splitlines() if x.strip().startswith(remote_dir + "/")]
    print("retrieving %d files from %s" % (len(files), remote_dir))
    for rf in files:
        base = os.path.basename(rf)
        if base.startswith("phase5.6_"):
            if json_prefix:
                dst = os.path.join(EV, json_prefix + base[len("phase5.6_"):])
            else:
                dst = os.path.join(EV, base)
        else:
            dst = os.path.join(EV, other_prefix + base)
        n = r.get(rf, dst, timeout=120)
        print("  %s -> %s (%d)" % (base, os.path.basename(dst), n))

if __name__ == "__main__":
    main()
