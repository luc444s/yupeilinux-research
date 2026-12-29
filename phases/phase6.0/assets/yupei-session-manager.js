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

const loop = new GLib.MainLoop(null, false);
loop.run();
