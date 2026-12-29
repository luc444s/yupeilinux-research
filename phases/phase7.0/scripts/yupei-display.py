# Phase 7.0 display control helper (Mutter DisplayConfig PowerSaveMode)
#!/usr/bin/env python3
"""Safe display control through the running Mutter (Wayland) DisplayConfig D-Bus.
Usage: yupei-display.py status | set-refresh 60|120 | blank | unblank
Must run as the session user (yupei) with DBUS_SESSION_BUS_ADDRESS/XDG_RUNTIME_DIR set."""
import json, os, sys
import gi
from gi.repository import Gio, GLib

DEST = "org.gnome.Mutter.DisplayConfig"
PATH = "/org/gnome/Mutter/DisplayConfig"
IFACE = "org.gnome.Mutter.DisplayConfig"
CONNECTOR = "DSI-1"
# DisplayConfig method enum: 0=verify, 1=temporary, 2=persistent
METHOD_TEMPORARY = 1

def bus():
    addr = os.environ.get("DBUS_SESSION_BUS_ADDRESS")
    if not addr:
        raise SystemExit("DBUS_SESSION_BUS_ADDRESS not set")
    return Gio.DBusConnection.new_for_address_sync(
        addr, Gio.DBusConnectionFlags.AUTHENTICATION_CLIENT |
              Gio.DBusConnectionFlags.MESSAGE_BUS_CONNECTION, None, None)

def call(conn, iface, method, params, reply_type=None):
    return conn.call_sync(DEST, PATH, iface, method, params, reply_type,
                          Gio.DBusCallFlags.NONE, -1, None).unpack()

def get_state(conn):
    serial, monitors, logical, props = call(conn, IFACE, "GetCurrentState", None)
    return serial, monitors, logical, props

def get_powersave(conn):
    v = conn.call_sync(DEST, PATH,
                       "org.freedesktop.DBus.Properties", "Get",
                       GLib.Variant("(ss)", (IFACE, "PowerSaveMode")), None,
                       Gio.DBusCallFlags.NONE, -1, None).unpack()[0]
    return int(v)

def set_powersave(conn, mode):
    conn.call_sync(DEST, PATH,
                   "org.freedesktop.DBus.Properties", "Set",
                   GLib.Variant("(ssv)", (IFACE, "PowerSaveMode", GLib.Variant("i", mode))),
                   None, Gio.DBusCallFlags.NONE, -1, None)

def parse_monitors(monitors):
    out = []
    for m in monitors:
        key, modes, props = m
        conn, vendor, product, serial = key
        ml = []
        current = None
        for mode in modes:
            mid, w, h, refresh, scale, scales, mprops = mode
            cur = bool(mprops.get("is-current")) if isinstance(mprops, dict) else False
            entry = {"id": mid, "w": w, "h": h, "refresh": round(float(refresh), 2), "current": cur}
            ml.append(entry)
            if cur:
                current = entry
        out.append({"connector": conn, "vendor": vendor, "product": product,
                    "serial": serial, "current": current,
                    "modes": [{"id": x["id"], "refresh": x["refresh"], "current": x["current"]} for x in ml]})
    return out

def do_status(conn):
    serial, monitors, logical, props = get_state(conn)
    return {"serial": serial, "powersave_mode": get_powersave(conn),
            "monitors": parse_monitors(monitors),
            "logical_monitors": [list(x) for x in logical]}

def do_set_refresh(conn, hz):
    serial, monitors, logical, props = get_state(conn)
    target = None
    for m in monitors:
        key, modes, mprops = m
        if key[0] != CONNECTOR:
            continue
        for mode in modes:
            mid, w, h, refresh, scale, scales, mdprops = mode
            if abs(float(refresh) - hz) < 0.5:
                target = mid
                break
    if not target:
        raise SystemExit("no %s mode at %s Hz" % (CONNECTOR, hz))
    # Build logical_monitors for ApplyMonitorsConfig:
    # a(iiduba(ssa{sv})) = [(x, y, scale, transform, primary, [(connector, mode_id, {})])]
    cur_monitors_by_connector = {}
    for m in monitors:
        key, modes, mprops = m
        cur_mode = None
        for mode in modes:
            if mode[6].get("is-current"):
                cur_mode = mode[0]
        cur_monitors_by_connector[key[0]] = cur_mode or target
    cur_monitors_by_connector[CONNECTOR] = target
    lm = []
    for entry in logical:
        x, y, scale, transform, primary, mons, lprops = entry
        # each mon in logical is (connector, vendor, product, serial) 4-tuple
        first_conn = mons[0][0] if mons else CONNECTOR
        lm.append((x, y, scale, transform, primary,
                   [(first_conn, cur_monitors_by_connector.get(first_conn, target), {})]))
    # GVariant text for complex nested types is simpler and exact:
    lm_text = "[" + ",".join(
        "(%d,%d,%r,%d,%s,[('%s','%s',@a{sv} {})])" % (x, y, sc, tr, "true" if pr else "false", c, mid)
        for (x, y, sc, tr, pr, c, mid) in
        [(e[0], e[1], e[2], e[3], e[4], e[5][0][0], cur_monitors_by_connector[e[5][0][0]]) for e in logical]
    ) + "]"
    params_text = "(uint32 %d, uint32 %d, %s, @a{sv} {})" % (serial, METHOD_TEMPORARY, lm_text)
    params = GLib.Variant.parse(GLib.VariantType("(uua(iiduba(ssa{sv}))a{sv})"), params_text, None, None)
    conn.call_sync(DEST, PATH, IFACE, "ApplyMonitorsConfig", params, None,
                   Gio.DBusCallFlags.NONE, -1, None)
    return {"applied_refresh_hz": hz, "mode_id": target}

def main():
    if len(sys.argv) < 2:
        raise SystemExit(__doc__)
    conn = bus()
    cmd = sys.argv[1]
    if cmd == "status":
        print(json.dumps(do_status(conn), indent=1))
    elif cmd == "set-refresh":
        print(json.dumps(do_set_refresh(conn, float(sys.argv[2]))))
    elif cmd == "blank":
        set_powersave(conn, 3)
        print(json.dumps({"powersave_mode": get_powersave(conn)}))
    elif cmd == "unblank":
        set_powersave(conn, 0)
        print(json.dumps({"powersave_mode": get_powersave(conn)}))
    else:
        raise SystemExit("unknown command " + cmd)

if __name__ == "__main__":
    main()
