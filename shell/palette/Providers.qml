import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Bluetooth
import Quickshell.Networking
import Quickshell.Services.UPower
import qs

// The palette's built-in providers (boards HPalette, HLauncherGlass). A row is a plain object:
// title and note, an icon (`icon` from the canvas's set, or `app`, an app icon), `run`,
// and optionally `second` (ctrl+↵), `argument` (Tab), `keyHint`, `body` and `actions` for
// the preview, `keep` to leave the palette open after it runs.
Item {
    id: root

    property string query
    property string mode: "all"
    // The setting whose value is being chosen, after Tab.
    property var step: null
    property var clipboard: []
    // The pictures in clipboard history: [{id, mime, path, bytes, time}].
    property var clipImages: []
    property var recent: []
    property var answer: null
    // What mod+z would undo, newest first, for `> undo`.
    property var undo: []
    // logind's sleep and idle inhibitors, for `> awake`.
    property var awake: []
    // What the address books answered: {query, items: [{name, email, phone, source}]}.
    property var contacts: ({ query: "", items: [] })
    // What each provider file answered: file → {query, rows}.
    property var answers: ({})

    signal say(string text, string icon, bool urgent)
    signal openMode(string mode)
    signal enterStep(var setting)

    readonly property var rows: build(query.trim(), mode, step, clipboard, recent, answer, Pocod.notifications, Pocod.config, Pocod.dnd, Pocod.unread, answers)
    // Provider files that work and are on (board HProviders).
    readonly property var files: Pocod.providers.filter(p => p.enabled && !p.draft && p.problems.length === 0)
    // Built-in providers turned off in Settings › Providers, by prefix.
    readonly property var off: Pocod.config.palette?.off ?? []

    // A provider file's result as a row; its actions are on ↵, ctrl+↵ and ctrl+c.
    function fileRow(p, r, score) {
        const run = key => () => Pocod.call("providers.run", { file: p.file, key: key, item: r.item }, reply => {
                if (reply.error)
                    root.say(reply.error, "alert", true);
            });
        const has = key => p.type === "actions" ? key === "enter" : !!p.actions?.[key];
        const label = key => p.type === "actions" ? "Run" : ({ open: "Open", copy: "Copy" })[(p.actions[key] ?? "").split(" ")[0]] ?? "Run";
        return {
            key: "",
            kind: "prov",
            title: r.title,
            note: [r.note, p.name].filter(x => x).join("  "),
            icon: r.icon || p.icon,
            score: score,
            m: { score: score, at: -1, len: 0 },
            run: has("enter") ? run("enter") : null,
            second: has("ctrl+enter") ? { label: label("ctrl+enter"), run: run("ctrl+enter") } : null,
            copy: has("ctrl+c") ? run("ctrl+c") : null,
            actions: (has("enter") ? [{ label: label("enter"), key: "↵" }] : []).concat(has("ctrl+enter") ? [{ label: label("ctrl+enter"), key: "ctrl+↵" }] : [], has("ctrl+c") ? [{ label: label("ctrl+c"), key: "ctrl+c" }] : [])
        };
    }

    // The rows `file` answered for `q`, if its answer is for this query.
    function answered(file, q) {
        const a = answers[file];
        return a && a.query === q ? a.rows : [];
    }

    // Settings `> theme dark` sets without a window (board HSettingsGlass).
    readonly property var settings: [
        { id: "skin", title: "Skin", key: "appearance.skin", icon: "sliders", choices: ["calm", "glass"] },
        { id: "theme", title: "Theme", key: "appearance.theme", icon: "moon", choices: ["dark", "light", "auto"] },
        { id: "motion", title: "Motion", key: "appearance.motion", icon: "sparkle", choices: ["full", "reduced", "off"] },
        { id: "keycaps", title: "Keycaps", key: "appearance.keys", icon: "key", choices: ["pc", "mac"] },
        { id: "strip", title: "Peek strip", key: "strip.mode", icon: "window", choices: ["hidden", "events", "always"] },
        { id: "accent", title: "Accent", key: "appearance.accent", icon: "sliders", choices: [], own: "the skin's own" }
    ]

    function get(config, key) {
        return key.split(".").reduce((v, k) => v?.[k], config);
    }

    // Prefix, word start, anywhere, then letters in order; null when it doesn't match.
    function match(text, q) {
        if (q === "")
            return { score: 0, at: -1, len: 0 };
        const t = text.toLowerCase(), l = q.toLowerCase();
        const i = t.indexOf(l);
        if (i === 0)
            return { score: 3, at: 0, len: l.length };
        if (i > 0)
            return { score: /[\s\-_./:]/.test(t[i - 1]) ? 2 : 1, at: i, len: l.length };
        if ((Pocod.config.palette?.matching ?? "fuzzy") === "exact")
            return null;
        let j = 0;
        for (const c of t)
            if (c === l[j])
                j++;
        return j === l.length ? { score: 0.5, at: -1, len: 0 } : null;
    }

    function ui(fields) {
        return () => Pocod.call("ui", fields);
    }

    function commands() {
        const c = (id, title, icon, keyHint, run, extra) => Object.assign({ key: "cmd:" + id, kind: "cmd", title: title, icon: icon, keyHint: keyHint, run: run, note: "" }, extra);
        const e = Pocod.controls.espresso;
        const wifi = Networking.devices.values.find(d => d.type === DeviceType.Wifi)?.networks.values.find(n => n.connected) ?? null;
        const adapter = Bluetooth.defaultAdapter;
        const btBlocked = !adapter || adapter.state === BluetoothAdapterState.Blocked;
        const connected = adapter ? adapter.devices.values.filter(d => d.connected).length : 0;
        const profiles = ["power-saver", "balanced"].concat(PowerProfiles.hasPerformanceProfile ? ["performance"] : []);
        const profile = ["power-saver", "balanced", "performance"][PowerProfiles.profile] ?? "balanced";
        return [
            c("settings", "Settings", "sliders", "", ui({ surface: "settings" }), { words: "preferences" }),
            c("undo", "Undo", "restart", "mod+z", () => Pocod.call("undo", {}), { note: undo.length > 0 ? undo[0].label : "Nothing to undo" }),
            c("permanent", "Make permanent", "check", "", ui({ surface: "settings", do: "permanent" }), { words: "git commit" }),
            c("push", "Push settings", "upload", "", () => Pocod.call("permanent.push", {})),
            c("notifications", "Notifications", "bell", "mod+n", ui({ surface: "panel", column: "notifications" }), { note: Pocod.unread + " unread" }),
            c("calendar", "Calendar", "calendar", "", ui({ surface: "panel", column: "calendar" })),
            c("controls", "Controls", "sliders", "mod+c", ui({ surface: "panel", column: "controls" }), { words: "control center quick settings toggles" }),
            c("peek", "Peek strip", "window", "mod+b", ui({ surface: "peek" })),
            c("dnd", "Do not disturb", "moon", "mod+d", () => Pocod.call("dnd.toggle", {}), { note: Pocod.dnd ? "On" : "Off", toggle: Pocod.dnd }),
            // The notes are the Controls tiles' own values (ControlsColumn.qml allToggles): keep them in step.
            c("wifi", "Wi-Fi", "wifi", "", Networking.wifiHardwareEnabled ? () => Pocod.call("wifi.enable", { on: !Networking.wifiEnabled }) : null, { note: !Networking.wifiHardwareEnabled ? "Blocked (rfkill)" : !Networking.wifiEnabled ? "Off" : wifi?.name ?? "Not connected", toggle: Networking.wifiEnabled, words: "wifi wireless network internet" }),
            c("bt", "Bluetooth", "bluetooth", "", btBlocked ? null : () => Pocod.call("bt.power", { adapter: adapter.dbusPath, on: !adapter.enabled }), { note: !adapter ? "No adapter" : btBlocked ? "Blocked (rfkill)" : !adapter.enabled ? "Off" : connected > 0 ? connected + " connected" : "On", toggle: adapter?.enabled ?? false, words: "bt headphones" }),
            c("espresso", "Espresso", e.mode === 2 ? "doppio" : e.mode === 1 ? "espresso" : "cupidle", "", () => Pocod.call("espresso.toggle", {}), { note: e.mode === 0 ? "Off" : [e.mode === 2 ? "Double" : "On", ({ "1h": "for 1 hour", "3h": "for 3 hours", plugged: "while plugged in" })[e.until]].filter(s => s).join(", "), toggle: e.mode > 0, words: "caffeine awake keep sleep idle inhibit" }),
            c("night", "Night light", "sun", "", () => Pocod.call("nightlight.toggle", {}), { note: Pocod.controls.nightlight ? (({ sun: "Sunset to sunrise", always: "Always on" })[Pocod.config.nightlight?.schedule ?? "sun"] ?? `${Pocod.config.nightlight?.from ?? "19:30"} to ${Pocod.config.nightlight?.to ?? "07:00"}`) : "Off", toggle: Pocod.controls.nightlight, words: "warm blue light wlsunset night shift" }),
            c("power", "Power", "bolt", "", () => Pocod.call("power.set", { profile: profiles[(profiles.indexOf(profile) + 1) % profiles.length] }), { note: ({ "power-saver": "Saver", balanced: "Balanced", performance: "Performance" })[profile], words: "profile saver balanced performance battery" }),
            c("clear", "Clear notifications", "trash", "", () => Pocod.call("notif.clear", {})),
            c("lock", "Lock", "lock", "mod+l", () => Pocod.call("session.lock", {})),
            c("suspend", "Suspend", "moon", "", () => Pocod.call("session.suspend", {})),
            c("session", "Session menu", "power", "mod+esc", ui({ surface: "session" }), { words: "log out restart reboot shut down power off" }),
            c("player", "Player", "music", "mod+.", ui({ surface: "player" }), { note: Media.active ? (Media.active.trackTitle || Media.active.identity) : "Nothing is playing" }),
            c("voice", "Voice", "mic", "mod+v", () => root.openMode("voice"), { keep: true }),
            c("chars", "Emoji & characters", "sparkle", "mod+;", () => root.openMode("chars"), { keep: true, words: "emoji symbols special characters unicode compose accents" }),
            c("clip", "Clipboard", "clipboard", "", () => root.openMode("clip"), { keep: true, words: "cb history copy paste" }),
            c("phone", "Pair a phone", "phone", "", ui({ surface: "pair" })),
            c("activity", "Activity", "cube", "ctrl+shift+esc", () => root.openMode("activity"), { keep: true, words: "task manager processes cpu memory" }),
            c("services", "Scripts & services", "terminal", "", () => root.openMode("services"), { keep: true, words: "systemd scripts timers autostart login" }),
            c("awake", "Keeping it awake", "espresso", "", () => root.openMode("awake"), { keep: true, words: "espresso inhibitors sleep idle" }),
            c("screenshot", "Screenshot", "region", "", ui({ surface: "capture" }), { words: "capture region window screen" }),
            c("record", "Record the screen", "record", "", ui({ surface: "capture", kind: "video" }), { words: "video screencast capture" }),
            c("inspect", "Inspect", "eye", "mod+shift+i", ui({ surface: "inspect" }), { words: "inspector what is this" }),
            c("overview", "Overview", "grid", "mod+o", () => Pocod.call("niri.action", { action: { ToggleOverview: {} } }), { words: "workspaces windows" })
        ].filter(r => !(r.key === "cmd:chars" && off.includes(";")) && !(r.key === "cmd:clip" && off.includes("cb"))).concat(Pocod.phone.phones[0]?.wifi !== true ? [] : [
            // Only while the phone is on Wi-Fi, which sending needs (board HContinuity);
            // Tether can't ring an iPhone.
            c("phonesend", "Send a file to " + Pocod.phone.phones[0].name, "upload", "", () => Pocod.call("phone.send", {}), { words: "phone iphone share" }),
            c("phoneclip", "Send the clipboard to " + Pocod.phone.phones[0].name, "clipboard", "", () => Pocod.call("phone.clipboard", {}), { words: "phone iphone paste copy" })
        ]);
    }

    function settingRows(q, config) {
        const rows = [];
        const words = q.split(/\s+/);
        for (const s of settings) {
            const current = get(config, s.key) || (s.id === "accent" ? "the skin's own" : "");
            const named = words.length > 1 && match(s.title, words[0])?.score >= 1 || words[0] === s.id;
            if (named && words.length > 1) {
                // `theme da` offers the values that match `da`.
                const arg = words.slice(1).join(" ");
                const values = valuesFor(s, arg);
                for (const v of values)
                    rows.push(valueRow(s, v, current, 2.5));
            } else {
                const m = match(s.title, q);
                if (m)
                    rows.push({ key: "set:" + s.id, kind: "cmd", title: s.title, icon: s.icon, note: current, m: m, score: m.score, argument: s, keep: true, run: () => root.enterStep(s), actions: [{ label: "Choose a value", key: "↵" }] });
            }
        }
        return rows;
    }

    // The values a setting offers for `q`: its choices, or a typed colour and the skin's own.
    function valuesFor(s, q) {
        if (s.choices.length > 0)
            return s.choices.filter(v => match(v, q));
        return (/^#[0-9a-fA-F]{6}$/.test(q) ? [q] : []).concat(match(s.own, q) ? [""] : []);
    }

    function valueRow(s, value, current, score) {
        return {
            key: "",
            kind: "cmd",
            title: s.title + " → " + (value || s.own),
            icon: s.icon,
            note: (value || s.own) === (current || s.own) ? "current" : "",
            score: score,
            m: { score: score, at: -1, len: 0 },
            run: () => Pocod.call("config.set", { key: s.key, value: value }),
            actions: [{ label: "Set it", key: "↵" }]
        };
    }

    // niri's windows, most recently focused first, with the workspace each is on; without niri (headless), the toplevels.
    function windowRows() {
        const niri = Pocod.niri;
        if (niri.windows.length === 0)
            return ToplevelManager.toplevels.values.map(t => ({
                        key: "win:" + t.appId,
                        kind: "win",
                        title: t.title || t.appId,
                        note: t.appId,
                        app: t.appId,
                        run: () => t.activate(),
                        second: { label: "Close", run: () => t.close() },
                        actions: [{ label: "Go there", key: "↵" }, { label: "Close", key: "ctrl+↵" }]
                    }));
        const act = action => () => Pocod.call("niri.action", { action: action });
        const recent = (a, b) => (b.focus_timestamp?.secs ?? -1) - (a.focus_timestamp?.secs ?? -1) || (b.focus_timestamp?.nanos ?? 0) - (a.focus_timestamp?.nanos ?? 0);
        return niri.windows.slice().sort(recent).map(w => {
            const ws = niri.workspaces.find(s => s.id === w.workspace_id);
            const place = !ws ? "" : w.is_floating ? `floating on workspace ${ws.idx}` : ws.name ? `${ws.name} (workspace ${ws.idx})` : `workspace ${ws.idx}`;
            const app = DesktopEntries.heuristicLookup(w.app_id ?? "")?.name ?? w.app_id ?? "";
            return {
                key: "win:" + w.app_id,
                kind: "win",
                title: w.title || app,
                note: [app, place].filter(x => x).join("  "),
                words: app,
                app: w.app_id,
                run: act({ FocusWindow: { id: w.id } }),
                second: { label: "Close", run: act({ CloseWindow: { id: w.id } }) },
                actions: [{ label: "Go there", key: "↵" }, { label: "Close", key: "ctrl+↵" }]
            };
        });
    }

    function appRows() {
        const argv = command => command.filter(a => !/^%[a-zA-Z]$/.test(a)).map(a => a.replace(/%%/g, "%"));
        const launch = (entry, command) => () => Pocod.call("launch", { argv: (entry.runInTerminal ? ["xdg-terminal-exec"] : []).concat(argv(command)) });
        return DesktopEntries.applications.values.filter(e => !e.noDisplay).map(e => ({
                    key: "app:" + e.id,
                    kind: "app",
                    title: e.name,
                    note: e.genericName || "Application",
                    words: [e.genericName, ...e.keywords].join(" "),
                    app: e.icon,
                    body: e.comment,
                    run: launch(e, e.command),
                    second: e.actions.length > 0 ? { label: e.actions[0].name, run: launch(e, e.actions[0].command) } : null,
                    actions: [{ label: "Open", key: "↵" }].concat(e.actions.slice(0, 1).map(a => ({ label: a.name, key: "ctrl+↵" })))
                }));
    }

    function notificationRows(notifications) {
        return notifications.slice().reverse().map(n => {
            const def = n.actions.find(a => a[0] === "default");
            const other = n.actions.find(a => a[0] !== "default");
            return {
                key: "",
                kind: "notif",
                id: n.id,
                title: n.summary,
                note: n.app + "  " + Qt.formatDate(new Date(n.time * 1000), "ddd") + " " + Clock.time(new Date(n.time * 1000)),
                app: n.icon || n.app,
                body: n.body,
                unread: n.unread,
                run: def ? () => Pocod.call("notif.action", { n: n.id, key: "default" }) : null,
                second: other ? { label: other[1], run: () => Pocod.call("notif.action", { n: n.id, key: other[0] }) } : null,
                actions: (def ? [{ label: def[1] && def[1] !== "default" ? def[1] : "Open", key: "↵" }] : []).concat(other ? [{ label: other[1], key: "ctrl+↵" }] : [], [{ label: "Dismiss", key: "del" }, { label: "Clear all", key: "shift+del" }])
            };
        });
    }

    // `> undo`: the list mod+z walks back through; a row undoes everything down to it.
    function undoRows() {
        const ago = t => {
            const m = Math.round((Date.now() / 1000 - t) / 60);
            return m < 1 ? "now" : m + " min ago";
        };
        return undo.map((u, i) => ({
                    key: "",
                    kind: "cmd",
                    title: u.label,
                    note: u.source + "  " + ago(u.time),
                    icon: u.icon,
                    keyHint: i === 0 ? "mod+z" : "",
                    m: { score: 0, at: -1, len: 0 },
                    run: () => Pocod.call("undo", { count: i + 1 }),
                    actions: [{ label: i === 0 ? "Undo" : `Undo ${i + 1} actions`, key: "↵" }]
                }));
    }

    // `> awake`: every sleep and idle inhibitor, the shell's own Espresso first. Del releases
    // Espresso; another app's inhibitor goes when the app does.
    function awakeRows() {
        const e = Pocod.controls.espresso;
        const mine = e.mode > 0 ? [{
                key: "",
                kind: "awake",
                title: "Espresso",
                note: (e.mode === 2 ? "Double" : "On") + (e.until === "plugged" ? ", while plugged in" : ""),
                icon: e.mode === 2 ? "doppio" : "espresso",
                keyHint: e.mode === 2 ? "sleep, lid" : "sleep",
                release: () => Pocod.call("espresso.set", { mode: 0, until: e.until }),
                run: () => Pocod.call("espresso.set", { mode: 0, until: e.until }),
                actions: [{ label: "Turn it off", key: "↵" }, { label: "Release", key: "del" }]
            }] : [];
        return mine.concat(awake.filter(i => i.who !== "poco").map(i => ({
                        key: "",
                        kind: "awake",
                        title: DesktopEntries.heuristicLookup(i.who)?.name ?? i.who,
                        note: i.why,
                        app: i.who,
                        keyHint: i.what.replace(/:/g, ", "),
                        run: () => root.openMode("activity"),
                        actions: [{ label: "Show in Activity", key: "↵" }]
                    })));
    }

    function clipRows(items) {
        const pictures = clipImages.map(i => ({
                    key: "",
                    kind: "clip",
                    title: "Image, " + (i.bytes >= 1048576 ? (i.bytes / 1048576).toFixed(1) + " MB" : Math.max(1, Math.round(i.bytes / 1024)) + " KB"),
                    note: "",
                    icon: "image",
                    image: "file://" + i.path,
                    run: () => Pocod.call("clip.copy_image", { image: i.id }),
                    actions: [{ label: "Copy", key: "↵" }]
                }));
        return items.map(text => ({
                    key: "",
                    kind: "clip",
                    title: text.trim().split("\n")[0],
                    note: text.split("\n").length > 1 ? text.split("\n").length + " lines" : "",
                    icon: "clipboard",
                    body: text,
                    run: () => Pocod.call("clip.copy", { text: text }),
                    actions: [{ label: "Copy", key: "↵" }]
                })).concat(pictures);
    }

    // "Search the web" when nothing matches (`palette.web`).
    function webRow(q) {
        return {
            key: "",
            kind: "cmd",
            title: "Search the web for “" + q + "”",
            icon: "globe",
            m: { score: 0, at: -1, len: 0 },
            run: () => Pocod.call("launch", { argv: ["xdg-open", "https://duckduckgo.com/?q=" + encodeURIComponent(q)] }),
            actions: [{ label: "Search", key: "↵" }]
        };
    }

    function answerRow(answer) {
        return {
            key: "",
            kind: "calc",
            title: answer.text,
            note: answer.expr,
            icon: "calc",
            score: 4,
            body: answer.expr + " = " + answer.text,
            run: () => Pocod.call("clip.copy", { text: answer.text }),
            actions: [{ label: "Copy the answer", key: "↵" }]
        };
    }

    // Filters and ranks `rows` by `q`; ties keep the providers' order.
    function byName(rows) {
        return rows.map(r => Object.assign(r, { m: { score: 0, at: -1, len: 0 } })).sort((a, b) => a.title.localeCompare(b.title));
    }

    // Loose matching: every word of the query is somewhere in the title or the row's words.
    function looseMatch(r, q) {
        const text = (r.title + " " + (r.words ?? "")).toLowerCase();
        return q.toLowerCase().split(/\s+/).every(w => text.includes(w)) ? { score: 0.3, at: -1, len: 0 } : null;
    }

    function ranked(rows, q, recent) {
        const keys = (Pocod.config.palette?.learn ?? true) ? recent.map(r => r.key) : [];
        const matching = Pocod.config.palette?.matching ?? "fuzzy";
        return rows.map((r, i) => {
            const m = r.m ?? match(r.title, q) ?? (r.words && matching !== "exact" ? (match(r.words, q) ? { score: 0.4, at: -1, len: 0 } : null) : null) ?? (matching === "loose" ? looseMatch(r, q) : null);
            return m ? Object.assign(r, { m: m, score: (r.score ?? m.score) + (keys.includes(r.key) ? 0.5 : 0), order: i }) : null;
        }).filter(r => r).sort((a, b) => b.score - a.score || a.order - b.order);
    }

    function build(q, mode, step, clipboard, recent, answer, notifications, config_, dnd, unread, answers_) {
        const config = Pocod.config;
        if (step) {
            const current = get(config, step.key);
            return valuesFor(step, q).map(v => Object.assign(valueRow(step, v, current, 0), { title: v || step.own, m: match(v || step.own, q) }));
        }
        if (mode === "cmd" && /^undo\b/.test(q))
            return undoRows();
        if (mode === "cmd")
            return ranked(commands().concat(settingRows(q, config)), q, recent);
        if (mode === "find")
            return ranked(windowRows(), q, q === "" ? [] : recent);
        if (mode === "apps")
            return q === "" ? byName(appRows()) : ranked(appRows(), q, recent);
        if (mode === "notif")
            return ranked(notificationRows(notifications), q, []);
        if (mode === "clip")
            return ranked(clipRows(clipboard), q, []);
        if (mode === "awake")
            return ranked(awakeRows(), q, []);
        if (mode === "calc")
            return answer && answer.expr === q ? [answerRow(answer)] : [];
        if (mode === "contacts")
            return contacts.items.map(c => ({
                        key: "",
                        kind: "contact",
                        title: c.name || c.email,
                        note: [c.email || c.phone, c.source].filter(x => x).join("  "),
                        icon: "note",
                        m: { score: 0, at: -1, len: 0 },
                        run: c.email ? () => Pocod.call("launch", { argv: ["xdg-open", "mailto:" + c.email] }) : null,
                        second: c.email ? { label: "Copy the address", run: () => Pocod.call("clip.copy", { text: c.email }) } : null,
                        actions: (c.email ? [{ label: "Write an email", key: "↵" }, { label: "Copy the address", key: "ctrl+↵" }] : [])
                    }));
        if (mode.startsWith("prov:")) {
            const p = files.find(f => f.file === mode.slice(5));
            return p ? answered(p.file, q).map(r => fileRow(p, r, 0)) : [];
        }
        if (mode === "voice")
            return [{ key: "", kind: "cmd", title: "Just type instead", icon: "keyboard", m: { score: 0, at: -1, len: 0 }, keep: true, run: () => root.openMode("all") }];
        if (mode !== "all")
            return [];
        const all = (off.includes(">") ? [] : commands()).concat(off.includes("/") ? [] : windowRows(), off.includes(".") ? [] : appRows());
        if (q === "") {
            // Recent things first, as the board's empty palette shows, then every app.
            const known = recent.map(r => all.find(row => row.key === r.key)).filter(r => r).slice(0, 4);
            return known.concat(byName(appRows().filter(a => !known.some(r => r.key === a.key)))).map(r => Object.assign(r, { m: { score: 0, at: -1, len: 0 } }));
        }
        // Provider files in mixed results: "top" ones above everything, "normal" ones ranked.
        const mixed = [].concat(...files.filter(p => p.mixed !== "prefix").map(p => answered(p.file, q).map(r => fileRow(p, r, p.mixed === "top" ? 3.5 : match(r.title, q)?.score ?? 0.6))));
        const rows = ranked(all.concat(settingRows(q, config), mixed), q, recent);
        const found = (answer && answer.expr === q && !off.includes("=") ? [answerRow(answer)] : []).concat(rows).slice(0, 50);
        return found.length === 0 && Pocod.config.palette?.web === true ? [webRow(q)] : found;
    }
}
