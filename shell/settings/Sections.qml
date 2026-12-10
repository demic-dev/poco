import QtQuick
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Networking
import Quickshell.Services.Pipewire
import Quickshell.Services.UPower
import qs

// What each Settings section holds (boards HSettingsGlass, HSettingsSections, HUsage).
// A row with `key` reads and writes that line of config.toml; `get`/`set` rows reach a
// service instead; `set` gets the value and a callback for pocod's reply, which a slow row
// passes on so a failure shows. `off` rows aren't built yet: they show the board's value, dimmed.
QtObject {
    id: root

    required property var win
    // GNOME Online Accounts (board HAccounts): {running, items: [{path, provider, name, who, services, attention}]}.
    property var goa: ({ running: false, items: [] })
    // The add form's fields, changed in place while you type, so the page isn't rebuilt (and
    // the field doesn't lose the keyboard) on every key; only an error rebuilds it.
    readonly property var form: ({ server: "", user: "", password: "" })
    property string formError: ""
    // The Compose keys of the cheat sheet's glyphs, by position. Kept here, not in the sheet: the
    // page is rebuilt on every config change, and a new sheet would show codes until its reply.
    property var composeKeys: []
    // Calendars in Evolution Data Server, and the link being added (changed in place, like `form`).
    property var calendars: ({ running: false, items: [] })
    readonly property var link: ({ at: "", name: "" })
    property string linkError: ""
    property string forgetError: ""
    // Saved Wi-Fi networks from pocod, [{ssid, autojoin, uuid, security}]; null until the first answer.
    property var saved: null
    property string netError: ""
    // The open network's wifi.details, with its `ssid`, or {ssid, failed}; null until the first answer.
    // `ipMode` is "manual" while Manual is chosen and nothing is saved yet.
    property var details: null
    property string ipMode: ""
    // Network & Bluetooth: the lists opened past their first three rows, the Search buttons
    // pressed (Quickshell shows unsaved networks only while its scanner runs, which the window
    // starts for `wifiSearched`), the one running, and why the last one failed.
    property bool allSaved: false
    property bool allDevices: false
    property bool wifiSearched: false
    property bool searchingWifi: false
    property string searchError: ""
    property bool btSearched: false
    // The network being joined (its name) and how the last join failed ({ssid, why}). Until
    // NetworkManager has the network up or gives up, 30 s at most.
    property string joining: ""
    property var joinFailed: ({ ssid: "", why: "" })
    property int joinTicks: 0
    // The device being paired, how the last pairing failed, and the question BlueZ asks
    // ({kind: "confirm" or "show", device, code}, from the bt.agent event).
    property string pairing: ""
    property var pairFailed: ({ device: "", why: "" })
    property var agent: null
    // The join page's choices, which rebuild it, and its fields, changed in place like `form`.
    property string joinSecurity: "psk"
    property string joinMethod: "peap"
    property string joinInner: "mschapv2"
    readonly property var joinForm: ({ ssid: "", password: "", identity: "", anonymous: "", ca: "", domain: "", cert: "", key: "", keyPassword: "" })
    // Set while Bluetooth is visible to others, which only lasts while the Network page is open.
    property bool madeVisible: false
    // The button whose request runs ("signin", "calendar", "remove"), so it says so and a second
    // click waits. Read only inside a row's `pending`: reading it while building a page would
    // rebuild the page.
    property string waiting: ""
    // A choice's own page (win.device.pick): what you typed to filter it, the choice being
    // applied (its row's title), and why the last one failed. The failure shows above the rows
    // that open pages like it.
    property string pickQuery: ""
    property string pickWaiting: ""
    property string pickError: ""
    // From pocod, null until the first answer: xkb's layouts [{code, name}], {current, zones}
    // of timedated, and the default apps' {writable, why, rows}.
    property var xkb: null
    property var zones: null
    property var apps: null
    // Settings › Shortcuts, from pocod's keys.list: {poco, niri}, null until the first answer. What
    // the filter box holds and whether only clashes show are changed in place, like `form`.
    property var keys: null
    property string keyQuery: ""
    property bool onlyClashes: false
    // Settings › Displays, from pocod's displays.list: {outputs}, or {error} while niri can't be asked;
    // null until the first answer. The card selected, the output just dropped somewhere ({name, x,
    // y}, drawn there until niri agrees), Keep waiting for its answer and why it failed, and the
    // second now, which counts the 15 s down.
    property var displays: null
    property string shownOutput: ""
    property var dropped: null
    property bool keeping: false
    property string keepError: ""
    property int nowSec: Math.floor(Date.now() / 1000)
    // The name typed in Add a workspace, changed in place like `form`; reading `added` rebuilds
    // the page, which empties the field once the workspace is there.
    readonly property var workspaceDraft: ({ name: "" })
    property int added: 0
    // The last Export, Import or Reset that failed ({kind, text}), and Reset waiting for a second press.
    property var configFailed: ({ kind: "", text: "" })
    property bool resetArmed: false
    // Providers goa-daemon syncs for, with what each can do; the browser sign-ins it drives
    // itself through its own dialog, which poco can't open.
    readonly property var goaProviders: [
        { id: "owncloud", letter: "N", name: "Nextcloud", what: "Calendar, Contacts, Files", password: "App password" },
        { id: "google", letter: "G", name: "Google", what: "Mail, Calendar, Contacts, Files" },
        { id: "ms_graph", letter: "M", name: "Microsoft 365", what: "Mail, Calendar, Contacts, Files" },
        { id: "exchange", letter: "E", name: "Microsoft Exchange", what: "Mail, Calendar, Contacts" },
        { id: "imap_smtp", letter: "@", name: "IMAP and SMTP", what: "Mail", password: "Password" },
        { id: "webdav", icon: "server", name: "WebDAV", what: "Calendar, Contacts, Files", password: "Password" },
        { id: "kerberos", icon: "key", name: "Enterprise login (Kerberos)", what: "Tickets" }
    ]

    function addCalendar() {
        if (waiting !== "")
            return;
        waiting = "calendar";
        Pocod.call("calendar.add", { at: link.at, name: link.name }, r => {
            waiting = "";
            linkError = r.error ?? "";
            if (!r.error) {
                link.at = "";
                link.name = "";
            }
            win.refresh();
        });
    }

    // Settings › Online accounts › an account, or adding one.
    function account(a) {
        if (a.add) {
            const p = goaProviders.find(x => x.id === a.add);
            const set = (k, v) => form[k] = v;
            const signIn = () => {
                if (root.waiting !== "")
                    return;
                root.waiting = "signin";
                Pocod.call("accounts.add", { provider: p.id, server: form.server, user: form.user, password: form.password }, r => {
                    root.waiting = "";
                    root.formError = r.error ?? "";
                    if (!r.error) {
                        form.password = "";
                        root.win.device = null;
                        root.win.refresh();
                    }
                });
            };
            if (!p.password)
                return { icon: "globe", title: "Add " + p.name, sub: "Signs in in your browser", cols: [[note("globe", `${p.name} signs in in your browser, through GNOME Online Accounts' own dialog. poco can't open that dialog yet, so add it there; it shows up here once added.`, "")]] };
            const server = () => form.server.replace(/^https?:\/\//, "").replace(/\/.*$/, "");
            return { icon: "globe", title: "Add " + p.name, sub: p.id === "owncloud" ? "Self-hosted" : p.name, cols: [[
                        grp("", [
                            { t: "field", l: "Server", v: form.server, hint: p.id === "imap_smtp" ? "imap.example.org" : "cloud.example.org", set: v => set("server", v), done: signIn },
                            { t: "field", l: "Username", v: form.user, set: v => set("user", v), done: signIn },
                            { t: "field", l: p.password, v: form.password, secret: true, set: v => set("password", v), done: signIn }
                        ]),
                        root.formError !== "" ? note("alert", root.formError, "urgent") : null,
                        grp("", [
                            p.id === "owncloud" ? { t: "btn", l: "Never your main password", btn: "Create an app password", act: () => server() !== "" && root.open("https://" + server() + "/settings/user/security") } : null,
                            { t: "btn", l: "Sign in", btn: "Sign in", pending: () => root.waiting === "signin" ? "Signing in…" : "", act: signIn }
                        ].filter(x => x))
                    ].filter(x => x)], cap: p.id === "owncloud" ? "Never your main password. The link opens your server's security page in the browser, where you can create one and revoke it later." : "" };
        }
        const live = goa.items.find(x => x.path === a.path) ?? a;
        const names = { mail: ["note", "Mail"], calendar: ["calendar", "Calendar"], contacts: ["note", "Contacts"], files: ["folder", "Files"] };
        return { icon: "globe", title: live.name, sub: live.who, cols: [[
                    live.attention ? note("alert", "The sign-in expired. Sign in again in GNOME Online Accounts.", "urgent") : null,
                    grp("", Object.keys(live.services ?? {}).map(k => ({ t: "toggle", l: names[k][1], sub: k === "files" ? "In Files and the file chooser" : "", get: () => live.services[k], set: (on, done) => Pocod.call("accounts.set", { path: live.path, service: k, on: on }, r => {
                                    done(r);
                                    root.win.refresh();
                                }) }))),
                    grp("", [{ t: "value", l: "Signed in as", v: live.identity }]),
                    grp("", [{ t: "btn", l: "Remove account", btn: "Remove account", sub: "Drops the local copies of its calendars and contacts; nothing on the server is touched.", danger: true, pending: () => root.waiting === "remove" ? "Removing…" : "", act: () => {
                                    if (root.waiting !== "")
                                        return;
                                    root.waiting = "remove";
                                    Pocod.call("accounts.remove", { path: live.path }, () => {
                                        root.waiting = "";
                                        root.win.device = null;
                                        root.win.refresh();
                                    });
                                } }])
                ].filter(x => x)], cap: "Turn off what you don't want synced." };
    }

    // Apps the permission store allows for good (board HPortals): {app, what, table, id}.
    property var allowed: []

    // Tether follows one phone. A plain bool, so the page is rebuilt only when one is paired
    // or unpaired, not on every battery change.
    readonly property bool hasPhone: Pocod.phone.phones.length > 0
    readonly property var phone: Pocod.phone.phones[0] ?? null
    // The AirPods Tether reaches, as plain values, so a battery change doesn't rebuild the page.
    readonly property string podsAddress: Pocod.phone.airpods.address ?? ""
    readonly property bool tetherAirpods: Pocod.phone.airpods.enabled === true
    // The open headset's card in PipeWire: {current, profiles: [{index, label}], mic}.
    property var headset: ({ profiles: [], mic: "headset" })
    readonly property var sink: Pipewire.defaultAudioSink
    readonly property var source: Pipewire.defaultAudioSource
    readonly property var wifi: Networking.devices.values.find(d => d.type === DeviceType.Wifi) ?? null
    readonly property var adapter: Bluetooth.defaultAdapter
    readonly property real volumeMax: Pocod.config.sound?.over === true ? 1.5 : 1
    readonly property var profiles: ["power-saver", "balanced", "performance"]

    function minutes(s) {
        return s === 0 ? "Never" : `${s / 60} min`;
    }

    // Discoverable stays on only while the Network & Bluetooth page is open.
    function hideAgain() {
        if (!madeVisible)
            return;
        madeVisible = false;
        Pocod.call("bt.discoverable", { adapter: adapter?.dbusPath, on: false });
    }
    // Leaving the page for another section, or closing the window: the lists close again and the
    // searches stop.
    function leaveNetwork() {
        hideAgain();
        allSaved = false;
        allDevices = false;
        wifiSearched = false;
        btSearched = false;
        searchError = "";
    }

    // What an access point's security is called (board HSettingsSections: "Connected with WPA3").
    function securityName(type) {
        return ({ [WifiSecurityType.Open]: "Open", [WifiSecurityType.Owe]: "Enhanced Open", [WifiSecurityType.WpaPsk]: "WPA", [WifiSecurityType.Wpa2Psk]: "WPA2", [WifiSecurityType.Sae]: "WPA3", [WifiSecurityType.WpaEap]: "Enterprise", [WifiSecurityType.Wpa2Eap]: "Enterprise", [WifiSecurityType.Wpa3SuiteB192]: "WPA3 Enterprise", [WifiSecurityType.StaticWep]: "WEP", [WifiSecurityType.DynamicWep]: "WEP", [WifiSecurityType.Leap]: "LEAP" })[type] ?? "";
    }
    // What joining asks for: "open", "psk", "sae" or "eap"; "" for WEP and LEAP, which neither
    // the hardware nor iwd do.
    function joinKind(type) {
        return ({ [WifiSecurityType.Open]: "open", [WifiSecurityType.Owe]: "open", [WifiSecurityType.WpaPsk]: "psk", [WifiSecurityType.Wpa2Psk]: "psk", [WifiSecurityType.Sae]: "sae", [WifiSecurityType.WpaEap]: "eap", [WifiSecurityType.Wpa2Eap]: "eap", [WifiSecurityType.Wpa3SuiteB192]: "eap" })[type] ?? "";
    }
    // The networks the radio hears, one per name, strongest first.
    function heard() {
        const seen = new Set();
        return (wifi?.networks.values ?? []).filter(n => n.name !== "" && !seen.has(n.name) && seen.add(n.name)).sort((a, b) => b.signalStrength - a.signalStrength);
    }
    // The network the window waits for, to see it connect or fail.
    readonly property var waitingFor: joining === "" ? null : (wifi?.networks.values ?? []).find(n => n.name === joining) ?? null
    // Only a flip reaches the page, so a scan doesn't rebuild it.
    readonly property bool joinedNow: (wifi?.networks.values ?? []).some(n => n.connected && n.name === (win.device?.wifi ?? ""))
    onJoinedNowChanged: if (win.device?.wifi)
        loadDetails(win.device.wifi, false)

    function openNetwork(ssid) {
        netError = "";
        details = null;
        ipMode = "";
        win.device = { wifi: ssid };
    }
    // The join page of a network: `kind` is what it asks for, `label` how its security is named.
    function openJoin(ssid, kind, label, suite) {
        netError = "";
        joinFailed = { ssid: "", why: "" };
        Object.assign(joinForm, { ssid: "", password: "", identity: "", anonymous: "", ca: "", domain: "", cert: "", key: "", keyPassword: "" });
        joinSecurity = "psk";
        joinMethod = suite ? "tls" : "peap";
        joinInner = "mschapv2";
        win.device = { join: ssid, hidden: ssid === "", kind: kind, label: label, suite: suite === true };
    }
    function searchWifi() {
        if (searchingWifi)
            return;
        wifiSearched = true;
        searchingWifi = true;
        searchError = "";
        Pocod.call("wifi.scan", {}, r => {
            searchingWifi = false;
            searchError = r.error ?? "";
        });
    }
    function searchBluetooth() {
        if (adapter?.discovering)
            return;
        btSearched = true;
        Pocod.call("bt.discover", { adapter: adapter?.dbusPath });
    }

    // Asks pocod to join `ssid` with `args` (wifi.connect), then waits for NetworkManager, which
    // answers once it has begun; a failure after that comes from the network's own signal.
    function startJoin(ssid, args) {
        if (joining !== "")
            return;
        joining = ssid;
        joinTicks = 0;
        if (joinFailed.why !== "")
            joinFailed = { ssid: "", why: "" };
        Pocod.call("wifi.connect", Object.assign({ ssid: ssid }, args), r => {
            if (r.error)
                failJoin(r.error.startsWith("Can't read ") ? r.error : "Couldn't join");
        });
    }
    function failJoin(why) {
        joinFailed = { ssid: joining, why: why };
        joining = "";
    }
    // Every 500 ms while waiting.
    function joinStep() {
        if (waitingFor?.connected) {
            joining = "";
            win.refreshSaved();
            if (win.device?.join !== undefined)
                win.device = null;
        } else if (++joinTicks > 60) {
            failJoin("No answer");
        }
    }
    // The join page's Join: checks what it asks for, then joins.
    function submitJoin(d, kind) {
        const f = joinForm;
        const ssid = d.hidden ? f.ssid.trim() : d.join;
        const args = d.hidden ? { hidden: true, security: kind === "eap" ? "" : kind } : {};
        const missing = ssid === "" ? "Enter the network's name" : (kind === "psk" || kind === "sae") && f.password === "" ? "Enter the password" : kind === "eap" && f.identity.trim() === "" ? "Enter the username" : "";
        if (missing !== "") {
            joinFailed = { ssid: ssid, why: missing };
            return;
        }
        if (kind === "psk" || kind === "sae")
            args.psk = f.password;
        else if (kind === "eap")
            args.eap = { method: joinMethod, inner: joinMethod === "ttls" || joinMethod === "peap" ? joinInner : "", identity: f.identity, password: joinMethod === "tls" ? "" : f.password, anonymous: f.anonymous, ca: f.ca, domain: f.domain, cert: f.cert, key: f.key, key_password: f.keyPassword };
        startJoin(ssid, args);
    }

    function pairDevice(d) {
        if (pairing !== "")
            return;
        pairing = d.dbusPath;
        pairFailed = { device: "", why: "" };
        Pocod.call("bt.pair", { device: d.dbusPath }, r => {
            pairing = "";
            if (r.error)
                pairFailed = { device: d.dbusPath, why: Devices.btWhy(r.error) };
        });
    }
    function answerPairing(accept) {
        Pocod.call("bt.answer", { accept: accept });
        agent = null;
    }

    function loadDetails(ssid, resetMode) {
        Pocod.call("wifi.details", { ssid: ssid }, r => {
            if (win.device?.wifi !== ssid)
                return;
            delete r.id;
            if (r.error)
                netError = r.error;
            const d = r.error ? { failed: true } : r;
            d.ssid = ssid;
            if (JSON.stringify(d) !== JSON.stringify(details))
                details = d;
            if (resetMode)
                ipMode = "";
        });
    }
    // Changes the open network's settings (wifi.set); `done` gets the reply, else a failure shows
    // above the rows. The details are fetched again either way.
    function wifiSet(ssid, set, done) {
        Pocod.call("wifi.set", { ssid: ssid, set: set }, r => {
            if (done)
                done(r);
            else if (r.error)
                netError = r.error;
            loadDetails(ssid, true);
        });
    }

    // The slider's right end is the warmest light, 1700 K; its left end is 6500 K, none.
    function kelvin(f) {
        return 6500 - Math.round(f * 48) * 100;
    }

    // How a shortcut shows in a Key: the keys of poco's own `id`, or `fallback` until the list loads.
    function keyOf(id, fallback) {
        return keys?.poco.find(k => k.id === id)?.keys ?? fallback;
    }
    // The rows of one group of the Shortcuts page, through the filter box and "Show conflicts".
    function shortcuts(kind) {
        const q = keyQuery.trim().toLowerCase();
        return (keys?.[kind] ?? []).filter(k => (!onlyClashes || k.clash) && (q === "" || [k.label, k.action, k.combo, k.keys].some(t => (t ?? "").toLowerCase().includes(q))));
    }
    // Clashing combos, each counted once.
    function clashCount() {
        const rows = (keys?.poco ?? []).concat(keys?.niri ?? []).filter(k => k.clash);
        return new Set(rows.map(k => win.norm(k.combo))).size;
    }
    function sw(l, key, sub) {
        return { t: "toggle", l: l, key: key, sub: sub };
    }
    function seg(l, key, opts, sub) {
        return { t: "seg", l: l, key: key, sub: sub, opts: opts.map(o => Array.isArray(o) ? o : [o, o]) };
    }
    // A choice among fixed words that is a config key, as a picker.
    function cpick(l, key, choices, sub) {
        return pick(l, () => choices, () => win.value(key), (v, done) => Pocod.call("config.set", { key: key, value: v }, done), { sub: sub });
    }
    // A slider over min..max that writes `key` on release, snapped to `step`.
    function cslider(l, key, min, max, step, text) {
        const snap = f => Math.round((min + Math.round(f * (max - min) / step) * step) * 100) / 100;
        return { t: "slider", l: l, key: key, release: true, get: () => ((win.value(key) ?? min) - min) / (max - min), text: f => text(snap(f)), set: (f, done) => Pocod.call("config.set", { key: key, value: snap(f) }, done) };
    }
    // Chips over a list in config.toml: `items` are [id, label] pairs and the ids listed are on.
    // With `keepOne` the last one on can't be turned off.
    function chips(l, key, items, sub, keepOne) {
        const listed = () => win.value(key) ?? [];
        return { t: "chips", l: l, key: key, sub: sub, get: () => items.map(i => (listed().includes(i[0]) ? "*" : "") + i[1]), flip: name => {
                const id = items.find(i => i[1] === name)[0];
                const on = listed();
                if (!on.includes(id))
                    win.set(key, on.concat(id));
                else if (!keepOne || on.length > 1)
                    win.set(key, on.filter(x => x !== id));
            } };
    }
    // Rows of niri's config.kdl: the value comes from pocod's niriconfig event and a change goes
    // to niri.set, whose reply (niri's own words when it refuses) shows in the row.
    function nval(key) {
        return Pocod.niriConfig.values?.[key];
    }
    function nset(key) {
        return (value, done) => Pocod.call("niri.set", { key: key, value: value }, done);
    }
    function nsw(l, key, sub) {
        return { t: "toggle", l: l, sub: sub, why: true, get: () => nval(key) === true, set: nset(key) };
    }
    function nseg(l, key, opts, sub) {
        return { t: "seg", l: l, sub: sub, why: true, opts: opts.map(o => Array.isArray(o) ? o : [o, o]), get: () => nval(key), set: nset(key) };
    }
    // The slider is a fraction of min..max; it writes on release, snapped to `step`.
    function nslider(l, key, min, max, step, text) {
        const snap = f => Math.round((min + f * (max - min)) / step) * step;
        return { t: "slider", l: l, why: true, release: true, get: () => ((nval(key) ?? min) - min) / (max - min), text: f => text(Math.round(snap(f) * 100) / 100), set: (f, done) => nset(key)(Math.round(snap(f) * 100) / 100, done) };
    }
    // A row that opens a page listing `choices()`, [[label, value, sub?]]. `get()` is the value
    // now and `set(value, done)` changes it, calling `done(reply)` with pocod's answer. `extra`
    // may add `loading()` or `problem()`, which the row shows as its second line.
    function pick(l, choices, get, set, extra) {
        const label = () => {
            const v = get();
            return choices().find(c => c[1] === v)?.[0] ?? (v ? String(v) : "Not set");
        };
        const state = () => root.pickWaiting === l ? { sub: "Changing…", tone: "waiting" } : extra?.loading?.() ? { sub: "Loading…", tone: "waiting" } : extra?.problem?.() ? { sub: extra.problem(), tone: "urgent" } : ({});
        const list = choices();
        if (list.length === 1 && list[0][1] === get())
            return Object.assign({ t: "select", l: l, get: label, inert: true }, extra);
        return Object.assign({ t: "select", l: l, get: label, live: state, act: item => {
                if (root.pickWaiting !== "")
                    return;
                root.pickQuery = "";
                root.pickError = "";
                const n = choices().length;
                const p = { title: l, choices: choices, get: get, set: set, search: n > 12 };
                if (item && n >= 2 && n <= 12)
                    root.win.drop(item, "pick", p);
                else
                    root.win.device = { pick: p };
            } }, extra);
    }
    // Applies a choice from the page or the list over its row, and shows it waiting.
    function choose(p, value) {
        root.pickWaiting = p.title;
        root.pickQuery = "";
        root.win.device = null;
        p.set(value, r => {
            root.pickWaiting = "";
            root.pickError = r?.error ?? "";
        });
    }

    // The page of a choice: a search field above a long list, and the list with the current
    // value marked. Choosing applies it and goes back.
    function picker(p) {
        return {
            icon: "check",
            title: p.title,
            cols: [[
                    p.search ? grp("", [{ t: "field", l: "Search", v: "", hint: "Type to filter", autofocus: true, set: v => root.pickQuery = v }]) : null,
                    grp("", [{ t: "devices", list: () => {
                                const q = root.pickQuery.trim().toLowerCase();
                                return p.choices().filter(c => q === "" || c[0].toLowerCase().includes(q) || (c[2] ?? "").toLowerCase().includes(q)).map(c => ({ icon: "", radio: c[1] === p.get(), autofocus: !p.search && c[1] === p.get(), l: c[0], sub: c[2] ?? "", act: () => root.choose(p, c[1]) }));
                            } }])
                ].filter(x => x)]
        };
    }
    // Spread into a column that holds pick rows: why the last choice failed.
    readonly property var pickNote: pickError !== "" ? [note("alert", pickError, "urgent")] : []

    function loadDisplays() {
        Pocod.call("displays.list", {}, r => {
            delete r.id;
            if (JSON.stringify(r) !== JSON.stringify(displays))
                displays = r;
            const d = dropped;
            if (d && r.outputs?.some(o => o.name === d.name && o.x === d.x && o.y === d.y))
                dropped = null;
        });
    }

    // The outputs as drawn: the one just dropped sits where it was let go.
    function drawnOutputs() {
        const d = dropped;
        return (displays?.outputs ?? []).map(o => d && o.name === d.name ? Object.assign({}, o, { x: d.x, y: d.y }) : o);
    }
    function shownDisplay() {
        const list = displays?.outputs ?? [];
        return list.find(o => o.name === shownOutput) ?? list.find(o => o.name === Pocod.niriConfig.values?.["displays.main"]) ?? list[0] ?? null;
    }
    // Where `s` goes against `r`: on the `side` of it, lined up with (wantX, wantY) as far as the
    // two still share at least 100 px of edge.
    function placed(s, r, side, wantX, wantY) {
        const along = (want, from, size, other) => Math.round(Math.max(from - size + 100, Math.min(from + other - 100, want)));
        if (side === "left")
            return { x: r.x - s.lw, y: along(wantY, r.y, s.lh, r.lh) };
        if (side === "right")
            return { x: r.x + r.lw, y: along(wantY, r.y, s.lh, r.lh) };
        if (side === "up")
            return { x: along(wantX, r.x, s.lw, r.lw), y: r.y - s.lh };
        return { x: along(wantX, r.x, s.lw, r.lw), y: r.y + r.lh };
    }
    // The spot beside another output closest to where `s` was dropped (x, y: its top left).
    function snap(s, x, y) {
        let best = null;
        for (const r of drawnOutputs().filter(o => o.name !== s.name)) {
            for (const side of ["left", "right", "up", "down"]) {
                const p = placed(s, r, side, x, y);
                const d = (p.x - x) ** 2 + (p.y - y) ** 2;
                if (!best || d < best.d)
                    best = { x: p.x, y: p.y, d: d };
            }
        }
        return best;
    }
    // The arrow keys' way to move the card: past the nearest other output, to its `side`.
    function nudge(s, side) {
        const others = drawnOutputs().filter(o => o.name !== s.name);
        const mid = o => [o.x + o.lw / 2, o.y + o.lh / 2];
        const [sx, sy] = mid(s);
        const r = others.sort((a, b) => Math.hypot(mid(a)[0] - sx, mid(a)[1] - sy) - Math.hypot(mid(b)[0] - sx, mid(b)[1] - sy))[0];
        return r ? placed(s, r, side, r.x, r.y) : null;
    }
    function moveOutput(s, at) {
        if (!at || (at.x === s.x && at.y === s.y))
            return;
        pickError = "";
        dropped = { name: s.name, x: at.x, y: at.y };
        Pocod.call("displays.set", { output: s.name, position: { x: at.x, y: at.y } }, r => {
            if (!r.error)
                return;
            dropped = null;
            pickError = r.error;
        });
    }
    function keepDisplays() {
        if (keeping)
            return;
        keeping = true;
        keepError = "";
        Pocod.call("displays.keep", {}, r => {
            keeping = false;
            keepError = r.error ?? "";
        });
    }
    function sizeOf(m) {
        return `${m.w}x${m.h}`;
    }
    function hz(m) {
        return `${+(m.mhz / 1000).toFixed(2)} Hz`;
    }
    // Settings › Displays: Keep and Go back while a change waits, the arrangement, and the rows of
    // the selected output.
    function displayBlocks() {
        if (displays === null)
            return [{ t: "displays" }];
        if (displays.error)
            return [note("monitor", displays.error === "niri isn't running" ? "niri isn't running, so displays can't be read." : displays.error, displays.error === "niri isn't running" ? "" : "urgent")];
        const o = shownDisplay();
        const waiting = Pocod.displaysPending !== null;
        const out = o.name;
        const cur = o.modes[o.current] ?? null;
        const tryMode = (m, done) => Pocod.call("displays.try", { output: out, mode: { w: m.w, h: m.h, mhz: m.mhz } }, done);
        const sizes = () => [...new Map(o.modes.slice().sort((a, b) => b.w * b.h - a.w * a.h || b.mhz - a.mhz).map(m => [sizeOf(m), [`${m.w} × ${m.h}`, sizeOf(m), o.modes.some(x => x.preferred && sizeOf(x) === sizeOf(m)) ? "Recommended" : ""]])).values()];
        const rates = () => o.modes.filter(m => cur && m.w === cur.w && m.h === cur.h).sort((a, b) => b.mhz - a.mhz).map(m => [hz(m), m.mhz]);
        // The size's mode at the refresh rate in use, else its fastest.
        const bestAt = v => {
            const at = o.modes.filter(m => sizeOf(m) === v).sort((a, b) => b.mhz - a.mhz);
            return at.find(m => m.mhz === cur?.mhz) ?? at[0];
        };
        const many = displays.outputs.length > 1;
        return [
            waiting ? grp("", [
                { t: "btns", l: "Keep these settings?", autofocus: true, at: 1, live: () => root.keepError !== "" ? { sub: root.keepError, tone: "urgent" } : { sub: `Going back in ${Math.max(0, (Pocod.displaysPending?.until ?? 0) - root.nowSec)} s, or press Esc` }, btns: [
                        { btn: "Go back", act: () => Pocod.call("displays.revert", {}) },
                        { btn: "Keep", go: true, pending: () => root.keeping ? "Keeping…" : "", act: () => root.keepDisplays() }
                    ] }
            ]) : null,
            { t: "displays" },
            grp(out.startsWith("eDP") ? "Built-in display" : o.label, [
                pick("Resolution", sizes, () => cur ? sizeOf(cur) : "", (v, done) => tryMode(bestAt(v), done)),
                { t: "seg", l: "Scale", why: true, opts: [1, 1.25, 1.5, 2].map(f => [`${f}×`, f]), fmt: v => `${v}×`, get: () => o.scale, set: (v, done) => Pocod.call("displays.try", { output: out, scale: v }, done) },
                pick("Refresh rate", rates, () => cur?.mhz, (v, done) => tryMode({ w: cur.w, h: cur.h, mhz: v }, done)),
                o.vrr.supported ? { t: "toggle", l: "Variable refresh", why: true, get: () => o.vrr.on === true, set: (on, done) => Pocod.call("displays.set", { output: out, vrr: on }, done) } : null,
                many ? { t: "toggle", l: "Main display", sub: "Gets the strip and new windows", why: true, get: () => Pocod.niriConfig.values?.["displays.main"] === out, set: (on, done) => Pocod.call("displays.set", { output: out, main: on }, done) } : null
            ].filter(x => x))
        ].filter(x => x);
    }

    function loadXkb() {
        if (!xkb)
            Pocod.call("xkb.layouts", {}, r => xkb = r.items ?? []);
    }
    function loadZones() {
        Pocod.call("time.zones", {}, r => zones = r.error ? { current: "", zones: [], error: r.error } : { current: r.current, zones: r.zones });
    }
    function loadApps() {
        Pocod.call("apps.defaults", {}, r => {
            delete r.id;
            if (JSON.stringify(r) !== JSON.stringify(apps))
                apps = r;
        });
    }

    // Settings › Workspaces & windows: the named workspaces of config.kdl, in order.
    function workspaceNames() {
        return Pocod.niriConfig.values?.workspaces ?? [];
    }
    // One change at a time; why it failed shows above the rows, and `then` runs once it's done.
    function changeWorkspace(fields, then, done) {
        if (waiting !== "") {
            done?.({ error: "busy" });
            return;
        }
        pickError = "";
        waiting = "workspace";
        Pocod.call("niri.workspace", fields, r => {
            waiting = "";
            pickError = r.error ?? "";
            if (!r.error)
                then?.();
            done?.(r);
        });
    }
    function addWorkspace() {
        const name = workspaceDraft.name.trim();
        if (name !== "")
            changeWorkspace({ action: "add", name: name }, () => {
                workspaceDraft.name = "";
                added++;
            });
    }
    // The workspace open in its list, by name; it stays open when the page rebuilds.
    property string openWorkspace: ""
    // The keys of the bind that focuses the workspace, "" when there is none.
    function workspaceKeys(name) {
        return keys?.niri.find(k => k.action === `focus-workspace ${JSON.stringify(name)}`)?.keys ?? "";
    }
    function workspaceOutput(name) {
        return Pocod.niriConfig.values?.["workspaces.outputs"]?.[name] ?? "";
    }
    // What a workspace's row opens: its name, the display it opens on, and removing it.
    function workspaceDetail(name) {
        const outputs = [...new Set((Pocod.niri.workspaces ?? []).map(w => w.output).filter(o => o))];
        if (workspaceOutput(name) !== "" && !outputs.includes(workspaceOutput(name)))
            outputs.push(workspaceOutput(name));
        return [
            { t: "field", l: "Name", v: name, hint: "A name", save: v => {
                    if (v.trim() !== name)
                        root.changeWorkspace({ action: "rename", name: name, new: v.trim() }, () => root.openWorkspace = v.trim());
                } },
            { t: "seg", l: "Open on display", why: true, opts: [["Any", ""]].concat(outputs.map(o => [o, o])), get: () => root.workspaceOutput(name), set: (v, done) => Pocod.call("niri.workspace", { action: "output", name: name, output: v }, done) },
            { t: "btn", l: "Remove this workspace", btn: "Remove", sub: "Binds and rules that name it stay in config.kdl", danger: true, pending: () => root.waiting === "workspace" ? "Changing…" : "", act: () => root.changeWorkspace({ action: "remove", name: name }, () => root.openWorkspace = "") }
        ];
    }

    // Settings › Keyboard › one of the layouts. The list's order is the order the switch cycles.
    readonly property var layoutCodes: Pocod.niriConfig.values?.["keyboard.layouts"] ?? ["us"]
    function layoutName(code) {
        return xkb?.find(x => x.code === code)?.name ?? code;
    }
    // niri keeps the layout's index across a change of the list, not the layout: once its config
    // is reloaded, `using` is switched back to.
    function setLayouts(codes, done) {
        const using = layoutCodes[Pocod.niri.layouts?.current ?? 0];
        pickError = "";
        Pocod.call("niri.set", { key: "keyboard.layouts", value: codes }, r => {
            pickError = r.error ?? "";
            if (!r.error && codes.includes(using)) {
                relayout.index = codes.indexOf(using);
                relayout.restart();
            }
            done(r);
        });
    }
    readonly property Timer relayout: Timer {
        property int index: 0

        interval: 400
        onTriggered: if (index !== (Pocod.niri.layouts?.current ?? 0))
            Pocod.call("niri.action", { action: { SwitchLayout: { layout: { Index: index } } } }, () => {})
    }
    property string layoutWait: ""
    // The several-choice list of the layouts, for `win.drop(item, "picks", …)`.
    readonly property var layoutPicks: ({
            choices: () => (root.xkb ?? []).map(x => [x.name, x.code, x.code]),
            chosen: () => root.layoutCodes,
            waiting: () => root.layoutWait,
            keepOne: "niri needs one layout",
            heading: "All layouts",
            noun: "layout",
            hint: "Filter layouts",
            toggle: code => {
                if (root.layoutWait !== "")
                    return;
                root.layoutWait = code;
                root.setLayouts(root.layoutCodes.includes(code) ? root.layoutCodes.filter(c => c !== code) : root.layoutCodes.concat(code), () => root.layoutWait = "");
            }
        })

    // A choice among fixed words that is a config key.
    function configPick(l, key, choices) {
        return pick(l, () => choices, () => win.value(key), (v, done) => Pocod.call("config.set", { key: key, value: v }, done));
    }

    // Interface font and Monospace font: the families Qt finds, and "" for the skin's own.
    function fontPick(l, key, own) {
        return pick(l, () => [[own, ""]].concat(Qt.fontFamilies().filter(f => f !== own).map(f => [f, f])), () => win.value(key) ?? "", (v, done) => Pocod.call("config.set", { key: key, value: v }, done));
    }

    // Export, import and reset of the config folder: one request at a time, an error in the row.
    function configButton(kind, l, btn, pending, sub) {
        return { t: "btn", l: l, btn: btn, sub: sub, live: () => configLive(kind), pending: () => root.waiting === kind ? pending : "", act: () => {
                if (root.waiting !== "")
                    return;
                if (kind === "reset" && !root.resetArmed) {
                    root.resetArmed = true;
                    return;
                }
                root.resetArmed = false;
                root.waiting = kind;
                root.configFailed = { kind: "", text: "" };
                Pocod.call("config." + kind, {}, r => {
                    root.waiting = "";
                    root.configFailed = r.error ? { kind: kind, text: r.error } : { kind: "", text: "" };
                });
            } };
    }
    function configLive(kind) {
        return configFailed.kind === kind ? { sub: configFailed.text, tone: "urgent" } : ({});
    }

    function off(row, v) {
        return Object.assign(row, { off: true, v: v });
    }
    function custom(row) {
        return customPointer ? row : off(row, row.key === "pointer.fill" ? pointerFill : pointerOutline);
    }
    function grp(label, rows) {
        return { t: "group", label: label, rows: rows };
    }
    function note(icon, text, tone, btn, act) {
        return { t: "note", icon: icon, text: text, tone: tone ?? "", btn: btn ?? "", act: act };
    }

    // Settings › Bluetooth › a device (board HHeadphones). Battery comes from BlueZ, or per bud
    // from Tether for AirPods, which also gives listening mode and ear detection; codec and
    // the call microphone come from PipeWire, through pocod (`headset`, fetched on opening).
    function device(d) {
        const icon = Devices.icon(d);
        const audio = (d.icon ?? "").startsWith("audio");
        const pods = audio && root.podsAddress !== "" && root.podsAddress.toLowerCase() === (d.address ?? "").toLowerCase();
        const a = () => Pocod.phone.airpods;
        const level = (k, l) => a()[k] >= 0 ? `${l} ${a()[k]}%` : "";
        const codec = root.headset.profiles.find(p => p.index === root.headset.current)?.label ?? "";
        return {
            icon: icon,
            title: d.name,
            sub: d.connected ? "Connected" + (codec !== "" && codec !== "Automatic" ? " over " + codec : "") : "Paired, not connected",
            cap: audio ? "AirPods add listening mode and ear detection while Tether runs; other headsets show codec choice and battery from BlueZ." : "",
            cols: [[
                    audio ? { t: "headset", icon: icon, name: d.name, via: () => d.connected ? "Connected" + (codec !== "" && codec !== "Automatic" ? " over " + codec : "") : "Not connected", bat: () => pods ? [level("left", "L"), level("right", "R"), level("case", "case")].filter(x => x).join("  ") : d.batteryAvailable ? Math.round(d.battery * 100) + "%" : "" } : null,
                    grp("", (audio ? [] : [
                        { t: "value", l: "Battery", v: d.batteryAvailable ? Math.round(d.battery * 100) + "%" : "Not reported" }
                    ]).concat([
                        { t: "toggle", l: "Connected", get: () => d.connected, set: (on, done) => Pocod.call("bt.connect", { device: d.dbusPath, on: on }, done) }
                    ]).concat(pods ? [
                        { t: "seg", l: "Listening mode", opts: [["Off", "off"], ["Transparency", "transparency"], ["Adaptive", "adaptive"], ["Noise cancel", "anc"]], get: () => a().mode ?? "", set: (m, done) => Pocod.call("headphones.mode", { mode: m }, done) },
                        { t: "toggle", l: "Ear detection", sub: "Pause when you take one out.", get: () => a().ear_pause === true, set: (on, done) => Pocod.call("headphones.ear", { on: on }, done) },
                        off(sw("Conversational awareness", "", "Tether doesn't offer it yet."), false)
                    ] : audio && /airpods|beats/i.test(d.name) ? [
                        root.tetherAirpods || !Pocod.phone.running
                            ? off(sw("AirPods extras", "", Pocod.phone.running ? "Tether reaches them once they're connected." : "Listening mode, ear detection and battery per bud need Tether running."), root.tetherAirpods)
                            : { t: "toggle", l: "AirPods extras", sub: "Listening mode, ear detection and battery per bud, through Tether", get: () => a().enabled === true, set: (on, done) => Pocod.call("headphones.enable", { on: on }, done) }
                    ] : []).concat(audio ? [
                        { t: "seg", l: "Microphone for calls", sub: "For every headset. This computer's keeps music at full quality.", opts: [["This computer", "computer"], ["Headphones", "headset"]], get: () => root.headset.mic, set: (m, done) => Pocod.call("headphones.mic", { mic: m }, r => {
                            done(r);
                            root.win.currentChanged();
                        }) }
                    ] : []).concat(audio && root.headset.profiles.length > 1 ? [
                        pick("Sound quality", () => root.headset.profiles.map(p => [p.label, p.index]), () => root.headset.current, (i, done) => Pocod.call("headphones.profile", { address: d.address, index: i }, r => {
                            done(r);
                            root.win.currentChanged();
                        }), { sub: "Higher bitrate drops out sooner at a distance." })
                    ] : [])),
                    ...root.pickNote,
                    root.forgetError !== "" ? note("alert", root.forgetError, "urgent") : null,
                    grp("", [
                        { t: "btn", l: "Forget", btn: "Forget", sub: "Removes the pairing. Re-pair from the device as new.", danger: true, pending: () => root.waiting === "forget" ? "Forgetting…" : "", act: () => {
                                if (root.waiting !== "")
                                    return;
                                root.waiting = "forget";
                                Pocod.call("bt.forget", { device: d.dbusPath }, r => {
                                    root.waiting = "";
                                    root.forgetError = r.error ?? "";
                                    if (!r.error)
                                        root.win.device = null;
                                });
                            } }
                    ])
                ].filter(x => x)]
        };
    }

    // Settings › Network & Bluetooth › a saved Wi-Fi network (board HSettingsSections). What changes
    // (joined or not, auto-join) is read inside rows, so a scan doesn't rebuild the page; the
    // details are read here, so their answer does.
    function network(name) {
        const live = () => root.wifi?.networks.values.find(n => n.name === name);
        const mine = () => root.saved?.find(n => n.ssid === name);
        const connected = () => live()?.connected === true;
        const d = root.details?.ssid === name && !root.details.failed ? root.details : null;
        const joined = root.joinedNow;
        const ip = d?.live ?? null;
        const noDns = d?.dns_mode === "none";
        const manual = root.ipMode !== "" ? root.ipMode === "manual" : d?.ipv4.method === "manual";
        const dnsManual = d?.ipv4.ignore_auto_dns === true;
        const mac = ip?.mac ?? "";
        const value = (l, v, extra) => Object.assign({ t: "value", l: l, v: v, mono: true }, extra);
        // Setting or saving IPv4 by hand needs an address, so the three go in together.
        const saveIp = (address, gateway) => {
            if (address === "")
                root.netError = "Manual needs an IP address, like 192.168.1.20/24";
            else
                root.wifiSet(name, { "ipv4.method": "manual", "ipv4.addresses": address, "ipv4.gateway": gateway });
        };
        const chooseIp = (m, done) => {
            const address = ip?.ip4[0] ?? "";
            if (m === "auto") {
                root.ipMode = "";
                root.wifiSet(name, { "ipv4.method": "auto", "ipv4.addresses": "", "ipv4.gateway": "" }, done);
            } else if (address === "") {
                done({});
                root.ipMode = "manual";
            } else {
                root.wifiSet(name, { "ipv4.method": "manual", "ipv4.addresses": address, "ipv4.gateway": ip.gateway }, done);
            }
        };
        const dnsOff = row => noDns ? off(Object.assign(row, { sub: "NetworkManager leaves DNS to the system here (dns = none)" }), "auto") : row;
        const plain = (l, v) => value(l, v, { mono: false });
        const method = m => ({ peap: "PEAP", ttls: "TTLS", tls: "TLS" })[m] ?? m.toUpperCase();
        const inner = m => ({ mschapv2: "MSCHAPv2", mschap: "MSCHAP", gtc: "GTC", pap: "PAP", chap: "CHAP" })[m] ?? m;
        return {
            icon: "wifi",
            title: name,
            sub: () => connected() ? "Connected" : "Saved",
            cols: [[
                    root.netError !== "" ? note("alert", root.netError, "urgent") : null,
                    grp("", [
                        { t: "btn", l: "Join this network", btn: "Join", live: () => connected() ? { sub: "Connected now", btn: "" } : {}, pending: () => root.waiting === "join" ? "Joining…" : "", act: () => {
                                if (root.waiting !== "")
                                    return;
                                root.waiting = "join";
                                Pocod.call("wifi.connect", { ssid: name }, r => {
                                    root.waiting = "";
                                    root.netError = r.error ?? "";
                                });
                            } },
                        { t: "toggle", l: "Join automatically", get: () => mine()?.autojoin ?? true, set: (on, done) => Pocod.call("wifi.autojoin", { ssid: name, on: on }, r => {
                                done(r);
                                root.win.refreshSaved();
                            }) },
                        d ? { t: "toggle", l: "Metered connection", sub: "Apps that respect it hold back large downloads", why: true, get: () => d.metered === "yes", set: (on, done) => root.wifiSet(name, { "connection.metered": on ? "yes" : "no" }, done) } : null
                    ].filter(x => x)),
                    root.details?.ssid !== name ? grp("", [{ t: "devices", list: () => [], empty: () => "Loading…" }]) : null,
                    ip ? grp("Connection", [
                        value("Security", "", { get: () => root.securityName(live()?.security) }),
                        ip.ip4.length > 0 ? value("IP address", ip.ip4.join(", ")) : null,
                        ip.gateway !== "" ? value("Router", ip.gateway) : null,
                        ip.dns.length > 0 ? value("DNS", ip.dns.join(", ")) : null,
                        ip.ip6.length > 0 ? value("IPv6 address", ip.ip6[0].replace(/\/\d+$/, "")) : null,
                        ip.bitrate_mbps > 0 ? value("Speed", `${ip.bitrate_mbps} Mb/s · ${ip.frequency_mhz > 5950 ? "6 GHz" : ip.frequency_mhz > 4900 ? "5 GHz" : "2.4 GHz"}`) : null,
                        mac !== "" ? value("Wi-Fi address", mac, { sub: (parseInt(mac.slice(0, 2), 16) & 2) !== 0 ? "Private address" : "The hardware's own address" }) : null
                    ].filter(x => x)) : null,
                    d ? grp("IP settings", [
                        { t: "seg", l: "Configure IPv4", why: true, opts: [["Automatic", "auto"], ["Manual", "manual"]], get: () => manual ? "manual" : "auto", set: chooseIp },
                        manual ? { t: "field", l: "IP address", v: d.ipv4.addresses[0] ?? "", hint: "192.168.1.20/24", mono: true, save: t => t.trim() !== (d.ipv4.addresses[0] ?? "") && saveIp(t.trim(), d.ipv4.gateway) } : null,
                        manual ? { t: "field", l: "Router", v: d.ipv4.gateway, hint: "192.168.1.1", mono: true, save: t => t.trim() !== d.ipv4.gateway && saveIp(d.ipv4.addresses[0] ?? "", t.trim()) } : null,
                        dnsOff({ t: "seg", l: "DNS", why: true, opts: [["Automatic", "auto"], ["Manual", "manual"]], get: () => dnsManual ? "manual" : "auto", set: (m, done) => root.wifiSet(name, { "ipv4.ignore-auto-dns": m === "manual" ? "yes" : "no" }, done) }),
                        dnsManual && !noDns ? { t: "field", l: "DNS servers", v: d.ipv4.dns.join(", "), hint: "1.1.1.1, 9.9.9.9", mono: true, save: t => t.trim() !== d.ipv4.dns.join(", ") && root.wifiSet(name, { "ipv4.dns": t.replace(/,/g, " ").trim().split(/\s+/).filter(x => x).join(" ") }) } : null
                    ].filter(x => x)) : null,
                    d?.eap ? grp("Sign-in", [
                        plain("Method", method(d.eap.method) + (d.eap.inner !== "" ? " · " + inner(d.eap.inner) : "")),
                        d.eap.identity !== "" ? plain("Username", d.eap.identity) : null,
                        d.eap.domain !== "" ? plain("Server domain", d.eap.domain) : null,
                        { t: "value", l: "CA certificate", v: d.eap.ca ? "Checked" : "Not checked", urgent: !d.eap.ca },
                        { t: "btn", l: "Sign-in", btn: "Change sign-in…", act: () => {
                                root.openJoin(name, "eap", "Enterprise", d.security === "wpa-eap-suite-b-192");
                                Object.assign(root.joinForm, { identity: d.eap.identity, anonymous: d.eap.anonymous, domain: d.eap.domain });
                                root.joinMethod = d.eap.method;
                                root.joinInner = d.eap.inner || "mschapv2";
                            } }
                    ].filter(x => x)) : null,
                    grp("", [
                        { t: "btn", l: "Forget", btn: "Forget", sub: "Removes the saved password. Join again from the control center.", danger: true, pending: () => root.waiting === "forgetnet" ? "Forgetting…" : "", act: () => {
                                if (root.waiting !== "")
                                    return;
                                root.waiting = "forgetnet";
                                Pocod.call("wifi.forget", { ssid: name }, r => {
                                    root.waiting = "";
                                    root.netError = r.error ?? "";
                                    if (!r.error) {
                                        root.win.device = null;
                                        root.win.refreshSaved();
                                    }
                                });
                            } }
                    ])
                ].filter(x => x)]
        };
    }

    // Settings › Network & Bluetooth › joining a network that isn't saved: a password, or an
    // enterprise sign-in, or for a hidden network its name too (`d.hidden`). The fields hold
    // their text in `joinForm`; what changes the form's shape rebuilds it.
    function join(d) {
        const hidden = d.hidden;
        const kind = hidden ? root.joinSecurity : d.kind;
        const f = root.joinForm;
        const put = k => v => f[k] = v;
        const go = () => root.submitJoin(d, kind);
        const text = (l, k, hint, extra) => Object.assign({ t: "field", l: l, v: f[k], hint: hint ?? "", set: put(k), done: go }, extra);
        const tls = root.joinMethod === "tls";
        const innerOpts = root.joinMethod === "ttls" ? [["PAP", "pap"], ["MSCHAPv2", "mschapv2"], ["MSCHAP", "mschap"], ["CHAP", "chap"]] : [["MSCHAPv2", "mschapv2"], ["GTC", "gtc"]];
        const choose = (prop, then) => (v, done) => {
            done({});
            root[prop] = v;
            if (then)
                then(v);
        };
        const sign = !tls ? [
            text("Username", "identity"),
            text("Password", "password", "", { secret: true }),
            text("Anonymous identity", "anonymous", "Optional, anonymous@example.org")
        ] : [
            text("Username", "identity"),
            text("Client certificate", "cert", "/path/to/client.pem", { mono: true }),
            text("Private key", "key", "/path/to/key.pem", { mono: true }),
            text("Key password", "keyPassword", "", { secret: true })
        ];
        const eap = [
            ...(d.suite ? [] : [{ t: "seg", l: "Method", opts: [["PEAP", "peap"], ["TTLS", "ttls"], ["TLS", "tls"]], get: () => root.joinMethod, set: choose("joinMethod", m => root.joinInner = m === "ttls" ? "pap" : "mschapv2") }]),
            ...(tls ? [] : [{ t: "seg", l: "Inner method", opts: innerOpts, get: () => root.joinInner, set: choose("joinInner") }]),
            ...sign,
            text("CA certificate", "ca", "/path/to/ca.pem", { mono: true, sub: "Without one, any server can pose as this network." }),
            text("Server domain", "domain", "radius.example.org")
        ];
        return {
            icon: "wifi",
            title: hidden ? "Other network" : d.join,
            sub: hidden ? "Hidden network" : d.label,
            cols: [[
                    root.joinFailed.why !== "" ? note("alert", root.joinFailed.why, "urgent") : null,
                    grp("", [
                        ...(hidden ? [
                            text("Network name", "ssid", "", { autofocus: true }),
                            { t: "seg", l: "Security", opts: [["None", "open"], ["WPA2 or WPA3", "psk"], ["WPA3 only", "sae"], ["Enterprise", "eap"]], get: () => root.joinSecurity, set: choose("joinSecurity") }
                        ] : []),
                        ...(kind === "psk" || kind === "sae" ? [text("Password", "password", "", { secret: true, autofocus: !hidden })] : []),
                        ...(kind === "eap" ? eap : []),
                        { t: "btn", l: "Join", btn: "Join", pending: () => root.joining !== "" ? "Joining…" : "", act: go }
                    ])
                ]]
        };
    }

    // The two ISO 639-1 codes of a dictionary named in config.toml: "ita-eng" or "wikdict:fr-en".
    function dictPair(name) {
        const wik = name.startsWith("wikdict:");
        return (wik ? name.slice(8) : name).split("-").map(c => Theme.languages.find(l => l[wik ? 0 : 1] === c)?.[0] ?? c);
    }

    function codeOf(language) {
        return Theme.languages.find(l => l[2] === language)[0];
    }

    // Languages whose dictionaries pocod is looking up the names of: the chip shows on at once
    // and the row says so until the config lists them.
    property var flipping: ({})

    // Turning a language on lists its dictionaries to and from English, as pocod names them
    // (it reads FreeDict's catalogue, which takes a moment); off removes every one that has it
    // on either side.
    function flipDictionaries(language) {
        const code = codeOf(language);
        const listed = () => Pocod.config.define?.dictionaries ?? [];
        if (flipping[code])
            return;
        if (listed().some(n => dictPair(n).includes(code)))
            return win.set("define.dictionaries", listed().filter(n => !dictPair(n).includes(code)));
        flipping = Object.assign({}, flipping, { [code]: true });
        Pocod.call("dict.list", {}, reply => {
            const done = Object.assign({}, root.flipping);
            delete done[code];
            root.flipping = done;
            win.set("define.dictionaries", listed().concat((reply.pairs?.[code] ?? []).filter(n => !listed().includes(n))));
        });
    }

    // One row per listed dictionary: what it holds or how its download goes, and Remove, or Try
    // again after a failure. Then a row per language's word forms, which pocod adds and removes
    // with the language: no button, except Try again.
    function dictionaryRows() {
        const forms = root.lines(formNames).map(name => {
            const item = () => Pocod.dictionaries.find(x => x.name === name);
            return {
                t: "btn",
                l: `${Theme.languageName(name.slice(6))} word forms`,
                btn: "",
                live: () => {
                    const i = item();
                    if (i?.state === "ready")
                        return { sub: `${i.words.toLocaleString(Qt.locale("en_US"), "f", 0)} forms, ${(i.bytes / 1e6).toFixed(1)} MB` };
                    if (i?.state === "failed")
                        return { sub: "Couldn't build: " + i.error, tone: "urgent", btn: "Try again", danger: false };
                    if (i?.state === "building")
                        return { sub: "Reading word forms…", tone: "waiting" };
                    return { sub: i?.state === "downloading" ? `Downloading… ${i.percent}%` : "Waiting to download…", tone: "waiting" };
                },
                act: () => Pocod.call("dict.retry", { name: name })
            };
        });
        return root.lines(dictNames).map(name => {
            const item = () => Pocod.dictionaries.find(d => d.name === name);
            return {
                t: "btn",
                l: dictPair(name).map(c => Theme.languageName(c)).join(" → "),
                btn: "Remove",
                danger: true,
                live: () => {
                    const i = item();
                    if (i?.state === "ready")
                        return { sub: `${i.words.toLocaleString(Qt.locale("en_US"), "f", 0)} words, ${(i.bytes / 1e6).toFixed(1)} MB` };
                    if (i?.state === "failed")
                        return { sub: "Couldn't download: " + i.error, tone: "urgent", btn: "Try again", danger: false };
                    return { sub: i?.state === "downloading" ? `Downloading… ${i.percent}%` : "Waiting to download…", tone: "waiting" };
                },
                act: () => item()?.state === "failed" ? Pocod.call("dict.retry", { name: name }) : win.set("define.dictionaries", (Pocod.config.define?.dictionaries ?? []).filter(n => n !== name))
            };
        }).concat(forms);
    }

    function open(path) {
        Pocod.call("launch", { argv: ["xdg-open", path] });
    }
    function notBuilt(what) {
        return note("alert", `${what} isn't built yet.`, "");
    }

    // Settings › Scripts & services (board HServices): one switch per row. For a script it
    // pauses the schedule; for a service or a login app it means start with the session.
    function serviceRows(kind) {
        return JSON.parse(serviceList).filter(i => i.kind === kind).map(i => ({
                    t: "toggle",
                    l: i.name,
                    sub: [i.when, i.status].filter(x => x).join(", "),
                    get: () => i.enabled,
                    set: (on, done) => Pocod.call(kind === "service" || kind === "login" ? "services.enable" : "services.pause", { unit: i.unit, kind: i.kind, enabled: i.enabled, file: i.file, on: on }, done)
                }));
    }

    readonly property string configDir: (Quickshell.env("XDG_CONFIG_HOME") || Quickshell.env("HOME") + "/.config") + "/poco"
    // Plain values, so a write to config.kdl doesn't rebuild the pages; they change only when
    // the file becomes or stops being writable, or the Compose key moves to Caps Lock.
    readonly property bool niriWritable: Pocod.niriConfig.writable === true
    readonly property string niriProblem: Pocod.niriConfig.problem ?? ""
    readonly property bool niriExists: Pocod.niriConfig.exists === true
    readonly property bool composeOnCaps: Pocod.niriConfig.values?.["keyboard.compose"] === "caps"
    readonly property bool mac: Pocod.config.appearance?.keys === "mac"
    // The same for what the page list reads while it's built: reading a whole object there
    // (Pocod.config, a list event) rebuilds the open page on every change, which recreates its
    // rows and loses the scroll and the focus.
    readonly property bool customPointer: Pocod.config.pointer?.style === "custom"
    readonly property string pointerFill: Pocod.config.pointer?.fill ?? ""
    readonly property string pointerOutline: Pocod.config.pointer?.outline ?? ""
    readonly property bool primaryOff: Pocod.config.clipboard?.primary === "off"
    readonly property string nightSchedule: Pocod.config.nightlight?.schedule ?? "sun"
    // A display night light can't reach, so it lays a tint over it instead.
    readonly property bool nightTints: (Pocod.controls.tint ?? []).length > 0
    readonly property string dictNames: (Pocod.config.define?.dictionaries ?? []).join("\n")
    readonly property string formNames: (Pocod.dictionaries ?? []).filter(d => d.name.startsWith("forms:")).map(d => d.name).join("\n")
    readonly property string serviceList: JSON.stringify((Pocod.services.items ?? []).map(i => ({ kind: i.kind, name: i.name, when: i.when, status: i.status, enabled: i.enabled, unit: i.unit, file: i.file })))
    readonly property int systemParts: Pocod.services.system ?? 0
    function lines(text) {
        return text === "" ? [] : text.split("\n");
    }
    function openMimeapps() {
        open((Quickshell.env("XDG_CONFIG_HOME") || Quickshell.env("HOME") + "/.config") + "/mimeapps.list");
    }
    function openNiri() {
        open((Pocod.niriConfig.path ?? "").replace(/^~/, Quickshell.env("HOME")));
    }
    // Spread into a column: the lock, while the file can't be written; nothing otherwise.
    readonly property var niriNote: niriWritable ? [] : [note("lock", niriProblem, "", niriExists ? "Open niri config" : "", openNiri)]

    readonly property var all: [
        { group: "LOOK", icon: "sun", title: "Appearance", page: "appearance", cols: [[
                { t: "skins", label: "Skin" },
                grp("Colour", [
                    seg("Theme", "appearance.theme", [["Dark", "dark"], ["Light", "light"], ["Auto", "auto"]], "Auto switches at 07:00 and 19:30"),
                    { t: "accent", l: "Accent", key: "appearance.accent" },
                    cslider("Frost", "appearance.frost", 0, 1, .01, v => Math.round(v * 100) + "%"),
                    Theme.skin === "calm" ? off(seg("Corners", "appearance.corners", [["Square", "square"], ["Soft", "soft"], ["Round", "round"]], "Calm is always round"), "Round") : seg("Corners", "appearance.corners", [["Square", "square"], ["Soft", "soft"], ["Round", "round"]], "Only the panels' corners change")
                ])
            ], [
                ...root.pickNote,
                grp("Type", [
                    root.fontPick("Interface font", "appearance.font", "Manrope"),
                    Object.assign(root.fontPick("Monospace font", "appearance.mono", "JetBrains Mono"), { mono: true }),
                    cslider("Text size", "appearance.text", 0.9, 1.2, .05, v => Math.round(v * 100) + "%"),
                    seg("Density", "appearance.density", [["Comfortable", "comfortable"], ["Compact", "compact"]], "Row height in lists")
                ]),
                grp("Motion and wallpaper", [
                    seg("Motion", "appearance.motion", [["Full", "full"], ["Reduced", "reduced"], ["Off", "off"]], Pocod.busy ? "Paused while the machine is busy" : "Reduced keeps fades, drops slides"),
                    { t: "wallpaper", l: "Wallpaper", key: "appearance.wallpaper" }
                ]),
                { t: "preview", label: "Live preview" }
            ]] },
        { group: "LOOK", icon: "window", title: "Peek strip & panels", cols: [[
                { t: "strip" },
                grp("Showing it", [
                    off(sw("Hold mod to peek"), true),
                    off({ t: "slider", l: "Hold delay" }, [.3, "300 ms"]),
                    sw("Pointer at the top edge", "strip.edge", "1 px trigger zone"),
                    seg("Stay visible", "strip.mode", [["Never", "hidden"], ["On events", "events"], ["Always", "always"]])
                ])
            ], [
                grp("What it shows", [
                    chips("Segments", "strip.segments", [["workspaces", "Workspaces"], ["clock", "Clock"], ["status", "Status"], ["unread", "Unread count"], ["media", "Media"]]),
                    seg("Clock", "region.clock", [["12 h", "12"], ["24 h", "24"]]),
                    sw("Show the date", "strip.date"),
                    seg("On display", "strip.screen", [["Primary", "primary"], ["Focused", "focused"]])
                ])
            ]] },
        { group: "SHELL", icon: "search", title: "Palette", cols: [[
                grp("Opening", [
                    { t: "key", l: "Open", get: () => root.keyOf("palette", "mod+space") },
                    seg("Position", "palette.position", [["Top edge", "top"], ["Centre", "centre"]]),
                    seg("Width", "palette.width", [["Narrow", "narrow"], ["Wide", "wide"], ["Full", "full"]]),
                    sw("Preview pane", "palette.preview", "Hidden on screens under 1100 px wide")
                ])
            ], [
                grp("Results", [
                    cslider("Results shown", "palette.rows", 4, 12, 1, v => String(v)),
                    seg("Matching", "palette.matching", [["Exact", "exact"], ["Fuzzy", "fuzzy"], ["Loose", "loose"]]),
                    sw("Learn from what I pick", "palette.learn"),
                    sw("Search the web when nothing matches", "palette.web", "DuckDuckGo, in your browser"),
                    { t: "btn", l: "History", btn: "Clear", sub: "Recent items and learned ranking", danger: true, act: () => Pocod.call("recent.clear", {}) }
                ])
            ]] },
        { group: "SHELL", icon: "grid", title: "Providers", page: "providers", sub: () => {
                const p = Pocod.providers, n = f => p.filter(f).length;
                return `~/.config/poco/providers: ${n(x => !x.draft && x.enabled)} on, ${n(x => !x.draft && !x.enabled)} off, ${n(x => x.draft) === 1 ? "1 draft" : n(x => x.draft) + " drafts"}`;
            }, cols: [[]] },
        { group: "SHELL", icon: "bell", title: "Notifications", cap: "Apps appear in the list the first time they notify.", cols: [[
                grp("", [
                    sw("Do not disturb on a schedule", "notifications.schedule", "22:00 to 07:00 every day"),
                    chips("Still show during DND", "notifications.through", [["critical", "Critical"], ["alarms", "Alarms"]]),
                    seg("Toast stays for", "notifications.toast", [["4 s", 4], ["6 s", 6], ["10 s", 10]]),
                    seg("On the lock screen", "lock.notifications", [["Hide", "hide"], ["Count", "count"], ["Full", "full"]])
                ])
            ], [
                grp("Per app", [{ t: "devices", list: () => {
                            const muted = Pocod.mutes.filter(m => m.until === 0 && m.who === "").map(m => m.app);
                            return [...new Set(Pocod.notifications.map(n => n.app).filter(a => a).concat(muted))].sort().map(a => ({ icon: "bell", l: a, state: muted.includes(a) ? "Muted" : "Banners", act: () => Pocod.call(muted.includes(a) ? "notif.unmute" : "notif.mute", { app: a }) }));
                        } }])
            ]] },
        { group: "SHELL", icon: "mic", title: "Voice", feature: "voice", cols: [[]] },
        { group: "SHELL", icon: "sparkle", title: "Agents", feature: "agent", cols: [[]] },
        { group: "SHELL", icon: "clipboard", title: "Clipboard", cap: "History lives in pocod's memory, so a restart clears it.", cols: [[
                grp("History", [
                    sw("Keep clipboard history", "clipboard.keep"),
                    cslider("Items kept", "clipboard.max", 10, 500, 10, v => String(v)),
                    seg("Clear after", "clipboard.expire", [["1 h", 3600], ["24 h", 86400], ["Never", 0]], "Older copies leave the history"),
                    sw("Keep images", "clipboard.images", "Up to 20 MB each")
                ])
            ], [
                grp("Privacy", [
                    sw("Skip secrets", "clipboard.skip_secrets", "Password managers mark copies as secret; they are never stored"),
                    seg("Primary selection", "clipboard.primary", [["Separate", "separate"], ["Merged", "merged"], ["Off", "off"]], root.primaryOff ? "Middle-click no longer pastes in GTK apps" : "The middle-click buffer"),
                    { t: "btn", l: "Everything", btn: "Clear now", danger: true, act: () => Pocod.call("clip.clear", {}) }
                ])
            ]] },
        { group: "SHELL", icon: "note", title: "Notes & index", cols: [[root.notBuilt("The index")]] },
        // Board HCapture, from config.toml's [capture]. grim writes PNG and JPEG, not WebP.
        { group: "SHELL", icon: "camera", title: "Screenshots & recording", cols: [[
                grp("Screenshots", [
                    sw("Save automatically", "capture.save", "Off: only on the clipboard, and Save in the toast keeps it"),
                    { t: "field", l: "Save to", key: "capture.folder", mono: true },
                    { t: "field", l: "File name", key: "capture.name", mono: true, sub: "e.g. 2026-11-20_143205.png" },
                    seg("Format", "capture.format", [["PNG", "png"], ["JPG", "jpg"]]),
                    sw("Copy to clipboard", "capture.copy", "A window or a screen is copied by niri either way"),
                    sw("Show the pointer", "capture.pointer")
                ])
            ], [
                grp("Recording", [
                    seg("Format", "capture.video", [["MP4", "mp4"], ["WebM", "webm"], ["GIF", "gif"]]),
                    seg("Frame rate", "capture.fps", [["30", 30], ["60", 60]]),
                    { t: "chips", l: "Record audio", get: () => [Pocod.config.capture?.mic ? "*Microphone" : "Microphone", Pocod.config.capture?.system ? "*System" : "System"], flip: c => root.win.set(c === "Microphone" ? "capture.mic" : "capture.system", !Pocod.config.capture?.[c === "Microphone" ? "mic" : "system"]) },
                    seg("Countdown", "capture.countdown", [["Off", 0], ["3 s", 3], ["5 s", 5]]),
                    { t: "key", l: "Stop recording", get: () => root.keyOf("record", "mod+shift+r") }
                ])
            ]] },
        { group: "INPUT", icon: "keyboard", title: "Keyboard", cols: [[
                ...root.niriNote,
                ...root.pickNote,
                grp("Layouts", [
                    { t: "order", items: () => root.layoutCodes.map((c, i) => ({ id: c, l: root.layoutName(c), sub: c, radio: i === (Pocod.niri.layouts?.current ?? 0), act: () => Pocod.call("niri.action", { action: { SwitchLayout: { layout: { Index: root.layoutCodes.indexOf(c) } } } }, r => root.pickError = r.error ?? "") })), move: (code, to, done) => {
                            const codes = root.layoutCodes.filter(c => c !== code);
                            codes.splice(to, 0, code);
                            root.setLayouts(codes, done);
                        } },
                    { t: "select", l: "Keyboard layouts", get: () => root.xkb === null ? "" : root.layoutCodes.length === 1 ? "1 layout" : `${root.layoutCodes.length} layouts`, live: () => root.xkb === null ? { sub: "Loading…", tone: "waiting" } : ({}), act: item => {
                            if (root.xkb !== null) {
                                root.pickError = "";
                                root.win.drop(item, "picks", root.layoutPicks);
                            }
                        } },
                    { t: "key", l: "Switch layout", get: () => root.keyOf("switch_layout", "mod+shift+space") }
                ]),
                grp("Typing", [
                    nslider("Repeat delay", "keyboard.repeat_delay", 150, 1000, 50, v => `${v} ms`),
                    nslider("Repeat rate", "keyboard.repeat_rate", 10, 60, 1, v => `${v} / s`),
                    nseg("Compose key", "keyboard.compose", [[root.mac ? "Right ⌘" : "Right Super", "rwin"], [root.mac ? "Right ⌥" : "Right Alt", "ralt"], ["Caps Lock", "caps"], ["Off", ""]]),
                    root.composeOnCaps ? off(nseg("Caps Lock", "keyboard.caps", [["Caps Lock", ""], ["Ctrl", "ctrl"], ["Esc", "escape"], ["Off", "none"]], "It's the Compose key"), "") : nseg("Caps Lock", "keyboard.caps", [["Caps Lock", ""], ["Ctrl", "ctrl"], ["Esc", "escape"], ["Off", "none"]]),
                    nsw("Num Lock on at start", "keyboard.numlock"),
                    nsw("Remember per window", "keyboard.per_window", "Each window keeps its own layout")
                ]),
                grp("Emoji and characters", [
                    sw("Compose tips", "characters.tips", "After the third insert of a character in a day, one tip says its Compose keys."),
                    seg("Skin tone", "characters.skin_tone", [["✋", "none"], ["✋🏻", "light"], ["✋🏼", "medium-light"], ["✋🏽", "medium"], ["✋🏾", "medium-dark"], ["✋🏿", "dark"]]),
                    chips("Search languages", "characters.languages", Theme.languages.map(l => [l[0], l[2]]), "Names to search characters by, besides the Unicode name", true)
                ])
            ], [
                // The sequences people ask for most (board HEmoji), with your keyboard's keys.
                { t: "compose", items: [["é", "e acute"], ["è", "e grave"], ["ñ", "n tilde"], ["ü", "u umlaut"], ["ç", "c cedilla"], ["ß", "sharp s"], ["€", "euro"], ["£", "pound"], ["°", "degree"], ["—", "em dash"], ["–", "en dash"], ["…", "ellipsis"], ["×", "times"], ["÷", "divide"], ["≠", "not equal"], ["≤", "less or equal"], ["→", "arrow right"], ["←", "arrow left"], ["«", "guillemet"], ["±", "plus-minus"], ["©", "copyright"], ["™", "trademark"], ["½", "one half"], ["¿", "inverted question"]] },
                note("keyboard", "◆ is the Compose key, set above. Press and release it, then type the keys one after another; no holding. Every character's sequence shows in the palette's ;.", "")
            ]] },
        { group: "INPUT", icon: "key", title: "Shortcuts", sub: () => keys ? `${keys.poco.filter(k => k.combo !== "").length + keys.niri.length} shortcuts, mod = ${Theme.macKeys ? "⌘" : "Super"}` : `mod = ${Theme.macKeys ? "⌘" : "Super"}`, cap: "↵ on a row records new keys. Clashes with the compositor are caught as you type, not after.", cols: [[
                grp("", [seg("Keycaps", "appearance.keys", [["Super Alt Ctrl", "pc"], ["⌘ ⌥ ⌃", "mac"]], "Symbols as on a Mac keyboard")]),
                grp("", [
                    { t: "field", l: "Filter", v: "", hint: "A name or keys", set: v => root.keyQuery = v },
                    { t: "btn", l: "Clashes", act: () => root.onlyClashes = !root.onlyClashes, live: () => {
                            const n = root.clashCount();
                            return { sub: n === 0 ? "None" : "", btn: n === 0 ? "" : root.onlyClashes ? "Show all" : `Show conflicts (${n})` };
                        } }
                ]),
                grp("poco", [{ t: "shortcuts", kind: "poco", empty: () => root.keys === null ? "Loading…" : "No shortcut matches" }]),
                grp("niri, in config.kdl", [{ t: "shortcuts", kind: "niri", empty: () => root.keys === null ? "Loading…" : root.keyQuery !== "" || root.onlyClashes ? "No shortcut matches" : "config.kdl has no binds" }])
            ]] },
        { group: "INPUT", icon: "pointer", title: "Mouse & touchpad", cols: [[
                // Board HCursor. Fill and outline are the custom style's; shaking needs a niri hook.
                grp("Pointer", [
                    seg("Size", "pointer.size", [["24", 24], ["32", 32], ["48", 48], ["64", 64]]),
                    seg("Style", "pointer.style", [["Skin", "skin"], ["Inverted", "inverted"], ["Custom", "custom"]]),
                    root.custom({ t: "accent", l: "Fill", key: "pointer.fill", sub: "Custom only", colors: [Theme.skin === "glass" ? "#0B0C0F" : "#1E1F23", "#FFFFFF", "#F2D04A", "#E25555"] }),
                    root.custom({ t: "accent", l: "Outline", key: "pointer.outline", sub: "Custom only", colors: [Theme.skin === "glass" ? "#FFFFFF" : "#F6F5F1", "#0B0C0F", "#9DB4FF"] }),
                    off(sw("Shake to find", "", "niri offers no hook for it"), false),
                    sw("Hide while typing", "pointer.hide_typing"),
                    seg("Hide when still", "pointer.hide_still", [["After 1 s", 1], ["After 3 s", 3], ["Never", 0]])
                ])
            ], [
                ...root.niriNote,
                grp("Mouse", [
                    nslider("Speed", "mouse.speed", -1, 1, .05, v => v.toFixed(2)),
                    nsw("Acceleration", "mouse.accel"),
                    nsw("Natural scrolling", "mouse.natural_scroll"),
                    nsw("Left-handed", "mouse.left_handed")
                ]),
                grp("Touchpad", [
                    nslider("Speed", "touchpad.speed", -1, 1, .05, v => v.toFixed(2)),
                    nsw("Tap to click", "touchpad.tap"),
                    nsw("Natural scrolling", "touchpad.natural_scroll"),
                    nseg("Right click", "touchpad.click", [["Two fingers", "clickfinger"], ["Corner", "button-areas"]]),
                    nsw("Off while typing", "touchpad.dwt"),
                    { t: "ro", l: "Three-finger swipe", v: "Switch workspace" }
                ])
            ]] },
        { group: "INPUT", icon: "region", title: "Workspaces & windows", cap: "niri draws the windows; these rows edit your config.kdl, and niri reloads it at once. Make permanent commits it with poco's settings.", cols: [[
                grp("Overview and switching", [
                    sw("Hot corner", "windows.hot_corner", "The top-left corner opens the overview"),
                    seg("Window switcher", "windows.switcher", [["Alt+Tab", "alt"], ["Mod+Tab", "mod"], ["Palette", "palette"], ["Off", "off"]], "Mod+Tab leaves Alt+Tab to apps; Palette lists windows by title")
                ]),
                ...root.niriNote,
                grp("Windows", [
                    nslider("Corner radius", "layout.radius", 0, 24, 1, v => `${v} px`),
                    nslider("Gaps", "layout.gaps", 0, 32, 2, v => `${v} px`),
                    nseg("Focus ring", "layout.focus_ring", [["Off", "off"], ["Thin", "thin"], ["Bold", "bold"]]),
                    nseg("Center focused column", "layout.center", [["Never", "never"], ["Overflow", "on-overflow"], ["Always", "always"]]),
                    nsw("Focus follows mouse", "input.focus_follows_mouse"),
                    { t: "value", l: "Everything else", v: "config.kdl", mono: true, chev: true, act: root.openNiri }
                ])
            ], [
                ...root.pickNote,
                grp("Workspaces", [
                    sw("Name workspaces", "strip.names", "Show names instead of numbers in the strip"),
                    { t: "order", items: () => root.workspaceNames().map(n => ({ id: n, l: n, keys: root.workspaceKeys(n) })), move: (name, to, done) => root.changeWorkspace({ action: "move", name: name, to: to }, null, done), detail: root.workspaceDetail, open: () => root.openWorkspace, toggle: id => root.openWorkspace = root.openWorkspace === id ? "" : id },
                    { t: "field", l: "Add a workspace", sub: "niri adds and removes the others as you use them.", v: root.workspaceDraft.name, hint: "A name", rev: root.added, set: v => root.workspaceDraft.name = v, done: root.addWorkspace, live: () => root.waiting === "workspace" ? { sub: "Adding…", tone: "waiting" } : ({}) }
                ])
            ]] },
        { group: "HARDWARE", icon: "monitor", title: "Displays", cap: "A change in resolution or scale asks “Keep these settings?” and reverts after 15 s if you can’t see to answer.", cols: [[
                ...root.niriNote,
                ...root.pickNote,
                ...root.displayBlocks(),
                grp("Night light", [
                    { t: "toggle", l: "Night light", get: () => Pocod.controls.nightlight, live: () => Pocod.controls.nightlight && root.nightTints ? { sub: "Tinted: this display can't shift its colours" } : ({}), set: (on, done) => Pocod.call("nightlight.set", { on: on }, done) },
                    cpick("Schedule", "nightlight.schedule", [["Sunset to sunrise", "sun"], ["Custom", "custom"], ["Always", "always"]], root.nightSchedule === "sun" ? "From your time zone, not your location" : "")
                ].concat(root.nightSchedule === "custom" ? [
                    { t: "field", l: "From", key: "nightlight.from", mono: true },
                    { t: "field", l: "To", key: "nightlight.to", mono: true }
                ] : [], [
                    { t: "slider", l: "Warmth", key: "nightlight.warmth", release: true, preview: f => Pocod.call("nightlight.preview", { warmth: kelvin(f) }), get: () => (6500 - (win.value("nightlight.warmth") ?? 4000)) / 4800, text: f => `${kelvin(f)} K`, set: (f, done) => Pocod.call("config.set", { key: "nightlight.warmth", value: kelvin(f) }, done) }
                ], root.nightTints ? [
                    { t: "slider", l: "Tint", key: "nightlight.tint", sub: "Stronger is warmer, and lifts blacks more", release: true, preview: f => Pocod.call("nightlight.preview", { tint: .2 + f * .8 }), get: () => ((win.value("nightlight.tint") ?? .6) - .2) / .8, text: f => `${Math.round((.2 + f * .8) * 100)}%`, set: (f, done) => Pocod.call("config.set", { key: "nightlight.tint", value: Math.round((.2 + f * .8) * 20) / 20 }, done) }
                ] : []))
            ]] },
        { group: "HARDWARE", icon: "volume", title: "Sound", cols: [[
                grp("Output", [
                    { t: "devices", list: () => Pipewire.nodes.values.filter(n => n.isSink && !n.isStream && n.audio).map(n => ({ icon: Devices.sinkIcon(n), l: n.description || n.name, radio: n === root.sink, act: () => Pocod.call("audio.default", { node: n.id }) })) },
                    { t: "slider", l: "Volume", get: () => (root.sink?.audio?.volume ?? 0) / root.volumeMax, text: f => `${Math.round(f * root.volumeMax * 100)}`, set: f => Pocod.call("volume.set", { value: f * root.volumeMax }) },
                    { t: "toggle", l: "Allow above 100%", key: "sound.over", get: () => root.volumeMax > 1, set: (on, done) => Pocod.call("config.set", { key: "sound.over", value: on }, r => {
                            if (!r.error && !on && (root.sink?.audio?.volume ?? 0) > 1)
                                Pocod.call("volume.set", { value: 1 });
                            done(r);
                        }) }
                ]),
                grp("Alerts", [
                    seg("Alert sound", "sound.enabled", [["None", false], ["Soft", true]]),
                    { t: "slider", l: "Alert volume", key: "sound.volume", text: f => `${Math.round(f * 100)}` }
                ])
            ], [
                grp("Input", [
                    { t: "devices", list: () => Pipewire.nodes.values.filter(n => !n.isSink && !n.isStream && n.audio).map(n => ({ icon: "mic", l: n.description || n.name, radio: n === root.source, act: () => Pocod.call("audio.default", { node: n.id }) })) },
                    { t: "slider", l: "Input volume", get: () => root.source?.audio?.volume ?? 0, text: f => `${Math.round(f * 100)}`, set: f => Pocod.call("volume.set", { value: f, input: true }) },
                    off(sw("Noise suppression"), false)
                ])
            ]] },
        { group: "HARDWARE", icon: "wifi", title: "Network & Bluetooth", cap: "Quick toggles live in the control center. This page joins networks, pairs devices and manages what is saved.", cols: [[
                grp("Wi-Fi", [
                    { t: "toggle", l: "Wi-Fi", get: () => Networking.wifiEnabled, set: (on, done) => Pocod.call("wifi.enable", { on: on }, done) },
                    { t: "devices", empty: "", list: () => root.heard().filter(n => n.connected).map(n => ({ icon: "wifi", level: Math.round(n.signalStrength * 100), l: n.name, sub: "Connected with " + root.securityName(n.security), dot: "ok", chev: true, act: () => root.openNetwork(n.name) })) }
                ]),
                grp("Saved networks", [{ t: "devices", empty: "None yet", list: () => {
                            const heard = root.heard();
                            const strength = new Map(heard.map(n => [n.name, n.signalStrength]));
                            const connected = heard.find(n => n.connected)?.name;
                            const names = root.saved ?? heard.filter(n => n.known).map(n => ({ ssid: n.name, autojoin: true }));
                            const rows = [...new Map(names.map(n => [n.ssid, n])).values()].filter(n => n.ssid !== connected).sort((a, b) => strength.has(b.ssid) - strength.has(a.ssid) || (strength.get(b.ssid) ?? 0) - (strength.get(a.ssid) ?? 0) || a.ssid.localeCompare(b.ssid));
                            const shown = rows.slice(0, root.allSaved ? rows.length : 3).map(n => ({ icon: "wifi", level: strength.has(n.ssid) ? Math.round(strength.get(n.ssid) * 100) : 100, l: n.ssid, sub: n.autojoin ? "Saved" : "Saved, auto-join off", chev: true, act: () => root.openNetwork(n.ssid) }));
                            if (rows.length > 3)
                                shown.push(root.allSaved ? { t: "value", l: "Show fewer", act: () => root.allSaved = false } : { t: "value", l: "All known networks", v: String(rows.length), chev: true, act: () => root.allSaved = true });
                            return shown;
                        } }]),
                grp("Other networks", [
                    { t: "btn", l: "Find networks nearby", btn: "Search", pending: () => root.searchingWifi ? "Searching…" : "", live: () => root.searchError !== "" ? { sub: root.searchError.replace(/^[\w.]+: /, ""), tone: "urgent" } : ({}), act: () => root.searchWifi() },
                    { t: "devices", empty: () => root.wifiSearched ? (root.searchingWifi ? "None yet" : "None found") : "", list: () => {
                            if (!root.wifiSearched)
                                return [];
                            const saved = new Set((root.saved ?? []).map(n => n.ssid));
                            return root.heard().filter(n => !n.connected && !n.known && !saved.has(n.name)).map(n => {
                                const kind = root.joinKind(n.security);
                                const label = root.securityName(n.security);
                                return { icon: "wifi", level: Math.round(n.signalStrength * 100), l: n.name, sub: label, off: kind === "", state: kind === "" ? "Not supported" : "", live: () => root.joining === n.name ? { sub: "Joining…", tone: "waiting" } : root.joinFailed.ssid === n.name ? { sub: root.joinFailed.why, tone: "urgent" } : ({}), act: () => {
                                        if (kind === "open")
                                            root.startJoin(n.name, {});
                                        else
                                            root.openJoin(n.name, kind, label, n.security === WifiSecurityType.Wpa3SuiteB192);
                                    } };
                            });
                        } },
                    { t: "devices", empty: "", list: () => [{ icon: "plus", l: "Other network…", act: () => root.openJoin("", "psk", "", false) }] }
                ])
            ], [
                grp("Bluetooth", [
                    { t: "toggle", l: "Bluetooth", get: () => root.adapter?.enabled ?? false, set: (on, done) => Pocod.call("bt.power", { adapter: root.adapter.dbusPath, on: on }, done) },
                    { t: "toggle", l: "Visible to others", sub: "Only while this page is open", get: () => root.adapter?.discoverable ?? false, set: (on, done) => Pocod.call("bt.discoverable", { adapter: root.adapter.dbusPath, on: on }, r => {
                            if (!r.error)
                                root.madeVisible = on;
                            done(r);
                        }) }
                ]),
                grp("My devices", [{ t: "devices", empty: "None yet", list: () => {
                            const paired = (root.adapter?.devices.values ?? []).filter(d => d.paired).sort((a, b) => b.connected - a.connected || a.name.localeCompare(b.name));
                            const shown = paired.slice(0, root.allDevices ? paired.length : 3).map(d => ({ icon: Devices.icon(d), l: d.name, state: d.connected ? "connected" : "paired", dot: d.connected ? "ok" : "off", chev: true, act: () => {
                                        root.forgetError = "";
                                        root.win.device = d;
                                    } }));
                            if (paired.length > 3)
                                shown.push(root.allDevices ? { t: "value", l: "Show fewer", act: () => root.allDevices = false } : { t: "value", l: "All devices", v: String(paired.length), chev: true, act: () => root.allDevices = true });
                            return shown;
                        } }]),
                grp("Nearby devices", [
                    { t: "btn", l: "Find devices nearby", btn: "Search", pending: () => root.adapter?.discovering ? "Searching…" : "", act: () => root.searchBluetooth() },
                    { t: "devices", empty: () => root.btSearched ? (root.adapter?.discovering ? "None yet" : "None found") : "", list: () => {
                            const all = root.adapter?.devices.values ?? [];
                            const asking = root.agent === null ? [] : [{ t: "value", l: root.agent.kind === "show" ? "Type this code on " + (all.find(d => d.dbusPath === root.agent.device)?.name ?? "the device") + ", then press its Enter key" : "Pair with " + (all.find(d => d.dbusPath === root.agent.device)?.name ?? "the device") + "?", v: root.agent.code ?? "", mono: true, sub: root.agent.kind === "confirm" && root.agent.code != null ? "Pair only if the device shows the same code." : "" }].concat(root.agent.kind === "confirm" ? [
                                    { t: "btn", l: "Pair", btn: "Pair", act: () => root.answerPairing(true) },
                                    { t: "btn", l: "Cancel", btn: "Cancel", act: () => root.answerPairing(false) }
                                ] : []);
                            const nearby = root.btSearched ? all.filter(d => !d.paired && !d.connected && d.deviceName !== "") : [];
                            return asking.concat(nearby.map(d => ({ icon: Devices.icon(d), l: d.name, live: () => root.pairing === d.dbusPath ? { sub: "Pairing…", tone: "waiting" } : root.pairFailed.device === d.dbusPath ? { sub: root.pairFailed.why, tone: "urgent" } : ({}), act: () => root.pairDevice(d) })));
                        } }
                ])
            ]] },
        // Board HAccounts: a face for GNOME Online Accounts. The accounts are read in their own
        // rows, so goa-daemon's answer doesn't rebuild the page.
        { group: "HARDWARE", icon: "globe", title: "Online accounts", cap: "Each account says what it's used for. Mail, calendars, contacts and files show up in every app that uses GNOME Online Accounts: Evolution, Calendar, Contacts and the file chooser.", cols: [[
                grp("Your accounts", [{ t: "devices", list: () => (root.goa.running ? [] : [{ icon: "alert", l: "GNOME Online Accounts isn't running", sub: "In NixOS: services.gnome.gnome-online-accounts.enable, and services.gnome.evolution-data-server.enable for calendars and contacts" }]).concat(root.goa.items.map(a => ({ icon: "globe", l: a.name, sub: a.who + (a.attention ? "  ·  sign in again" : ""), state: Object.keys(a.services).filter(k => a.services[k]).map(k => k[0].toUpperCase() + k.slice(1)).join(", "), chev: true, act: () => root.win.device = { goa: a } }))) }])
            ], [
                // An .ics link or file needs no account: Evolution Data Server keeps it and
                // refreshes a link every 30 minutes.
                grp("Calendars by link", !root.calendars.running ? [{ t: "ro", l: "Needs Evolution Data Server", sub: "In NixOS: services.gnome.evolution-data-server.enable", v: "" }] : [
                    { t: "devices", list: () => root.calendars.items.filter(c => c.removable).map(c => ({ icon: "calendar", l: c.name, sub: c.from, state: "Remove", act: () => Pocod.call("calendar.remove", { path: c.path }, () => root.win.refresh()) })) },
                    { t: "field", l: "Link or file", v: root.link.at, hint: "https://…/calendar.ics", set: v => root.link.at = v, done: () => root.addCalendar() },
                    { t: "field", l: "Name", v: root.link.name, hint: "Optional", set: v => root.link.name = v, done: () => root.addCalendar() },
                    { t: "btn", l: root.linkError || "Add the calendar", btn: "Add", danger: root.linkError !== "", pending: () => root.waiting === "calendar" ? "Adding…" : "", act: () => root.addCalendar() }
                ]),
                grp("Add an account", root.goaProviders.map(p => ({ t: "value", l: p.name, sub: p.what, v: "", chev: true, act: () => {
                            Object.assign(root.form, { server: "", user: "", password: "" });
                            root.formError = "";
                            root.win.device = { goa: { add: p.id } };
                        } })))
            ]] },
        // Board HContinuity: one card per phone, its switches, and what Tether can't do.
        { group: "HARDWARE", icon: "phone", title: "Phone", feature: "phone", cols: [root.hasPhone ? [
                    { t: "phone" },
                    grp("", [
                        sw("Messages (iMessage, SMS)", "phone.messages", "Read and reply here. Off lets another computer have them."),
                        { t: "toggle", l: "Notifications", sub: "The phone's notifications, as the desktop's own", get: () => root.phone?.notifications ?? false, set: (on, done) => Pocod.call("phone.set", { key: "notifications", on: on }, done) },
                        sw("Contacts", "phone.contacts", "Names on messages and calls"),
                        { t: "toggle", l: "Clipboard", sub: "Copy on one, paste on the other", get: () => root.phone?.clipboard ?? false, set: (on, done) => Pocod.call("phone.set", { key: "clipboard", on: on }, done) },
                        off(sw("Files", "", "Tether always takes files from a paired phone, into Downloads"), true),
                        off(sw("One-time codes", "", "Codes from messages and notifications, copied without history"), true)
                    ]),
                    grp("Not available with Tether", [{ t: "devices", off: true, list: () => [{ icon: "bell", l: "Ring the phone" }, { icon: "folder", l: "Browse phone files" }, { icon: "pointer", l: "Remote input" }] }]),
                    grp("", [{ t: "btn", l: "Unpair", btn: "Unpair", sub: "Forgets the phone on this side. Forget this computer on the phone too, in Bluetooth and in Tether.", danger: true, act: () => Pocod.call("phone.unpair", {}) }])
                ] : [
                    note("phone", "Open KDE Connect on Android or Tether on iPhone, on the same Wi-Fi.", ""),
                    grp("", [
                        { t: "btn", l: "Pair a phone", btn: "Pair…", sub: "Found nearby over Wi-Fi or Bluetooth; no account or cloud", act: () => Pocod.call("ui", { surface: "pair" }) }
                    ])
                ], [
                grp("Android, with KDE Connect", [
                    off({ t: "chips", l: "Can" }, ["*Notifications", "*Messages (SMS)", "*Clipboard", "*Files", "*Media controls", "*Ring", "*Browse"])
                ]),
                root.notBuilt("KDE Connect")
            ]], cap: root.hasPhone ? "What Tether can't do is listed, not hidden; everywhere else in the shell it simply doesn't appear." : "" },
        { group: "HARDWARE", icon: "bolt", title: "Power", cols: [[
                { t: "battery" },
                grp("Profile", [
                    { t: "seg", l: "Power profile", opts: [["Saver", "power-saver"], ["Balanced", "balanced"]].concat(PowerProfiles.hasPerformanceProfile ? [["Performance", "performance"]] : []), get: () => root.profiles[PowerProfiles.profile], set: (p, done) => Pocod.call("power.set", { profile: p }, done) },
                    sw("Saver below 20%", "power.saver_below")
                ])
            ], [
                ...root.pickNote,
                grp("When idle", [
                    Object.assign(seg("Dim after", "idle.dim", [["1 min", 60], ["2 min", 120], ["5 min", 300], ["Never", 0]]), { fmt: root.minutes }),
                    Object.assign(seg("Suspend after", "idle.suspend", [["5 min", 300], ["15 min", 900], ["30 min", 1800], ["Never", 0]]), { fmt: root.minutes }),
                    root.configPick("Lid closed", "power.lid", [["Suspend", "suspend"], ["Lock", "lock"], ["Do nothing", "nothing"]]),
                    root.configPick("Power button", "power.button", [["Session menu", "session"], ["Suspend", "suspend"], ["Power off", "off"], ["Do nothing", "nothing"]])
                ]),
                grp("Battery", [
                    { t: "toggle", l: "Stop charging at 80%", key: "power.limit", sub: "Better for long-term battery health", live: () => {
                            const problem = Pocod.controls.limit ?? "";
                            return problem === "none" ? { off: true, sub: "This battery has no charge limit" } : problem !== "" ? { sub: problem, tone: "urgent" } : ({});
                        } },
                    seg("Warn at", "power.warn", [["10%", 10], ["15%", 15], ["20%", 20]])
                ])
            ]] },
        { group: "SYSTEM", icon: "terminal", title: "Scripts & services", cap: "What runs without a window: on a schedule, in the background, or when you log in.", cols: [[
                grp("Scripts", root.serviceRows("script").concat([{ t: "btn", l: "Add a script", btn: "Open folder", sub: "A TOML file in ~/.config/poco/scripts: run, when (daily 02:00, every 10m, login, path:~/Downloads), catch_up, keep_awake", act: () => root.open(root.configDir + "/scripts") }])),
                grp("At login", root.serviceRows("login"))
            ], [
                grp("Background services", root.serviceRows("service")),
                note("server", `${root.systemParts} system parts (PipeWire, D-Bus, portals, poco's own) stay out of this list.`, "")
            ]] },
        // Board HCustomize: when this, then that, from rules.toml. The rules are read in their
        // own rows, so a change to them doesn't rebuild the page.
        { group: "SYSTEM", icon: "swap", title: "Rules", cap: "A rule's look and strip settings apply while it holds and go back by themselves. Do not disturb and night light are put back when it stops.", cols: [[
                note("swap", "Conditions: battery, charging, wifi, output, days, after, before. Outcomes: theme, skin, accent, motion, strip, dnd, nightlight, espresso.", ""),
                grp("When, then", [
                    { t: "devices", list: () => (Pocod.rules.problems ?? []).map(p => ({ icon: "alert", l: "rules.toml has a problem, so no rule runs", sub: p })).concat((Pocod.rules.items ?? []).map(r => ({ icon: "swap", l: r.when, sub: r.then, state: r.active ? "holds now" : "", dot: r.active ? "ok" : "" }))) },
                    { t: "btn", l: "Rules", btn: "Open rules.toml", sub: "~/.config/poco/rules.toml", act: () => Pocod.call("rules.edit", {}) }
                ])
            ]] },
        { group: "SYSTEM", icon: "lock", title: "Lock & session", cols: [[
                grp("Locking", [
                    Object.assign(seg("Lock when idle", "idle.lock", [["1 min", 60], ["5 min", 300], ["15 min", 900], ["Never", 0]]), { fmt: root.minutes }),
                    sw("Lock on suspend", "lock.on_suspend"),
                    off(sw("Lock when I walk away", "", "When your phone leaves Bluetooth range"), false),
                    off({ t: "chips", l: "Unlock with" }, ["*Password", "Fingerprint", "Security key"])
                ])
            ], [
                grp("Lock screen", [
                    seg("Notifications", "lock.notifications", [["Hide", "hide"], ["Count", "count"], ["Full", "full"]]),
                    sw("Media controls", "lock.media"),
                    sw("Blur the wallpaper", "lock.blur")
                ]),
                grp("Session", [
                    off(seg("At login", "", ["Empty desktop", "Restore last"]), "Empty desktop"),
                    { t: "key", l: "Session menu", get: () => root.keyOf("session", "mod+esc") }
                ])
            ]] },
        { group: "SYSTEM", icon: "eyeoff", title: "Privacy", cols: [[
                note("check", "poco sends nothing anywhere. No telemetry, and crash reports only when you choose to send one.", "ok"),
                grp("History", [
                    { t: "value", l: "Clipboard history", v: "In memory", chev: true, act: () => root.win.go("Clipboard") },
                    { t: "btn", l: "Recent items", btn: "Clear", danger: true, act: () => Pocod.call("recent.clear", {}) }
                ])
            ], [
                grp("Always allowed", [{ t: "devices", list: () => root.allowed.map(a => ({ icon: "eye", l: DesktopEntries.heuristicLookup(a.app)?.name ?? a.app, sub: a.what, state: "Revoke", act: () => Pocod.call("portal.revoke", a, () => root.win.refresh()) })) }]),
                grp("Indicators", [
                    sw("Mic, camera and screen dot", "privacy.dot", "Shown in the strip while in use"),
                    sw("Name the app", "privacy.names", "The dot expands to show who is using it")
                ])
            ]] },
        { group: "SYSTEM", icon: "timer", title: "Usage", page: "usage", feature: "usage", cols: [[
                grp("Habits", [
                    off(sw("Count usage", "", "Focused app while active, idle after 2 min"), false),
                    off({ t: "value", l: "Downtime", sub: "Only the apps you allow open from the palette; notifications wait", chev: true }, "23:30 – 07:00"),
                    off(sw("Break reminder", "", "After 50 minutes of active use"), false),
                    off(sw("Weekly summary", "", "A notification on Sunday evening"), false),
                    off({ t: "value", l: "Keep history", chev: true }, "90 days")
                ])
            ]] },
        { group: "SYSTEM", icon: "eye", title: "Accessibility", cols: [[
                grp("Seeing", [
                    sw("Reduce transparency", "accessibility.solid", "Glass becomes solid; colours stay the same"),
                    sw("High contrast", "accessibility.contrast"),
                    sw("Thicker focus ring", "accessibility.thick_focus"),
                    { t: "value", l: "Reduce motion", v: "from Appearance", chev: true, act: () => root.win.go("Appearance") }
                ])
            ], [
                grp("Typing and hearing", [
                    off(sw("Screen reader"), false),
                    off(sw("Sticky keys"), false),
                    off(seg("Colour filter", "", ["None", "Grey", "Warm"]), "None")
                ])
            ]] },
        { group: "SYSTEM", icon: "globe", title: "Region & language", cols: [[
                grp("", [
                    { t: "ro", l: "Language", sub: "Set in NixOS (i18n)", v: Quickshell.env("LANG") || "C" },
                    { t: "ro", l: "Formats", sub: "Set in NixOS (i18n)", v: Quickshell.env("LC_TIME") || Quickshell.env("LANG") || "C" },
                    seg("Time", "region.clock", [["12 h", "12"], ["24 h", "24"]]),
                    seg("Week starts", "region.week", [["Mon", "mon"], ["Sun", "sun"], ["Sat", "sat"]]),
                    off(seg("Units", "", ["Metric", "Imperial"], "Nothing in poco converts units yet"), "Metric"),
                    root.pick("Time zone", () => (root.zones?.zones ?? []).map(z => [z, z]), () => root.zones?.current ?? "", (v, done) => Pocod.call("time.zone", { zone: v }, r => {
                            done(r);
                            root.loadZones();
                        }), { sub: "Asks for your password", loading: () => root.zones === null, problem: () => root.zones?.error ?? "" })
                ]),
                ...root.pickNote
            ], [
                grp("Used by the palette", [
                    { t: "chips", l: "Dictionaries", sub: "English is built in. A language downloads its dictionaries to and from English, from FreeDict or WikDict.", get: () => Theme.languages.filter(l => l[0] !== "en").map(l => (root.flipping[l[0]] || (Pocod.config.define?.dictionaries ?? []).some(n => root.dictPair(n).includes(l[0]))) ? "*" + l[2] : l[2]), live: () => Object.keys(root.flipping).length > 0 ? { sub: "Finding the dictionaries…", tone: "waiting" } : ({}), flip: root.flipDictionaries }
                ].concat(root.dictionaryRows(), [
                    off({ t: "chips", l: "Speech languages" }, ["*Italian", "*English"])
                ]))
            ]] },
        { group: "SYSTEM", icon: "cube", title: "Default apps", cap: "Apps open files and links with these, through mimeapps.list. Make permanent commits it.", cols: [[
                ...root.pickNote,
                ...(root.apps?.writable === false ? [note("lock", root.apps.why, "", "Open file", root.openMimeapps)] : []),
                grp("", ["Terminal", "Browser", "Files", "Text editor", "Mail", "Images", "Video", "PDF"].map(row => {
                    const entry = () => root.apps?.rows.find(r => r.row === row);
                    const picked = root.pick(row, () => (entry()?.choices ?? []).map(c => [c.name, c.id, c.id]), () => entry()?.current ?? "", (v, done) => Pocod.call("apps.set", { row: row, app: v }, r => {
                            done(r);
                            root.loadApps();
                        }), { loading: () => root.apps === null });
                    return root.apps?.writable === false ? root.off(picked, entry()?.current ?? "Not set") : picked;
                }))
            ]] },
        { group: "SYSTEM", icon: "restart", title: "Updates & about", cols: [[
                { t: "about" },
                grp("Updates", [
                    off(seg("Channel", "", ["Stable", "Beta", "Nightly"]), "Stable"),
                    off(seg("Install updates", "", ["Ask", "Automatically"]), "Ask")
                ])
            ], [
                grp("Your config", [
                    { t: "value", l: "Config folder", v: "~/.config/poco", mono: true, chev: true, act: () => root.open(root.configDir) },
                    root.configButton("export", "Export settings", "Export…", "Exporting…", "A .tar.gz with config and providers"),
                    root.configButton("import", "Import settings", "Import…", "Importing…", "Replaces what the archive has; keeps a backup"),
                    Object.assign(root.configButton("reset", "Reset everything", "Reset…", "Resetting…", "Asks first; keeps a backup"), { danger: true, live: () => root.resetArmed ? { btn: "Reset everything?" } : root.configLive("reset") })
                ]),
                grp("Help", [
                    { t: "value", l: "Logs", v: "journalctl --user -u pocod", mono: true, act: () => Pocod.call("clip.copy", { text: "journalctl --user -u pocod" }) },
                    { t: "value", l: "Report a problem", v: "", sub: "Opens a pre-filled issue", chev: true, act: () => Pocod.call("version", {}, r => root.open("https://github.com/demic-dev/poco/issues/new?body=" + encodeURIComponent("poco " + r.version + "\n\nWhat happened:\n"))) }
                ])
            ]] }
    ]
}
