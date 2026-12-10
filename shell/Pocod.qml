pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// The shell's only way to change anything: JSON lines to pocod on $XDG_RUNTIME_DIR/poco.sock.
// The shell holds nothing it would lose on restart; on reconnect it subscribes again.
Singleton {
    id: root

    property var config: ({})
    property var problems: []
    // The notification history, oldest first, and do not disturb.
    property var notifications: []
    property bool dnd: false
    // Muted apps and conversations: {app, who, until}.
    property var mutes: []
    // Espresso, night light and backlight levels: {espresso: {mode, until, last}, nightlight, kelvin, tint (outputs wlsunset can't reach), screen, keyboard}.
    property var controls: ({ espresso: { mode: 0, until: "forever", last: 1 }, nightlight: false, kelvin: null, tint: [], screen: null, keyboard: null, camera: [] })
    // The app Activity names in the strip for keeping the CPU busy: {key, name, cpu, minutes, history}.
    property var hot: null
    // CPU or memory pressure is high (PSI, read by pocod): Theme turns motion off.
    property bool busy: false
    // Scripts, services and login apps (board HServices): {items, system, problems}.
    property var services: ({ items: [], system: 0, problems: [] })
    // niri's windows and workspaces (its IPC's own fields) and whether the overview is open.
    property var niri: ({ windows: [], workspaces: [], overview: false, layouts: { names: [], current: 0 } })
    // niri's config.kdl, which Settings edits: {path, exists, writable, problem (why not), values (by
    // setting key)}.
    property var niriConfig: ({ path: "", exists: false, writable: false, problem: "", values: ({}) })
    // A resolution or scale niri runs but config.kdl doesn't have yet, until it is kept or goes back after
    // 15 s: {output, old, new ({mode: {w, h, mhz}, scale}), until (unix seconds)}; null when none.
    property var displaysPending: null
    // Provider files (board HProviders): each file's fields, status and recent errors.
    property var providers: []
    // rules.toml (board HCustomize): {name, when, then, active} in words, and its problems.
    property var rules: ({ items: [], problems: [] })
    // The dictionaries `define.dictionaries` lists (board HLauncherGlass): {name, state (ready,
    // queued, downloading or failed), percent, error, words, bytes}.
    property var dictionaries: []
    // Screen casts through poco's portal (board HPortals): {id, app, what}.
    property var casts: []
    // The phone and AirPods through Tether (boards HContinuity, HHeadphones): {running,
    // phones: [{id, name, via, connected, wifi (sending works), bluetooth_link, battery, battery_step (a
    // 20% step), bluetooth, reason, notifications, clipboard}], nearby: [{id, name, via}], airpods: {enabled, name, left, right, case,
    // mode, in_ear, ear_pause, busy}, code: the last one-time code}. A battery level of -1
    // isn't reported.
    property var phone: ({ running: false, phones: [], nearby: [], airpods: { enabled: false }, code: null })
    readonly property string configDir: (Quickshell.env("XDG_CONFIG_HOME") || Quickshell.env("HOME") + "/.config") + "/poco"
    // The shell runs from a checkout instead of the Nix store or the folder poco-shell links overrides into.
    readonly property bool dev: !Quickshell.shellDir.startsWith("/nix/store/") && Quickshell.shellDir.replace(/\/$/, "") !== Quickshell.env("XDG_RUNTIME_DIR") + "/poco-shell"
    readonly property string providersDir: configDir + "/providers"
    readonly property string overrideDir: configDir + "/override"
    readonly property int unread: notifications.filter(n => n.unread).length
    readonly property bool connected: socket.connected

    // Every event pocod sends, e.g. {"event":"show","surface":"palette"}.
    signal event(var msg)

    property int nextId: 1
    property var pending: ({})

    function call(op, fields, done) {
        const id = nextId++;
        if (done)
            pending[id] = done;
        socket.write(JSON.stringify(Object.assign({ id: id, op: op }, fields)) + "\n");
        socket.flush();
    }

    function receive(msg) {
        if (msg.event === "config") {
            config = msg.config;
            problems = msg.problems;
        } else if (msg.event === "notifications") {
            notifications = msg.items;
            dnd = msg.dnd;
            mutes = msg.mutes ?? [];
        } else if (msg.event === "controls") {
            controls = msg;
        } else if (msg.event === "niri") {
            niri = msg;
        } else if (msg.event === "niriconfig") {
            niriConfig = msg;
        } else if (msg.event === "displays") {
            displaysPending = msg.pending;
        } else if (msg.event === "pressure") {
            busy = msg.busy;
        } else if (msg.event === "activity") {
            hot = msg.hot;
        } else if (msg.event === "services") {
            services = msg;
        } else if (msg.event === "providers") {
            providers = msg.items;
        } else if (msg.event === "rules") {
            rules = msg;
        } else if (msg.event === "dictionaries") {
            dictionaries = msg.items;
        } else if (msg.event === "phones") {
            phone = msg;
        } else if (msg.event === "casts") {
            casts = msg.items;
        }
        if (msg.event !== undefined) {
            event(msg);
            return;
        }
        const done = pending[msg.id];
        delete pending[msg.id];
        if (done)
            done(msg);
    }

    Socket {
        id: socket

        path: Quickshell.env("XDG_RUNTIME_DIR") + "/poco.sock"
        connected: true
        onConnectedChanged: {
            root.pending = {};
            if (connected)
                root.call("subscribe", {});
        }
        parser: SplitParser {
            onRead: line => root.receive(JSON.parse(line))
        }
    }

    Timer {
        interval: 1000
        repeat: true
        running: !socket.connected
        onTriggered: socket.connected = true
    }
}
