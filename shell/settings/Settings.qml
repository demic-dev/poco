import QtQuick
import QtQuick.Effects
import QtQuick.Layouts
import QtQuick.Shapes
import Quickshell
import Quickshell.Networking
import Quickshell.Services.Pipewire
import Quickshell.Services.UPower
import Quickshell.Wayland
import Quickshell.Widgets
import qs
import qs.kit

// The Settings window (boards HSettingsGlass, HSettingsSections, HUsage): `poco ui surface=settings`,
// optionally with `section=Sound`. Every change goes straight to config.toml through pocod, with
// no Save button; ctrl+z undoes the last one, as mod+z does anywhere. ctrl+f searches, ctrl+PgUp/PgDn change section,
// Tab and shift+Tab move through everything you can click, ↑↓ move between rows, ←→ change a choice,
// Space or ↵ toggles, a text field saves when you leave it and Esc puts it back, ctrl+c copies the row's config key.
// While a resolution or scale waits for an answer, ↵ on Keep keeps it and Esc, anywhere here, goes back.
Scope {
    id: root

    property bool open: false
    property int current: 0
    property string search: ""
    // The row a search hit opens, focused once it is drawn.
    property var pendingFocus: null
    property string why: ""
    property string version: ""
    // Recording a shortcut (Settings › Shortcuts): the row ("poco:<id>" or "niri:<keys>"), the keys
    // pressed that clash and wait for ↵, why the keys were refused, the row whose request runs, how
    // the last one failed ({rid, text}), and the row to focus once the list is drawn again (rows are
    // recreated when it changes).
    property string recording: ""
    property string pressed: ""
    property string recordHint: ""
    property string saving: ""
    property var keyFailed: ({ rid: "", text: "" })
    property string focusKey: ""
    // niri keeps its own keys unless it grants the shortcut inhibitor; `slow` is half a second into a recording.
    property bool inhibited: false
    property bool slow: false
    // Make permanent (board HPermanent): the config folder's git state, from pocod.
    property var git: ({ repo: null })
    property bool reviewing: false
    property bool pushing: false
    // A commit on its way: Commit says so, and ↵ waits for it.
    property bool committing: false
    property string reviewError: ""
    // The commit message: pocod's until you reword it.
    property string draft: ""
    property bool reworded: false
    // The review's diff, shown under its files while d is on: `git diff HEAD` of the folder.
    property var diff: null
    // Items of the window, which the rows below reach.
    property Item searchRef: null
    property var pickerRef: null

    // A Bluetooth device, a saved Wi-Fi network ({wifi: name}), a network to join ({join: name}), an
    // online account ({goa}) or a choice ({pick}) whose
    // page is open, over its section.
    property var device: null
    // The list open over a row, or null: {item: the row, kind: "pick" (one choice, as Sections.pick
    // has it) or "picks" (several, as Sections.picks has it), p: the choice}.
    property var dropdown: null
    function drop(item, kind, p) {
        dropdown = { item: item, kind: kind, p: p };
    }
    function closeDrop() {
        const row = dropdown?.item;
        dropdown = null;
        row?.forceActiveFocus();
    }
    readonly property var section: device ? (device.join !== undefined ? sections.join(device) : device.goa ? sections.account(device.goa) : device.wifi ? sections.network(device.wifi) : device.pick ? sections.picker(device.pick) : sections.device(device)) : sections.all[current]
    readonly property string configFile: sections.configDir + "/config.toml"

    // Tokens only this window uses (HSettingsGlass renderVals).
    readonly property bool calm: Theme.skin === "calm"
    readonly property color track: Theme.dark ? Qt.rgba(1, 1, 1, calm ? .10 : .12) : Theme.rgba(20, 22, 28, calm ? .10 : .12)
    readonly property color tint: calm ? (Theme.dark ? Qt.rgba(1, 1, 1, .07) : Theme.rgba(20, 22, 28, .05)) : Qt.alpha(Theme.tok.accent, Theme.dark ? .2 : .12)
    readonly property color card: calm ? (Theme.dark ? Qt.rgba(1, 1, 1, .03) : Qt.rgba(1, 1, 1, .6)) : (Theme.dark ? Qt.rgba(1, 1, 1, .05) : Qt.rgba(1, 1, 1, .72))
    readonly property color warn: Theme.dark ? (calm ? "#E3C38E" : "#F2C27B") : (calm ? "#8A5A12" : "#9A5B00")

    function value(key) {
        let v = Pocod.config;
        for (const part of key.split("."))
            v = v?.[part];
        return v;
    }

    function set(key, v) {
        if (value(key) !== v)
            Pocod.call("config.set", { key: key, value: v });
    }

    // Every config key a section's rows write.
    function keysOf(s) {
        const keys = [];
        for (const col of s.cols)
            for (const block of col)
                for (const row of block.rows ?? [block])
                    if (row.key && !row.off)
                        keys.push(row.key);
        return keys;
    }

    onRecordingChanged: {
        pressed = "";
        recordHint = "";
        slow = false;
    }

    // Keys as the daemon compares them (keys::normalize): modifiers in a fixed order, Super as Mod.
    function norm(combo) {
        const parts = combo.toLowerCase().split("+");
        const key = parts.pop();
        const alias = { super: "mod", win: "mod", control: "ctrl" };
        const mods = parts.map(m => alias[m] ?? m);
        return ["mod", "ctrl", "alt", "shift"].filter(m => mods.includes(m)).concat(key).join("+");
    }

    readonly property var keyNames: [[Qt.Key_Space, "Space"], [Qt.Key_Return, "Return"], [Qt.Key_Enter, "Return"], [Qt.Key_Escape, "Escape"], [Qt.Key_Backspace, "BackSpace"], [Qt.Key_Tab, "Tab"], [Qt.Key_Backtab, "Tab"], [Qt.Key_Semicolon, "Semicolon"], [Qt.Key_Colon, "Semicolon"], [Qt.Key_Period, "Period"], [Qt.Key_Greater, "Period"], [Qt.Key_Comma, "Comma"], [Qt.Key_Less, "Comma"], [Qt.Key_Slash, "Slash"], [Qt.Key_Question, "Slash"], [Qt.Key_Minus, "Minus"], [Qt.Key_Underscore, "Minus"], [Qt.Key_Equal, "Equal"], [Qt.Key_Plus, "Equal"], [Qt.Key_BracketLeft, "BracketLeft"], [Qt.Key_BraceLeft, "BracketLeft"], [Qt.Key_BracketRight, "BracketRight"], [Qt.Key_BraceRight, "BracketRight"], [Qt.Key_QuoteLeft, "Grave"], [Qt.Key_AsciiTilde, "Grave"], [Qt.Key_Apostrophe, "Apostrophe"], [Qt.Key_QuoteDbl, "Apostrophe"], [Qt.Key_Backslash, "Backslash"], [Qt.Key_Bar, "Backslash"], [Qt.Key_Exclam, "1"], [Qt.Key_At, "2"], [Qt.Key_NumberSign, "3"], [Qt.Key_Dollar, "4"], [Qt.Key_Percent, "5"], [Qt.Key_AsciiCircum, "6"], [Qt.Key_Ampersand, "7"], [Qt.Key_Asterisk, "8"], [Qt.Key_ParenLeft, "9"], [Qt.Key_ParenRight, "0"], [Qt.Key_Print, "Print"], [Qt.Key_Pause, "Pause"], [Qt.Key_Insert, "Insert"], [Qt.Key_Delete, "Delete"], [Qt.Key_Left, "Left"], [Qt.Key_Right, "Right"], [Qt.Key_Up, "Up"], [Qt.Key_Down, "Down"], [Qt.Key_Home, "Home"], [Qt.Key_End, "End"], [Qt.Key_PageUp, "Page_Up"], [Qt.Key_PageDown, "Page_Down"]]

    // The key event as niri names it ("Mod+Shift+K"); "" for a key that is only a modifier or has no name.
    // Shifted symbols are named by the key's unshifted one, as niri matches them.
    function niriCombo(e) {
        const k = e.key;
        const name = (k >= Qt.Key_A && k <= Qt.Key_Z) || (k >= Qt.Key_0 && k <= Qt.Key_9) ? String.fromCharCode(k) : k >= Qt.Key_F1 && k <= Qt.Key_F24 ? `F${k - Qt.Key_F1 + 1}` : keyNames.find(x => x[0] === k)?.[1];
        if (!name)
            return "";
        const m = e.modifiers;
        return [m & Qt.MetaModifier ? "Mod" : "", m & Qt.ControlModifier ? "Ctrl" : "", m & Qt.AltModifier ? "Alt" : "", m & Qt.ShiftModifier ? "Shift" : ""].filter(x => x).concat(name).join("+");
    }

    // The same rule as keys::valid: a modifier, unless the key works alone.
    function usable(combo) {
        return combo.includes("+") || /^(F\d+|Print|Pause|Insert)$/.test(combo);
    }

    // The keys as Key draws them, from niri's names.
    function caps(combo) {
        const names = { Escape: "esc", Return: "↵", BackSpace: "⌫", Semicolon: ";", Period: ".", Comma: ",", Slash: "/", Minus: "-", Equal: "=", Grave: "`", Apostrophe: "'", Backslash: "\\" };
        return combo.split("+").map(p => names[p] ?? p.replace("_", " ").toLowerCase()).join("+");
    }

    // What `combo` collides with besides row `rid`: {kind: "poco", label} or {kind: "niri", action}.
    function clashOf(combo, rid) {
        const wanted = norm(combo);
        const poco = sections.keys?.poco.find(k => "poco:" + k.id !== rid && k.combo !== "" && norm(k.combo) === wanted);
        if (poco)
            return { kind: "poco", label: poco.label };
        const niri = sections.keys?.niri.find(k => "niri:" + k.combo !== rid && norm(k.combo) === wanted);
        return niri ? { kind: "niri", action: niri.action } : null;
    }

    // Saves the keys of a row ("" removes them). `take` moves them from the poco key that has them.
    function recordKey(rid, combo, take) {
        if (saving !== "")
            return;
        saving = rid;
        recording = "";
        keyFailed = { rid: "", text: "" };
        const [kind, id] = [rid.slice(0, rid.indexOf(":")), rid.slice(rid.indexOf(":") + 1)];
        const done = r => {
            root.saving = "";
            if (r.error)
                root.keyFailed = { rid: rid, text: r.error };
        };
        if (combo !== "") {
            focusKey = kind === "poco" ? rid : "niri:" + combo;
            focusTimer.restart();
        }
        if (kind === "poco")
            Pocod.call("keys.set", { key: id, combo: combo, take: take }, done);
        else
            Pocod.call("niri.bind", { old: id, new: combo }, done);
    }

    function reset() {
        for (const k of keysOf(section))
            Pocod.call("config.unset", { key: k });
        if (section.title === "Shortcuts")
            for (const k of sections.keys?.poco ?? [])
                if (k.keys !== k.default)
                    Pocod.call("config.unset", { key: "keys." + k.id });
    }

    // Only a different answer reaches the rows that show it.
    function refreshSaved() {
        Pocod.call("wifi.saved", {}, r => {
            const items = r.items ?? null;
            if (JSON.stringify(items) !== JSON.stringify(sections.saved))
                sections.saved = items;
        });
    }

    function refresh() {
        if (sections.all[current].title === "Network & Bluetooth")
            refreshSaved();
        // Only a different answer reaches the rows that show it.
        Pocod.call("portal.allowed", {}, r => {
            if (JSON.stringify(r.items ?? []) !== JSON.stringify(sections.allowed))
                sections.allowed = r.items ?? [];
        });
        // A reply carries its request's id, which differs every time.
        Pocod.call("calendar.list", {}, r => {
            delete r.id;
            if (JSON.stringify(r) !== JSON.stringify(sections.calendars))
                sections.calendars = r;
        });
        Pocod.call("accounts.list", {}, r => {
            delete r.id;
            if (JSON.stringify(r) !== JSON.stringify(sections.goa))
                sections.goa = r;
        });
        Pocod.call("keys.list", {}, r => {
            delete r.id;
            if (JSON.stringify(r) !== JSON.stringify(sections.keys))
                sections.keys = r;
        });
        Pocod.call("permanent.status", {}, r => {
            root.git = r;
            if (!root.reworded)
                root.draft = r.message ?? "";
        });
    }

    function commit(message) {
        if (committing)
            return;
        committing = true;
        root.reviewError = "";
        Pocod.call("permanent.commit", { message: message }, r => {
            root.committing = false;
            if (r.error)
                root.reviewError = r.error;
            else
                root.reviewing = false;
        });
    }

    function push() {
        if (pushing)
            return;
        pushing = true;
        Pocod.call("permanent.push", {}, () => root.pushing = false);
    }

    function go(title) {
        device = null;
        const i = sections.all.findIndex(s => s.title === title);
        if (i >= 0)
            current = i;
        search = "";
    }

    // The next row with a control after `from` in Tab order, past buttons, cards and fields;
    // null at either end. Only SettingRow has `row`. Going down past the last row wraps through
    // the title bar to the search field, going up past the first reaches it too: both mean the end.
    function nextRow(from, down) {
        let next = from.nextItemInFocusChain(down);
        while (next && next !== from && next !== searchRef && next.row === undefined)
            next = next.nextItemInFocusChain(down);
        return next && next !== searchRef && next.row !== undefined ? next : null;
    }

    // A text field's value for a config key, saved when you leave the field; unchanged sends
    // nothing. pocod checks the whole file and lists every problem (config::load); `failed`
    // gets this key's, without the key: "expected a path or a name".
    function saveField(key, text, failed) {
        if (String(value(key) ?? "") === text)
            return;
        Pocod.call("config.set", { key: key, value: text }, r => {
            if (!r.error || !failed)
                return;
            const mine = (r.problems ?? []).find(p => p.startsWith(key + ": ")) ?? r.error;
            failed(mine.replace(key + ": ", ""));
        });
    }

    // The row's value as the search list shows it.
    function shown(row) {
        const v = row.off ? row.v : row.get ? row.get() : row.key ? value(row.key) : row.v;
        if (row.t === "toggle")
            return v ? "on" : "off";
        if (row.t === "seg")
            return row.off ? v : (row.opts.find(o => o[1] === v)?.[0] ?? (row.fmt ? row.fmt(v) : String(v)));
        if (row.t === "slider")
            return row.off ? v[1] : row.text(v);
        if (row.t === "accent" || row.t === "wallpaper")
            return v === "" ? "the skin's own" : v;
        return typeof v === "string" ? v : "";
    }

    readonly property var hits: {
        const q = search.trim().toLowerCase();
        if (q === "")
            return [];
        const found = [];
        sections.all.forEach((s, si) => {
            for (const col of s.cols)
                for (const block of col)
                    for (const row of block.rows ?? [])
                        if (row.l) {
                            const text = row.l.toLowerCase().includes(q) || !row.sub ? row.l : `${row.l} (${row.sub})`;
                            const at = text.toLowerCase().indexOf(q);
                            if (at >= 0)
                                found.push({ section: si, row: row, text: text, at: at, len: q.length });
                        }
        });
        return found;
    }
    property int hit: 0
    onSearchChanged: hit = 0

    onDeviceChanged: currentChanged()
    // `section` may still be the old one while this runs, so read the new one from `current`;
    // a reply that comes back after the next switch is dropped.
    onCurrentChanged: {
        dropdown = null;
        why = "";
        if (sections.all[current].title === "Network & Bluetooth")
            sections.hideAgain();
        else
            sections.leaveNetwork();
        if (device?.address)
            Pocod.call("headphones.profiles", { address: device.address }, r => sections.headset = { current: r.current, profiles: r.profiles ?? [], mic: r.mic ?? "headset" });
        const at = current;
        if (!device && sections.all[at].title === "Network & Bluetooth" || device?.wifi || device?.join !== undefined)
            refreshSaved();
        if (device?.wifi)
            sections.loadDetails(device.wifi, false);
        const title = sections.all[at].title;
        if (title === "Keyboard")
            sections.loadXkb();
        else if (title === "Default apps")
            sections.loadApps();
        else if (title === "Region & language")
            sections.loadZones();
        else if (title === "Displays")
            sections.loadDisplays();
        const feature = device ? "" : sections.all[at].feature;
        if (feature)
            Pocod.call(feature + ".status", {}, r => {
                if (root.current === at)
                    root.why = r.why ? r.why + "." : "";
            });
    }

    Sections {
        id: sections

        win: root
    }

    // Quickshell lists a network that is neither saved nor connected only while its scanner runs
    // (src/network/nm/wireless.cpp), which also rescans now and then.
    Binding {
        when: root.open && sections.wifiSearched && sections.wifi !== null
        target: sections.wifi
        property: "scannerEnabled"
        value: true
    }

    // The pairing question BlueZ asks, shown on this page as in the control center.
    Connections {
        target: Pocod

        function onEvent(msg) {
            if (msg.event === "bt.agent")
                sections.agent = msg.kind === "done" ? null : msg;
        }
    }

    // A join waits for the network to come up, or for NetworkManager to refuse it.
    Connections {
        target: sections.waitingFor

        function onConnectionFailed(reason) {
            const why = { [ConnectionFailReason.NoSecrets]: "Wrong password", [ConnectionFailReason.WifiAuthTimeout]: "No answer", [ConnectionFailReason.WifiNetworkLost]: "Out of range" };
            sections.failJoin(why[reason] ?? "Couldn't join");
        }
    }
    Timer {
        interval: 500
        repeat: true
        running: sections.joining !== ""
        onTriggered: sections.joinStep()
    }

    PwObjectTracker {
        objects: [sections.sink, sections.source]
    }

    // The saved row keeps its claim on the keyboard until the page has stopped being rebuilt.
    Timer {
        id: focusTimer

        interval: 1500
        onTriggered: root.focusKey = ""
    }

    // niri takes a moment to apply what was tried or written before it reports it.
    Timer {
        id: displaysSoon

        interval: 400
        onTriggered: if (sections.displays !== null)
            sections.loadDisplays()
    }

    // The seconds Keep these settings? has left.
    Timer {
        interval: 1000
        repeat: true
        running: root.open && Pocod.displaysPending !== null
        triggeredOnStart: true
        onTriggered: sections.nowSec = Math.floor(Date.now() / 1000)
    }

    // Reset asks for a second press for 5 s.
    Timer {
        interval: 5000
        running: sections.resetArmed
        onTriggered: sections.resetArmed = false
    }

    Connections {
        target: Pocod

        // Replies to requests in flight never come after a reconnect (Pocod drops them).
        function onConnectedChanged() {
            root.committing = false;
            root.pushing = false;
            sections.waiting = "";
        }

        function onEvent(msg) {
            if (msg.event === "ui" && msg.surface === "settings") {
                sections.linkError = "";
                if (msg.section)
                    root.go(msg.section);
                root.open = true;
                root.refresh();
                if (msg.do === "permanent")
                    root.reviewing = true;
            } else if (root.open && (msg.event === "config" || msg.event === "permanent" || msg.event === "niriconfig")) {
                root.refresh();
            }
            if (root.open && (msg.event === "displays" || msg.event === "niriconfig"))
                displaysSoon.restart();
        }
    }

    LazyLoader {
        active: root.open

        FloatingWindow {
            id: win

            title: "Settings"
            implicitWidth: 1112
            implicitHeight: 780
            minimumSize: Qt.size(880, 560)
            color: "transparent"
            onVisibleChanged: {
                if (!visible) {
                    sections.leaveNetwork();
                    root.open = false;
                }
            }
            Component.onCompleted: {
                root.searchRef = searchField;
                root.pickerRef = picker;
                searchField.forceActiveFocus();
                Pocod.call("version", {}, r => root.version = r.version ?? "");
                root.currentChanged();
            }
            BackgroundEffect.blurRegion: Region {
                item: frame
                radius: frame.radius
            }
            ShortcutInhibitor {
                window: win
                enabled: root.recording !== ""
                onActiveChanged: root.inhibited = active
            }
            Timer {
                interval: 500
                running: root.recording !== ""
                onTriggered: root.slow = true
            }

            Rectangle {
                id: frame

                anchors.fill: parent
                radius: win.fullscreen ? 0 : 16
                color: Theme.tok.surface
                border.width: 1
                border.color: Theme.tok.line

                Window.onActiveChanged: if (!Window.active)
                    root.recording = ""

                // Whatever takes the keyboard in the page scrolls into view: a row, a field, a button.
                readonly property Item focused: Window.activeFocusItem
                function inPage(item) {
                    for (let i = item; i; i = i.parent)
                        if (i === flick.contentItem)
                            return true;
                    return false;
                }
                onFocusedChanged: {
                    if (!inPage(focused))
                        return;
                    const p = focused.mapToItem(flick.contentItem, 0, 0);
                    if (p.y < flick.contentY)
                        flick.contentY = Math.max(0, p.y - 12);
                    else if (p.y + focused.height > flick.contentY + flick.height)
                        flick.contentY = p.y + focused.height - flick.height + 12;
                }

                Shortcut {
                    sequence: "Ctrl+F"
                    onActivated: searchField.forceActiveFocus()
                }
                Shortcut {
                    sequence: "Escape"
                    enabled: Pocod.displaysPending !== null && root.dropdown === null
                    onActivated: Pocod.call("displays.revert", {})
                }
                Shortcut {
                    sequence: "Ctrl+Z"
                    onActivated: Pocod.call("undo", {})
                }
                Shortcut {
                    sequence: "Ctrl+PgDown"
                    onActivated: root.current = (root.current + 1) % sections.all.length
                }
                Shortcut {
                    sequence: "Ctrl+PgUp"
                    onActivated: root.current = (root.current + sections.all.length - 1) % sections.all.length
                }

                // poco's own file chooser, the one apps get through the portal.
                QtObject {
                    id: picker

                    function open() {
                        Dialogs.open({ who: "Settings", filters: [{ name: "Images", globs: ["*.png", "*.jpg", "*.jpeg", "*.webp"] }] }, uris => {
                            if (uris.length > 0)
                                root.set("appearance.wallpaper", decodeURIComponent(uris[0].replace(/^file:\/\//, "")));
                        });
                    }
                }

                // The title bar.
                Item {
                    id: titleBar

                    width: parent.width
                    height: 44

                    Mark {
                        x: 16
                        anchors.verticalCenter: parent.verticalCenter
                        size: 16
                    }
                    Label {
                        id: windowTitle

                        anchors.centerIn: parent
                        text: "Settings"
                        font.pixelSize: Theme.fs(13)
                        font.weight: Font.DemiBold
                    }
                    DevMark {
                        anchors.left: windowTitle.right
                        anchors.leftMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                    }
                    Row {
                        anchors.right: parent.right
                        anchors.rightMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 6

                        // Make permanent, and the arrow that pushes: quiet when there is nothing to do.
                        Rectangle {
                            readonly property int count: root.git.changes?.length ?? 0
                            readonly property int ahead: root.git.ahead ?? 0

                            visible: !!root.git.repo
                            anchors.verticalCenter: parent.verticalCenter
                            width: gitRow.implicitWidth + 2
                            height: 28
                            radius: 9
                            color: Theme.tok.bgField
                            border.color: Theme.tok.lineStrong
                            clip: true

                            Row {
                                id: gitRow

                                // Inside the 1px border, so the segments' corners are concentric with the pill's.
                                x: 1
                                y: 1
                                height: parent.height - 2

                                Rectangle {
                                    id: commitButton

                                    width: commitRow.implicitWidth + 19
                                    height: parent.height
                                    radius: 8
                                    color: parent.parent.count > 0 ? Theme.tok.selectBg : "transparent"
                                    activeFocusOnTab: gitRow.parent.count > 0
                                    Keys.onPressed: e => {
                                        if (e.key === Qt.Key_Space || e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
                                            if (gitRow.parent.count > 0)
                                                root.reviewing = true;
                                            e.accepted = true;
                                        }
                                    }

                                    Hit {
                                        anchors.fill: parent
                                        enabled: gitRow.parent.count > 0
                                        onClicked: root.reviewing = true
                                    }
                                    Row {
                                        id: commitRow

                                        x: 10
                                        anchors.verticalCenter: parent.verticalCenter
                                        spacing: 8

                                        Icon {
                                            anchors.verticalCenter: parent.verticalCenter
                                            icon: "check"
                                            size: 13
                                            color: gitRow.parent.count > 0 ? Theme.tok.accent : Theme.tok.ok
                                        }
                                        Label {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: gitRow.parent.count > 0 ? "Make permanent" : "Saved in git"
                                            font.pixelSize: Theme.fs(12)
                                            font.weight: Font.Bold
                                            color: gitRow.parent.count > 0 ? Theme.tok.fg : Theme.tok.fgMuted
                                        }
                                        Rectangle {
                                            visible: gitRow.parent.count > 0
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: Math.max(18, countLabel.implicitWidth + 10)
                                            height: 18
                                            radius: 9
                                            color: Theme.tok.accent

                                            Label {
                                                id: countLabel

                                                anchors.centerIn: parent
                                                text: gitRow.parent.count
                                                font.pixelSize: Theme.fs(11)
                                                font.weight: Font.Bold
                                                color: Theme.tok.onAccent
                                            }
                                        }
                                    }
                                    FocusRing {
                                        inside: true
                                    }
                                }
                                Rectangle {
                                    width: 1
                                    height: parent.height
                                    color: Theme.tok.lineStrong
                                }
                                Rectangle {
                                    id: pushButton

                                    width: pushRow.implicitWidth + 17
                                    height: parent.height
                                    radius: 8
                                    color: "transparent"
                                    activeFocusOnTab: gitRow.parent.ahead > 0
                                    Keys.onPressed: e => {
                                        if (e.key === Qt.Key_Space || e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
                                            if (gitRow.parent.ahead > 0)
                                                root.push();
                                            e.accepted = true;
                                        }
                                    }

                                    Hit {
                                        anchors.fill: parent
                                        radius: 8
                                        enabled: gitRow.parent.ahead > 0
                                        onClicked: root.push()
                                    }
                                    Row {
                                        id: pushRow

                                        anchors.centerIn: parent
                                        spacing: 5

                                        Label {
                                            visible: gitRow.parent.ahead > 0
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: "↑" + gitRow.parent.ahead
                                            font.pixelSize: Theme.fs(11)
                                            font.weight: Font.Bold
                                            color: Theme.tok.accent
                                        }
                                        Icon {
                                            visible: !root.pushing
                                            anchors.verticalCenter: parent.verticalCenter
                                            icon: "upload"
                                            size: 13
                                            color: gitRow.parent.ahead > 0 ? Theme.tok.accent : Theme.tok.fgMuted
                                        }
                                        // While pushing, a ring in its place with an accent arc going round.
                                        Rectangle {
                                            visible: root.pushing
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: 11
                                            height: 11
                                            radius: 5.5
                                            color: "transparent"
                                            border.width: 2
                                            border.color: Theme.tok.lineStrong

                                            Busy {
                                                anchors.fill: parent
                                                radius: 5.5
                                                running: root.pushing
                                            }
                                        }
                                    }
                                    FocusRing {
                                        inside: true
                                    }
                                }
                            }
                        }
                        Item {
                            visible: !!root.git.repo
                            width: 6
                            height: 1
                        }
                        RoundButton {
                            icon: "expand"
                            size: 13
                            onClicked: win.fullscreen = !win.fullscreen
                        }
                        RoundButton {
                            icon: "x"
                            size: 14
                            onClicked: root.open = false
                        }
                    }
                    Rectangle {
                        anchors.bottom: parent.bottom
                        width: parent.width
                        height: 1
                        color: Theme.tok.line
                    }
                }

                // What Make permanent will commit: ↵ commits, Esc keeps the changes, d diff, h reword.
                MouseArea {
                    anchors.fill: parent
                    z: 9
                    visible: root.reviewing
                    onClicked: root.reviewing = false
                }
                Surface {
                    id: review

                    z: 10
                    visible: root.reviewing
                    x: parent.width - width - 16
                    y: titleBar.height + 8
                    width: 470
                    height: reviewColumn.implicitHeight + 32
                    radius: 16
                    onVisibleChanged: {
                        if (!visible) {
                            commitButton.forceActiveFocus();
                            return;
                        }
                        root.reworded = false;
                        root.draft = root.git.message ?? "";
                        root.reviewError = "";
                        root.diff = null;
                        reviewKeys.forceActiveFocus();
                    }

                    // A click on the popover's empty space stays here instead of closing it.
                    MouseArea {
                        anchors.fill: parent
                    }

                    Item {
                        id: reviewKeys

                        Keys.onPressed: e => {
                            if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter)
                                root.commit(root.draft);
                            else if (e.key === Qt.Key_Escape)
                                root.reviewing = false;
                            else if (e.key === Qt.Key_D && root.diff)
                                root.diff = null;
                            else if (e.key === Qt.Key_D)
                                Pocod.call("permanent.diff", {}, r => root.diff = (r.diff ?? "").split("\n"));
                            else if (e.key === Qt.Key_H)
                                message.forceActiveFocus();
                            else if (e.key === Qt.Key_Tab || e.key === Qt.Key_Backtab)
                                message.forceActiveFocus();
                            else
                                return;
                            e.accepted = true;
                        }
                    }

                    Column {
                        id: reviewColumn

                        x: 16
                        y: 16
                        width: parent.width - 32
                        spacing: 12

                        Label {
                            readonly property int count: root.git.changes?.length ?? 0
                            text: `${count === 1 ? "1 change" : count + " changes"} since ${root.git.base ?? ""}`
                            font.pixelSize: Theme.fs(15)
                            font.weight: Font.Bold
                        }
                        Flow {
                            width: parent.width
                            spacing: 6

                            Repeater {
                                model: root.git.files ?? []

                                Rectangle {
                                    required property string modelData

                                    width: fileLabel.implicitWidth + 18
                                    height: 24
                                    radius: 12
                                    color: Theme.tok.bgField

                                    Label {
                                        id: fileLabel

                                        anchors.centerIn: parent
                                        text: parent.modelData
                                        font.family: Theme.tok.fontMono
                                        font.pixelSize: Theme.fs(11)
                                        color: Theme.tok.fgMuted
                                    }
                                }
                            }
                        }
                        Rectangle {
                            visible: !!root.diff
                            width: parent.width
                            height: Math.min(diffList.contentHeight + 16, 280)
                            radius: 10
                            color: Theme.tok.bgField

                            ListView {
                                id: diffList

                                anchors.fill: parent
                                anchors.margins: 8
                                clip: true
                                boundsBehavior: Flickable.StopAtBounds
                                Fling { view: diffList }
                                model: root.diff ?? []

                                delegate: Label {
                                    required property string modelData

                                    width: ListView.view.width
                                    text: modelData
                                    textFormat: Text.PlainText
                                    font.family: Theme.tok.fontMono
                                    font.pixelSize: Theme.fs(11)
                                    color: modelData.startsWith("+") && !modelData.startsWith("+++") ? Theme.tok.ok : modelData.startsWith("-") && !modelData.startsWith("---") ? Theme.tok.urgent : Theme.tok.fgMuted
                                }
                            }
                        }
                        Rectangle {
                            width: parent.width
                            height: 40
                            radius: 10
                            color: Theme.tok.bgField
                            border.color: Theme.tok.accent

                            TextInput {
                                id: message

                                anchors.fill: parent
                                leftPadding: 12
                                rightPadding: 12
                                verticalAlignment: TextInput.AlignVCenter
                                font.family: Theme.tok.fontMono
                                font.pixelSize: Theme.fs(12)
                                font.weight: Font.Bold
                                color: Theme.tok.fg
                                selectionColor: Theme.tok.selectBg
                                clip: true
                                text: root.draft
                                onTextEdited: {
                                    root.draft = text;
                                    root.reworded = true;
                                }
                                onAccepted: root.commit(text)
                                Keys.onEscapePressed: reviewKeys.forceActiveFocus()
                                Keys.onTabPressed: reviewKeys.forceActiveFocus()
                                Keys.onBacktabPressed: reviewKeys.forceActiveFocus()
                                Ibeam {}
                            }
                        }
                        Label {
                            visible: root.reviewError !== ""
                            width: parent.width
                            text: root.reviewError
                            wrapMode: Text.Wrap
                            font.pixelSize: Theme.fs(12)
                            color: Theme.tok.urgent
                        }
                        RowLayout {
                            width: parent.width
                            spacing: 8

                            Key {
                                keys: "d"
                            }
                            Label {
                                text: "diff"
                                font.pixelSize: Theme.fs(12)
                                color: Theme.tok.fgFaint
                            }
                            Key {
                                keys: "h"
                            }
                            Label {
                                text: "reword"
                                font.pixelSize: Theme.fs(12)
                                color: Theme.tok.fgFaint
                            }
                            Item {
                                Layout.fillWidth: true
                            }
                            Rectangle {
                                implicitWidth: commitLabel.implicitWidth + 50
                                implicitHeight: 32
                                radius: 9
                                color: Theme.tok.accent

                                Hit {
                                    anchors.fill: parent
                                    onClicked: root.commit(root.draft)
                                }
                                Row {
                                    anchors.centerIn: parent
                                    spacing: 8

                                    Label {
                                        id: commitLabel

                                        anchors.verticalCenter: parent.verticalCenter
                                        text: root.committing ? "Committing…" : "Commit"
                                        font.pixelSize: Theme.fs(13)
                                        font.weight: Font.Bold
                                        color: Theme.tok.onAccent

                                        Pulse on opacity {
                                            waiting: root.committing
                                        }
                                    }
                                    Key {
                                        anchors.verticalCenter: parent.verticalCenter
                                        keys: "↵"
                                    }
                                }
                            }
                        }
                    }
                }

                // The section list, with search on top.
                Item {
                    id: nav

                    y: titleBar.height
                    width: 252
                    height: parent.height - y
                    clip: true

                    Rectangle {
                        anchors.right: parent.right
                        width: 1
                        height: parent.height
                        color: Theme.tok.line
                    }

                    Rectangle {
                        id: searchBox

                        x: 10
                        y: 10
                        width: parent.width - 20
                        height: 36
                        radius: 10
                        color: Theme.tok.bgField
                        border.width: searchField.activeFocus ? 1 : 0
                        border.color: Theme.tok.accent

                        Icon {
                            x: 10
                            anchors.verticalCenter: parent.verticalCenter
                            icon: "search"
                            size: 15
                            color: Theme.tok.fgFaint
                        }
                        TextInput {
                            id: searchField

                            x: 33
                            width: parent.width - x - (searchField.text === "" ? 56 : 80)
                            anchors.verticalCenter: parent.verticalCenter
                            text: root.search
                            onTextEdited: root.search = text
                            font.family: Theme.tok.fontUi
                            font.pixelSize: Theme.fs(13)
                            color: Theme.tok.fg
                            selectionColor: Theme.tok.selectBg
                            clip: true
                            activeFocusOnTab: true
                            Keys.onPressed: e => {
                                if (e.key === Qt.Key_Escape) {
                                    root.search = "";
                                } else if (e.key === Qt.Key_Down && root.search === "") {
                                    root.nextRow(searchField, true)?.forceActiveFocus();
                                } else if (e.key === Qt.Key_Down) {
                                    root.hit = Math.min(root.hits.length - 1, root.hit + 1);
                                } else if (e.key === Qt.Key_Up) {
                                    root.hit = Math.max(0, root.hit - 1);
                                } else if ((e.key === Qt.Key_Return || e.key === Qt.Key_Enter) && root.hits.length > 0) {
                                    const h = root.hits[root.hit];
                                    root.pendingFocus = h.row;
                                    root.current = h.section;
                                    root.search = "";
                                } else {
                                    return;
                                }
                                e.accepted = true;
                            }

                            Label {
                                visible: searchField.text === ""
                                text: "Search settings"
                                font.pixelSize: Theme.fs(13)
                                color: Theme.tok.fgFaint
                            }
                            Ibeam {}
                        }
                        Label {
                            anchors.right: parent.right
                            anchors.rightMargin: 10
                            anchors.verticalCenter: parent.verticalCenter
                            visible: root.search !== ""
                            text: root.hits.length === 1 ? "1 setting" : `${root.hits.length} settings`
                            font.pixelSize: Theme.fs(12)
                            color: Theme.tok.fgFaint
                        }
                        Key {
                            anchors.right: parent.right
                            anchors.rightMargin: 8
                            anchors.verticalCenter: parent.verticalCenter
                            visible: root.search === ""
                            keys: "ctrl+f"
                        }
                    }

                    ListView {
                        id: navList

                        anchors.fill: parent
                        anchors.topMargin: searchBox.y + searchBox.height + 6
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        bottomMargin: 40
                        spacing: 2
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds
                        Fling { view: navList }
                        model: {
                            const out = [];
                            sections.all.forEach((s, i) => {
                                if (i === 0 || sections.all[i - 1].group !== s.group)
                                    out.push({ head: s.group });
                                out.push({ i: i });
                            });
                            return out;
                        }
                        delegate: Item {
                            id: entry

                            required property var modelData
                            readonly property var s: modelData.head ? null : sections.all[modelData.i]
                            readonly property bool on: !modelData.head && modelData.i === root.current && root.search === ""

                            width: navList.width
                            height: modelData.head ? 29 : 30

                            Label {
                                visible: !!entry.modelData.head
                                x: 10
                                y: 10
                                text: entry.modelData.head ?? ""
                                font.pixelSize: Theme.fs(11)
                                font.weight: Font.Bold
                                font.letterSpacing: 11 * .04
                                color: Theme.tok.fgFaint
                            }
                            Rectangle {
                                visible: !entry.modelData.head
                                anchors.fill: parent
                                radius: 9
                                color: entry.on ? Theme.tok.selectBg : hover.hovered ? Theme.tok.bgField : "transparent"
                                border.width: entry.on ? 1 : 0
                                border.color: Theme.tok.selRing

                                Hit {
                                    anchors.fill: parent
                                    onClicked: {
                                        root.device = null;
                                        root.current = entry.modelData.i;
                                        root.search = "";
                                    }
                                }
                                Icon {
                                    x: 10
                                    anchors.verticalCenter: parent.verticalCenter
                                    icon: entry.s?.icon ?? "grid"
                                    size: 15
                                    color: entry.on ? (root.calm ? Theme.tok.fg : Theme.tok.accent) : Theme.tok.fgMuted
                                }
                                Label {
                                    x: 35
                                    width: parent.width - x - 8
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: entry.s?.title ?? ""
                                    font.pixelSize: Theme.fs(13)
                                    font.weight: entry.on ? (root.calm ? Font.DemiBold : Font.Bold) : Font.Medium
                                }
                                HoverHandler {
                                    id: hover
                                }
                            }
                        }
                    }

                    // The list fades out at the bottom.
                    Rectangle {
                        anchors.bottom: parent.bottom
                        width: parent.width - 1
                        height: 72
                        gradient: Gradient {
                            GradientStop {
                                position: 0
                                color: Qt.alpha(Theme.tok.surface, 0)
                            }
                            GradientStop {
                                position: 1
                                color: Theme.tok.surface
                            }
                        }
                    }
                }

                Flickable {
                    id: flick

                    x: nav.width
                    y: titleBar.height
                    width: parent.width - x
                    height: parent.height - y
                    clip: true
                    contentHeight: page.implicitHeight + 50
                    boundsBehavior: Flickable.StopAtBounds
                    Fling { view: flick }

                    Connections {
                        target: root

                        function onCurrentChanged() {
                            flick.contentY = 0;
                        }
                    }

                    Column {
                        id: page

                        x: 28
                        y: 22
                        width: flick.width - 56
                        spacing: 20

                        // The section's title, and what applies to all of it.
                        RowLayout {
                            width: parent.width
                            spacing: 12

                            Column {
                                Layout.fillWidth: true
                                Layout.alignment: Qt.AlignBottom
                                spacing: 2

                                Label {
                                    text: root.search !== "" ? "Search" : root.section.title
                                    font.pixelSize: Theme.fs(24)
                                    font.weight: Font.Bold
                                    font.letterSpacing: -.24
                                }
                                Label {
                                    visible: text !== ""
                                    text: root.search !== "" ? "" : typeof root.section.sub === "function" ? root.section.sub() : root.section.sub ?? ""
                                    font.pixelSize: Theme.fs(13)
                                    color: Theme.tok.fgFaint
                                }
                            }
                            TextButton {
                                Layout.alignment: Qt.AlignBottom
                                visible: root.device !== null && root.search === ""
                                text: root.device?.goa ? "Back to accounts" : root.device?.wifi || root.device?.join !== undefined ? "Back to Network" : root.device?.pick || root.device?.layout || root.device?.workspace ? "Back to " + sections.all[root.current].title : "Back to Bluetooth"
                                flat: true
                                onClicked: root.device = null
                            }
                            TextButton {
                                Layout.alignment: Qt.AlignBottom
                                visible: root.section.page !== "providers"
                                icon: "code"
                                text: "Edit as file"
                                onClicked: sections.open(root.configFile)
                            }
                            TextButton {
                                Layout.alignment: Qt.AlignBottom
                                visible: root.section.page === "providers" && root.search === ""
                                icon: "folder"
                                text: "Open folder"
                                onClicked: sections.open(Pocod.providersDir)
                            }
                            TextButton {
                                Layout.alignment: Qt.AlignBottom
                                visible: root.section.page === "providers" && root.search === ""
                                icon: "plus"
                                text: "Add"
                                go: true
                                onClicked: root.providersView = "add"
                            }
                            TextButton {
                                Layout.alignment: Qt.AlignBottom
                                visible: root.search === "" && root.keysOf(root.section).length > 0
                                text: "Reset section"
                                flat: true
                                onClicked: root.reset()
                            }
                        }

                        Note {
                            width: parent.width
                            visible: Pocod.problems.length > 0
                            block: ({
                                    icon: "alert",
                                    tone: "urgent",
                                    text: `config.toml has ${Pocod.problems.length === 1 ? "a problem" : Pocod.problems.length + " problems"}, so poco runs the last good version: ${Pocod.problems.join("; ")}`,
                                    btn: "Edit as file",
                                    act: () => sections.open(root.configFile)
                                })
                        }

                        Note {
                            width: parent.width
                            visible: root.why !== "" && root.search === ""
                            block: ({ icon: "alert", tone: "warn", text: root.why })
                        }

                        // Search results.
                        Column {
                            width: parent.width
                            visible: root.search !== ""
                            spacing: 2

                            Label {
                                visible: root.hits.length === 0
                                text: "No setting matches."
                                color: Theme.tok.fgFaint
                            }
                            Repeater {
                                model: root.hits

                                Rectangle {
                                    id: hitRow

                                    required property var modelData
                                    required property int index
                                    readonly property bool on: index === root.hit
                                    readonly property var s: sections.all[modelData.section]

                                    width: Math.min(parent.width, 640)
                                    height: Math.max(52, hitText.implicitHeight + 12)
                                    radius: 12
                                    color: on ? Theme.tok.selectBg : "transparent"
                                    border.width: on ? 1 : 0
                                    border.color: Theme.tok.selRing

                                    Hit {
                                        anchors.fill: parent
                                        onClicked: {
                                            root.pendingFocus = hitRow.modelData.row;
                                            root.current = hitRow.modelData.section;
                                            root.search = "";
                                        }
                                    }
                                    Rectangle {
                                        x: 10
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: 30
                                        height: 30
                                        radius: 9
                                        color: hitRow.on ? Theme.tok.tileSelBg : Theme.tok.tileBg

                                        Icon {
                                            anchors.centerIn: parent
                                            icon: hitRow.s.icon
                                            size: 15
                                            color: hitRow.on ? Theme.tok.accent : Theme.tok.fgMuted
                                        }
                                    }
                                    Column {
                                        id: hitText

                                        x: 52
                                        width: parent.width - x - value.implicitWidth - 24
                                        anchors.verticalCenter: parent.verticalCenter

                                        Label {
                                            width: parent.width
                                            textFormat: Text.StyledText
                                            font.pixelSize: Theme.fs(13)
                                            text: {
                                                const h = hitRow.modelData, esc = s => s.replace(/&/g, "&amp;").replace(/</g, "&lt;");
                                                return esc(h.text.slice(0, h.at)) + `<b><font color="${Theme.tok.accent}">` + esc(h.text.slice(h.at, h.at + h.len)) + "</font></b>" + esc(h.text.slice(h.at + h.len));
                                            }
                                        }
                                        Label {
                                            text: hitRow.s.title
                                            font.pixelSize: Theme.fs(12)
                                            color: Theme.tok.fgFaint
                                        }
                                    }
                                    Label {
                                        id: value

                                        anchors.right: parent.right
                                        anchors.rightMargin: 10
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: root.shown(hitRow.modelData.row)
                                        font.pixelSize: Theme.fs(12)
                                        color: Theme.tok.fgMuted
                                    }
                                }
                            }
                        }

                        Loader {
                            width: parent.width
                            visible: root.search === ""
                            sourceComponent: root.section.page === "usage" ? usagePage : root.section.page === "providers" ? providersPage : columns
                        }

                        Label {
                            width: Math.min(parent.width, 640)
                            visible: root.search === "" && !!root.section.cap
                            text: root.section.cap ?? ""
                            wrapMode: Text.Wrap
                            font.pixelSize: Theme.fs(13)
                            lineHeight: 20
                            lineHeightMode: Text.FixedHeight
                            color: Theme.tok.fgMuted
                        }
                    }
                }

                // A press outside whatever has the keyboard takes it off (a field saves as on Tab, a
                // row loses its selection), also on a button, a section or empty space, which don't
                // take the keyboard themselves. The press goes on to what is under it.
                MouseArea {
                    id: outside

                    anchors.fill: parent
                    z: 100
                    onPressed: m => {
                        const f = frame.focused;
                        if (f && f !== flick && !f.contains(f.mapFromItem(outside, m.x, m.y)))
                            flick.forceActiveFocus();
                        m.accepted = false;
                    }
                }

                // The list of a short choice, over its row. A press outside it closes it; the
                // wheel doesn't scroll the page under it.
                MouseArea {
                    anchors.fill: parent
                    z: 100.5
                    visible: root.dropdown !== null
                    acceptedButtons: Qt.AllButtons
                    onPressed: root.closeDrop()
                    onWheel: w => w.accepted = true
                }
                Loader {
                    z: 101
                    active: root.dropdown?.kind === "pick" && !!root.dropdown.item

                    Window.onActiveChanged: if (!Window.active)
                        root.dropdown = null

                    sourceComponent: PickList {
                        readonly property var d: root.dropdown

                        anchorItem: d?.item ?? null
                        bounds: frame
                        choices: d?.p.choices() ?? []
                        value: d?.p.get()
                        onClosed: root.closeDrop()
                        onChosen: v => {
                            const p = d.p;
                            const current = v === p.get();
                            root.closeDrop();
                            if (!current)
                                sections.choose(p, v);
                        }
                    }
                }
                Loader {
                    z: 101
                    active: root.dropdown?.kind === "picks"

                    sourceComponent: Picks {
                        readonly property var d: root.dropdown

                        anchorItem: d?.item ?? null
                        bounds: frame
                        choices: d?.p.choices() ?? []
                        chosen: d?.p.chosen() ?? []
                        waiting: d?.p.waiting() ?? ""
                        keepOne: d?.p.keepOne ?? ""
                        heading: d?.p.heading ?? "All"
                        noun: d?.p.noun ?? "options"
                        hint: d?.p.hint ?? "Filter"
                        onClosed: root.closeDrop()
                        onToggled: v => d.p.toggle(v)
                    }
                }
            }
        }
    }

    // Settings › Providers: what the header's Add button opens.
    property string providersView: "detail"

    Component {
        id: providersPage

        ProvidersPage {
            view: root.providersView
            onViewChanged: root.providersView = view
        }
    }

    // A section's blocks in two columns.
    Component {
        id: columns

        // Two columns only when each gets room for a row's label and its value; otherwise one,
        // no wider than a row reads well.
        Row {
            id: cols

            readonly property bool two: root.section.cols.length > 1 && parent.width >= 920

            spacing: 24

            Repeater {
                model: cols.two ? root.section.cols : [[].concat(...root.section.cols)]

                Column {
                    id: col

                    required property var modelData

                    width: cols.two ? (cols.parent.width - cols.spacing) / 2 : Math.min(cols.parent.width, 680)
                    spacing: 20

                    Repeater {
                        model: col.modelData

                        Block {
                            width: col.width
                        }
                    }
                }
            }
        }
    }

    component Block: Loader {
        id: blockLoader

        required property var modelData

        sourceComponent: ({ group: group, note: note, displays: displaysBox, skins: skins, preview: preview, strip: strip, battery: battery, about: about, compose: compose, phone: phoneCard, headset: headsetCard })[modelData.t]

        Component {
            id: group

            Column {
                spacing: 8

                Label {
                    visible: blockLoader.modelData.label !== ""
                    text: blockLoader.modelData.label
                    font.pixelSize: Theme.fs(12)
                    font.weight: Font.Bold
                    color: Theme.tok.fgFaint
                }
                Rectangle {
                    width: parent.width
                    height: rows.implicitHeight
                    radius: 14
                    color: Theme.tok.bgField

                    Column {
                        id: rows

                        width: parent.width

                        Repeater {
                            model: blockLoader.modelData.rows

                            Loader {
                                id: rowLoader

                                required property var modelData
                                required property int index
                                readonly property bool last: index === blockLoader.modelData.rows.length - 1

                                width: rows.width
                                sourceComponent: modelData.t === "devices" ? devices : modelData.t === "shortcuts" ? shortcuts : modelData.t === "order" ? order : single

                                Component {
                                    id: single

                                    SettingRow {
                                        row: rowLoader.modelData
                                        last: rowLoader.last
                                    }
                                }
                                Component {
                                    id: shortcuts

                                    Column {
                                        readonly property var items: sections.shortcuts(rowLoader.modelData.kind)

                                        Repeater {
                                            model: parent.items

                                            ShortcutRow {
                                                required property var modelData
                                                required property int index

                                                width: rowLoader.width
                                                item: modelData
                                                kind: rowLoader.modelData.kind
                                                last: rowLoader.last && index === parent.items.length - 1
                                            }
                                        }
                                        Label {
                                            id: emptyText

                                            readonly property string words: rowLoader.modelData.empty()

                                            visible: parent.items.length === 0
                                            width: parent.width
                                            height: 48
                                            leftPadding: 12
                                            verticalAlignment: Text.AlignVCenter
                                            text: words
                                            font.pixelSize: Theme.fs(13)
                                            color: words.endsWith("…") ? Theme.tok.accent : Theme.tok.fgFaint

                                            Pulse on opacity {
                                                waiting: emptyText.words.endsWith("…")
                                            }
                                        }
                                    }
                                }
                                Component {
                                    id: order

                                    Reorder {
                                        spec: rowLoader.modelData
                                        last: rowLoader.last
                                    }
                                }
                                Component {
                                    id: devices

                                    Column {
                                        readonly property var items: rowLoader.modelData.list()

                                        Repeater {
                                            model: parent.items

                                            SettingRow {
                                                required property var modelData
                                                required property int index

                                                width: rowLoader.width
                                                row: Object.assign({ t: "device", off: rowLoader.modelData.off }, modelData)
                                                last: rowLoader.last && index === parent.items.length - 1
                                            }
                                        }
                                        Label {
                                            id: noneText

                                            readonly property var said: rowLoader.modelData.empty
                                            readonly property string words: typeof said === "function" ? said() : said ?? "None yet"

                                            visible: parent.items.length === 0 && words !== ""
                                            width: parent.width
                                            height: 48
                                            leftPadding: 12
                                            verticalAlignment: Text.AlignVCenter
                                            text: words
                                            font.pixelSize: Theme.fs(13)
                                            color: words.endsWith("…") ? Theme.tok.accent : Theme.tok.fgFaint

                                            Pulse on opacity {
                                                waiting: noneText.words.endsWith("…")
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        Component {
            id: note

            Note {
                block: blockLoader.modelData
            }
        }
        // Settings › Displays (board HSettingsSections): the outputs where they sit, scaled to fit.
        // A click picks one; dragging moves it, to the closest edge of another. With the keyboard,
        // ←→ pick and shift+arrows move it past the nearest other output.
        Component {
            id: displaysBox

            Rectangle {
                id: arrangement

                readonly property var list: sections.drawnOutputs()
                readonly property var picked: sections.shownDisplay()
                readonly property string main: Pocod.niriConfig.values?.["displays.main"] ?? ""
                readonly property real minX: Math.min(...list.map(o => o.x))
                readonly property real minY: Math.min(...list.map(o => o.y))
                readonly property real spanW: Math.max(...list.map(o => o.x + o.lw)) - minX
                readonly property real spanH: Math.max(...list.map(o => o.y + o.lh)) - minY
                readonly property real k: list.length ? Math.min((width - 40) / spanW, (height - 40) / spanH) : 1
                readonly property bool loading: sections.displays === null

                height: 176
                radius: 14
                color: Theme.tok.bgField
                activeFocusOnTab: list.length > 0
                Keys.onPressed: e => {
                    const side = { [Qt.Key_Left]: "left", [Qt.Key_Right]: "right", [Qt.Key_Up]: "up", [Qt.Key_Down]: "down" }[e.key];
                    if (!side || !picked)
                        return;
                    if (e.modifiers & Qt.ShiftModifier) {
                        if (list.length > 1)
                            sections.moveOutput(picked, sections.nudge(picked, side));
                    } else {
                        const at = list.findIndex(o => o.name === picked.name);
                        sections.shownOutput = list[Math.max(0, Math.min(list.length - 1, at + (side === "left" || side === "up" ? -1 : 1)))].name;
                    }
                    e.accepted = true;
                }

                Label {
                    anchors.centerIn: parent
                    visible: arrangement.loading || arrangement.list.length === 0
                    text: arrangement.loading ? "Loading…" : "No display is on"
                    font.pixelSize: Theme.fs(13)
                    color: arrangement.loading ? Theme.tok.accent : Theme.tok.fgFaint

                    Pulse on opacity {
                        waiting: arrangement.loading
                    }
                }
                Repeater {
                    model: arrangement.list

                    Rectangle {
                        id: card

                        required property var modelData
                        required property int index
                        readonly property bool selected: modelData.name === arrangement.picked?.name
                        readonly property var mode: modelData.modes[modelData.current]
                        readonly property real homeX: (arrangement.width - arrangement.spanW * arrangement.k) / 2 + (modelData.x - arrangement.minX) * arrangement.k
                        readonly property real homeY: (arrangement.height - arrangement.spanH * arrangement.k) / 2 + (modelData.y - arrangement.minY) * arrangement.k

                        x: homeX
                        y: homeY
                        width: modelData.lw * arrangement.k
                        height: modelData.lh * arrangement.k
                        radius: 8
                        color: selected ? root.tint : root.card
                        border.width: selected ? 2 : 1
                        border.color: selected ? Theme.tok.accent : Theme.tok.lineStrong
                        z: selected ? 1 : 0

                        Hit {
                            anchors.fill: parent
                            drag.target: arrangement.list.length > 1 ? card : null
                            drag.threshold: 6
                            onPressed: {
                                arrangement.forceActiveFocus();
                                sections.shownOutput = card.modelData.name;
                            }
                            drag.onActiveChanged: {
                                if (drag.active)
                                    return;
                                const lx = arrangement.minX + (card.x - (arrangement.width - arrangement.spanW * arrangement.k) / 2) / arrangement.k;
                                const ly = arrangement.minY + (card.y - (arrangement.height - arrangement.spanH * arrangement.k) / 2) / arrangement.k;
                                sections.moveOutput(card.modelData, sections.snap(card.modelData, lx, ly));
                                card.x = Qt.binding(() => card.homeX);
                                card.y = Qt.binding(() => card.homeY);
                            }
                        }
                        Column {
                            anchors.centerIn: parent
                            width: parent.width - 16
                            spacing: 2

                            Label {
                                width: parent.width
                                horizontalAlignment: Text.AlignHCenter
                                elide: Text.ElideRight
                                text: `${card.index + 1} ${card.modelData.label}`
                                font.pixelSize: Theme.fs(13)
                                font.weight: Font.Bold
                            }
                            Label {
                                width: parent.width
                                horizontalAlignment: Text.AlignHCenter
                                elide: Text.ElideRight
                                text: card.mode ? `${card.mode.w} × ${card.mode.h} at ${card.modelData.scale === 1 ? sections.hz(card.mode) : card.modelData.scale + "×"}` : ""
                                font.pixelSize: Theme.fs(11)
                                color: Theme.tok.fgFaint
                            }
                            Rectangle {
                                visible: card.modelData.name === arrangement.main
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: stripTag.implicitWidth + 14
                                height: stripTag.implicitHeight + 2
                                radius: 6
                                color: Theme.tok.bgField

                                Label {
                                    id: stripTag

                                    anchors.centerIn: parent
                                    text: "strip"
                                    font.pixelSize: Theme.fs(11)
                                    font.weight: Font.Bold
                                    color: Theme.tok.fgMuted
                                }
                            }
                        }
                    }
                }
                Label {
                    visible: arrangement.activeFocus && arrangement.list.length > 1
                    x: 12
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 8
                    text: "←→ choose, shift+arrows move"
                    font.pixelSize: Theme.fs(11)
                    color: Theme.tok.fgFaint
                }
                TextButton {
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 10
                    visible: !arrangement.loading
                    text: "Identify"
                    small: true
                    onClicked: Pocod.call("ui", { surface: "identify" })
                }
                FocusRing {}
            }
        }
        // Compose key cheat sheet: each character with the keys pocod reads from your tables.
        Component {
            id: compose

            Column {
                id: sheet

                readonly property var items: blockLoader.modelData.items

                spacing: 8
                // The reply can land after a rebuild destroyed this sheet, when its ids no longer
                // resolve; the Sections object outlives it.
                Component.onCompleted: {
                    const s = sections;
                    Pocod.call("chars.compose", { g: items.map(i => i[0]) }, reply => s.composeKeys = reply.items ?? []);
                }

                Label {
                    text: "Compose key cheat sheet"
                    font.pixelSize: Theme.fs(12)
                    font.weight: Font.Bold
                    color: Theme.tok.fgFaint
                }
                Grid {
                    width: parent.width
                    columns: 2
                    spacing: 8

                    Repeater {
                        model: sheet.items

                        Rectangle {
                            required property var modelData
                            required property int index
                            readonly property var seq: sections.composeKeys[index]

                            width: (sheet.width - 8) / 2
                            height: 50
                            radius: 12
                            color: Theme.tok.bgField

                            Text {
                                x: 12
                                width: 28
                                anchors.verticalCenter: parent.verticalCenter
                                horizontalAlignment: Text.AlignHCenter
                                text: parent.modelData[0]
                                font.family: Theme.tok.fontUi
                                font.pixelSize: Theme.fs(20)
                                color: Theme.tok.fg
                            }
                            Label {
                                x: 50
                                width: parent.width - x - caps.width - 22
                                anchors.verticalCenter: parent.verticalCenter
                                text: parent.modelData[1]
                                font.pixelSize: Theme.fs(12)
                                color: Theme.tok.fgMuted
                            }
                            Caps {
                                id: caps

                                visible: parent.seq !== undefined
                                anchors.right: parent.right
                                anchors.rightMargin: 12
                                anchors.verticalCenter: parent.verticalCenter
                                keys: parent.seq?.length > 0 ? ["◆"].concat(parent.seq) : ["U+" + parent.modelData[0].codePointAt(0).toString(16).toUpperCase().padStart(4, "0")]
                            }
                        }
                    }
                }
            }
        }
        Component {
            id: skins

            Column {
                spacing: 10

                Label {
                    text: "Skin"
                    font.pixelSize: Theme.fs(12)
                    font.weight: Font.Bold
                    color: Theme.tok.fgFaint
                }
                Row {
                    id: skinRow

                    // A card has the keyboard, so the card ←→ select takes it.
                    property bool keys: false

                    spacing: 10

                    Repeater {
                        model: [["glass", "Glass"], ["calm", "Calm"]]

                        Rectangle {
                            id: skinCard

                            required property var modelData
                            readonly property bool on: Theme.skin === modelData[0]
                            readonly property var tok: Theme.resolve(modelData[0], Theme.dark ? "dark" : "light", Theme.accentSetting)

                            width: (blockLoader.width - 10) / 2
                            height: 120
                            radius: 14
                            color: Theme.tok.bgField
                            border.width: on ? 1.5 : 1
                            border.color: on ? Theme.tok.accent : Theme.tok.line
                            activeFocusOnTab: on
                            // ←→ chose this skin while a card had the keyboard: the focus follows the selection.
                            onOnChanged: if (on && skinRow.keys)
                                forceActiveFocus()
                            onActiveFocusChanged: skinRow.keys = activeFocus
                            Keys.onPressed: e => {
                                if (e.key !== Qt.Key_Left && e.key !== Qt.Key_Right)
                                    return;
                                root.set("appearance.skin", e.key === Qt.Key_Left ? "glass" : "calm");
                                e.accepted = true;
                            }

                            Hit {
                                anchors.fill: parent
                                onClicked: root.set("appearance.skin", skinCard.modelData[0])
                            }
                            ClippingRectangle {
                                x: 8
                                y: 8
                                width: parent.width - 16
                                height: 78
                                radius: skinCard.modelData[0] === "calm" ? 12 : 9
                                color: "transparent"

                                Desk {
                                    anchors.fill: parent
                                    path: ""
                                    desk: skinCard.tok.desk
                                }
                                Rectangle {
                                    x: 8
                                    y: 8
                                    width: parent.width - 16
                                    height: 16
                                    radius: 8
                                    color: skinCard.tok.surface
                                    border.color: skinCard.tok.line
                                }
                                Rectangle {
                                    readonly property bool calm: skinCard.modelData[0] === "calm"

                                    x: calm ? 18 : 22
                                    y: calm ? 30 : 32
                                    width: parent.width - 2 * x
                                    height: calm ? 40 : 36
                                    radius: calm ? 13 : 9
                                    color: skinCard.tok.surface
                                    border.color: skinCard.tok.line

                                    Rectangle {
                                        x: parent.calm ? 10 : 8
                                        y: parent.calm ? 9 : 8
                                        width: parent.width * (parent.calm ? .55 : .6)
                                        height: parent.calm ? 10 : 8
                                        radius: height / 2
                                        color: parent.calm ? "transparent" : Qt.alpha(skinCard.tok.accent, .3)
                                        border.width: parent.calm ? 1 : 0
                                        border.color: Qt.alpha(skinCard.tok.accent, .6)
                                    }
                                }
                            }
                            Row {
                                x: 8
                                y: 94
                                spacing: 8

                                Rectangle {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 14
                                    height: 14
                                    radius: 7
                                    color: "transparent"
                                    border.width: skinCard.on ? 4.5 : 1.5
                                    border.color: skinCard.on ? Theme.tok.accent : Theme.tok.lineStrong
                                }
                                Label {
                                    text: skinCard.modelData[1]
                                    font.pixelSize: Theme.fs(13)
                                    font.weight: skinCard.on ? Font.Bold : Font.Medium
                                }
                            }
                            FocusRing {}
                        }
                    }
                }
            }
        }
        Component {
            id: strip

            ClippingRectangle {
                height: 66
                radius: 14
                color: "transparent"

                Desk {
                    anchors.fill: parent
                    path: ""
                }
                StripMock {
                    x: 10
                    y: 14
                    width: parent.width - 20
                    height: 36
                    full: true
                }
            }
        }
        Component {
            id: preview

            Column {
                spacing: 10

                Label {
                    text: "Live preview"
                    font.pixelSize: Theme.fs(12)
                    font.weight: Font.Bold
                    color: Theme.tok.fgFaint
                }
                ClippingRectangle {
                    width: parent.width
                    height: 128
                    radius: Math.round(14 * Theme.tok.corner)
                    color: "transparent"

                    Desk {
                        anchors.fill: parent
                        path: ""
                    }
                    StripMock {
                        x: 12
                        y: 12
                        width: parent.width - 24
                        height: 32
                    }
                    Rectangle {
                        x: 12
                        y: 56
                        width: Math.min(380, parent.width * .52)
                        height: 58
                        radius: Math.round(14 * Theme.tok.corner)
                        color: Theme.tok.surface
                        border.color: Theme.tok.line

                        Rectangle {
                            x: 6
                            y: 6
                            width: parent.width - 12
                            height: 44
                            // The card's radius less its 1px border and the 6px inset.
                            radius: Math.max(0, Math.round(14 * Theme.tok.corner) - 7)
                            color: Theme.tok.selectBg
                            border.color: Theme.tok.selRing

                            Rectangle {
                                x: 8
                                anchors.verticalCenter: parent.verticalCenter
                                width: 28
                                height: 28
                                radius: Math.round(8 * Theme.tok.corner)
                                color: Theme.tok.tileSelBg

                                Icon {
                                    anchors.centerIn: parent
                                    icon: "bluetooth"
                                    size: 15
                                    color: Theme.tok.accent
                                }
                            }
                            Column {
                                x: 46
                                anchors.verticalCenter: parent.verticalCenter

                                Label {
                                    textFormat: Text.StyledText
                                    text: `<b><font color="${Theme.tok.accent}">Blu</font></b>etooth`
                                    font.pixelSize: Theme.fs(13)
                                }
                                Label {
                                    text: "2 connected"
                                    font.pixelSize: Theme.fs(11)
                                    color: Theme.tok.fgFaint
                                }
                            }
                            Key {
                                anchors.right: parent.right
                                anchors.rightMargin: 8
                                anchors.verticalCenter: parent.verticalCenter
                                keys: "↵"
                            }
                        }
                    }
                    Rectangle {
                        anchors.right: parent.right
                        anchors.rightMargin: 12
                        y: 56
                        width: Math.min(340, parent.width * .4)
                        height: 58
                        radius: Math.round(14 * Theme.tok.corner)
                        color: Theme.tok.surface
                        border.color: Theme.tok.line

                        Column {
                            x: 14
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 2

                            Row {
                                spacing: 6

                                Icon {
                                    icon: "sparkle"
                                    size: 12
                                    color: Theme.tok.fgFaint
                                }
                                Label {
                                    text: "Claude Code  now"
                                    font.pixelSize: Theme.fs(11)
                                    color: Theme.tok.fgFaint
                                }
                            }
                            Label {
                                text: "Build log summary is ready"
                                font.pixelSize: Theme.fs(13)
                                font.weight: Font.DemiBold
                            }
                        }
                    }
                }
            }
        }
        Component {
            id: battery

            Rectangle {
                readonly property var dev: UPower.displayDevice
                readonly property real remaining: dev.state === UPowerDeviceState.Charging ? dev.timeToFull : dev.timeToEmpty

                function span(s) {
                    return s < 3600 ? `${Math.round(s / 60)} min` : `${Math.round(s / 3600)} h`;
                }

                height: 76
                radius: 14
                color: Theme.tok.bgField

                Column {
                    x: 16
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 2

                    Label {
                        text: parent.parent.dev.isLaptopBattery ? Math.round(parent.parent.dev.percentage * 100) + "%" : "No battery"
                        font.pixelSize: Theme.fs(30)
                        font.weight: Font.Bold
                    }
                    Label {
                        readonly property var b: parent.parent
                        visible: b.dev.isLaptopBattery
                        text: b.dev.state === UPowerDeviceState.FullyCharged ? "Fully charged" : b.dev.state === UPowerDeviceState.Charging ? (b.remaining > 0 ? `Charging, full in ${b.span(b.remaining)}` : "Charging") : b.remaining > 0 ? `On battery, about ${b.span(b.remaining)} left` : "On battery"
                        font.pixelSize: Theme.fs(12)
                        color: Theme.tok.fgFaint
                    }
                }
            }
        }
        // Settings › Phone (board HContinuity): the phone, how it's linked, its battery, and
        // what to do with it. Live from Pocod.phone.
        Component {
            id: phoneCard

            Rectangle {
                id: card

                readonly property var p: Pocod.phone.phones[0] ?? ({})

                height: 16 + 44 + 14 + 36 + 16
                radius: root.calm ? 20 : 18
                color: Theme.tok.bgField

                Rectangle {
                    x: 16
                    y: 16
                    width: 44
                    height: 44
                    radius: 13
                    color: root.calm ? (Theme.dark ? Qt.rgba(1, 1, 1, .09) : Qt.rgba(20 / 255, 22 / 255, 28 / 255, .08)) : Qt.alpha(Theme.tok.accent, Theme.dark ? .24 : .16)

                    Icon {
                        anchors.centerIn: parent
                        icon: "phone"
                        size: 21
                        color: Theme.tok.fg
                    }
                }
                Column {
                    x: 16 + 44 + 14
                    y: 16 + (44 - height) / 2
                    width: parent.width - x - batteryRow.width - 32
                    spacing: 2

                    Label {
                        width: parent.width
                        text: card.p.name ?? ""
                        font.pixelSize: Theme.fs(16)
                        font.weight: root.calm ? Font.DemiBold : Font.Bold
                    }
                    Label {
                        width: parent.width
                        text: card.p.connected ? card.p.via : card.p.reason || "Not connected"
                        font.pixelSize: Theme.fs(12)
                        color: Theme.tok.fgFaint
                    }
                }
                Row {
                    id: batteryRow

                    anchors.right: parent.right
                    anchors.rightMargin: 16
                    y: 16 + (44 - height) / 2
                    visible: (card.p.battery ?? -1) >= 0
                    spacing: 6

                    Icon {
                        anchors.verticalCenter: parent.verticalCenter
                        icon: "battery"
                        size: 18
                        level: card.p.battery ?? 0
                        color: Theme.tok.fgMuted
                    }
                    Label {
                        anchors.verticalCenter: parent.verticalCenter
                        // Tether's figure from the hands-free indicator is a 20% step.
                        text: card.p.battery_step ? `${card.p.battery - 20}–${card.p.battery}%` : (card.p.battery ?? 0) + "%"
                        font.pixelSize: Theme.fs(13)
                        color: Theme.tok.fgMuted
                    }
                }
                Label {
                    visible: !card.p.wifi
                    x: 16
                    y: 16 + 44 + 14
                    width: parent.width - 32
                    height: 36
                    verticalAlignment: Text.AlignVCenter
                    text: "Files and the clipboard go over Wi-Fi: open Tether on the phone, on the same network."
                    font.pixelSize: Theme.fs(12)
                    color: Theme.tok.fgFaint
                }
                Row {
                    visible: card.p.wifi === true
                    x: 16
                    y: 16 + 44 + 14
                    spacing: 8

                    Repeater {
                        model: [["upload", "Send files", "phone.send"]]

                        Rectangle {
                            required property var modelData

                            width: actionRow.implicitWidth + 22
                            height: 36
                            radius: 18
                            color: Theme.dark ? Qt.rgba(1, 1, 1, root.calm ? .07 : .1) : Qt.rgba(1, 1, 1, .7)
                            activeFocusOnTab: true
                            Keys.onPressed: e => {
                                if (e.key === Qt.Key_Space || e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
                                    Pocod.call(modelData[2], {});
                                    e.accepted = true;
                                }
                            }

                            Hit {
                                anchors.fill: parent
                                onClicked: Pocod.call(parent.modelData[2], {})
                            }
                            Row {
                                id: actionRow

                                x: 10
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 6

                                Icon {
                                    anchors.verticalCenter: parent.verticalCenter
                                    icon: modelData[0]
                                    size: 14
                                    color: Theme.tok.fgMuted
                                }
                                Label {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: modelData[1]
                                    font.pixelSize: Theme.fs(13)
                                    font.weight: Font.DemiBold
                                }
                            }
                            FocusRing {}
                        }
                    }
                }
            }
        }
        // Settings › Bluetooth › a headset (board HHeadphones): its drawing, name, link and
        // battery, per bud for AirPods.
        Component {
            id: headsetCard

            Rectangle {
                id: hcard

                readonly property var b: blockLoader.modelData

                height: 14 + 72 + 14
                radius: root.calm ? 20 : 18
                color: Theme.tok.bgField

                Rectangle {
                    x: 16
                    y: 14
                    width: 72
                    height: 72
                    radius: 18
                    color: root.calm ? (Theme.dark ? Qt.rgba(1, 1, 1, .04) : Qt.rgba(20 / 255, 22 / 255, 28 / 255, .04)) : Qt.alpha(Theme.tok.accent, Theme.dark ? .08 : .06)

                    HeadsetArt {
                        anchors.centerIn: parent
                        visible: hcard.b.icon !== "speaker"
                        buds: hcard.b.icon === "airpods" || hcard.b.icon === "earbuds"
                    }
                    // The board draws only headphones and earbuds: a speaker shows its icon, in
                    // the drawing's line colour.
                    Icon {
                        anchors.centerIn: parent
                        visible: hcard.b.icon === "speaker"
                        icon: "speaker"
                        size: 40
                        color: root.calm ? Theme.tok.fgMuted : Theme.tok.accent
                    }
                }
                Column {
                    x: 16 + 72 + 14
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - x - batLabel.width - 32
                    spacing: 2

                    Label {
                        width: parent.width
                        text: hcard.b.name
                        font.pixelSize: Theme.fs(16)
                        font.weight: root.calm ? Font.DemiBold : Font.Bold
                    }
                    Label {
                        width: parent.width
                        text: hcard.b.via()
                        font.pixelSize: Theme.fs(12)
                        color: Theme.tok.fgFaint
                    }
                }
                Label {
                    id: batLabel

                    anchors.right: parent.right
                    anchors.rightMargin: 16
                    anchors.verticalCenter: parent.verticalCenter
                    text: hcard.b.bat()
                    font.pixelSize: Theme.fs(13)
                    color: Theme.tok.fgMuted
                }
            }
        }
        Component {
            id: about

            Rectangle {
                height: 76
                radius: 14
                color: Theme.tok.bgField

                Mark {
                    x: 16
                    anchors.verticalCenter: parent.verticalCenter
                    size: 48
                }
                Column {
                    x: 78
                    anchors.verticalCenter: parent.verticalCenter

                    Row {
                        spacing: 8

                        Label {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "poco " + root.version
                            font.pixelSize: Theme.fs(17)
                            font.weight: Font.Bold
                        }
                        Rectangle {
                            visible: Pocod.dev
                            anchors.verticalCenter: parent.verticalCenter
                            width: devLabel.implicitWidth + 14
                            height: 20
                            radius: 6
                            color: Qt.alpha(Theme.tok.urgent, Theme.dark ? 0.2 : 0.12)

                            Label {
                                id: devLabel

                                anchors.centerIn: parent
                                text: "dev"
                                font.family: Theme.tok.fontMono
                                font.pixelSize: Theme.fs(11)
                                font.weight: Font.DemiBold
                                color: Theme.tok.urgent
                            }
                        }
                    }
                    Label {
                        text: Pocod.dev ? "Running from " + Quickshell.shellDir.replace(/\/shell\/?$/, "").replace(Quickshell.env("HOME"), "~") : "Built from your Nix flake"
                        font.pixelSize: Theme.fs(12)
                        color: Theme.tok.fgFaint
                    }
                }
                Rectangle {
                    anchors.right: parent.right
                    anchors.rightMargin: 16
                    anchors.verticalCenter: parent.verticalCenter
                    width: checkLabel.implicitWidth + 24
                    height: 32
                    radius: 9
                    color: Theme.tok.accent
                    opacity: .45

                    Label {
                        id: checkLabel

                        anchors.centerIn: parent
                        text: "Check now"
                        font.pixelSize: Theme.fs(12)
                        font.weight: Font.Bold
                        color: Theme.tok.onAccent
                    }
                }
            }
        }
    }

    // The Usage page (board HUsage). Nothing is counted until pocod's counter exists.
    Component {
        id: usagePage

        Column {
            spacing: 24

            RowLayout {
                width: parent.width

                Column {
                    Layout.fillWidth: true
                    spacing: 2

                    Label {
                        text: "Today, " + Qt.formatDate(new Date(), "dddd d MMMM")
                        font.pixelSize: Theme.fs(12)
                        color: Theme.tok.fgFaint
                    }
                    Label {
                        text: "0h 00m"
                        font.pixelSize: Theme.fs(40)
                        font.weight: root.calm ? Font.Medium : Font.Bold
                        font.letterSpacing: -.8
                        color: Theme.tok.fgFaint
                    }
                    Label {
                        text: "Nothing counted yet"
                        font.pixelSize: Theme.fs(13)
                        color: Theme.tok.fgMuted
                    }
                }
                Segmented {
                    Layout.alignment: Qt.AlignBottom
                    options: [["Day", 0], ["Week", 1]]
                    value: 0
                    dim: true
                }
            }

            Rectangle {
                width: parent.width
                height: 214
                radius: 14
                color: root.card
                border.color: Theme.tok.line

                RowLayout {
                    x: 20
                    y: 18
                    width: parent.width - 40

                    Label {
                        Layout.fillWidth: true
                        text: "Last 7 days"
                        font.pixelSize: Theme.fs(12)
                        color: Theme.tok.fgFaint
                    }
                    Label {
                        text: "no average yet"
                        font.pixelSize: Theme.fs(12)
                        color: Theme.tok.fgFaint
                    }
                }
                Row {
                    x: 24
                    y: 160
                    width: parent.width - 48
                    spacing: 18

                    Repeater {
                        model: 7

                        Column {
                            required property int index

                            width: (parent.width - 6 * 18) / 7
                            spacing: 8

                            Rectangle {
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: Math.min(54, parent.width)
                                height: 4
                                radius: 2
                                color: root.track
                            }
                            Label {
                                width: parent.width
                                horizontalAlignment: Text.AlignHCenter
                                text: parent.index === 6 ? "Today" : Qt.formatDate(new Date(Date.now() - (6 - parent.index) * 86400000), "ddd")
                                font.pixelSize: Theme.fs(12)
                                font.weight: parent.index === 6 ? Font.Bold : Font.Medium
                                color: parent.index === 6 ? Theme.tok.fg : Theme.tok.fgFaint
                            }
                        }
                    }
                }
            }

            Row {
                width: parent.width
                spacing: 12

                Repeater {
                    model: ["First use", "Longest stretch", "Unlocks"]

                    Rectangle {
                        required property string modelData

                        width: (parent.width - 24) / 3
                        height: 68
                        radius: 14
                        color: Theme.tok.bgField

                        Column {
                            x: 16
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 2

                            Label {
                                text: parent.parent.modelData
                                font.pixelSize: Theme.fs(12)
                                color: Theme.tok.fgFaint
                            }
                            Label {
                                text: "–"
                                font.pixelSize: Theme.fs(18)
                                font.weight: Font.DemiBold
                            }
                        }
                    }
                }
            }

            Column {
                width: parent.width
                spacing: 8

                Label {
                    text: "Apps"
                    font.pixelSize: Theme.fs(12)
                    font.weight: Font.Bold
                    color: Theme.tok.fgFaint
                }
                Rectangle {
                    width: parent.width
                    height: 52
                    radius: 14
                    color: Theme.tok.bgField

                    Label {
                        x: 14
                        anchors.verticalCenter: parent.verticalCenter
                        text: "No apps counted yet"
                        font.pixelSize: Theme.fs(13)
                        color: Theme.tok.fgFaint
                    }
                }
            }

            Block {
                width: parent.width
                modelData: root.section.cols[0][0]
            }
        }
    }

    // The strip as the previews draw it: workspaces, the clock, status icons.
    component StripMock: Rectangle {
        property bool full: false
        readonly property var segments: Pocod.config.strip?.segments ?? ["workspaces", "clock", "status", "unread", "media"]

        radius: height / 2
        color: Theme.tok.surface
        border.color: Theme.tok.line

        Row {
            visible: parent.segments.includes("workspaces")
            x: 14
            anchors.verticalCenter: parent.verticalCenter
            spacing: 5

            Rectangle {
                width: 14
                height: 5
                radius: 3
                color: Theme.tok.accent
            }
            Repeater {
                model: 2

                Rectangle {
                    width: 5
                    height: 5
                    radius: 3
                    color: Theme.tok.fgFaint
                }
            }
        }
        Label {
            visible: parent.segments.includes("clock")
            anchors.centerIn: parent
            text: (Pocod.config.strip?.date ?? true ? Qt.formatDate(Clock.now, "ddd d MMM") + "  " : "") + Clock.time(Clock.now)
            font.pixelSize: Theme.fs(12)
            font.weight: Font.DemiBold
        }
        Row {
            anchors.right: parent.right
            anchors.rightMargin: 14
            anchors.verticalCenter: parent.verticalCenter
            spacing: 12

            Icon {
                visible: parent.parent.segments.includes("status")
                anchors.verticalCenter: parent.verticalCenter
                icon: "wifi"
                size: 14
                level: 75
                color: Theme.tok.fgMuted
            }
            Icon {
                visible: parent.parent.full && parent.parent.segments.includes("status")
                anchors.verticalCenter: parent.verticalCenter
                icon: "volume"
                size: 14
                level: 40
                color: Theme.tok.fgMuted
            }
            Icon {
                visible: parent.parent.full && parent.parent.segments.includes("status")
                anchors.verticalCenter: parent.verticalCenter
                icon: "battery"
                size: 16
                level: 82
                color: Theme.tok.fgMuted
            }
            Rectangle {
                visible: parent.parent.full && parent.parent.segments.includes("unread")
                anchors.verticalCenter: parent.verticalCenter
                width: 20
                height: 16
                radius: 6
                color: Theme.tok.bgField

                Label {
                    anchors.centerIn: parent
                    text: "3"
                    font.pixelSize: Theme.fs(11)
                    font.weight: Font.Bold
                    color: Theme.tok.fgMuted
                }
            }
        }
    }

    // The board's drawing of a pair of earbuds or over-ear headphones, 56 px, from its 64 px
    // viewBox; each bud as the board draws it in its own 48 px box.
    component HeadsetArt: Item {
        id: art

        property bool buds: true
        readonly property color fill: root.calm ? (Theme.dark ? Qt.rgba(1, 1, 1, .10) : "#FFFFFF") : Qt.alpha(Theme.tok.accent, Theme.dark ? .22 : .14)
        readonly property color tip: root.calm ? (Theme.dark ? Qt.rgba(1, 1, 1, .04) : Qt.rgba(20 / 255, 22 / 255, 28 / 255, .06)) : Qt.alpha(Theme.tok.accent, Theme.dark ? .12 : .08)
        readonly property color line: root.calm ? Theme.tok.fgMuted : Theme.tok.accent

        width: 56
        height: 56

        Item {
            width: 64
            height: 64
            scale: 56 / 64
            transformOrigin: Item.TopLeft

            HeadsetBud {
                visible: art.buds
                fill: art.fill
                tip: art.tip
                line: art.line
                transform: [
                    Scale {
                        xScale: .95
                        yScale: .95
                    },
                    Translate {
                        x: -2
                        y: 4
                    }
                ]
            }
            HeadsetBud {
                visible: art.buds
                fill: art.fill
                tip: art.tip
                line: art.line
                transform: [
                    Scale {
                        xScale: -.95
                        yScale: .95
                    },
                    Translate {
                        x: 66
                        y: 14
                    }
                ]
            }
            Shape {
                visible: !art.buds
                anchors.fill: parent
                preferredRendererType: Shape.CurveRenderer

                ShapePath {
                    strokeColor: art.line
                    strokeWidth: 2.4
                    fillColor: "transparent"
                    capStyle: ShapePath.RoundCap
                    PathSvg {
                        path: "M12 36v-8a20 20 0 0 1 40 0v8"
                    }
                }
                ShapePath {
                    strokeColor: Qt.alpha(art.line, .5)
                    strokeWidth: 1.2
                    fillColor: "transparent"
                    capStyle: ShapePath.RoundCap
                    PathSvg {
                        path: "M15 27a17 17 0 0 1 34 0"
                    }
                }
                ShapePath {
                    strokeColor: art.line
                    strokeWidth: 1.6
                    fillColor: art.fill
                    joinStyle: ShapePath.RoundJoin
                    PathSvg {
                        path: "M12 31h2a6 6 0 0 1 6 6v11a6 6 0 0 1 -6 6h-2a6 6 0 0 1 -6 -6v-11a6 6 0 0 1 6 -6z M50 31h2a6 6 0 0 1 6 6v11a6 6 0 0 1 -6 6h-2a6 6 0 0 1 -6 -6v-11a6 6 0 0 1 6 -6z"
                    }
                }
                ShapePath {
                    strokeColor: Qt.alpha(art.line, .55)
                    strokeWidth: 1.2
                    fillColor: "transparent"
                    capStyle: ShapePath.RoundCap
                    PathSvg {
                        path: "M17 35v15M47 35v15"
                    }
                }
            }
        }

    }

    // One earbud of HeadsetArt, in the board's 48 px box.
    component HeadsetBud: Item {
        id: bud

        property color fill
        property color tip
        property color line

        width: 48
        height: 48

        // The ear tip behind the body, tilted 16° as the board draws it.
        Shape {
            x: 9.2 - 3.9
            y: 13.6 - 5.3
            width: 7.8
            height: 10.6
            rotation: -16
            preferredRendererType: Shape.CurveRenderer

            ShapePath {
                strokeColor: bud.line
                strokeWidth: 1.6
                fillColor: bud.tip
                PathSvg {
                    path: "M0 5.3a3.9 5.3 0 1 0 7.8 0a3.9 5.3 0 1 0 -7.8 0z"
                }
            }
        }
        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer

            ShapePath {
                strokeColor: bud.line
                strokeWidth: 1.6
                fillColor: bud.fill
                joinStyle: ShapePath.RoundJoin
                PathSvg {
                    path: "M23.7 24.1L26.1 41.5A3.6 3.6 0 0 0 33.2 40.6L29.6 20A10.5 10.5 0 1 0 23.7 24.1Z"
                }
            }
            ShapePath {
                fillColor: Qt.alpha(bud.line, .75)
                strokeColor: "transparent"
                PathSvg {
                    path: "M23.9 9.8a1.3 1.3 0 1 0 2.6 0a1.3 1.3 0 1 0 -2.6 0z"
                }
            }
            ShapePath {
                strokeColor: Qt.alpha(bud.line, .55)
                strokeWidth: 1.3
                fillColor: "transparent"
                capStyle: ShapePath.RoundCap
                PathSvg {
                    path: "M26 37.4L32.2 36.6"
                }
            }
        }
        // The tip's opening, over the body.
        Shape {
            x: 14.2 - 1.4
            y: 12.6 - 2.5
            width: 2.8
            height: 5
            rotation: -16
            preferredRendererType: Shape.CurveRenderer

            ShapePath {
                fillColor: Qt.alpha(bud.line, .45)
                strokeColor: "transparent"
                PathSvg {
                    path: "M0 2.5a1.4 2.5 0 1 0 2.8 0a1.4 2.5 0 1 0 -2.8 0z"
                }
            }
        }
    }

    // A note across a section: an icon, a sentence, and maybe a button.
    component Note: Rectangle {
        id: noteBox

        property var block: ({})
        readonly property color tone: ({ ok: Theme.tok.ok, warn: root.warn, urgent: Theme.tok.urgent })[block.tone] ?? Theme.tok.fgFaint

        height: Math.max(44, noteText.implicitHeight + 24)
        radius: 12
        color: block.tone ? Qt.alpha(tone, Theme.dark ? .14 : .10) : Theme.tok.bgField

        Icon {
            x: 14
            anchors.verticalCenter: parent.verticalCenter
            icon: noteBox.block.icon ?? "alert"
            size: 15
            color: noteBox.tone
        }
        Label {
            id: noteText

            x: 39
            width: parent.width - x - (noteButton.visible ? noteButton.width + 24 : 14)
            anchors.verticalCenter: parent.verticalCenter
            text: noteBox.block.text ?? ""
            wrapMode: Text.Wrap
            font.pixelSize: Theme.fs(12)
            lineHeight: 18
            lineHeightMode: Text.FixedHeight
            color: Theme.tok.fgMuted
        }
        TextButton {
            id: noteButton

            anchors.right: parent.right
            anchors.rightMargin: 14
            anchors.verticalCenter: parent.verticalCenter
            visible: !!noteBox.block.btn
            text: noteBox.block.btn ?? ""
            small: true
            onClicked: noteBox.block.act()
        }
    }

    component RoundButton: Rectangle {
        id: round

        property string icon
        property real size
        signal clicked

        width: 28
        height: 28
        radius: 14
        color: Theme.tok.bgField

        Hit {
            anchors.fill: parent
            onClicked: round.clicked()
        }
        Icon {
            anchors.centerIn: parent
            icon: round.icon
            size: round.size
            color: Theme.tok.fgMuted
        }
    }

    // One shortcut of Settings › Shortcuts (board HSettingsGlass): its name and keys. ↵ or a click
    // records new keys; the key presses are all taken while it does (Esc cancels, ⌫ removes the
    // shortcut). Keys that clash wait for ↵; others save at once.
    // A list put in order by dragging (board GGalleryLists › Reorderable list). `spec` is
    // {items: () => [{id, l, sub?, keys?, radio?, act?}], move: (id, to, done), detail?: id => [rows],
    // open: () => id, toggle: id => void}. A row opens its detail, or runs `act`; the detail is
    // kept in `open` by the page's own builder, so a rebuild doesn't close it.
    component Reorder: Item {
        id: ord

        required property var spec
        property bool last: false

        readonly property int rowH: Theme.row(48)
        readonly property var source: spec.items()
        readonly property var baseIds: source.map(i => i.id)
        readonly property string open: spec.open?.() ?? ""
        // The order just dropped, shown until pocod answers or the file's own order arrives.
        property var held: null
        property string busy: ""
        property string lifted: ""
        property bool inside: true
        property int liftTo: 0
        property real liftY: 0
        readonly property var order: lifted !== "" ? placed(held ?? baseIds, lifted, liftTo) : (held ?? baseIds)
        readonly property real detailH: order.includes(open) ? detailHeights : 0
        property real detailHeights: 0

        implicitHeight: source.length === 0 ? rowH : source.length * rowH + detailH
        onSourceChanged: held = null

        function placed(ids, id, to) {
            const a = ids.filter(x => x !== id);
            a.splice(to, 0, id);
            return a;
        }
        function slotY(slot) {
            const o = order.indexOf(open);
            return slot * rowH + (o >= 0 && slot > o ? detailH : 0);
        }
        function commit(id, to) {
            if (busy !== "" || to === baseIds.indexOf(id))
                return;
            held = placed(held ?? baseIds, id, to);
            busy = id;
            spec.move(id, to, r => {
                busy = "";
                if (r?.error)
                    held = null;
            });
        }

        Label {
            visible: ord.source.length === 0
            width: parent.width
            height: ord.rowH
            leftPadding: 12
            verticalAlignment: Text.AlignVCenter
            text: "None yet"
            font.pixelSize: Theme.fs(13)
            color: Theme.tok.fgFaint
        }
        // Where the lifted row will land.
        Shape {
            visible: ord.lifted !== "" && ord.inside
            x: 6
            y: ord.slotY(ord.liftTo)
            width: ord.width - 12
            height: ord.rowH

            ShapePath {
                strokeColor: Theme.tok.lineStrong
                strokeWidth: 1.5
                strokeStyle: ShapePath.DashLine
                dashPattern: [3, 3]
                fillColor: "transparent"

                PathRectangle {
                    x: 1
                    y: 1
                    width: ord.width - 14
                    height: ord.rowH - 2
                    radius: 12
                }
            }
        }
        Repeater {
            model: ord.source

            Item {
                id: rw

                required property var modelData
                required property int index
                readonly property var item: modelData
                readonly property var row: ({})
                readonly property int slot: ord.order.indexOf(item.id)
                readonly property bool isLifted: ord.lifted === item.id
                readonly property bool opened: ord.open === item.id
                readonly property bool hot: grip.containsMouse || activeFocus
                property real grabY: 0
                property real pressY: 0
                property bool moving: false

                // The page is rebuilt when the file changes: the row asks for the keyboard back.
                function keep() {
                    root.focusKey = "order:" + item.id;
                    focusTimer.restart();
                }
                function reach(e) {
                    keep();
                    const at = ord.order.indexOf(item.id);
                    if (e.key === Qt.Key_Home || e.key === Qt.Key_End)
                        ord.commit(item.id, e.key === Qt.Key_Home ? 0 : ord.order.length - 1);
                    else
                        ord.commit(item.id, Math.max(0, Math.min(ord.order.length - 1, at + (e.key === Qt.Key_Down ? 1 : -1))));
                }
                function click() {
                    // Switching layout while a move waits would rebuild the list from the old order.
                    if (ord.busy !== "")
                        return;
                    keep();
                    if (item.act)
                        item.act();
                    else if (ord.spec.detail)
                        ord.spec.toggle(item.id);
                }
                function drop(commit) {
                    const to = ord.liftTo;
                    ord.lifted = "";
                    moving = false;
                    if (commit)
                        ord.commit(item.id, to);
                }

                width: ord.width
                height: ord.rowH
                x: isLifted ? 14 : 0
                y: isLifted ? ord.liftY : ord.slotY(slot)
                z: isLifted ? 2 : 0
                activeFocusOnTab: true
                Component.onCompleted: if (root.focusKey === "order:" + item.id)
                    Qt.callLater(forceActiveFocus)

                Behavior on y {
                    enabled: !rw.isLifted && Theme.motion !== "off"

                    NumberAnimation {
                        duration: Theme.ms("quick")
                    }
                }
                Keys.onShortcutOverride: e => {
                    if (e.key === Qt.Key_Escape && (ord.lifted !== "" || rw.opened))
                        e.accepted = true;
                }
                Keys.onPressed: e => {
                    if (e.key === Qt.Key_Escape && ord.lifted === rw.item.id) {
                        rw.drop(false);
                    } else if (e.key === Qt.Key_Escape && rw.opened) {
                        ord.spec.toggle(rw.item.id);
                    } else if ((e.modifiers & Qt.AltModifier) && [Qt.Key_Up, Qt.Key_Down, Qt.Key_Home, Qt.Key_End].includes(e.key)) {
                        if (ord.source.length > 1)
                            rw.reach(e);
                    } else if (e.key === Qt.Key_Up || e.key === Qt.Key_Down) {
                        root.nextRow(rw, e.key === Qt.Key_Down)?.forceActiveFocus();
                    } else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter || e.key === Qt.Key_Space) {
                        rw.click();
                    } else {
                        return;
                    }
                    e.accepted = true;
                }

                RectangularShadow {
                    anchors.fill: body
                    visible: rw.isLifted
                    radius: body.radius
                    offset.y: Theme.tok.shadow.y
                    blur: Theme.tok.shadow.blur
                    color: Theme.tok.shadow.color
                }
                Rectangle {
                    id: body

                    anchors.fill: parent
                    radius: rw.isLifted ? Theme.tok.rPanel : rw.activeFocus ? 10 : 0
                    color: rw.isLifted ? Qt.alpha(Theme.tok.surface, 1) : rw.activeFocus ? Theme.tok.selectBg : "transparent"
                    border.width: rw.isLifted || rw.activeFocus ? (rw.activeFocus && !rw.isLifted && Theme.focusThick ? 2 : 1) : 0
                    border.color: rw.isLifted ? Theme.tok.line : Theme.tok.selRing
                }
                MouseArea {
                    id: grip

                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: rw.isLifted ? Qt.ClosedHandCursor : mouseX < 40 && ord.source.length > 1 ? Qt.OpenHandCursor : Qt.PointingHandCursor
                    onPressed: m => {
                        rw.forceActiveFocus();
                        rw.pressY = mapToItem(ord, m.x, m.y).y;
                        rw.grabY = rw.pressY - rw.y;
                    }
                    onPositionChanged: m => {
                        if (!pressed || ord.source.length < 2 || ord.busy !== "")
                            return;
                        const p = mapToItem(ord, m.x, m.y);
                        if (!rw.moving) {
                            if (Math.abs(p.y - rw.pressY) < 4)
                                return;
                            rw.moving = true;
                            ord.lifted = rw.item.id;
                            ord.liftTo = rw.slot;
                            if (rw.opened)
                                ord.spec.toggle(rw.item.id);
                            rw.grabY = rw.pressY - ord.slotY(rw.slot);
                        }
                        ord.liftY = p.y - rw.grabY;
                        ord.inside = p.x >= -20 && p.x <= ord.width + 20 && p.y >= -ord.rowH / 2 && p.y <= ord.height + ord.rowH / 2;
                        ord.liftTo = ord.inside ? Math.max(0, Math.min(ord.order.length - 1, Math.floor((ord.liftY + ord.rowH / 2) / ord.rowH))) : rw.slot;
                    }
                    onReleased: if (rw.moving)
                        rw.drop(ord.inside)
                    onCanceled: if (rw.moving)
                        rw.drop(false)
                    onClicked: if (!rw.moving)
                        rw.click()

                    Rectangle {
                        anchors.fill: parent
                        radius: body.radius
                        color: grip.pressed && !rw.isLifted ? Theme.tok.press : grip.containsMouse && !rw.isLifted ? Theme.tok.hover : "transparent"
                    }
                }
                RowLayout {
                    x: ord.source.length > 1 ? 10 : 12
                    width: parent.width - 24
                    height: ord.rowH
                    spacing: 12

                    Grid {
                        visible: ord.source.length > 1
                        Layout.preferredWidth: 20
                        Layout.alignment: Qt.AlignVCenter
                        columns: 2
                        rowSpacing: 3
                        columnSpacing: 4
                        leftPadding: 5

                        Repeater {
                            model: 6

                            Rectangle {
                                width: 3
                                height: 3
                                radius: 1.5
                                color: rw.hot ? Theme.tok.fgMuted : Theme.tok.fgFaint
                            }
                        }
                    }
                    Label {
                        Layout.fillWidth: true
                        text: rw.item.l
                        font.pixelSize: Theme.fs(13)
                        font.weight: Font.Medium

                        Pulse on opacity {
                            waiting: ord.busy === rw.item.id
                        }
                    }
                    Label {
                        visible: !!rw.item.sub
                        text: rw.item.sub ?? ""
                        font.pixelSize: Theme.fs(12)
                        color: Theme.tok.fgMuted
                    }
                    Key {
                        visible: !!rw.item.keys
                        keys: rw.item.keys ?? ""
                        color: Theme.tok.fgMuted
                    }
                    Rectangle {
                        visible: rw.item.radio !== undefined
                        Layout.preferredWidth: 16
                        Layout.preferredHeight: 16
                        radius: 8
                        color: "transparent"
                        border.width: rw.item.radio ? 5 : 1.5
                        border.color: rw.item.radio ? Theme.tok.accent : Theme.tok.lineStrong
                    }
                    Icon {
                        visible: !!ord.spec.detail
                        icon: "chevron"
                        size: 13
                        color: Theme.tok.fgFaint
                        rotation: rw.opened ? 90 : 0

                        Behavior on rotation {
                            NumberAnimation {
                                duration: Theme.ms("quick")
                            }
                        }
                    }
                }
                Rectangle {
                    visible: !rw.isLifted && !rw.activeFocus && !(ord.last && rw.slot === ord.order.length - 1 && !rw.opened)
                    x: 12
                    anchors.bottom: parent.bottom
                    width: parent.width - 24
                    height: 1
                    color: Theme.tok.line
                }
                Loader {
                    active: rw.opened && !!ord.spec.detail
                    y: ord.rowH
                    x: 32
                    width: ord.width - 32

                    onHeightChanged: ord.detailHeights = active ? height : 0
                    onActiveChanged: if (!active)
                        ord.detailHeights = 0

                    sourceComponent: Column {
                        width: parent.width

                        Repeater {
                            model: ord.spec.detail(rw.item.id)

                            SettingRow {
                                required property var modelData
                                required property int index

                                width: parent.width
                                row: modelData
                                last: true
                            }
                        }
                    }
                }
            }
        }
    }
    component ShortcutRow: Rectangle {
        id: sc

        required property var item
        required property string kind
        property bool last: false

        readonly property var row: ({})
        readonly property string rid: kind === "poco" ? "poco:" + item.id : "niri:" + item.combo
        readonly property bool recording: root.recording === rid
        readonly property bool saving: root.saving === rid
        readonly property string failed: root.keyFailed.rid === rid ? root.keyFailed.text : ""
        // What the keys pressed (or, at rest, the row's own) collide with.
        readonly property var clash: recording ? (root.pressed !== "" ? root.clashOf(root.pressed, rid) : null) : item.clash
        readonly property string name: !clash ? "" : clash.kind === "poco" ? `“${clash.label}”` : `“${clash.action}”`
        // Words under the keys: {text, tone, icon}.
        readonly property var note: {
            if (failed !== "")
                return { text: failed, tone: "urgent", icon: "alert" };
            if (recording && root.recordHint !== "")
                return { text: root.recordHint, tone: "urgent", icon: "alert" };
            if (recording && clash) {
                if (kind === "niri")
                    return { text: `Taken by ${name}. Press other keys.`, tone: "urgent", icon: "alert" };
                return { text: clash.kind === "poco" ? `${name} has these keys. ↵ moves them here.` : `config.kdl uses these for ${name}. poco's bind wins: ↵ keeps it, or press other keys.`, tone: "urgent", icon: "alert" };
            }
            if (recording)
                return { text: root.slow && !root.inhibited ? "niri keeps its own keys while recording; ⌫ removes the shortcut" : "⌫ removes the shortcut", tone: "", icon: "keyboard" };
            if (clash)
                return { text: kind === "niri" ? `Taken by ${name}.` : clash.kind === "poco" ? `${name} has these keys.` : `config.kdl uses these for ${name}. poco's bind wins.`, tone: "urgent", icon: "alert" };
            return null;
        }

        function start() {
            if (root.saving !== "")
                return;
            root.keyFailed = { rid: "", text: "" };
            root.recording = rid;
        }

        function press(e) {
            e.accepted = true;
            const plain = !(e.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.ShiftModifier | Qt.MetaModifier));
            if (plain && e.key === Qt.Key_Escape) {
                root.recording = "";
            } else if (plain && e.key === Qt.Key_Backspace) {
                root.recordKey(rid, "", false);
            } else if (plain && (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) && root.pressed !== "") {
                root.recordKey(rid, root.pressed, clash?.kind === "poco");
            } else {
                const combo = root.niriCombo(e);
                if (combo === "")
                    return;
                root.recordHint = root.usable(combo) ? "" : "Add mod, ctrl or alt";
                root.pressed = "";
                if (root.recordHint !== "")
                    return;
                if (root.clashOf(combo, rid))
                    root.pressed = combo;
                else
                    root.recordKey(rid, combo, false);
            }
        }

        implicitHeight: 46 + (note ? noteRow.implicitHeight + 2 : 0)
        radius: activeFocus || recording ? 10 : 0
        color: recording || activeFocus ? Theme.tok.selectBg : clash || failed !== "" ? Qt.alpha(Theme.tok.urgent, .12) : "transparent"
        border.width: activeFocus || recording ? (Theme.focusThick ? 2 : 1) : 0
        border.color: Theme.tok.selRing
        activeFocusOnTab: true
        onActiveFocusChanged: if (!activeFocus && recording)
            root.recording = ""
        Component.onCompleted: {
            if (root.focusKey === rid)
                focusTimer.restart();
            if (root.focusKey === rid || recording)
                Qt.callLater(forceActiveFocus);
        }
        Keys.onPressed: e => {
            if (recording) {
                press(e);
            } else if (e.key === Qt.Key_Down || e.key === Qt.Key_Up) {
                root.nextRow(sc, e.key === Qt.Key_Down)?.forceActiveFocus();
                e.accepted = true;
            } else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter || e.key === Qt.Key_Space) {
                start();
                e.accepted = true;
            }
        }

        Hit {
            anchors.fill: parent
            onClicked: {
                sc.forceActiveFocus();
                sc.start();
            }
        }
        Rectangle {
            visible: !sc.last && !sc.activeFocus
            x: 12
            anchors.bottom: parent.bottom
            width: parent.width - 24
            height: 1
            color: Theme.tok.line
        }
        Label {
            x: 12
            y: 0
            height: 46
            width: parent.width - 24 - caps.width - 10
            verticalAlignment: Text.AlignVCenter
            text: sc.item.label ?? sc.item.action
            elide: Text.ElideRight
            font.pixelSize: Theme.fs(13)
            font.weight: Font.Medium
            font.family: sc.kind === "niri" ? Theme.tok.fontMono : Theme.tok.fontUi
            color: Theme.tok.fg
        }
        Item {
            id: caps

            anchors.right: parent.right
            anchors.rightMargin: 12
            y: 0
            height: 46
            width: Math.max(keycaps.implicitWidth, none.implicitWidth, waiting.implicitWidth)

            Key {
                id: keycaps

                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                visible: !sc.recording && !sc.saving && keys !== ""
                keys: sc.item.keys
            }
            Label {
                id: none

                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                visible: !sc.recording && !sc.saving && sc.item.keys === ""
                text: "None"
                font.pixelSize: Theme.fs(12)
                color: Theme.tok.fgFaint
            }
            Row {
                id: waiting

                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                visible: sc.recording || sc.saving
                spacing: 6

                Rectangle {
                    visible: sc.recording && root.pressed === ""
                    anchors.verticalCenter: parent.verticalCenter
                    width: 7
                    height: 7
                    radius: 3.5
                    color: Theme.tok.accent
                }
                Key {
                    visible: sc.recording && root.pressed !== ""
                    anchors.verticalCenter: parent.verticalCenter
                    keys: root.caps(root.pressed)
                }
                Label {
                    visible: !(sc.recording && root.pressed !== "")
                    anchors.verticalCenter: parent.verticalCenter
                    text: sc.saving ? "Saving…" : "Press keys…"
                    font.pixelSize: Theme.fs(12)
                    font.weight: Font.DemiBold
                    color: Theme.tok.accent

                    Pulse on opacity {
                        waiting: sc.saving
                    }
                }
            }
        }
        Row {
            id: noteRow

            visible: !!sc.note
            x: 12
            y: 40
            width: parent.width - 24
            spacing: 6

            Icon {
                y: 2
                icon: sc.note?.icon ?? "alert"
                size: 13
                color: sc.note?.tone === "urgent" ? Theme.tok.urgent : Theme.tok.fgFaint
            }
            Label {
                width: parent.width - 19
                text: sc.note?.text ?? ""
                wrapMode: Text.Wrap
                font.pixelSize: Theme.fs(12)
                lineHeight: 17
                lineHeightMode: Text.FixedHeight
                color: sc.note?.tone === "urgent" ? Theme.tok.urgent : Theme.tok.fgFaint
            }
        }
    }

    // One row of the row kit (HSettingsSections): a label, maybe a second line, one control.
    component SettingRow: Rectangle {
        id: r

        required property var row
        property bool last: false

        readonly property bool off: row.off === true || live.off === true
        readonly property var value: off ? row.v : row.get ? row.get() : row.key ? root.value(row.key) : row.v
        readonly property var options: {
            const o = row.opts ?? [];
            if (off || !row.fmt || o.some(x => x[1] === value))
                return o;
            return o.concat([[row.fmt(value), value]]).sort((a, b) => (a[1] || 1e9) - (b[1] || 1e9));
        }
        readonly property bool acts: !off && (["toggle", "seg", "slider", "accent", "wallpaper"].includes(row.t) || (row.t === "btn" && (live.btn ?? row.btn) !== "") || row.t === "btns" || (!!row.act && row.inert !== true))
        // On a row of buttons, the one ↵ runs.
        property int chosen: row.at ?? 0

        // A switch or segment just changed: the value asked for shows at once and pulses until
        // the real one agrees (a service can take seconds), an error comes back, or 10 s pass.
        property var wanted: undefined
        property string failed: ""
        readonly property bool waiting: wanted !== undefined
        readonly property var showing: waiting ? wanted : value
        // A button's words while its request runs, as "Signing in…"; "" when idle.
        readonly property string pending: row.pending?.() ?? ""
        signal answered
        // What a row of live state says now, from `row.live()`: {sub, tone ("waiting" pulses in the
        // accent, "urgent"), btn, danger, off (dims the row while the system has no such thing)}.
        readonly property var live: row.live?.() ?? ({})

        onValueChanged: if (value === wanted)
            wanted = undefined

        // A row with `set` gets a second argument, a callback for pocod's reply; the rows that
        // reach a service pass it on, so an error shows. Config rows settle when the value comes.
        function put(v) {
            const waits = row.t === "toggle" || row.t === "seg";
            if (off || (waits && (waiting || v === value)))
                return;
            failed = "";
            if (waits)
                wanted = v;
            // A slider that writes on release keeps its knob where it was let go until the answer.
            const done = reply => {
                if (row.release)
                    answered();
                if (!reply.error || !(waiting || row.release))
                    return;
                wanted = undefined;
                failed = row.why ? reply.error : row.t === "toggle" ? (v ? "Couldn't turn it on" : "Couldn't turn it off") : "Couldn't change it";
            };
            if (row.set)
                row.set(v, done);
            else
                root.set(row.key, v);
        }

        Timer {
            interval: 10000
            running: r.waiting
            onTriggered: r.wanted = undefined
        }

        function activate() {
            if (row.t === "toggle")
                put(!value);
            else if (row.t === "wallpaper")
                root.pickerRef.open();
            else if (row.t === "btns") {
                const b = row.btns[chosen];
                if (!b.pending?.())
                    b.act();
            } else if (row.act && pending === "")
                row.act(r);
        }

        function step(by) {
            failed = "";
            if (row.t === "seg") {
                const i = options.findIndex(o => o[1] === value);
                const next = options[Math.max(0, Math.min(options.length - 1, i + by))];
                if (next)
                    put(next[1]);
            } else if (row.t === "btns") {
                chosen = Math.max(0, Math.min(row.btns.length - 1, chosen + by));
            } else if (row.t === "slider") {
                const f = Math.max(0, Math.min(1, Math.round((value + by * .05) * 100) / 100));
                row.preview?.(f);
                put(f);
            }
        }

        implicitHeight: Math.max(row.t === "wallpaper" ? 64 : Theme.row(48), labels.implicitHeight + (Theme.compact ? 8 : 16), (control.item?.implicitHeight ?? 0) + (Theme.compact ? 8 : 16))
        radius: activeFocus ? 10 : 0
        color: activeFocus ? Theme.tok.selectBg : "transparent"
        border.width: activeFocus ? (Theme.focusThick ? 2 : 1) : 0
        border.color: Theme.tok.selRing
        activeFocusOnTab: acts
        Component.onCompleted: {
            if (root.pendingFocus === row) {
                root.pendingFocus = null;
                forceActiveFocus();
            } else if (row.autofocus && row.t !== "field") {
                Qt.callLater(forceActiveFocus);
            }
        }
        Keys.onPressed: e => {
            if (e.key === Qt.Key_Down || e.key === Qt.Key_Up) {
                root.nextRow(r, e.key === Qt.Key_Down)?.forceActiveFocus();
            } else if (e.key === Qt.Key_Left || e.key === Qt.Key_Right) {
                step(e.key === Qt.Key_Right ? 1 : -1);
            } else if (e.key === Qt.Key_Space || e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
                activate();
            } else if (e.key === Qt.Key_Escape && root.device !== null) {
                root.device = null;
            } else if (e.key === Qt.Key_C && (e.modifiers & Qt.ControlModifier) && row.key) {
                Pocod.call("clip.copy", { text: row.key });
            } else {
                return;
            }
            e.accepted = true;
        }

        Hit {
            anchors.fill: parent
            enabled: r.acts
            onClicked: {
                r.forceActiveFocus();
                if (r.row.t === "device" || r.row.t === "value" || r.row.t === "select")
                    r.activate();
            }
        }
        Rectangle {
            visible: !r.last && !r.activeFocus
            x: 12
            anchors.bottom: parent.bottom
            width: parent.width - 24
            height: 1
            color: Theme.tok.line
        }

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 12
            anchors.rightMargin: 12
            spacing: 10

            Icon {
                visible: r.row.t === "device" && r.row.icon !== ""
                icon: r.row.icon ?? "grid"
                size: 15
                level: r.row.level ?? 100
                color: Theme.tok.fgMuted
            }
            ClippingRectangle {
                visible: r.row.t === "wallpaper"
                implicitWidth: 64
                implicitHeight: 42
                radius: 8
                color: "transparent"
                border.color: Theme.tok.line

                Desk {
                    anchors.fill: parent
                }
            }
            Column {
                id: labels

                Layout.fillWidth: true
                opacity: r.off ? .55 : 1

                Label {
                    width: parent.width
                    text: r.row.l ?? ""
                    font.pixelSize: Theme.fs(13)
                    font.weight: r.row.t === "device" ? Font.Medium : Font.DemiBold
                    color: r.row.t === "ro" ? Theme.tok.fgMuted : Theme.tok.fg
                }
                Label {
                    readonly property string sub: r.failed !== "" ? r.failed : r.live.sub ?? (r.row.t === "wallpaper" ? (r.value === "" ? "blooms" : r.value.replace(/^.*\//, "")) : r.row.sub ?? "")
                    visible: sub !== "" && !(r.activeFocus && r.row.key)
                    width: parent.width
                    text: sub
                    wrapMode: Text.Wrap
                    font.pixelSize: Theme.fs(12)
                    lineHeight: 17
                    lineHeightMode: Text.FixedHeight
                    color: r.failed !== "" || r.live.tone === "urgent" ? Theme.tok.urgent : r.live.tone === "waiting" ? Theme.tok.accent : Theme.tok.fgFaint

                    Pulse on opacity {
                        waiting: r.live.tone === "waiting"
                    }
                }
                // The focused row shows its config key, ready to copy.
                Row {
                    visible: r.activeFocus && !!r.row.key
                    spacing: 6

                    Label {
                        text: r.row.key ?? ""
                        font.family: Theme.tok.fontMono
                        font.pixelSize: Theme.fs(11)
                        color: Theme.tok.fgFaint
                    }
                    Icon {
                        anchors.verticalCenter: parent.verticalCenter
                        icon: "copy"
                        size: 12
                        color: Theme.tok.fgFaint

                        TapHandler {
                            onTapped: Pocod.call("clip.copy", { text: r.row.key })
                        }
                    }
                }
            }

            Item {
                Layout.preferredWidth: control.item?.implicitWidth ?? 0
                Layout.preferredHeight: control.item?.implicitHeight ?? 0
                opacity: r.off ? .45 : 1

                Loader {
                    id: control

                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    sourceComponent: ({ toggle: toggle, seg: segment, slider: slider, select: select, value: valueText, chips: chips, key: keycaps, ro: readOnly, btn: action, btns: buttons, device: device, accent: accent, wallpaper: choose, field: field })[r.row.t] ?? null
                }
            }
        }

        Component {
            id: toggle

            Rectangle {
                implicitWidth: 34
                implicitHeight: 20
                radius: 10
                color: r.showing ? Theme.tok.accent : Theme.tok.lineStrong

                Hit {
                    anchors.fill: parent
                    enabled: !r.off
                    onClicked: {
                        r.forceActiveFocus();
                        r.put(!r.value);
                    }
                }
                Rectangle {
                    x: r.showing ? 16 : 2
                    y: 2
                    width: 16
                    height: 16
                    radius: 8
                    color: "#FFFFFF"

                    Pulse on opacity {
                        waiting: r.waiting
                    }

                    Behavior on x {
                        NumberAnimation {
                            duration: Theme.ms("quick")
                        }
                    }
                }
            }
        }
        Component {
            id: segment

            Segmented {
                options: r.options
                value: r.showing
                waiting: r.waiting
                onPicked: v => {
                    r.forceActiveFocus();
                    r.put(v);
                }
            }
        }
        Component {
            id: slider

            Row {
                id: sliderRow

                // While dragging, the knob follows the pointer; the value arrives a moment later.
                property real dragged: -1
                readonly property real fraction: dragged >= 0 ? dragged : r.off ? r.value[0] : r.value

                spacing: 0

                Item {
                    width: 150
                    height: 16

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width
                        height: 4
                        radius: 2
                        color: root.track

                        Rectangle {
                            width: parent.width * sliderRow.fraction
                            height: 4
                            radius: 2
                            color: Theme.tok.accent
                        }
                    }
                    Rectangle {
                        x: parent.width * sliderRow.fraction - 8
                        width: 16
                        height: 16
                        radius: 8
                        color: "#FFFFFF"
                    }
                    MouseArea {
                        anchors.fill: parent
                        anchors.margins: -6
                        enabled: !r.off
                        cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor

                        function at(mouse) {
                            return Math.max(0, Math.min(1, (mouse.x - 6) / 150));
                        }

                        onPressed: mouse => {
                            r.forceActiveFocus();
                            sliderRow.dragged = at(mouse);
                            r.row.preview?.(sliderRow.dragged);
                        }
                        onPositionChanged: mouse => {
                            sliderRow.dragged = at(mouse);
                            if (!throttle.running && !r.row.release)
                                throttle.start();
                            if (!previewing.running && r.row.preview)
                                previewing.start();
                        }
                        onReleased: {
                            r.put(Math.round(sliderRow.dragged * 100) / 100);
                            if (!r.row.release)
                                sliderRow.dragged = -1;
                        }
                    }
                    Connections {
                        target: r

                        function onAnswered() {
                            sliderRow.dragged = -1;
                        }
                    }
                    // A preview restarts wlsunset, so it follows the knob at most this often.
                    Timer {
                        id: previewing

                        interval: 120
                        onTriggered: if (sliderRow.dragged >= 0)
                            r.row.preview(sliderRow.dragged)
                    }
                    Timer {
                        id: throttle

                        interval: 60
                        onTriggered: {
                            if (sliderRow.dragged >= 0 && r.row.set)
                                r.put(Math.round(sliderRow.dragged * 100) / 100);
                        }
                    }
                }
                Label {
                    width: 66
                    horizontalAlignment: Text.AlignRight
                    text: r.off ? r.value[1] : r.row.text(sliderRow.fraction)
                    font.family: Theme.tok.fontMono
                    font.pixelSize: Theme.fs(12)
                    color: Theme.tok.fgMuted
                }
            }
        }
        Component {
            id: select

            Rectangle {
                implicitWidth: r.row.inert ? selectRow.implicitWidth : Math.min(240, selectRow.implicitWidth + 18)
                implicitHeight: 32
                radius: 9
                color: r.row.inert ? "transparent" : Theme.tok.bgField
                border.color: r.row.inert ? "transparent" : Theme.tok.line

                Row {
                    id: selectRow

                    x: 10
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 6

                    Label {
                        text: r.value
                        font.family: r.row.mono ? Theme.tok.fontMono : Theme.tok.fontUi
                        font.pixelSize: Theme.fs(r.row.inert ? 13 : 12)
                        color: r.row.inert ? Theme.tok.fgFaint : Theme.tok.fg
                    }
                    Icon {
                        visible: r.row.inert !== true
                        anchors.verticalCenter: parent.verticalCenter
                        icon: "chevron"
                        size: 12
                        color: Theme.tok.fgFaint
                    }
                }
            }
        }
        // A line of text. With a config key it saves when you leave it (Tab, ↵, a click
        // elsewhere, another section, closing the window); without one it is part of a form:
        // `set` on each key, ↵ runs `done`. Esc puts back what it held.
        Component {
            id: field

            Rectangle {
                implicitWidth: 240
                implicitHeight: 30
                radius: 8
                color: Theme.dark ? Qt.rgba(0, 0, 0, .16) : Qt.rgba(1, 1, 1, .72)
                border.width: 1
                border.color: fieldInput.activeFocus ? Theme.tok.accent : Theme.tok.line

                TextInput {
                    id: fieldInput

                    x: 10
                    width: parent.width - 20
                    anchors.verticalCenter: parent.verticalCenter
                    // What it held when it took the keyboard, for Esc in a form.
                    property string before: ""
                    readonly property string key: r.row.key ?? ""

                    text: key !== "" ? String(r.value ?? "") : r.row.v ?? ""
                    activeFocusOnTab: true
                    onActiveFocusChanged: if (activeFocus)
                        before = text
                    echoMode: r.row.secret ? TextInput.Password : TextInput.Normal
                    clip: true
                    font.family: r.row.mono || r.row.secret ? Theme.tok.fontMono : Theme.tok.fontUi
                    font.pixelSize: Theme.fs(12)
                    color: Theme.tok.fg
                    selectByMouse: true
                    onTextEdited: {
                        r.failed = "";
                        r.row.set?.(text);
                    }
                    onAccepted: r.row.done?.()
                    onEditingFinished: {
                        if (key === "")
                            r.row.save?.(text);
                        else
                            root.saveField(key, text, why => {
                                r.failed = "Couldn't save it: " + why;
                                text = Qt.binding(() => String(r.value ?? ""));
                            });
                    }
                    // Closing the window or changing section destroys the field without editingFinished.
                    Component.onDestruction: if (activeFocus && key !== "")
                        root.saveField(key, text, null)
                    Component.onCompleted: if (r.row.autofocus)
                        Qt.callLater(forceActiveFocus)
                    Keys.onDownPressed: e => {
                        const next = r.row.autofocus ? root.nextRow(fieldInput, true) : null;
                        if (next)
                            next.forceActiveFocus();
                        e.accepted = next !== null;
                    }
                    Keys.onEscapePressed: {
                        r.failed = "";
                        if (r.row.autofocus && text === "") {
                            root.device = null;
                        } else if (key !== "") {
                            text = Qt.binding(() => String(r.value ?? ""));
                        } else {
                            text = before;
                            r.row.set?.(before);
                        }
                    }

                    Label {
                        visible: fieldInput.text === ""
                        text: r.row.hint ?? ""
                        font.family: parent.font.family
                        font.pixelSize: Theme.fs(12)
                        color: Theme.tok.fgFaint
                    }
                    Ibeam {}
                }
            }
        }
        Component {
            id: valueText

            Row {
                spacing: 6

                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.min(250, implicitWidth)
                    text: r.value ?? ""
                    font.family: r.row.mono ? Theme.tok.fontMono : Theme.tok.fontUi
                    font.pixelSize: Theme.fs(12)
                    color: r.row.urgent ? Theme.tok.urgent : Theme.tok.fgMuted
                }
                Icon {
                    visible: !!r.row.chev
                    anchors.verticalCenter: parent.verticalCenter
                    icon: "chevron"
                    size: 13
                    color: Theme.tok.fgFaint
                }
            }
        }
        Component {
            id: chips

            Flow {
                width: 290
                spacing: 6
                layoutDirection: Qt.RightToLeft

                Repeater {
                    model: r.value.slice().reverse()

                    Rectangle {
                        id: chip

                        required property string modelData
                        readonly property bool on: modelData.startsWith("*")

                        width: chipLabel.implicitWidth + 18
                        height: 24
                        radius: 8
                        color: on ? root.tint : "transparent"
                        border.width: on ? 0 : 1
                        border.color: Theme.tok.line
                        activeFocusOnTab: !r.off && !!r.row.flip
                        Keys.onPressed: e => {
                            if (e.key === Qt.Key_Space || e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
                                r.row.flip?.(chip.modelData.replace(/^\*/, ""));
                                e.accepted = true;
                            }
                        }

                        // A row with `flip` turns each chip on and off.
                        TapHandler {
                            enabled: !r.off && !!r.row.flip
                            cursorShape: Qt.PointingHandCursor
                            onTapped: r.row.flip(chip.modelData.replace(/^\*/, ""))
                        }
                        Label {
                            id: chipLabel

                            anchors.centerIn: parent
                            text: chip.modelData.replace(/^\*/, "")
                            font.pixelSize: Theme.fs(12)
                            font.weight: chip.on ? Font.DemiBold : Font.Medium
                            color: chip.on ? Theme.tok.accent : Theme.tok.fgMuted
                        }
                        FocusRing {}
                    }
                }
            }
        }
        Component {
            id: keycaps

            Item {
                implicitWidth: caps.visible ? caps.implicitWidth : none.implicitWidth
                implicitHeight: 18

                Key {
                    id: caps

                    visible: keys !== ""
                    keys: r.row.get ? r.value : r.row.k
                }
                Label {
                    id: none

                    visible: !caps.visible
                    text: "None"
                    font.pixelSize: Theme.fs(12)
                    color: Theme.tok.fgFaint
                }
            }
        }
        Component {
            id: readOnly

            Label {
                text: r.value
                font.pixelSize: Theme.fs(12)
                font.italic: true
                color: Theme.tok.fgFaint
            }
        }
        Component {
            id: action

            Rectangle {
                visible: actionLabel.text !== ""
                implicitWidth: actionLabel.implicitWidth + 24
                implicitHeight: 30
                radius: 8
                color: r.live.danger ?? r.row.danger ? Qt.alpha(Theme.tok.urgent, Theme.dark ? .14 : .10) : Theme.tok.bgField

                Hit {
                    anchors.fill: parent
                    enabled: !r.off
                    onClicked: r.activate()
                }
                Label {
                    id: actionLabel

                    anchors.centerIn: parent
                    text: r.pending || (r.live.btn ?? r.row.btn)
                    font.pixelSize: Theme.fs(12)
                    font.weight: Font.DemiBold
                    color: r.live.danger ?? r.row.danger ? Theme.tok.urgent : Theme.tok.fg

                    Pulse on opacity {
                        waiting: r.pending !== ""
                    }
                }
            }
        }
        // Buttons side by side, the secondary one first and the main one last; ←→ pick which ↵ runs.
        Component {
            id: buttons

            Row {
                spacing: 8

                Repeater {
                    model: r.row.btns

                    TextButton {
                        required property var modelData
                        required property int index

                        small: true
                        go: modelData.go ?? false
                        text: modelData.pending?.() || modelData.btn
                        activeFocusOnTab: false
                        ring: r.activeFocus && index === r.chosen
                        onClicked: {
                            r.chosen = index;
                            if (!modelData.pending?.())
                                modelData.act();
                        }
                    }
                }
            }
        }
        Component {
            id: device

            Row {
                spacing: 10

                Label {
                    visible: !!r.row.state
                    anchors.verticalCenter: parent.verticalCenter
                    text: r.row.state ?? ""
                    font.pixelSize: Theme.fs(12)
                    color: Theme.tok.fgFaint
                }
                Rectangle {
                    visible: r.row.dot !== undefined && r.row.dot !== ""
                    anchors.verticalCenter: parent.verticalCenter
                    width: 8
                    height: 8
                    radius: 4
                    color: r.row.dot === "ok" ? Theme.tok.ok : Theme.tok.lineStrong
                }
                Icon {
                    visible: !!r.row.chev
                    anchors.verticalCenter: parent.verticalCenter
                    icon: "chevron"
                    size: 13
                    color: Theme.tok.fgFaint
                }
                Rectangle {
                    visible: r.row.radio !== undefined
                    anchors.verticalCenter: parent.verticalCenter
                    width: 16
                    height: 16
                    radius: 8
                    color: "transparent"
                    border.width: r.row.radio ? 5 : 1.5
                    border.color: r.row.radio ? Theme.tok.accent : Theme.tok.lineStrong
                    Hit {
                        anchors.fill: parent
                        onClicked: r.activate()
                    }
                }
            }
        }
        Component {
            id: accent

            Row {
                spacing: 8

                Repeater {
                    model: r.row.colors ?? ["#9DB4FF", "#7FD1C7", "#F2B880", "#E9A3C9"]

                    Rectangle {
                        id: swatch

                        required property string modelData
                        readonly property bool on: String(r.value).toLowerCase() === modelData.toLowerCase()

                        width: 24
                        height: 24
                        radius: 12
                        color: modelData
                        border.width: 2
                        border.color: on ? Theme.tok.fg : "transparent"

                        Hit {
                            anchors.fill: parent
                            onClicked: {
                                r.forceActiveFocus();
                                r.failed = "";
                                r.put(swatch.modelData);
                            }
                        }
                        Rectangle {
                            visible: swatch.on
                            anchors.centerIn: parent
                            width: 28
                            height: 28
                            radius: 14
                            color: "transparent"
                            border.width: 2
                            border.color: Qt.alpha(swatch.modelData, .5)
                        }
                    }
                }
                // A colour of your own, typed as #RRGGBB; empty goes back to the skin's own.
                Rectangle {
                    width: custom.visible ? 96 : 24
                    height: 24
                    radius: 12
                    color: "transparent"
                    border.width: 1.5
                    border.color: custom.activeFocus ? Theme.tok.accent : Theme.tok.lineStrong
                    activeFocusOnTab: !custom.visible
                    Keys.onPressed: e => {
                        if (e.key === Qt.Key_Space || e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
                            custom.text = r.value;
                            custom.visible = true;
                            custom.forceActiveFocus();
                            e.accepted = true;
                        }
                    }

                    Hit {
                        anchors.fill: parent
                        enabled: !custom.visible
                        onClicked: {
                            custom.text = r.value;
                            custom.visible = true;
                            custom.forceActiveFocus();
                        }
                    }
                    FocusRing {}
                    Icon {
                        visible: !custom.visible
                        anchors.centerIn: parent
                        icon: "plus"
                        size: 12
                        color: Theme.tok.fgFaint
                    }
                    TextInput {
                        id: custom

                        visible: false
                        activeFocusOnTab: true
                        anchors.fill: parent
                        leftPadding: 10
                        verticalAlignment: TextInput.AlignVCenter
                        font.family: Theme.tok.fontMono
                        font.pixelSize: Theme.fs(11)
                        color: Theme.tok.fg
                        validator: RegularExpressionValidator {
                            regularExpression: /#?[0-9a-fA-F]{0,6}/
                        }
                        onAccepted: r.forceActiveFocus()
                        onEditingFinished: {
                            if (text === r.value)
                                return;
                            const hex = text === "" ? "" : "#" + text.replace(/^#/, "").toUpperCase();
                            if (hex === "" || hex.length === 7)
                                r.put(hex);
                            else
                                r.failed = "Couldn't use it: type a colour as #RRGGBB";
                        }
                        onActiveFocusChanged: {
                            if (!activeFocus)
                                visible = false;
                        }
                        Keys.onEscapePressed: {
                            text = r.value;
                            r.forceActiveFocus();
                        }
                        Ibeam {}
                    }
                }
            }
        }
        Component {
            id: choose

            TextButton {
                text: "Choose…"
                small: true
                activeFocusOnTab: false
                onClicked: root.pickerRef.open()
            }
        }
    }
}
