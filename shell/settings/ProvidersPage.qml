import QtQuick
import QtQuick.Layouts
import qs
import qs.kit

// Settings › Providers (board HProviders): every source the palette can ask, built in or a
// file in ~/.config/poco/providers, grouped by what it does; the selected one on the right.
// Add starts from a type or imports a file; drafts are reviewed and turned on here.
Item {
    id: root

    // "add" opens the Add panel; the Settings header's Add button sets it.
    property string view: "detail"
    property string selected: ""
    property string filter: ""
    readonly property bool glass: Theme.skin === "glass"
    readonly property color tint: glass ? Qt.alpha(Theme.tok.accent, Theme.dark ? .2 : .12) : (Theme.dark ? Qt.rgba(1, 1, 1, .07) : Theme.rgba(20, 22, 28, .05))
    readonly property color input: Theme.dark ? Qt.rgba(0, 0, 0, glass ? .18 : .14) : Qt.rgba(1, 1, 1, glass ? .7 : .75)
    readonly property color warn: Theme.dark ? (glass ? "#F2C27B" : "#E3C38E") : (glass ? "#9A5B00" : "#8A5A12")
    readonly property var off: Pocod.config.palette?.off ?? []
    // The list has the keyboard, so the row ↑↓ select takes it.
    property bool listKeys: false

    readonly property int readyDictionaries: Pocod.dictionaries.filter(d => d.state === "ready").length
    readonly property string translateUrl: Pocod.config.translate?.url ?? ""

    // The built-in providers, by the prefix that turns them off in palette.off.
    readonly property var builtins: [
        { id: "/", group: "SEARCH", icon: "window", name: "Windows", src: "built in, niri", prefix: "/" },
        { id: ".", group: "SEARCH", icon: "grid", name: "Apps", src: "built in, installed apps", prefix: "." },
        { id: "cb", group: "SEARCH", icon: "clipboard", name: "Clipboard", src: "built in, in memory", prefix: "cb" },
        { id: "!", group: "SEARCH", icon: "bell", name: "Notifications", src: "built in, history", prefix: "!" },
        { id: ";", group: "SEARCH", icon: "keyboard", name: "Characters", src: "built in, Unicode and Compose", prefix: ";" },
        { id: "pw", group: "SEARCH", icon: "key", name: "Passwords", src: "Bitwarden isn't built yet", prefix: "pw", none: true },
        { id: ">", group: "ACTIONS", icon: "terminal", name: "Commands", src: "built in", prefix: ">" },
        { id: "words", group: "ACTIONS", icon: "wand", name: "Plain words", src: "isn't built yet", prefix: "", none: true },
        { id: "=", group: "ANSWERS", icon: "calc", name: "Calculate", src: "built in, qalc", prefix: "=" },
        { id: "?", group: "ANSWERS", icon: "book", name: "Define", src: `built in, WordNet and ${readyDictionaries} ${readyDictionaries === 1 ? "dictionary" : "dictionaries"}`, prefix: "?" },
        { id: "tr", group: "ANSWERS", icon: "translate", name: "Translate", src: translateUrl !== "" ? "LibreTranslate " + translateUrl.replace(/^[a-z]+:\/\//, "").replace(/\/.*$/, "") : "needs a LibreTranslate server", prefix: "tr" },
        { id: "~", group: "CHAT", icon: "note", name: "Chats", src: "isn't built yet", prefix: "~", none: true },
        { id: "@", group: "CHAT", icon: "sparkle", name: "Agents", src: "isn't built yet", prefix: "@", none: true }
    ]
    readonly property var groupOf: ({ list: "SEARCH", actions: "ACTIONS", answer: "ANSWERS" })
    readonly property var kindText: ({ list: "renders a list", actions: "lists actions", answer: "gives one answer" })

    readonly property var rows: {
        const files = Pocod.providers.map(p => ({ id: p.file, group: p.draft ? "DRAFTS" : groupOf[p.type] ?? "SEARCH", icon: p.icon || "grid", name: p.name, src: p.draft ? "draft, " + ago(p.modified) : srcText(p), prefix: p.prefix ?? "", file: p }));
        const all = builtins.concat(files);
        const f = filter.toLowerCase();
        return all.filter(r => f === "" || [r.name, r.prefix, r.src].join(" ").toLowerCase().includes(f));
    }
    readonly property var groups: ["SEARCH", "ACTIONS", "ANSWERS", "CHAT", "DRAFTS"].map(g => ({ label: g, rows: rows.filter(r => r.group === g) })).filter(g => g.rows.length > 0)
    readonly property var current: rows.find(r => r.id === selected) ?? rows.find(r => r.file && !r.file.draft) ?? rows[0] ?? null
    readonly property var file: current?.file ?? null

    function ago(t) {
        const s = Math.max(0, Math.round(Date.now() / 1000 - t));
        return s < 60 ? `${s} s ago` : s < 3600 ? `${Math.round(s / 60)} min ago` : s < 86400 ? `${Math.round(s / 3600)} h ago` : Qt.formatDate(new Date(t * 1000), "d MMM");
    }
    function srcText(p) {
        if (p.problems.length > 0)
            return "the file has a problem";
        if (p.status === "bad" && p.errors.length > 0)
            return "stopped answering " + p.errors[p.errors.length - 1].at.slice(0, 5);
        if (p.type === "actions")
            return "actions";
        return p.source.value;
    }
    function dot(status) {
        return ({ ok: Theme.tok.ok, slow: root.warn, bad: Theme.tok.urgent })[status] ?? Theme.tok.lineStrong;
    }
    function setKey(key, value) {
        Pocod.call("providers.set", { file: root.file.file, key: key, value: value });
    }
    function toggleBuiltin(id) {
        const next = off.includes(id) ? off.filter(x => x !== id) : off.concat([id]);
        Pocod.call("config.set", { key: "palette.off", value: next });
    }
    function edit(f) {
        Pocod.call("launch", { argv: ["xdg-open", Pocod.providersDir + "/" + f] });
    }

    implicitHeight: Math.max(list.implicitHeight, detail.implicitHeight)

    // The list.
    Column {
        id: list

        width: 340
        spacing: 6

        Rectangle {
            width: parent.width
            height: 34
            radius: 10
            color: Theme.tok.bgField

            Icon {
                x: 10
                anchors.verticalCenter: parent.verticalCenter
                icon: "filter"
                size: 15
                color: Theme.tok.fgFaint
            }
            TextInput {
                id: filterField

                x: 33
                width: parent.width - 43
                anchors.verticalCenter: parent.verticalCenter
                font.family: Theme.tok.fontUi
                font.pixelSize: Theme.fs(13)
                color: Theme.tok.fg
                clip: true
                activeFocusOnTab: true
                Keys.onEscapePressed: text = ""
                onTextChanged: root.filter = text

                Label {
                    visible: filterField.text === ""
                    text: "Filter"
                    font.pixelSize: Theme.fs(13)
                    color: Theme.tok.fgFaint
                }
                Ibeam {}
            }
        }

        Repeater {
            model: root.groups

            Column {
                id: grp

                required property var modelData

                width: list.width
                spacing: 4

                Label {
                    leftPadding: 4
                    topPadding: 6
                    text: grp.modelData.label
                    font.pixelSize: Theme.fs(11)
                    font.weight: Font.Bold
                    font.letterSpacing: .44
                    color: Theme.tok.fgFaint
                }
                Rectangle {
                    width: parent.width
                    height: rowCol.implicitHeight
                    radius: 12
                    color: Theme.tok.bgField
                    clip: true

                    Column {
                        id: rowCol

                        width: parent.width

                        Repeater {
                            model: grp.modelData.rows

                            Rectangle {
                                id: row

                                required property var modelData
                                required property int index
                                readonly property bool on: root.current?.id === modelData.id && root.view !== "add" && root.view !== "type"
                                readonly property bool enabled_: modelData.file ? modelData.file.enabled : !modelData.none && !root.off.includes(modelData.id)

                                width: parent.width
                                height: 44
                                color: on ? Theme.tok.selectBg : "transparent"
                                border.width: on ? 1 : 0
                                border.color: Qt.alpha(Theme.tok.accent, root.glass ? .55 : .5)
                                radius: on ? 12 : 0
                                activeFocusOnTab: on
                                // ↑↓ moved the selection here while the list had the keyboard.
                                onOnChanged: if (on && root.listKeys)
                                    forceActiveFocus()
                                onActiveFocusChanged: root.listKeys = activeFocus
                                Keys.onPressed: e => {
                                    if (e.key === Qt.Key_Down || e.key === Qt.Key_Up) {
                                        const all = root.groups.flatMap(g => g.rows);
                                        const next = all[all.findIndex(x => x.id === row.modelData.id) + (e.key === Qt.Key_Down ? 1 : -1)];
                                        if (next) {
                                            root.selected = next.id;
                                            root.view = "detail";
                                        }
                                    } else if ((e.key === Qt.Key_Space || e.key === Qt.Key_Return || e.key === Qt.Key_Enter) && rowSwitch.visible) {
                                        rowSwitch.toggled();
                                    } else {
                                        return;
                                    }
                                    e.accepted = true;
                                }

                                Hit {
                                    anchors.fill: parent
                                    onClicked: {
                                        row.forceActiveFocus();
                                        root.selected = row.modelData.id;
                                        root.view = "detail";
                                    }
                                }
                                Rectangle {
                                    visible: row.index < grp.modelData.rows.length - 1
                                    anchors.bottom: parent.bottom
                                    width: parent.width
                                    height: 1
                                    color: Theme.tok.line
                                }
                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 10
                                    anchors.rightMargin: 10
                                    spacing: 10

                                    Icon {
                                        icon: row.modelData.icon
                                        size: 16
                                        color: row.on ? (root.glass ? Theme.tok.accent : Theme.tok.fg) : Theme.tok.fgMuted
                                    }
                                    Column {
                                        Layout.fillWidth: true

                                        Label {
                                            width: parent.width
                                            text: row.modelData.name
                                            font.pixelSize: Theme.fs(13)
                                            font.weight: Font.DemiBold
                                            color: row.enabled_ ? Theme.tok.fg : Theme.tok.fgFaint
                                        }
                                        Label {
                                            width: parent.width
                                            text: row.modelData.src
                                            font.pixelSize: Theme.fs(11)
                                            color: Theme.tok.fgFaint
                                        }
                                    }
                                    Key {
                                        visible: row.modelData.prefix !== ""
                                        keys: row.modelData.prefix
                                    }
                                    Rectangle {
                                        visible: row.modelData.file?.draft ?? false
                                        implicitWidth: reviewLabel.implicitWidth + 18
                                        implicitHeight: 20
                                        radius: 8
                                        color: root.tint

                                        Label {
                                            id: reviewLabel

                                            anchors.centerIn: parent
                                            text: "Review"
                                            font.pixelSize: Theme.fs(11)
                                            font.weight: Font.Bold
                                            color: Theme.tok.accent
                                        }
                                    }
                                    Rectangle {
                                        visible: !(row.modelData.file?.draft ?? false)
                                        implicitWidth: 7
                                        implicitHeight: 7
                                        radius: 4
                                        color: row.modelData.file ? root.dot(row.modelData.file.status) : row.enabled_ ? Theme.tok.ok : Theme.tok.lineStrong
                                    }
                                    Switch {
                                        id: rowSwitch

                                        visible: !(row.modelData.file?.draft ?? false) && !row.modelData.none
                                        on: row.enabled_
                                        onToggled: row.modelData.file ? Pocod.call("providers.set", { file: row.modelData.id, key: "enabled", value: !row.enabled_ }) : root.toggleBuiltin(row.modelData.id)
                                    }
                                }
                                FocusRing {
                                    inside: true
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // The right side: one provider, a draft to review, or adding one.
    Loader {
        id: detail

        x: list.width + 24
        width: root.width - x
        sourceComponent: root.view === "add" ? addPanel : root.view === "type" ? typeForm : root.file?.draft ? review : root.file ? fileDetail : builtinDetail
    }

    Component {
        id: builtinDetail

        Column {
            spacing: 14

            Header {
                icon: root.current?.icon ?? "grid"
                name: root.current?.name ?? ""
                sub: root.current?.none ? "isn't built yet" : "built in"
                switchable: !(root.current?.none ?? true)
                on: !root.off.includes(root.current?.id)
                onToggled: root.toggleBuiltin(root.current.id)
            }
            Status {
                width: parent.width
                tone: root.current?.none ? "" : root.off.includes(root.current?.id) ? "" : "ok"
                text: root.current?.none ? `${root.current.name} isn't built yet: its prefix answers why in the palette.` : root.off.includes(root.current?.id) ? "Off: the palette leaves it out, and its prefix types as text." : root.current?.id === "tr" && root.translateUrl === "" ? "Built into poco. It needs a LibreTranslate server: add its address below." : "Built into poco. Turning it off hides it from the palette."
            }
            Group {
                label: "Trigger"
                visible: (root.current?.prefix ?? "") !== ""
                rows: [
                    { l: "Prefix", key: root.current?.prefix ?? "" }
                ]
            }
            Group {
                label: "Source"
                visible: root.current?.id === "tr"
                rows: [
                    { l: "Server", field: root.translateUrl, mono: true, wide: true, set: v => Pocod.call("config.set", { key: "translate.url", value: v.trim() }) }
                ]
            }
        }
    }

    Component {
        id: fileDetail

        Column {
            id: fd

            readonly property var p: root.file
            property bool logs: p.status === "bad"
            property bool confirm: false

            spacing: 14

            Header {
                icon: fd.p.icon || "grid"
                name: fd.p.name
                sub: fd.p.file + "  ·  " + (root.kindText[fd.p.type] ?? "")
                switchable: true
                on: fd.p.enabled
                onToggled: root.setKey("enabled", !fd.p.enabled)
            }
            Status {
                width: parent.width
                tone: fd.p.problems.length > 0 || fd.p.status === "bad" ? "bad" : fd.p.status === "slow" ? "slow" : fd.p.status === "ok" ? "ok" : ""
                text: {
                    const p = fd.p;
                    if (p.problems.length > 0)
                        return "The file has a problem, so the palette leaves it out: " + p.problems.join("; ");
                    if (!p.enabled)
                        return "Off: the file stays, the palette leaves it out.";
                    if (p.status === "bad")
                        return `Stopped answering: ${p.errors.length === 1 ? "1 failure" : p.errors.length + " failures"} since ${p.errors[0]?.at ?? ""}`;
                    if (p.last > 0)
                        return `Answered ${root.ago(p.last)}, usually in ${p.ms} ms.`;
                    return "Not asked yet. It answers the first time you type its prefix.";
                }
                link: fd.p.errors.length > 0 ? "Logs" : ""
                onLinked: fd.logs = !fd.logs
            }
            Column {
                visible: fd.logs && fd.p.errors.length > 0
                width: parent.width
                spacing: 6

                Label {
                    text: "Last errors"
                    font.pixelSize: Theme.fs(12)
                    font.weight: Font.Bold
                    color: Theme.tok.fgFaint
                }
                Rectangle {
                    width: parent.width
                    height: logText.implicitHeight + 20
                    radius: 10
                    color: Theme.dark ? Qt.rgba(0, 0, 0, .22) : Theme.rgba(20, 24, 40, .035)

                    Text {
                        id: logText

                        x: 12
                        y: 10
                        width: parent.width - 24
                        text: fd.p.errors.map(e => e.at + "  " + e.x).join("\n")
                        wrapMode: Text.Wrap
                        font.family: Theme.tok.fontMono
                        font.pixelSize: Theme.fs(11)
                        color: Theme.tok.fgMuted
                    }
                }
                Row {
                    spacing: 8

                    TextButton {
                        text: "Retry"
                        small: true
                        onClicked: Pocod.call("providers.query", { file: fd.p.file, query: "" })
                    }
                    TextButton {
                        text: "Edit as file"
                        small: true
                        onClicked: root.edit(fd.p.file)
                    }
                }
            }
            Group {
                label: "Trigger"
                rows: [
                    { l: "Prefix", field: fd.p.prefix ?? "", mono: true, minw: 64, set: v => root.setKey("prefix", v) },
                    { l: "In mixed results", seg: [["Top", "top"], ["Normal", "normal"], ["Prefix only", "prefix"]], v: fd.p.mixed, set: v => root.setKey("mixed", v) },
                    { l: "Plain words can use it", sw: fd.p.words !== false, set: v => root.setKey("words", v) }
                ]
            }
            Group {
                label: "Source"
                visible: fd.p.type !== "actions"
                rows: [
                    { l: ({ run: "Command", url: "Endpoint", file: "File" })[fd.p.source.kind] ?? "Source", field: fd.p.source.value, mono: true, wide: true, set: v => root.setKey("source." + fd.p.source.kind, v) },
                    { l: "Show at most", field: String(fd.p.max ?? 8), minw: 44, set: v => root.setKey("max", parseInt(v) || 8) }
                ]
            }
            Group {
                label: "While it’s broken"
                rows: [
                    { l: "In results", seg: [["Hide", "hide"], ["Last answer", "last"], ["Error", "error"]], v: fd.p.broken ?? "last", set: v => root.setKey("broken", v) },
                    { l: "Notify once", sw: fd.p.notify !== false, set: v => root.setKey("notify", v) }
                ]
            }
            Group {
                label: "May use"
                readonly property var perm: fd.p.permissions ?? {}
                rows: [
                    { l: "Network", chip: (perm.network ?? "none") === "none" ? "none" : perm.network, yes: (perm.network ?? "none") !== "none" },
                    { l: "Files", chip: [].concat(perm.read ?? [], (perm.write ?? []).map(w => w + " (writes)")).join(", ") || "none", yes: (perm.read ?? []).length + (perm.write ?? []).length > 0 },
                    { l: "Run commands", chip: (perm.run ?? []).length > 0 ? perm.run.join(", ") : "sh and coreutils only", yes: (perm.run ?? []).length > 0 }
                ]
            }
            RowLayout {
                width: parent.width
                spacing: 8

                TextButton {
                    icon: "code"
                    text: "Edit as file"
                    small: true
                    onClicked: root.edit(fd.p.file)
                }
                TextButton {
                    text: "Duplicate"
                    small: true
                    onClicked: Pocod.call("providers.duplicate", { file: fd.p.file }, reply => {
                        if (reply.file)
                            root.selected = reply.file;
                    })
                }
                Item {
                    Layout.fillWidth: true
                }
                TextButton {
                    text: fd.confirm ? `Remove ${fd.p.file}` : "Remove…"
                    small: true
                    flat: !fd.confirm
                    danger: true
                    onClicked: {
                        if (fd.confirm)
                            Pocod.call("providers.remove", { file: fd.p.file });
                        fd.confirm = !fd.confirm;
                    }
                }
            }
        }
    }

    // A draft: what it may touch first, the file, the checks, a try with an example.
    Component {
        id: review

        Column {
            id: rv

            readonly property var p: root.file
            property var tried: null
            property string example: ""

            spacing: 14

            function tryIt() {
                Pocod.call("providers.try", { path: Pocod.providersDir + "/" + rv.p.file, query: rv.example }, reply => rv.tried = reply);
            }

            Header {
                icon: "book"
                name: "Review draft: " + rv.p.name
                sub: "Written " + root.ago(rv.p.modified) + ", not loaded yet"
            }
            RowLayout {
                width: parent.width
                spacing: 16

                Rectangle {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignTop
                    implicitHeight: Math.min(360, code.implicitHeight + 24)
                    radius: 12
                    color: Theme.dark ? Qt.rgba(0, 0, 0, .22) : Theme.rgba(20, 24, 40, .035)
                    clip: true

                    Text {
                        id: code

                        x: 14
                        y: 12
                        width: parent.width - 28
                        text: rv.p.text.split("\n").map((l, i) => String(i + 1).padStart(2, " ") + "  " + l).join("\n")
                        font.family: Theme.tok.fontMono
                        font.pixelSize: Theme.fs(11)
                        lineHeight: 1.35
                        color: Theme.tok.fg
                    }
                }
                Column {
                    Layout.preferredWidth: 240
                    Layout.alignment: Qt.AlignTop
                    spacing: 6

                    Label {
                        text: "Asks for"
                        font.pixelSize: Theme.fs(12)
                        font.weight: Font.Bold
                        color: Theme.tok.fgFaint
                    }
                    Repeater {
                        model: {
                            const perm = rv.p.permissions ?? {};
                            return [["Read", (perm.read ?? []).join(", ") || "nothing"], ["Write", (perm.write ?? []).join(", ") || "nothing"], ["Run", (perm.run ?? []).join(", ") || "sh and coreutils"], ["Network", perm.network ?? "none"]];
                        }

                        Column {
                            required property var modelData

                            width: 240

                            Label {
                                text: parent.modelData[0]
                                font.pixelSize: Theme.fs(12)
                                font.weight: Font.DemiBold
                            }
                            Label {
                                width: parent.width
                                text: parent.modelData[1]
                                font.family: Theme.tok.fontMono
                                font.pixelSize: Theme.fs(11)
                                color: Theme.tok.fgMuted
                                wrapMode: Text.Wrap
                            }
                        }
                    }
                    Label {
                        topPadding: 8
                        text: "Checks"
                        font.pixelSize: Theme.fs(12)
                        font.weight: Font.Bold
                        color: Theme.tok.fgFaint
                    }
                    Repeater {
                        model: {
                            const p = rv.p;
                            const taken = p.prefix && Pocod.providers.some(o => !o.draft && o.prefix === p.prefix) || root.builtins.some(b => b.prefix === p.prefix);
                            const rows = p.problems.length > 0 ? p.problems.map(x => [false, x]) : [[true, "Valid provider file"]];
                            if (p.prefix)
                                rows.push([!taken, taken ? `Prefix ${p.prefix} is taken` : `Prefix ${p.prefix} is free`]);
                            if (rv.tried)
                                rows.push(rv.tried.error ? [false, rv.tried.error] : [true, `Answered in ${rv.tried.ms} ms with ${rv.tried.rows.length} results`]);
                            return rows;
                        }

                        Row {
                            required property var modelData

                            spacing: 6

                            Icon {
                                icon: parent.modelData[0] ? "check" : "alert"
                                size: 13
                                color: parent.modelData[0] ? Theme.tok.ok : Theme.tok.urgent
                            }
                            Label {
                                width: 220
                                text: parent.modelData[1]
                                font.pixelSize: Theme.fs(12)
                                wrapMode: Text.Wrap
                            }
                        }
                    }
                }
            }
            Group {
                label: "Tried with your example"
                rows: [
                    { l: "Example", field: rv.example, set: v => {
                            rv.example = v;
                            rv.tryIt();
                        } }
                ]
            }
            Results {
                width: parent.width
                rows: rv.tried?.rows ?? []
            }
            RowLayout {
                width: parent.width
                spacing: 8

                TextButton {
                    text: "Discard"
                    small: true
                    flat: true
                    danger: true
                    onClicked: Pocod.call("providers.discard", { file: rv.p.file })
                }
                Item {
                    Layout.fillWidth: true
                }
                TextButton {
                    text: "Turn on"
                    small: true
                    go: true
                    enabled_: rv.p.problems.length === 0
                    onClicked: Pocod.call("providers.on", { file: rv.p.file }, reply => {
                        if (reply.file)
                            root.selected = reply.file;
                    })
                }
            }
        }
    }

    // Add a provider: describe it (needs the agent), start from a type, or import a file.
    Component {
        id: addPanel

        Column {
            id: add

            property string importPath: ""
            property string importError: ""

            spacing: 14

            Header {
                icon: "plus"
                name: "Add a provider"
                sub: "~/.config/poco/providers"
            }
            Rectangle {
                width: parent.width
                height: ways.implicitHeight
                radius: 12
                color: Theme.tok.bgField

                Column {
                    id: ways

                    width: parent.width

                    Way {
                        icon: "sparkle"
                        title: "Describe it"
                        sub: "Written by your harness, reviewed by you. Agents aren’t built yet."
                        dim: true
                    }
                    Way {
                        icon: "grid"
                        title: "Start from a type"
                        chips: [["List", "list"], ["Answer", "answer"], ["Actions", "actions"], ["Form", ""], ["Chat", ""]]
                        onPicked: kind => {
                            root.newType = kind;
                            root.view = "type";
                        }
                    }
                    Way {
                        icon: "upload"
                        title: "Import"
                        sub: add.importError || "A .toml file"
                        last: true
                        field: true
                        onSubmitted: path => Pocod.call("providers.import", { path: path }, reply => {
                            if (reply.file) {
                                root.selected = reply.file;
                                root.view = "detail";
                            } else {
                                add.importError = reply.error ?? "";
                            }
                        })
                    }
                }
            }
        }
    }

    property string newType: "list"

    // A type is a form over the file: it asks only for its own fields, and the preview runs
    // the real source with a sample query as you type.
    Component {
        id: typeForm

        Column {
            id: tf

            property string name: ""
            property string prefix: ""
            property string from: root.newType === "actions" ? "run" : "url"
            property string source: ""
            property string title: root.newType === "answer" ? "{text}" : "{title}"
            property string note: ""
            property string enter: root.newType === "answer" ? "copy {text}" : "open {url}"
            property string example: ""
            property var tried: null
            readonly property bool taken: prefix !== "" && (Pocod.providers.some(p => p.prefix === prefix) || root.builtins.some(b => b.prefix === prefix))
            readonly property string text: {
                const q = s => JSON.stringify(s);
                const lines = [`name = ${q(name || "Untitled")}`, `prefix = ${q(prefix)}`, `type = ${q(root.newType)}`, ""];
                if (root.newType === "actions") {
                    lines.push("[[action]]", `title = ${q(title === "{title}" ? "" : title)}`, `run = ${q(source)}`);
                } else {
                    lines.push("[source]", `${from} = ${q(source)}`, "", "[render]", `title = ${q(title)}`, `note = ${q(note)}`, "", "[actions]", `enter = ${q(enter)}`);
                    if (from === "url")
                        lines.push("", "[permissions]", `network = ${q(source.replace(/^\w+:\/\//, "").split("/")[0] || "none")}`);
                    if (from === "file")
                        lines.push("", "[permissions]", `read = [${q(source.replace(/\/[^/]*$/, ""))}]`);
                }
                return lines.join("\n") + "\n";
            }

            function tryIt() {
                tryTimer.restart();
            }

            spacing: 14

            Timer {
                id: tryTimer

                interval: 300
                onTriggered: Pocod.call("providers.try", { text: tf.text, query: tf.example }, reply => tf.tried = reply)
            }

            Header {
                icon: "chevron"
                name: ({ list: "New list provider", answer: "New answer provider", actions: "New actions provider" })[root.newType]
                sub: (tf.name ? tf.name.toLowerCase().replace(/[^a-z0-9]+/g, "-") : "untitled") + ".toml"
            }
            Group {
                label: "About"
                rows: [
                    { l: "Name", field: tf.name, set: v => tf.name = v },
                    { l: "Prefix", field: tf.prefix, mono: true, minw: 56, ok: tf.prefix === "" ? "" : tf.taken ? "taken" : "free", bad: tf.taken, set: v => tf.prefix = v }
                ]
            }
            Group {
                label: root.newType === "actions" ? "First action" : "Source"
                rows: root.newType === "actions" ? [
                    { l: "Title", field: "", set: v => tf.title = v },
                    { l: "Command", field: tf.source, mono: true, wide: true, set: v => tf.source = v }
                ] : [
                    { l: "From", seg: [["Command", "run"], ["URL", "url"], ["File", "file"]], v: tf.from, set: v => {
                            tf.from = v;
                            tf.tryIt();
                        } },
                    { l: ({ run: "Command", url: "URL", file: "File" })[tf.from], field: tf.source, mono: true, wide: true, set: v => {
                            tf.source = v;
                            tf.tryIt();
                        } }
                ]
            }
            Group {
                label: "Each result"
                visible: root.newType !== "actions"
                rows: [
                    { l: "Title", field: tf.title, mono: true, set: v => {
                            tf.title = v;
                            tf.tryIt();
                        } },
                    { l: "Note", field: tf.note, mono: true, set: v => {
                            tf.note = v;
                            tf.tryIt();
                        } },
                    { l: "On ↵", field: tf.enter, mono: true, set: v => tf.enter = v }
                ]
            }
            Group {
                label: "Preview"
                rows: [
                    { l: "Sample query", field: tf.example, set: v => {
                            tf.example = v;
                            tf.tryIt();
                        }, ok: tf.tried ? (tf.tried.error ? "" : `${tf.tried.rows.length} results, ${tf.tried.ms} ms`) : "" }
                ]
            }
            Label {
                visible: !!tf.tried?.error
                width: parent.width
                text: tf.tried?.error ?? ""
                wrapMode: Text.Wrap
                font.pixelSize: Theme.fs(12)
                color: Theme.tok.urgent
            }
            Results {
                width: parent.width
                rows: tf.tried?.rows ?? []
            }
            RowLayout {
                width: parent.width
                spacing: 8

                TextButton {
                    text: "Back"
                    small: true
                    flat: true
                    onClicked: root.view = "add"
                }
                Item {
                    Layout.fillWidth: true
                }
                TextButton {
                    text: "Add"
                    small: true
                    go: true
                    enabled_: tf.name !== "" && tf.source !== "" && !tf.taken
                    onClicked: Pocod.call("providers.add", { text: tf.text }, reply => {
                        if (reply.file) {
                            root.selected = reply.file;
                            root.view = "detail";
                        }
                    })
                }
            }
        }
    }

    component Switch: Rectangle {
        id: sw

        property bool on
        signal toggled

        implicitWidth: 34
        implicitHeight: 20
        radius: 10
        color: on ? Theme.tok.accent : Theme.tok.lineStrong
        Keys.onPressed: e => {
            if (e.key === Qt.Key_Space || e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
                sw.toggled();
                e.accepted = true;
            }
        }

        Hit {
            anchors.fill: parent
            onClicked: sw.toggled()
        }
        Rectangle {
            x: sw.on ? 16 : 2
            y: 2
            width: 16
            height: 16
            radius: 8
            color: "#FFFFFF"
        }
        FocusRing {}
    }

    component Header: RowLayout {
        id: hd

        property string icon
        property string name
        property string sub
        property bool switchable: false
        property bool on
        signal toggled

        width: parent?.width ?? 0
        spacing: 12

        Rectangle {
            implicitWidth: 40
            implicitHeight: 40
            radius: 12
            color: Theme.tok.tileSelBg

            Icon {
                anchors.centerIn: parent
                icon: hd.icon
                size: 18
                color: root.glass ? Theme.tok.accent : Theme.tok.fg
            }
        }
        Column {
            Layout.fillWidth: true

            Label {
                width: parent.width
                text: hd.name
                font.pixelSize: Theme.fs(18)
                font.weight: Font.Bold
            }
            Label {
                width: parent.width
                text: hd.sub
                font.family: hd.sub.endsWith(".toml") || hd.sub.includes(".toml ") ? Theme.tok.fontMono : Theme.tok.fontUi
                font.pixelSize: Theme.fs(12)
                color: Theme.tok.fgFaint
            }
        }
        Switch {
            visible: hd.switchable
            activeFocusOnTab: hd.switchable
            implicitWidth: 38
            implicitHeight: 22
            on: hd.on
            onToggled: hd.toggled()
        }
    }

    component Status: Rectangle {
        id: st

        property string tone
        property string text
        property string link
        signal linked

        readonly property color c: ({ ok: Theme.tok.ok, slow: root.warn, bad: Theme.tok.urgent })[tone] ?? Theme.tok.lineStrong

        implicitHeight: stRow.implicitHeight + 16
        radius: 10
        color: tone === "" ? Theme.tok.bgField : Qt.alpha(c, Theme.dark ? .13 : .1)

        RowLayout {
            id: stRow

            x: 12
            width: parent.width - 24
            anchors.verticalCenter: parent.verticalCenter
            spacing: 8

            Rectangle {
                implicitWidth: 7
                implicitHeight: 7
                radius: 4
                color: st.c
            }
            Label {
                Layout.fillWidth: true
                text: st.text
                wrapMode: Text.Wrap
                elide: Text.ElideNone
                font.pixelSize: Theme.fs(12)
                color: Theme.tok.fgMuted
            }
            Label {
                visible: st.link !== ""
                text: st.link
                font.pixelSize: Theme.fs(12)
                font.weight: Font.DemiBold
                activeFocusOnTab: visible
                Keys.onPressed: e => {
                    if (e.key === Qt.Key_Space || e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
                        st.linked();
                        e.accepted = true;
                    }
                }

                Hit {
                    anchors.fill: parent
                    onClicked: st.linked()
                }
                FocusRing {}
            }
        }
    }

    // A group of rows: a field, a segmented choice, a switch, a chip or a keycap on the right.
    component Group: Column {
        id: g

        property string label
        property var rows: []

        width: parent?.width ?? 0
        spacing: 6

        Label {
            text: g.label
            font.pixelSize: Theme.fs(12)
            font.weight: Font.Bold
            color: Theme.tok.fgFaint
        }
        Rectangle {
            width: parent.width
            height: gCol.implicitHeight
            radius: 12
            color: Theme.tok.bgField

            Column {
                id: gCol

                width: parent.width

                Repeater {
                    model: g.rows

                    Item {
                        id: gr

                        required property var modelData
                        required property int index
                        readonly property var r: modelData

                        readonly property bool acts: !!r.seg || r.sw !== undefined

                        width: gCol.width
                        height: Math.max(46, grLabel.implicitHeight + 12)
                        activeFocusOnTab: acts
                        Keys.onPressed: e => {
                            if (r.sw !== undefined && (e.key === Qt.Key_Space || e.key === Qt.Key_Return || e.key === Qt.Key_Enter)) {
                                r.set(!r.sw);
                            } else if (r.seg && (e.key === Qt.Key_Left || e.key === Qt.Key_Right)) {
                                const i = r.seg.findIndex(o => o[1] === r.v);
                                const next = r.seg[Math.max(0, Math.min(r.seg.length - 1, i + (e.key === Qt.Key_Right ? 1 : -1)))];
                                if (next && next[1] !== r.v)
                                    r.set(next[1]);
                            } else {
                                return;
                            }
                            e.accepted = true;
                        }

                        // Focus, as a Settings row shows it (HSettingsSections).
                        Rectangle {
                            visible: gr.activeFocus
                            anchors.fill: parent
                            radius: 10
                            color: Theme.tok.selectBg
                            border.width: 1
                            border.color: Theme.tok.selRing
                        }
                        Rectangle {
                            visible: gr.index < g.rows.length - 1 && !gr.activeFocus
                            anchors.bottom: parent.bottom
                            width: parent.width
                            height: 1
                            color: Theme.tok.line
                        }
                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 12
                            anchors.rightMargin: 12
                            spacing: 10

                            Label {
                                id: grLabel

                                Layout.fillWidth: true
                                text: gr.r.l
                                font.pixelSize: Theme.fs(13)
                                font.weight: Font.DemiBold
                            }
                            Row {
                                visible: !!gr.r.ok
                                spacing: 4

                                Icon {
                                    anchors.verticalCenter: parent.verticalCenter
                                    icon: gr.r.bad ? "alert" : "check"
                                    size: 12
                                    color: gr.r.bad ? Theme.tok.urgent : Theme.tok.ok
                                }
                                Label {
                                    text: gr.r.ok ?? ""
                                    font.pixelSize: Theme.fs(11)
                                    color: gr.r.bad ? Theme.tok.urgent : Theme.tok.ok
                                }
                            }
                            Rectangle {
                                visible: gr.r.field !== undefined
                                Layout.preferredWidth: gr.r.wide ? Math.min(360, g.width * .6) : Math.max(gr.r.minw ?? 180, Math.min(260, fieldInput.contentWidth + 22))
                                implicitHeight: 30
                                radius: 8
                                color: root.input
                                border.width: 1
                                border.color: fieldInput.activeFocus ? Theme.tok.accent : Theme.tok.line

                                TextInput {
                                    id: fieldInput

                                    x: 10
                                    width: parent.width - 20
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: gr.r.field ?? ""
                                    clip: true
                                    activeFocusOnTab: true
                                    // What it held when it took the keyboard, for Esc.
                                    property string before: ""
                                    onActiveFocusChanged: if (activeFocus)
                                        before = text
                                    Keys.onEscapePressed: {
                                        text = before;
                                        if (root.view === "type")
                                            gr.r.set?.(before);
                                    }
                                    font.family: gr.r.mono ? Theme.tok.fontMono : Theme.tok.fontUi
                                    font.pixelSize: Theme.fs(12)
                                    color: Theme.tok.fg
                                    selectByMouse: true
                                    // A provider's own fields save on ↵ or when you leave; a form's on each key.
                                    onTextEdited: if (root.view === "type")
                                        gr.r.set?.(text)
                                    onEditingFinished: if (root.view !== "type" && text !== (gr.r.field ?? ""))
                                        gr.r.set?.(text)
                                    onAccepted: if (root.view === "detail" && gr.r.l === "Example")
                                        gr.r.set?.(text)
                                    Ibeam {}
                                }
                            }
                            Segmented {
                                visible: !!gr.r.seg
                                options: gr.r.seg ?? []
                                value: gr.r.v
                                onPicked: v => gr.r.set(v)
                            }
                            Switch {
                                visible: gr.r.sw !== undefined
                                on: gr.r.sw ?? false
                                onToggled: gr.r.set(!gr.r.sw)
                            }
                            Rectangle {
                                visible: gr.r.chip !== undefined
                                Layout.maximumWidth: g.width * .6
                                implicitWidth: chipText.implicitWidth + 16
                                implicitHeight: 22
                                radius: 6
                                color: gr.r.yes ? root.tint : Theme.tok.bgField

                                Label {
                                    id: chipText

                                    anchors.centerIn: parent
                                    width: Math.min(implicitWidth, parent.Layout.maximumWidth - 16)
                                    text: gr.r.chip ?? ""
                                    font.pixelSize: Theme.fs(12)
                                    font.weight: Font.DemiBold
                                    color: gr.r.yes ? Theme.tok.accent : Theme.tok.fgMuted
                                }
                            }
                            Key {
                                visible: !!gr.r.key
                                keys: gr.r.key ?? ""
                            }
                        }
                    }
                }
            }
        }
    }

    // Rows as the palette shows them, for previews.
    component Results: Rectangle {
        id: res

        property var rows: []

        visible: rows.length > 0
        implicitHeight: resCol.implicitHeight + 12
        radius: 12
        color: Theme.tok.bgField

        Column {
            id: resCol

            x: 6
            y: 6
            width: parent.width - 12

            Repeater {
                model: res.rows.slice(0, 6)

                Rectangle {
                    required property var modelData
                    required property int index

                    width: resCol.width
                    height: 44
                    radius: 10
                    color: index === 0 ? Theme.tok.selectBg : "transparent"

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        spacing: 10

                        Icon {
                            icon: parent.parent.modelData.icon || "grid"
                            size: 16
                            color: Theme.tok.fgMuted
                        }
                        Column {
                            Layout.fillWidth: true

                            Label {
                                width: parent.width
                                text: parent.parent.parent.modelData.title
                                font.pixelSize: Theme.fs(13)
                                font.weight: Font.DemiBold
                            }
                            Label {
                                width: parent.width
                                visible: text !== ""
                                text: parent.parent.parent.modelData.note
                                font.pixelSize: Theme.fs(11)
                                color: Theme.tok.fgFaint
                            }
                        }
                        Key {
                            visible: parent.parent.index === 0
                            keys: "↵"
                        }
                    }
                }
            }
        }
    }

    component Way: Item {
        id: way

        property string icon
        property string title
        property string sub
        property var chips: []
        property bool dim: false
        property bool last: false
        property bool field: false
        signal picked(string kind)
        signal submitted(string path)

        width: parent?.width ?? 0
        height: Math.max(60, wayCol.implicitHeight + 20)
        opacity: dim ? .5 : 1

        Rectangle {
            visible: !way.last
            anchors.bottom: parent.bottom
            width: parent.width
            height: 1
            color: Theme.tok.line
        }
        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 12
            anchors.rightMargin: 12
            spacing: 12

            Rectangle {
                implicitWidth: 34
                implicitHeight: 34
                radius: 10
                color: Theme.tok.tileBg

                Icon {
                    anchors.centerIn: parent
                    icon: way.icon
                    size: 16
                    color: Theme.tok.fgMuted
                }
            }
            Column {
                id: wayCol

                Layout.fillWidth: true
                spacing: 4

                Label {
                    text: way.title
                    font.pixelSize: Theme.fs(13)
                    font.weight: Font.Bold
                }
                Label {
                    visible: way.sub !== ""
                    width: parent.width
                    text: way.sub
                    wrapMode: Text.Wrap
                    font.pixelSize: Theme.fs(12)
                    color: Theme.tok.fgFaint
                }
                Row {
                    visible: way.chips.length > 0
                    spacing: 6

                    Repeater {
                        model: way.chips

                        Rectangle {
                            required property var modelData

                            width: chipLabel.implicitWidth + 16
                            height: 24
                            radius: 7
                            color: Theme.tok.bgField
                            opacity: modelData[1] === "" ? .45 : 1
                            activeFocusOnTab: modelData[1] !== ""
                            Keys.onPressed: e => {
                                if (e.key === Qt.Key_Space || e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
                                    way.picked(modelData[1]);
                                    e.accepted = true;
                                }
                            }

                            Hit {
                                anchors.fill: parent
                                enabled: parent.modelData[1] !== ""
                                onClicked: way.picked(parent.modelData[1])
                            }
                            Label {
                                id: chipLabel

                                anchors.centerIn: parent
                                text: parent.modelData[0]
                                font.pixelSize: Theme.fs(12)
                                font.weight: Font.DemiBold
                            }
                            FocusRing {}
                        }
                    }
                }
                Rectangle {
                    visible: way.field
                    width: Math.min(parent.width, 360)
                    height: 30
                    radius: 8
                    color: root.input
                    border.width: 1
                    border.color: pathInput.activeFocus ? Theme.tok.accent : Theme.tok.line

                    TextInput {
                        id: pathInput

                        x: 10
                        width: parent.width - 20
                        anchors.verticalCenter: parent.verticalCenter
                        clip: true
                        activeFocusOnTab: true
                        Keys.onEscapePressed: text = ""
                        font.family: Theme.tok.fontMono
                        font.pixelSize: Theme.fs(12)
                        color: Theme.tok.fg
                        onAccepted: way.submitted(text)

                        Label {
                            visible: pathInput.text === ""
                            text: "~/Downloads/bookmarks.toml, then ↵"
                            font.family: Theme.tok.fontMono
                            font.pixelSize: Theme.fs(12)
                            color: Theme.tok.fgFaint
                        }
                        Ibeam {}
                    }
                }
            }
        }
    }
}
