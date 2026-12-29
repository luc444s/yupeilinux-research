// yupei-session-manager: minimal org.gnome.SessionManager for the standalone
// Debian GNOME Shell session. It provides GNOME Shell's power menu and the
// RegisterClient hooks gsd-media-keys uses. Adapted from archpad's implementation
// for the Debian GNOME 48 / GJS stack.
// Run with: gjs -m /usr/lib/yupei/yupei-session-manager.js
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';

const IFACE = `<node><interface name="org.gnome.SessionManager">
  <method name="Logout"><arg type="u" direction="in"/></method>
  <method name="Shutdown"/>
  <method name="Reboot"/>
  <method name="Suspend"/>
  <method name="CanShutdown"><arg type="u" direction="out"/></method>
  <method name="CanReboot"><arg type="u" direction="out"/></method>
  <method name="CanSuspend"><arg type="u" direction="out"/></method>
  <method name="IsInhibited"><arg type="u" direction="in"/><arg type="b" direction="out"/></method>
  <method name="RegisterClient"><arg type="s" direction="in"/><arg type="s" direction="in"/><arg type="o" direction="out"/></method>
  <method name="UnregisterClient"><arg type="o" direction="in"/></method>
  <property name="SessionIsActive" type="b" access="read"/>
  <signal name="InhibitorAdded"><arg type="o"/></signal>
  <signal name="InhibitorRemoved"><arg type="o"/></signal>
</interface></node>`;

const CLIENT_IFACE = `<node><interface name="org.gnome.SessionManager.ClientPrivate">
  <method name="QueryEndSession"><arg type="u" direction="in"/></method>
  <method name="EndSession"><arg type="u" direction="in"/></method>
  <method name="CancelEndSession"><arg type="u" direction="in"/></method>
  <method name="Stop"/>
  <signal name="EndSessionResponse"><arg type="b"/><arg type="s"/></signal>
</interface></node>`;

const AVAILABLE = 3, UNAVAILABLE = 0;
const PRESENCE_IFACE = `<node><interface name="org.gnome.SessionManager.Presence">
  <method name="SetStatus"><arg type="u" direction="in"/></method>
  <method name="GetStatus"><arg type="u" direction="out"/></method>
  <signal name="StatusChanged"><arg type="u"/></signal>
  <property name="status" type="u" access="read"/>
</interface></node>`;

const PRESENCE_AVAILABLE = 0;
const PRESENCE_IDLE = 3;

const DIALOG_LOGOUT = 0, DIALOG_SHUTDOWN = 1, DIALOG_RESTART = 2;

const bus = Gio.DBus.session;
const clients = new Map();
let clientSeq = 0;

function run(argv) {
    print(`yupei-session-manager: ${argv.join(' ')}`);
    try {
        Gio.Subprocess.new(argv, Gio.SubprocessFlags.NONE);
    } catch (e) {
        logError(e, `running ${argv[0]}`);
    }
}

function logout() {
    run(['pkill', '-x', 'gnome-shell']);
}

function openDialog(type) {
    bus.call('org.gnome.Shell', '/org/gnome/SessionManager/EndSessionDialog',
        'org.gnome.SessionManager.EndSessionDialog', 'Open',
        new GLib.Variant('(uuuao)', [type, 0, 60, []]),
        null, Gio.DBusCallFlags.NONE, -1, null, (conn, res) => {
            try {
                conn.call_finish(res);
            } catch (e) {
                logError(e, 'opening the end-session dialog');
            }
        });
}


// --- Session presence + screen blanking -------------------------------------
//
// The real gnome-session daemon is not installed in this minimal Debian
// GNOME Shell session.  gnome-shell creates its ScreenShield only when GDM is
// available (LoginManager.canLock()), so GNOME's usual idle -> ScreenSaver ->
// gsd-power blank chain is absent here.  Implement the session side directly:
// read org.gnome.desktop.session idle-delay, watch Mutter's idle time, blank
// the panel through Mutter DisplayConfig PowerSaveMode=3 at the configured
// time, keep the panel off on touches, and only re-arm after an external
// power/lid wake.  Also export Presence so the session
// behaves like gnome-session for any client that queries it.
const sessionSettings = new Gio.Settings({schema_id: 'org.gnome.desktop.session'});
let presenceStatus = PRESENCE_AVAILABLE;
let blankedByUs = false;
let blankedAtMs = 0;
let ignoreUntilMs = 0;
let idleCallInFlight = false;

let presenceExported = null;

function setPresenceStatus(value) {
    if (presenceStatus === value)
        return;
    presenceStatus = value;
    if (presenceExported) {
        presenceExported.emit_signal('StatusChanged', new GLib.Variant('(u)', [presenceStatus]));
        presenceExported.emit_property_changed('status', new GLib.Variant('u', presenceStatus));
    }
    print(`yupei-session-manager: presence status ${presenceStatus}`);
}

const presenceImpl = {
    SetStatus(value) { setPresenceStatus(value); },
    GetStatus() { return presenceStatus; },
    get status() { return presenceStatus; },
};

function setPowerSaveMode(mode) {
    bus.call('org.gnome.Mutter.DisplayConfig', '/org/gnome/Mutter/DisplayConfig',
        'org.freedesktop.DBus.Properties', 'Set',
        new GLib.Variant('(ssv)',
            ['org.gnome.Mutter.DisplayConfig', 'PowerSaveMode', new GLib.Variant('i', mode)]),
        null, Gio.DBusCallFlags.NONE, 1500, null, (conn, res) => {
            try {
                conn.call_finish(res);
            } catch (e) {
                logError(e, `setting DisplayConfig PowerSaveMode=${mode}`);
            }
        });
}

function readDpms() {
    try {
        const [ok, bytes] = GLib.file_get_contents('/sys/class/drm/card0-DSI-1/dpms');
        if (!ok)
            return 'Unknown';
        let text = '';
        for (let i = 0; i < bytes.length; i++)
            text += String.fromCharCode(bytes[i]);
        text = text.trim();
        return text || 'Unknown';
    } catch (e) {
        return 'Unknown';
    }
}

function freezeGsdPower() {
    // gsd-power's own idle monitor calls DisplayConfig PowerSaveMode=0 on
    // user activity/backlight_enable, which would let touchscreen taps unblank
    // the idle-blanked panel.  Freeze it while our idle blank is active; resume
    // it only on an explicit external wake (power button / lid open).
    run(['/usr/bin/pkill', '-STOP', '-x', 'gsd-power']);
}

function resumeGsdPower() {
    run(['/usr/bin/pkill', '-CONT', '-x', 'gsd-power']);
}

function handleIdleTime(idleMs) {
    const delaySec = sessionSettings.get_uint('idle-delay');
    const delayMs = delaySec * 1000;

    if (blankedByUs) {
        // Touches/pen/mouse while the panel is off must NOT wake it: this is
        // intentional idle blanking.  Only an explicit external unblank
        // (power button through yupei-powerkey, or lid open) changes DPMS to
        // On; in that case re-arm the idle watch for the next cycle.
        if (Date.now() - blankedAtMs > 2500 && readDpms() !== 'Off') {
            blankedByUs = false;
            blankedAtMs = 0;
            const delaySec = sessionSettings.get_uint('idle-delay');
            ignoreUntilMs = Date.now() + Math.max(delaySec, 1) * 1000;
            resumeGsdPower();
            setPresenceStatus(PRESENCE_AVAILABLE);
            print('yupei-session-manager: panel unblanked externally; idle watch restarted');
        }
        return;
    }

    if (Date.now() < ignoreUntilMs)
        return;

    if (delaySec > 0 && idleMs >= delayMs) {
        blankedByUs = true;
        blankedAtMs = Date.now();
        setPresenceStatus(PRESENCE_IDLE);
        setPowerSaveMode(3);
        freezeGsdPower();
        print(`yupei-session-manager: idle ${Math.round(idleMs / 1000)}s >= ${delaySec}s; blanking panel (touch does not wake)`);
    }
}

function pollIdleTime() {
    if (idleCallInFlight)
        return;
    idleCallInFlight = true;
    bus.call('org.gnome.Mutter.IdleMonitor', '/org/gnome/Mutter/IdleMonitor/Core',
        'org.gnome.Mutter.IdleMonitor', 'GetIdletime', null, null,
        Gio.DBusCallFlags.NONE, 500, null, (conn, res) => {
            idleCallInFlight = false;
            try {
                const [idleMs] = conn.call_finish(res).deepUnpack();
                handleIdleTime(Number(idleMs));
            } catch (e) {
                // Mutter may not be ready yet; next 1s tick retries.
            }
        });
}

const impl = {
    Logout(mode) {
        if (mode === 0)
            openDialog(DIALOG_LOGOUT);
        else
            logout();
    },
    Shutdown() { openDialog(DIALOG_SHUTDOWN); },
    Reboot() { openDialog(DIALOG_RESTART); },
    Suspend() {},
    CanShutdown() { return AVAILABLE; },
    CanReboot() { return AVAILABLE; },
    CanSuspend() { return UNAVAILABLE; },
    IsInhibited(flags) { return false; },
    RegisterClient(appId, startupId) {
        const path = `/org/gnome/SessionManager/Client${++clientSeq}`;
        const client = Gio.DBusExportedObject.wrapJSObject(CLIENT_IFACE, {
            QueryEndSession() {},
            EndSession() {},
            CancelEndSession() {},
            Stop() {},
        });
        client.export(bus, path);
        clients.set(path, client);
        print(`yupei-session-manager: registered client ${appId || '?'} at ${path}`);
        return path;
    },
    UnregisterClient(path) {
        const client = clients.get(path);
        if (client) {
            client.unexport();
            clients.delete(path);
        }
    },
    get SessionIsActive() { return true; },
};

const exported = Gio.DBusExportedObject.wrapJSObject(IFACE, impl);
exported.export(bus, '/org/gnome/SessionManager');
presenceExported = Gio.DBusExportedObject.wrapJSObject(PRESENCE_IFACE, presenceImpl);
presenceExported.export(bus, '/org/gnome/SessionManager/Presence');

const actions = {
    ConfirmedShutdown: ['systemctl', 'poweroff'],
    ConfirmedReboot: ['systemctl', 'reboot'],
};
for (const [signal, argv] of Object.entries(actions)) {
    bus.signal_subscribe(null, 'org.gnome.SessionManager.EndSessionDialog', signal,
        '/org/gnome/SessionManager/EndSessionDialog', null, Gio.DBusSignalFlags.NONE,
        () => run(argv));
}
bus.signal_subscribe(null, 'org.gnome.SessionManager.EndSessionDialog', 'ConfirmedLogout',
    '/org/gnome/SessionManager/EndSessionDialog', null, Gio.DBusSignalFlags.NONE, () => logout());

Gio.bus_own_name_on_connection(bus, 'org.gnome.SessionManager', Gio.BusNameOwnerFlags.REPLACE,
    () => print('yupei-session-manager: owns org.gnome.SessionManager'),
    () => { print('yupei-session-manager: lost org.gnome.SessionManager'); loop.quit(); });

if (readDpms() !== 'Off')
    resumeGsdPower();

const loop = new GLib.MainLoop(null, false);
GLib.timeout_add_seconds(GLib.PRIORITY_DEFAULT, 1, () => {
    pollIdleTime();
    return GLib.SOURCE_CONTINUE;
});
loop.run();
