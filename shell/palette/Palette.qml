import QtQuick
import Quickshell
import Quickshell.Wayland
import qs
import qs.kit

// The palette (boards HPalette, HVoice): an input, a list and a preview, centred 30 % down
// the screen. `poco ui surface=palette` (mod+space) opens it, `mode=voice` (mod+v) opens it
// listening. A prefix typed first narrows it to one provider; ⌫ on an empty input leaves.
PanelWindow {
    id: root

    property bool open: false
    // Left with a click outside or its own key, not Esc or a row: the next open picks it up again.
    property bool kept: false
    property string mode: "all"
    property int selected: 0
    // A line under the input: {text, icon, urgent}.
    property var message: null
    // The app that had the keyboard before the palette, which `;` types into.
    property string target

    readonly property bool glass: Theme.skin === "glass"
    // Modes that draw their own body instead of the list and preview.
    readonly property bool ownView: mode === "chars" || mode === "activity" || mode === "services" || mode === "define" || mode === "translate"
    readonly property var rows: providers.rows
    readonly property var current: rows[selected] ?? null
    // The preview pane, on screens 1100 px wide or more (`palette.preview`).
    readonly property int sideWidth: (Pocod.config.palette?.preview ?? true) && screen.width >= 1100 ? 300 : 0
    readonly property int shownRows: Math.min(Pocod.config.palette?.rows ?? 8, Math.max(rows.length, message && rows.length === 0 ? 0 : 4))
    readonly property real rowStep: Theme.row(48)
    // An amount to convert, with no operator: a number and a currency code ("10usd"), a
    // currency sign ("$10") or a unit from outside the metric system ("5 ft"). A list, not
    // any word: qalc reads words as units too ("1password" is 1 pa·word·s², "2fa" 2 femtoyears).
    // No "pt": qalc reads it as a typographic point.
    readonly property var amount: /^(\d[\d.,]*\s*(in|inch(es)?|ft|foot|feet|yd|yards?|mi|miles?|lbs?|pounds?|oz|ounces?|stones?|gal|gallons?|qt|quarts?|pints?|cups?|tbsp|tsp|mph|knots?|acres?|°f|fahrenheit|psi|[a-z]{3})|[$£¥]\s*\d[\d.,]*)$/i

    readonly property var prefixes: ({ ">": "cmd", "/": "find", ".": "apps", "~": "people", "@": "agent", "!": "notif", ";": "chars", "=": "calc", "?": "define" })
    readonly property var words: ({ cb: "clip", pw: "pw", menu: "menubar", people: "contacts", tr: "translate" })
    // The disabled provider behind each mode that has none yet.
    readonly property var disabledOps: ({ people: "chat.list", agent: "agent.list", pw: "pw.list", voice: "voice.listen", menubar: "menubar.list" })

    // The board's palette colours that only the palette uses.
    readonly property color hover: glass ? (Theme.dark ? Qt.rgba(1, 1, 1, .06) : Theme.rgba(20, 24, 40, .05)) : (Theme.dark ? Qt.rgba(1, 1, 1, .04) : Theme.rgba(20, 22, 28, .035))
    readonly property color selBg: glass ? Qt.alpha(Theme.tok.accent, Theme.dark ? .22 : .14) : (Theme.dark ? Qt.rgba(1, 1, 1, .07) : Theme.rgba(20, 22, 28, .05))
    readonly property color selRing: Qt.alpha(Theme.tok.accent, glass ? .55 : .5)
    readonly property color tint: glass ? Qt.alpha(Theme.tok.accent, Theme.dark ? .2 : .12) : (Theme.dark ? Qt.rgba(1, 1, 1, .07) : Theme.rgba(20, 22, 28, .05))

    // Opened by Alt+Tab (the "Palette" window switcher): releasing Alt focuses the selected window.
    property bool switching: false

    onOpenChanged: if (!open)
        switching = false

    // Alt+Tab opens on the previous window, Alt+Shift+Tab on the oldest; each press after that moves on.
    function switchStep(by) {
        if (!open || !switching) {
            kept = false;
            show("find");
            switching = true;
            selected = by > 0 ? Math.min(1, rows.length - 1) : rows.length - 1;
            return;
        }
        selected = (selected + by + rows.length) % rows.length;
    }

    function show(mode) {
        if (open && root.mode === (mode || "all")) {
            leave();
            return;
        }
        const app = ToplevelManager.activeToplevel?.appId ?? "";
        target = app === "" ? "" : DesktopEntries.heuristicLookup(app)?.name ?? app;
        if (kept && (!mode || mode === root.mode)) {
            load(root.mode);
        } else {
            input.text = "";
            providers.step = null;
            // Over the overview it opens on windows, to find one by title (board HWindows).
            setMode(mode || (Pocod.niri.overview ? "find" : "all"));
        }
        kept = false;
        Pocod.call("recent.list", {}, reply => providers.recent = reply.items ?? []);
        Pocod.call("undo.list", {}, reply => providers.undo = reply.items ?? []);
        open = true;
        input.forceActiveFocus();
    }

    function leave() {
        kept = !switching;
        open = false;
        forget.restart();
    }

    function setMode(m) {
        mode = m;
        selected = 0;
        message = null;
        load(m);
        if (m === "contacts")
            contactsTimer.restart();
        if (m === "chars")
            chars.reset();
        if (m === "activity")
            activity.reset();
        if (m === "services")
            services.reset();
        if (m === "define")
            define.reset();
        if (m === "translate")
            translate.reset();
        const op = disabledOps[m];
        if (op)
            Pocod.call(op, {}, reply => {
                if (reply.disabled && root.mode === m)
                    root.message = { text: reply.why, icon: m === "voice" ? "micoff" : "alert", urgent: m === "voice" };
            });
    }

    // What a mode lists from pocod, asked again when the palette comes back to it.
    function load(m) {
        if (m === "clip") {
            Pocod.call("clip.list", {}, reply => providers.clipboard = reply.items ?? []);
            Pocod.call("clip.images", {}, reply => providers.clipImages = reply.items ?? []);
        }
        if (m === "awake")
            Pocod.call("activity.awake", {}, reply => providers.awake = reply.items ?? []);
    }

    function run(row, second) {
        if (!row)
            return;
        const action = second ? row.second?.run : row.run;
        if (!action)
            return;
        if (row.key && (Pocod.config.palette?.learn ?? true))
            Pocod.call("recent.add", { item: { key: row.key } });
        action();
        if (!row.keep)
            open = false;
    }

    // A row's menu (board HMenus): its actions, and a notification's mutes. The Menu key and
    // shift+F10 open it under the selected row, a right click beside the pointer.
    function rowMenu(index, x, y) {
        const r = rows[index];
        if (!r)
            return;
        selected = index;
        const n = r.kind === "notif" ? Pocod.notifications.find(x => x.id === r.id) : null;
        const entries = r.run ? [{ icon: r.icon ?? "check", label: r.actions?.[0]?.label ?? "Run", key: "↵", run: () => root.run(r, false) }] : [];
        if (r.second)
            entries.push({ icon: "chevron", label: r.second.label, key: "ctrl+↵", run: () => root.run(r, true) });
        if (n)
            entries.push({ icon: "x", label: "Dismiss", key: "del", run: () => Pocod.call("notif.remove", { n: n.id }) }, { sep: true });
        Menus.open({ entries: n ? entries.concat(Menus.notification(n)) : entries, x: x, y: y, from: "palette" });
    }

    // Esc undoes the latest step: the argument, the query, the mode, then the palette.
    function back() {
        if (providers.step) {
            providers.step = null;
            input.text = "";
        } else if (input.text !== "") {
            input.text = "";
        } else if (mode !== "all") {
            setMode("all");
        } else {
            open = false;
        }
    }

    screen: Quickshell.screens[0]
    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    visible: open || card.opacity > 0
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "poco-palette"
    // A menu opened from the palette takes the keyboard: two exclusive layers leave niri to
    // pick one, and it kept the palette, so Esc closed it instead of the menu.
    WlrLayershell.keyboardFocus: open && !chars.typing && Menus.from !== "palette" ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    mask: Region {
        item: root.open ? catcher : null
    }
    BackgroundEffect.blurRegion: Region {
        item: card
        radius: Theme.tok.radiusPanel
    }

    Providers {
        id: providers

        query: input.text
        mode: root.mode
        onSay: (text, icon, urgent) => root.message = { text: text, icon: icon, urgent: urgent }
        onOpenMode: m => {
            input.text = "";
            root.setMode(m);
        }
        onEnterStep: setting => {
            providers.step = setting;
            input.text = "";
            root.selected = 0;
        }
        onRowsChanged: root.selected = Math.min(root.selected, Math.max(0, rows.length - 1))
    }

    Connections {
        target: Pocod

        function onEvent(msg) {
            if (msg.event === "ui" && msg.surface === "palette") {
                if (msg.switch)
                    root.switchStep(msg.switch);
                else
                    root.show(msg.mode);
                if (msg.mode === "activity" && (msg.key || msg.pid))
                    activity.reset(msg.key, msg.pid);
                if (msg.mode === "services" && msg.unit)
                    services.reset(msg.unit);
            }
        }
    }

    // Asks qalc while you type an expression, a little after the last key.
    Timer {
        id: calcTimer

        interval: 120
        onTriggered: {
            const expr = input.text.trim();
            if (expr === "")
                return;
            // An amount whose answer only says it back ("8bit" is "8 bit") or multiplies units isn't one.
            const plain = t => t.replace(/\s/g, "").toLowerCase();
            const amount = root.mode === "all" && root.amount.test(expr);
            Pocod.call("calc", { expr: expr }, reply => {
                const shown = reply.answer && !(amount && (reply.answer.includes("·") || plain(reply.answer) === plain(expr)));
                providers.answer = shown ? { expr: expr, text: reply.answer } : null;
            });
        }
    }

    // Asks provider files a little after the last key: the one the prefix chose, or in mixed
    // results every one that takes part in them.
    Timer {
        id: askTimer

        interval: 120
        onTriggered: {
            const q = input.text.trim();
            const asked = root.mode.startsWith("prov:") ? providers.files.filter(p => "prov:" + p.file === root.mode) : providers.files.filter(p => p.mixed !== "prefix");
            for (const p of asked)
                Pocod.call("providers.query", { file: p.file, query: q }, reply => {
                    const a = Object.assign({}, providers.answers);
                    a[p.file] = { query: q, rows: reply.rows ?? [] };
                    providers.answers = a;
                });
        }
    }

    // Contacts from every address book (board HAccounts), through pocod and EDS.
    Timer {
        id: contactsTimer

        interval: 150
        onTriggered: {
            const q = input.text.trim();
            Pocod.call("contacts.search", { query: q }, reply => providers.contacts = { query: q, items: reply.items ?? [] });
        }
    }

    MouseArea {
        id: catcher

        anchors.fill: parent
        onClicked: root.leave()
    }

    // Raycast's default for going back to the root search.
    Timer {
        id: forget

        interval: 90000
        onTriggered: root.kept = false
    }

    Surface {
        id: card

        // Sized like a launcher rather than the board's full width, with the input 30 % down.
        x: (parent.width - width) / 2
        y: ((Pocod.config.palette?.position ?? "centre") === "top" ? 72 : Math.round(parent.height * 0.3)) + (root.open ? 0 : -Theme.px(6))
        width: ({ narrow: Math.min(880, parent.width - 24), wide: Math.min(1200, parent.width - 24), full: parent.width - 96 })[Pocod.config.palette?.width ?? "narrow"]
        height: column.implicitHeight
        radius: Theme.tok.radiusPanel
        opacity: root.open ? 1 : 0
        scale: root.open ? 1 : (Theme.motion === "full" ? 0.98 : 1)
        transformOrigin: Item.Top

        Behavior on opacity {
            NumberAnimation {
                duration: root.open ? Theme.ms("base") : Theme.ms("quick")
                easing.type: Easing.BezierSpline
                easing.bezierCurve: root.open ? Theme.tok.curveEnter : Theme.tok.curveExit
            }
        }
        Behavior on y {
            NumberAnimation {
                duration: root.open ? Theme.ms("base") : Theme.ms("quick")
                easing.type: Easing.BezierSpline
                easing.bezierCurve: root.open ? Theme.tok.curveEnter : Theme.tok.curveExit
            }
        }
        Behavior on scale {
            NumberAnimation {
                duration: root.open ? Theme.ms("base") : Theme.ms("quick")
                easing.type: Easing.BezierSpline
                easing.bezierCurve: root.open ? Theme.tok.curveEnter : Theme.tok.curveExit
            }
        }

        // Clicks on the palette stay on it.
        MouseArea {
            anchors.fill: parent
        }

        Column {
            id: column

            width: parent.width

            // The input never moves; the chip in it says where you are.
            Item {
                width: parent.width
                height: 68

                Rectangle {
                    x: 10
                    y: 10
                    width: parent.width - 20
                    height: 48
                    radius: Theme.tok.radiusField
                    color: root.glass ? Theme.tok.bgField : "transparent"

                    Row {
                        x: 14
                        height: parent.height
                        spacing: 10

                        // Listening shows the orb in place of the search icon.
                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: root.mode === "voice"
                            width: 32
                            height: 32
                            radius: 16
                            color: Qt.alpha(Theme.tok.urgent, root.glass ? .2 : .14)

                            Icon {
                                anchors.centerIn: parent
                                icon: "micoff"
                                size: 16
                                color: Theme.tok.urgent
                            }
                        }
                        Icon {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: root.mode !== "voice" && root.mode !== "chars"
                            icon: "search"
                            size: 18
                            color: Theme.tok.fgFaint
                        }
                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: chip.implicitWidth + 18
                            height: chip.implicitHeight + 6
                            radius: 8
                            color: root.mode === "voice" ? Qt.alpha(Theme.tok.urgent, root.glass ? .2 : .14) : root.mode === "chars" ? Theme.tok.bgField : root.tint
                            Label {
                                id: chip

                                anchors.centerIn: parent
                                text: providers.step ? providers.step.title.toLowerCase() + " ›" : root.mode === "chars" ? ";" : root.mode.startsWith("prov:") ? (providers.files.find(p => "prov:" + p.file === root.mode)?.prefix ?? "") : root.mode === "contacts" ? "people" : root.mode === "translate" ? "tr" : root.mode
                                font.family: root.mode === "chars" ? Theme.tok.fontMono : Theme.tok.fontUi
                                font.pixelSize: Theme.fs(root.mode === "chars" ? 13 : 12)
                                font.weight: Font.Bold
                                color: root.mode === "voice" ? Theme.tok.urgent : root.mode === "chars" ? Theme.tok.fg : root.glass ? Theme.tok.accent : Theme.tok.fgMuted
                            }
                        }

                        Item {
                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.parent.width - x - (mic.visible ? mic.width : root.mode === "activity" ? 250 : root.mode === "services" ? 330 : into.width) - 22
                            height: 24

                            TextInput {
                                id: input

                                anchors.fill: parent
                                verticalAlignment: TextInput.AlignVCenter
                                font.family: Theme.tok.fontUi
                                font.pixelSize: Theme.tok.fontInput
                                color: Theme.tok.fg
                                selectionColor: root.selBg
                                selectedTextColor: Theme.tok.fg
                                clip: true
                                activeFocusOnTab: false
                                // Calm keeps the accent for the caret and the focus ring.
                                cursorDelegate: Rectangle {
                                    width: root.glass ? 2 : 1.5
                                    color: root.glass ? Theme.tok.fg : Theme.tok.accent
                                    visible: input.cursorVisible
                                }

                                // niri has moved the keyboard to the window behind: `;` can type.
                                // activeFocus stays true when the window loses the keyboard.
                                readonly property bool windowActive: Window.active
                                onWindowActiveChanged: if (!windowActive) {
                                    chars.send();
                                    translate.send();
                                }
                                onTextChanged: {
                                    root.selected = 0;
                                    if (text !== "")
                                        root.switching = false;
                                    if (root.mode === "all" && !providers.step) {
                                        const m = providers.off.includes(text[0]) ? null : root.prefixes[text[0]];
                                        const word = /^(\S+) $/.exec(text);
                                        // A provider file's prefix: a word and a space, or a symbol alone.
                                        const file = m ? null : providers.files.find(p => p.prefix && (/^\w/.test(p.prefix) ? word?.[1] === p.prefix : text.startsWith(p.prefix)));
                                        if (file) {
                                            text = text.slice(file.prefix.length).replace(/^\s+/, "");
                                            root.setMode("prov:" + file.file);
                                            askTimer.restart();
                                            return;
                                        }
                                        if (m) {
                                            text = text.slice(1).replace(/^\s+/, "");
                                            root.setMode(m);
                                            return;
                                        }
                                        if (word && root.words[word[1]] && !providers.off.includes(word[1])) {
                                            text = "";
                                            root.setMode(root.words[word[1]]);
                                            return;
                                        }
                                    }
                                    if (root.mode === "voice" && text !== "")
                                        root.setMode("all");
                                    // An expression gets an answer; plain words go to the matcher.
                                    const q = text.trim();
                                    if (root.mode === "calc" || (root.mode === "all" && /^[\d(.\-][\d\s.,+\-*/^()%a-zA-Z]*[\d)a-zA-Z]$/.test(q) && /[+\-*/^%]|\sin\s|\sto\s/.test(q)) || (root.mode === "all" && root.amount.test(q)))
                                        calcTimer.restart();
                                    if (root.mode.startsWith("prov:") || (root.mode === "all" && q !== ""))
                                        askTimer.restart();
                                    if (root.mode === "contacts")
                                        contactsTimer.restart();
                                    if (root.mode === "all" && q.split(/\s+/).length >= 3)
                                        Pocod.call("words.query", { text: q });
                                }

                                Keys.onReleased: event => {
                                    if (root.switching && event.key === Qt.Key_Alt)
                                        root.run(root.current, false);
                                    if (root.mode === "chars")
                                        chars.release(event);
                                }
                                Keys.onPressed: event => {
                                    if (root.mode === "chars" && event.key !== Qt.Key_Escape && chars.key(event)) {
                                        event.accepted = true;
                                        return;
                                    }
                                    if (root.mode === "activity" && activity.key(event)) {
                                        event.accepted = true;
                                        return;
                                    }
                                    if (root.mode === "services" && services.key(event, input.text)) {
                                        event.accepted = true;
                                        return;
                                    }
                                    if (root.mode === "define" && event.key !== Qt.Key_Escape && define.key(event)) {
                                        event.accepted = true;
                                        return;
                                    }
                                    if (root.mode === "translate" && event.key !== Qt.Key_Escape && translate.key(event)) {
                                        event.accepted = true;
                                        return;
                                    }
                                    const ctrl = event.modifiers & Qt.ControlModifier;
                                    const shift = event.modifiers & Qt.ShiftModifier;
                                    if (event.key === Qt.Key_Escape) {
                                        root.back();
                                    } else if (event.key === Qt.Key_Down) {
                                        root.selected = Math.min(root.rows.length - 1, root.selected + 1);
                                    } else if (event.key === Qt.Key_Up) {
                                        root.selected = Math.max(0, root.selected - 1);
                                    } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                                        root.run(root.current, ctrl);
                                    } else if (event.key === Qt.Key_Backtab || (event.key === Qt.Key_Tab && shift)) {
                                        if (providers.step) {
                                            providers.step = null;
                                            input.text = "";
                                        }
                                    } else if (event.key === Qt.Key_Tab) {
                                        if (root.current?.argument)
                                            providers.enterStep(root.current.argument);
                                    } else if (event.key === Qt.Key_Backspace && input.text === "" && (providers.step || root.mode !== "all")) {
                                        root.back();
                                    } else if (event.key === Qt.Key_C && ctrl && root.current?.copy && input.selectedText === "") {
                                        root.current.copy();
                                        root.open = false;
                                    } else if (event.key === Qt.Key_Delete && root.current?.release) {
                                        root.current.release();
                                    } else if (event.key === Qt.Key_Delete && root.mode === "notif" && root.current) {
                                        Pocod.call(shift ? "notif.clear" : "notif.remove", { n: root.current.id });
                                    } else if (event.key === Qt.Key_Menu || (event.key === Qt.Key_F10 && shift)) {
                                        const item = list.itemAtIndex(root.selected);
                                        const p = item ? item.mapToItem(null, 52, item.height) : Qt.point(card.x + 60, card.y + 120);
                                        root.rowMenu(root.selected, p.x, p.y);
                                    } else if (ctrl && event.key >= Qt.Key_1 && event.key <= Qt.Key_9) {
                                        root.run(root.rows[event.key - Qt.Key_1], false);
                                    } else {
                                        return;
                                    }
                                    event.accepted = true;
                                }
                                Ibeam {}
                            }

                            Label {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: input.text === ""
                                text: root.mode === "voice" ? "Voice is off" : root.mode === "chars" ? "Search characters…" : root.mode === "activity" ? "Filter apps and processes" : root.mode === "services" ? "Scripts, services and login apps" : root.mode === "define" ? "A word" : root.mode === "translate" ? "Text to translate" : providers.step ? (providers.step.choices.length > 0 ? "Value…" : "#RRGGBB") : "Search or run…"
                                font.pixelSize: Theme.tok.fontInput
                                color: Theme.tok.fgFaint
                            }
                        }
                    }

                    // Where `;` types.
                    Label {
                        id: into

                        anchors.right: parent.right
                        anchors.rightMargin: 14
                        anchors.verticalCenter: parent.verticalCenter
                        visible: root.mode === "chars" && text !== ""
                        text: root.target !== "" ? "into " + root.target : ""
                        font.pixelSize: Theme.fs(12)
                        color: Theme.tok.fgFaint
                    }

                    // Activity's order or the services' filter: Tab cycles it.
                    Row {
                        visible: root.mode === "activity" || root.mode === "services"
                        anchors.right: parent.right
                        anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 10

                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: sortRow.implicitWidth + 6
                            height: 30
                            radius: 10
                            color: Theme.tok.bgField

                            Row {
                                id: sortRow

                                x: 3
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 2

                                Repeater {
                                    model: root.mode === "services" ? services.filters : activity.sorts

                                    Rectangle {
                                        required property string modelData
                                        required property int index
                                        readonly property bool on: (root.mode === "services" ? services.filter : activity.sort) === index

                                        width: sortLabel.implicitWidth + 20
                                        height: 24
                                        radius: 7
                                        color: on ? Theme.tok.segSel : "transparent"

                                        Label {
                                            id: sortLabel

                                            anchors.centerIn: parent
                                            text: parent.modelData
                                            font.pixelSize: Theme.fs(12)
                                            font.weight: parent.on ? Font.Bold : Font.Medium
                                            color: parent.on ? Theme.tok.fg : Theme.tok.fgMuted
                                        }
                                        Hit {
                                            anchors.fill: parent
                                            onClicked: {
                                                if (root.mode === "services")
                                                    services.filter = parent.index;
                                                else
                                                    activity.sort = parent.index;
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        Key {
                            anchors.verticalCenter: parent.verticalCenter
                            keys: "tab"
                        }
                    }

                    // Hold mod+v to speak.
                    Rectangle {
                        id: mic

                        visible: !root.ownView
                        anchors.right: parent.right
                        anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        width: micRow.implicitWidth + 14
                        height: 28
                        radius: 10
                        color: Theme.tok.bgField

                        Row {
                            id: micRow

                            x: 8
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 8

                            Icon {
                                anchors.verticalCenter: parent.verticalCenter
                                icon: "mic"
                                size: 16
                                color: Theme.tok.fgMuted
                            }
                            Key {
                                anchors.verticalCenter: parent.verticalCenter
                                keys: "mod+v"
                            }
                        }
                    }
                }
            }

            // Multi-step: the mode is a breadcrumb and this says which step.
            Item {
                visible: providers.step !== null
                width: parent.width
                height: visible ? 26 : 0

                Rectangle {
                    width: parent.width
                    height: 1
                    color: Theme.tok.line
                }
                Row {
                    x: 14
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 8

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 6
                        height: 6
                        radius: 3
                        color: Theme.tok.accent
                    }
                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 18
                        height: 6
                        radius: 3
                        color: Theme.tok.accent
                    }
                    Label {
                        text: "Step 2 of 2"
                        font.pixelSize: Theme.fs(12)
                        color: Theme.tok.fgMuted
                    }
                }
            }

            // What went wrong, or what isn't built yet, then the way out.
            Item {
                visible: root.message !== null
                width: parent.width
                height: visible ? messageBox.height + 10 : 0

                Rectangle {
                    id: messageBox

                    x: 10
                    width: parent.width - 20
                    height: 32
                    radius: root.glass ? 10 : 12
                    color: root.message?.urgent ? Qt.alpha(Theme.tok.urgent, root.glass ? .12 : .1) : root.tint

                    Row {
                        x: 12
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 8

                        Icon {
                            anchors.verticalCenter: parent.verticalCenter
                            icon: root.message?.icon ?? "alert"
                            size: 16
                            color: root.message?.urgent ? Theme.tok.urgent : Theme.tok.accent
                        }
                        Label {
                            anchors.verticalCenter: parent.verticalCenter
                            text: root.message?.text ?? ""
                            font.pixelSize: Theme.fs(12)
                        }
                    }
                }
            }

            Characters {
                id: chars

                visible: root.mode === "chars"
                width: parent.width
                query: root.mode === "chars" ? input.text : ""
                target: root.target
                onClose: root.open = false
            }
            Activity {
                id: activity

                visible: root.mode === "activity"
                active: root.open && root.mode === "activity"
                width: parent.width
                query: root.mode === "activity" ? input.text : ""
            }
            Services {
                id: services

                visible: root.mode === "services"
                active: root.open && root.mode === "services"
                width: parent.width
                query: root.mode === "services" ? input.text : ""
            }
            Define {
                id: define

                visible: root.mode === "define"
                active: root.open && root.mode === "define"
                width: parent.width
                query: root.mode === "define" ? input.text : ""
                onSay: message => root.message = message
                onClose: root.open = false
                onTranslate: text => {
                    root.setMode("translate");
                    input.text = text;
                }
            }
            Translation {
                id: translate

                visible: root.mode === "translate"
                active: root.open && root.mode === "translate"
                width: parent.width
                query: root.mode === "translate" ? input.text : ""
                target: root.target
                onSay: message => root.message = message
                onClose: root.open = false
            }
            Rectangle {
                visible: !root.ownView
                width: parent.width
                height: 1
                color: Theme.tok.line
            }

            Item {
                visible: !root.ownView
                width: parent.width
                height: root.shownRows * root.rowStep + 16

                ListView {
                    id: list

                    x: 10
                    y: 6
                    width: parent.width - root.sideWidth - 20
                    height: parent.height - 16
                    clip: true
                    spacing: 2
                    model: root.rows.length
                    currentIndex: root.selected
                    highlightFollowsCurrentItem: false
                    boundsBehavior: Flickable.StopAtBounds
                    Fling { view: list }
                    onCurrentIndexChanged: positionViewAtIndex(currentIndex, ListView.Contain)

                    delegate: Rectangle {
                        id: row

                        required property int index
                        readonly property var r: root.rows[index] ?? ({})
                        readonly property bool isSelected: index === root.selected
                        readonly property var m: r.m ?? { at: -1 }

                        width: ListView.view.width
                        height: Theme.row(46)
                        radius: Theme.tok.radiusRow
                        color: isSelected ? root.selBg : hoverArea.containsMouse ? root.hover : "transparent"
                        border.width: isSelected ? 1 : 0
                        border.color: root.selRing

                        Rectangle {
                            id: tile

                            x: 10
                            anchors.verticalCenter: parent.verticalCenter
                            width: 30
                            height: 30
                            radius: 9
                            color: row.isSelected ? Theme.tok.tileSelBg : Theme.tok.tileBg

                            Icon {
                                anchors.centerIn: parent
                                visible: !row.r.app
                                icon: row.r.icon ?? "grid"
                                size: 16
                                color: row.isSelected ? Theme.tok.accent : Theme.tok.fgMuted
                            }
                            AppIcon {
                                anchors.centerIn: parent
                                visible: !!row.r.app
                                source: row.r.app ?? ""
                                fallback: "cube"
                                size: 16
                                color: row.isSelected ? Theme.tok.accent : Theme.tok.fgMuted
                            }
                        }

                        Column {
                            x: 52
                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.width - 62 - keyHint.width
                            spacing: 1

                            // The matched part in bold, in the accent.
                            Label {
                                width: parent.width
                                textFormat: Text.StyledText
                                text: {
                                    const t = row.r.title ?? "";
                                    const esc = s => s.replace(/&/g, "&amp;").replace(/</g, "&lt;");
                                    if (row.m.at < 0)
                                        return esc(t);
                                    const hit = row.isSelected ? (root.glass ? Theme.tok.accent : Theme.tok.fg) : Theme.tok.accent;
                                    return esc(t.slice(0, row.m.at)) + "<b><font color=\"" + hit + "\">" + esc(t.substr(row.m.at, row.m.len)) + "</font></b>" + esc(t.slice(row.m.at + row.m.len));
                                }
                            }
                            Label {
                                width: parent.width
                                visible: text !== ""
                                text: row.r.note ?? ""
                                font.pixelSize: Theme.fs(12)
                                color: Theme.tok.fgFaint
                            }
                        }

                        Key {
                            id: keyHint

                            anchors.right: parent.right
                            anchors.rightMargin: 10
                            anchors.verticalCenter: parent.verticalCenter
                            visible: keys !== ""
                            keys: row.isSelected ? "↵" : (row.r.keyHint ?? "")
                        }

                        MouseArea {
                            cursorShape: Qt.PointingHandCursor
                            id: hoverArea

                            anchors.fill: parent
                            hoverEnabled: true
                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                            onClicked: mouse => {
                                if (mouse.button === Qt.RightButton) {
                                    const p = mapToItem(null, mouse.x, mouse.y);
                                    root.rowMenu(row.index, p.x, p.y);
                                    return;
                                }
                                root.selected = row.index;
                                root.run(row.r, false);
                            }
                        }
                    }
                }

                Label {
                    x: 20
                    y: 14
                    visible: root.rows.length === 0 && root.message === null && input.text !== ""
                    text: "No matches for “" + input.text + "”"
                    font.pixelSize: Theme.fs(13)
                    color: Theme.tok.fgMuted
                }

                Rectangle {
                    visible: root.sideWidth > 0
                    x: parent.width - root.sideWidth
                    width: 1
                    height: parent.height
                    color: Theme.tok.line
                }

                // Details and every action of the focused row.
                Column {
                    x: parent.width - root.sideWidth + 16
                    y: 14
                    width: root.sideWidth - 32
                    spacing: 10
                    visible: root.sideWidth > 0 && root.current !== null

                    Row {
                        width: parent.width
                        spacing: 12

                        Rectangle {
                            width: 42
                            height: 42
                            radius: 12
                            color: Theme.tok.tileSelBg

                            Icon {
                                anchors.centerIn: parent
                                visible: !root.current?.app
                                icon: root.current?.icon ?? "grid"
                                size: 22
                                color: root.glass ? Theme.tok.accent : Theme.tok.fg
                            }
                            AppIcon {
                                anchors.centerIn: parent
                                visible: !!root.current?.app
                                source: root.current?.app ?? ""
                                fallback: "cube"
                                size: 22
                                color: root.glass ? Theme.tok.accent : Theme.tok.fg
                            }
                        }
                        Column {
                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.width - 54 - (toggle.visible ? toggle.width + 12 : 0)

                            Label {
                                width: parent.width
                                text: root.current?.title ?? ""
                                font.pixelSize: Theme.fs(15)
                                font.weight: root.glass ? Font.Bold : Font.Medium
                            }
                            Label {
                                width: parent.width
                                visible: text !== ""
                                text: root.current?.note ?? ""
                                font.pixelSize: Theme.fs(12)
                                color: Theme.tok.fgFaint
                            }
                        }
                        Rectangle {
                            id: toggle

                            anchors.verticalCenter: parent.verticalCenter
                            visible: root.current?.toggle !== undefined
                            width: 34
                            height: 20
                            radius: 10
                            color: root.current?.toggle ? Theme.tok.accent : Theme.tok.lineStrong

                            Rectangle {
                                x: root.current?.toggle ? parent.width - width - 2 : 2
                                y: 2
                                width: 16
                                height: 16
                                radius: 8
                                color: "#FFFFFF"
                            }
                        }
                    }

                    Rectangle {
                        visible: (root.current?.image ?? "") !== ""
                        width: parent.width
                        height: 176
                        radius: 12
                        color: Theme.tok.bgField

                        Image {
                            anchors.fill: parent
                            anchors.margins: 8
                            source: root.current?.image ?? ""
                            fillMode: Image.PreserveAspectFit
                            asynchronous: true
                            sourceSize.width: 600
                        }
                    }

                    Rectangle {
                        visible: (root.current?.body ?? "") !== ""
                        width: parent.width
                        height: Math.min(body.implicitHeight + 16, 200)
                        radius: 12
                        color: Theme.tok.bgField
                        clip: true

                        Label {
                            id: body

                            x: 10
                            y: 8
                            width: parent.width - 20
                            text: root.current?.body ?? ""
                            textFormat: root.current?.kind === "notif" ? Text.StyledText : Text.PlainText
                            wrapMode: Text.Wrap
                            elide: Text.ElideNone
                            font.pixelSize: Theme.fs(12)
                            lineHeight: 18
                            lineHeightMode: Text.FixedHeight
                            color: Theme.tok.fgMuted
                        }
                    }

                    Column {
                        width: parent.width
                        topPadding: 4
                        spacing: 8

                        Repeater {
                            model: root.current?.actions ?? []

                            Item {
                                required property var modelData

                                width: parent.width
                                height: 18

                                Label {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: modelData.label
                                    font.pixelSize: Theme.fs(12)
                                    color: Theme.tok.fgMuted
                                }
                                Key {
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    keys: modelData.key
                                }
                            }
                        }
                    }
                }
            }

            Rectangle {
                visible: !root.ownView
                width: parent.width
                height: 1
                color: Theme.tok.line
            }

            // What each key does right now.
            Item {
                visible: !root.ownView
                width: parent.width
                height: 30

                Label {
                    id: footLabel

                    x: 14
                    anchors.verticalCenter: parent.verticalCenter
                    text: input.text === "" && root.mode === "all" && !providers.step ? "" : root.rows.length + (root.rows.length === 1 ? " match" : " matches")
                    font.pixelSize: Theme.fs(12)
                    color: Theme.tok.fgFaint
                }
                DevMark {
                    anchors.left: footLabel.right
                    anchors.leftMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                }

                Row {
                    anchors.right: parent.right
                    anchors.rightMargin: 14
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 16

                    Repeater {
                        model: {
                            if (input.text === "" && root.mode === "all" && !providers.step)
                                return [[">", "cmd"], ["/", "find"], [".", "apps"], ["@", "agent"]];
                            const keys = [];
                            if (root.current?.argument)
                                keys.push(["tab", "argument"]);
                            if (root.current?.second)
                                keys.push(["ctrl+↵", root.current.second.label.toLowerCase()]);
                            if (root.mode === "notif")
                                keys.push(["del", "dismiss"]);
                            if (input.text === "" && (root.mode !== "all" || providers.step))
                                keys.push(["⌫", providers.step ? "back" : "leave mode"]);
                            return keys;
                        }

                        Row {
                            required property var modelData

                            spacing: 6

                            Key {
                                keys: modelData[0]
                            }
                            Label {
                                anchors.verticalCenter: parent.verticalCenter
                                text: modelData[1]
                                font.pixelSize: Theme.fs(12)
                                color: Theme.tok.fgFaint
                            }
                        }
                    }
                }
            }
        }
    }
}
