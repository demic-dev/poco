import QtQuick
import qs
import qs.kit

// The palette's `> services` (board HServices): scripts, background services and login apps,
// problems first, and the selected one's last runs and output. ↵ runs a script now or
// restarts a service, space pauses or resumes, l shows more of the log, e opens the script,
// ctrl+k lists every action, Tab changes the filter. Space, l and e type into the filter
// once it holds text.
Item {
    id: root

    property string query
    property bool active
    property int filter: 0
    property int selected: 0
    property var detail: ({ runs: [], log: [] })
    property bool longLog: false
    property string wantUnit
    property string problem
    // The unit an action waits on and what its row says meanwhile, as "Pausing…".
    property var acting: ({ unit: "", text: "" })

    readonly property var filters: ["All", "Scripts", "Services", "At login"]
    readonly property var kinds: ["", "script", "service", "login"]
    readonly property bool glass: Theme.skin === "glass"
    readonly property color warm: Theme.dark ? "#E8A867" : "#B25E12"
    readonly property var items: {
        const q = query.trim().toLowerCase();
        return (Pocod.services.items ?? []).filter(i => (kinds[filter] === "" || i.kind === kinds[filter]) && (q === "" || i.name.toLowerCase().includes(q) || (i.unit ?? "").toLowerCase().includes(q)));
    }
    // Headings and items, problems first.
    readonly property var rows: {
        const out = [];
        const bad = items.filter(i => i.state === "fail" || i.state === "restart");
        const group = (l, list, note) => {
            if (list.length === 0)
                return;
            out.push({ head: l, note: note ?? "" });
            for (const i of list)
                out.push({ item: i });
        };
        group("NEEDS ATTENTION", bad, String(bad.length));
        const fine = items.filter(i => !bad.includes(i));
        group("SCRIPTS", fine.filter(i => i.kind === "script"));
        group("SERVICES", fine.filter(i => i.kind === "service"));
        group("AT LOGIN", fine.filter(i => i.kind === "login"));
        return out;
    }
    readonly property var picks: rows.filter(r => r.item)
    readonly property var current: picks[selected]?.item ?? null
    // The last runs that failed in a row.
    readonly property int failedRuns: {
        let n = 0;
        for (let i = detail.runs.length - 1; i >= 0 && !detail.runs[i]; i--)
            n++;
        return n;
    }

    function reset(unit) {
        selected = 0;
        longLog = false;
        problem = "";
        acting = { unit: "", text: "" };
        wantUnit = unit ?? "";
        Pocod.call("services.list", {}, () => root.pickWanted());
        pickWanted();
    }

    function pickWanted() {
        if (wantUnit === "")
            return;
        const i = picks.findIndex(r => r.item.unit === wantUnit);
        if (i >= 0) {
            selected = i;
            wantUnit = "";
            longLog = true;
        }
    }

    function load() {
        const unit = current?.unit ?? "";
        if (unit === "") {
            detail = { runs: [], log: [] };
            return;
        }
        Pocod.call("services.detail", { unit: unit, lines: longLog ? 40 : 8 }, reply => {
            if (root.current?.unit === unit && !reply.error)
                root.detail = reply;
        });
    }

    function act(op, extra, text) {
        const i = current;
        if (!i || acting.unit !== "")
            return;
        acting = { unit: i.unit || i.file, text: text };
        Pocod.call(op, Object.assign({ unit: i.unit, kind: i.kind, enabled: i.enabled, file: i.file }, extra ?? {}), reply => {
            root.acting = { unit: "", text: "" };
            root.problem = reply.error ?? "";
            root.load();
        });
    }

    function edit() {
        if (current?.file)
            Pocod.call("services.edit", { file: current.file });
    }

    function actions() {
        const i = current;
        if (!i)
            return [];
        return [
            { icon: "play", label: i.kind === "script" ? "Run now" : i.kind === "login" ? "Start it now" : "Restart", key: "↵", enabled: i.unit !== "", run: () => root.act("services.run", null, i.kind === "service" ? "Restarting…" : "Starting…") },
            { icon: i.enabled ? "pause" : "play", label: i.enabled ? "Pause" : "Resume", key: "space", run: () => root.act(i.kind === "login" ? "services.enable" : "services.pause", { on: !i.enabled }, i.enabled ? "Pausing…" : "Resuming…") },
            { icon: "note", label: longLog ? "Less of the log" : "Full log", key: "l", run: () => {
                    root.longLog = !root.longLog;
                    root.load();
                } },
            { icon: "pencil", label: i.kind === "script" ? "Edit script" : "Open its file", key: "e", enabled: !!i.file, run: () => root.edit() }
        ];
    }

    // The palette's keys while services show; false for the ones it leaves to the palette.
    function key(event, text) {
        const k = event.key, shift = event.modifiers & Qt.ShiftModifier, ctrl = event.modifiers & Qt.ControlModifier;
        const empty = text === "";
        if (k === Qt.Key_Escape && longLog) {
            longLog = false;
            load();
        } else if (k === Qt.Key_Tab && !shift) {
            filter = (filter + 1) % filters.length;
            selected = 0;
        } else if (k === Qt.Key_Backtab || (k === Qt.Key_Tab && shift)) {
            filter = (filter + filters.length - 1) % filters.length;
            selected = 0;
        } else if (k === Qt.Key_Down) {
            selected = Math.min(picks.length - 1, selected + 1);
        } else if (k === Qt.Key_Up) {
            selected = Math.max(0, selected - 1);
        } else if (k === Qt.Key_Return || k === Qt.Key_Enter) {
            actions()[0]?.run();
        } else if (k === Qt.Key_Space && empty) {
            actions()[1]?.run();
        } else if (k === Qt.Key_L && empty && !ctrl) {
            actions()[2]?.run();
        } else if (k === Qt.Key_E && empty && !ctrl) {
            actions()[3]?.run();
        } else if (ctrl && k === Qt.Key_K) {
            const p = list.mapToItem(null, 40, 60);
            Menus.open({ entries: actions(), x: p.x, y: p.y, from: "palette" });
        } else {
            return false;
        }
        list.positionViewAtIndex(rows.indexOf(picks[selected]), ListView.Contain);
        return true;
    }

    onCurrentChanged: load()
    implicitHeight: column.implicitHeight

    Connections {
        target: Pocod

        function onServicesChanged() {
            root.pickWanted();
        }
    }

    Column {
        id: column

        width: parent.width

        Rectangle {
            width: parent.width
            height: 1
            color: Theme.tok.line
        }

        Item {
            visible: root.problem !== "" || (Pocod.services.problems ?? []).length > 0
            width: parent.width
            height: visible ? 40 : 0

            Rectangle {
                x: 10
                y: 6
                width: parent.width - 20
                height: 30
                radius: root.glass ? 10 : 12
                color: Qt.alpha(Theme.tok.urgent, root.glass ? .12 : .1)

                Row {
                    x: 12
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 8

                    Icon {
                        anchors.verticalCenter: parent.verticalCenter
                        icon: "alert"
                        size: 15
                        color: Theme.tok.urgent
                    }
                    Label {
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.problem !== "" ? root.problem : (Pocod.services.problems ?? [])[0] ?? ""
                        font.pixelSize: Theme.fs(12)
                    }
                }
            }
        }

        Item {
            width: parent.width
            height: 440

            ListView {
                id: list

                x: 8
                y: 4
                width: parent.width - 330 - 16
                height: parent.height - 12
                clip: true
                spacing: 1
                model: root.rows.length
                boundsBehavior: Flickable.StopAtBounds
                Fling { view: list }

                delegate: Item {
                    id: row

                    required property int index
                    readonly property var r: root.rows[index] ?? {}
                    readonly property var i: r.item ?? {}
                    readonly property bool isSelected: !r.head && root.current === r.item
                    readonly property color tone: i.state === "fail" ? Theme.tok.urgent : i.state === "restart" ? root.warm : i.state === "ok" ? Theme.tok.ok : Theme.tok.fgFaint

                    width: ListView.view.width
                    height: r.head ? 30 : 46

                    Item {
                        visible: !!row.r.head
                        anchors.fill: parent

                        Label {
                            x: 10
                            anchors.bottom: parent.bottom
                            anchors.bottomMargin: 4
                            text: row.r.head ?? ""
                            font.pixelSize: Theme.fs(11)
                            font.weight: Font.Bold
                            font.letterSpacing: 0.42
                            color: Theme.tok.fgFaint
                        }
                        Label {
                            anchors.right: parent.right
                            anchors.rightMargin: 10
                            anchors.bottom: parent.bottom
                            anchors.bottomMargin: 4
                            text: row.r.note ?? ""
                            font.pixelSize: Theme.fs(11)
                            font.weight: Font.DemiBold
                            color: Theme.tok.fgFaint
                        }
                    }

                    Rectangle {
                        visible: !row.r.head
                        anchors.fill: parent
                        radius: 12
                        color: row.isSelected ? Theme.tok.selFill : "transparent"
                        border.width: row.isSelected ? 1.5 : 0
                        border.color: Theme.tok.selRing

                        Rectangle {
                            x: 10
                            anchors.verticalCenter: parent.verticalCenter
                            width: 8
                            height: 8
                            radius: 4
                            color: row.tone
                            border.width: row.i.state === "fail" || row.i.state === "restart" ? 3 : 0
                            border.color: Qt.alpha(row.tone, .25)
                        }
                        Icon {
                            x: 28
                            anchors.verticalCenter: parent.verticalCenter
                            icon: row.i.kind === "script" ? "terminal" : row.i.kind === "login" ? "logout" : "server"
                            size: 15
                            color: Theme.tok.fgMuted
                        }
                        Column {
                            x: 53
                            anchors.verticalCenter: parent.verticalCenter
                            width: when.x - x - 10

                            Label {
                                width: parent.width
                                text: row.i.name ?? ""
                                font.pixelSize: Theme.fs(13)
                                font.weight: Font.DemiBold
                            }
                            Label {
                                width: parent.width
                                text: row.i.kind === "script" ? row.i.exec ?? "" : row.i.kind === "login" ? "opens when you log in" : row.i.unit ?? ""
                                font.pixelSize: Theme.fs(11)
                                color: Theme.tok.fgFaint
                            }
                        }
                        Rectangle {
                            id: when

                            readonly property color c: row.i.state === "fail" || row.i.state === "restart" ? root.warm : Theme.tok.fgMuted

                            anchors.right: statusRow.left
                            anchors.rightMargin: 10
                            anchors.verticalCenter: parent.verticalCenter
                            width: whenRow.implicitWidth + 16
                            height: 22
                            radius: 11
                            color: Theme.tok.bgField

                            Row {
                                id: whenRow

                                anchors.centerIn: parent
                                spacing: 5

                                Icon {
                                    anchors.verticalCenter: parent.verticalCenter
                                    icon: row.i.trigger ?? "timer"
                                    size: 11
                                    color: when.c
                                }
                                Label {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: row.i.when ?? ""
                                    font.pixelSize: Theme.fs(11)
                                    font.weight: Font.DemiBold
                                    color: when.c
                                }
                            }
                        }
                        // The state in words; colour only backs up the word.
                        Row {
                            id: statusRow

                            anchors.right: parent.right
                            anchors.rightMargin: 10
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 5

                            Icon {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: !statusLabel.waits && ["fail", "restart", "ok"].includes(row.i.state)
                                icon: row.i.state === "fail" ? "alert" : row.i.state === "restart" ? "restart" : (row.i.status ?? "").startsWith("running") ? "play" : "check"
                                size: 12
                                color: row.tone
                            }
                            Label {
                                id: statusLabel

                                readonly property bool waits: root.acting.unit !== "" && root.acting.unit === (row.i.unit || row.i.file)

                                anchors.verticalCenter: parent.verticalCenter
                                width: Math.min(implicitWidth, 120)
                                text: waits ? root.acting.text : row.i.state === "fail" && root.current === row.i && root.failedRuns >= 2 ? "failed twice" : row.i.status ?? ""
                                font.pixelSize: Theme.fs(11)
                                font.weight: row.i.state === "fail" || row.i.state === "restart" ? Font.Bold : Font.Medium
                                color: waits ? Theme.tok.accent : row.i.state === "fail" || row.i.state === "restart" ? root.warm : row.i.state === "idle" ? Theme.tok.fgFaint : Theme.tok.fgMuted

                                Pulse on opacity {
                                    waiting: statusLabel.waits
                                }
                            }
                        }
                        Hit {
                            anchors.fill: parent
                            onClicked: root.selected = root.picks.findIndex(p => p.item === row.i)
                        }
                    }
                }
            }

            Label {
                visible: root.rows.length === 0
                x: 20
                y: 16
                width: list.width - 24
                wrapMode: Text.Wrap
                text: (Pocod.services.items ?? []).length === 0 ? "Nothing runs in the background yet. Scripts you put in ~/.config/poco/scripts, user services and login apps show here." : "No matches for “" + root.query + "”"
                font.pixelSize: Theme.fs(13)
                color: Theme.tok.fgMuted
            }

            Rectangle {
                x: parent.width - 330
                width: 1
                height: parent.height
                color: Theme.tok.line
            }

            // Why the selected one failed: its last runs and output, and the fixes one key away.
            Item {
                id: detailPane

                visible: root.current !== null
                x: parent.width - 330
                width: 330
                height: parent.height

                Column {
                    x: 16
                    y: 14
                    width: parent.width - 32
                    spacing: 12

                    Row {
                        width: parent.width
                        spacing: 10

                        Rectangle {
                            width: 34
                            height: 34
                            radius: 10
                            color: root.glass ? Qt.alpha(Theme.tok.accent, Theme.dark ? .26 : .18) : (Theme.dark ? Qt.rgba(1, 1, 1, .10) : Theme.rgba(20, 22, 28, .08))

                            Icon {
                                anchors.centerIn: parent
                                icon: root.current?.kind === "script" ? "terminal" : root.current?.kind === "login" ? "logout" : "server"
                                size: 17
                                color: root.glass ? Theme.tok.accent : Theme.tok.fg
                            }
                        }
                        Column {
                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.width - 44

                            Label {
                                width: parent.width
                                text: root.current?.name ?? ""
                                font.pixelSize: Theme.fs(15)
                                font.weight: Font.Bold
                            }
                            Label {
                                width: parent.width
                                text: [root.current?.exec ?? "", root.current?.when ?? ""].filter(s => s).join("  ")
                                font.pixelSize: Theme.fs(12)
                                color: Theme.tok.fgFaint
                            }
                        }
                    }

                    Rectangle {
                        visible: root.current?.state === "fail" || root.current?.state === "restart"
                        width: parent.width
                        height: 34
                        radius: 10
                        color: Qt.alpha(root.warm, Theme.dark ? .12 : .1)

                        Row {
                            x: 10
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 8

                            Icon {
                                anchors.verticalCenter: parent.verticalCenter
                                icon: "alert"
                                size: 14
                                color: root.warm
                            }
                            Label {
                                anchors.verticalCenter: parent.verticalCenter
                                text: root.current?.state === "restart" ? `Stuck restarting (${root.current.status.replace("restarting, ", "")})` : root.failedRuns >= 2 ? `Failed the last ${root.failedRuns} runs (exit ${root.current?.exit ?? 1})` : `Failed (exit ${root.current?.exit ?? 1})`
                                font.pixelSize: Theme.fs(12)
                            }
                        }
                    }

                    Column {
                        visible: root.detail.runs.length > 0
                        width: parent.width
                        spacing: 6

                        Label {
                            text: "LAST " + root.detail.runs.length + " RUNS"
                            font.pixelSize: Theme.fs(11)
                            font.weight: Font.Bold
                            color: Theme.tok.fgFaint
                        }
                        Row {
                            width: parent.width
                            spacing: 4

                            Repeater {
                                model: root.detail.runs

                                Rectangle {
                                    required property bool modelData

                                    width: (parent.width - 4 * (root.detail.runs.length - 1)) / root.detail.runs.length
                                    height: 18
                                    radius: 4
                                    color: modelData ? Theme.tok.ok : Theme.tok.urgent
                                }
                            }
                        }
                        Item {
                            width: parent.width
                            height: 14

                            Label {
                                text: "oldest"
                                font.pixelSize: Theme.fs(11)
                                color: Theme.tok.fgFaint
                            }
                            Label {
                                anchors.right: parent.right
                                text: "latest"
                                font.pixelSize: Theme.fs(11)
                                color: Theme.tok.fgFaint
                            }
                        }
                    }

                    Column {
                        id: logColumn

                        visible: root.detail.log.length > 0
                        width: parent.width
                        spacing: 4

                        Label {
                            text: root.longLog ? "LOG SINCE THE LAST START" : "OUTPUT OF THE LAST RUN"
                            font.pixelSize: Theme.fs(11)
                            font.weight: Font.Bold
                            color: Theme.tok.fgFaint
                        }
                        Rectangle {
                            width: parent.width
                            // The full log takes the room the pane has left and scrolls; it never
                            // pushes the actions out of the palette.
                            height: Math.min(logText.implicitHeight + 20, root.longLog ? detailPane.height - 14 - logColumn.y - 18 - 4 - 12 - actionsGrid.height - 14 : 130)
                            radius: 10
                            color: Theme.dark ? Qt.rgba(0, 0, 0, .2) : Theme.rgba(20, 22, 28, .03)
                            clip: true

                            Flickable {
                                id: logFlick

                                anchors.fill: parent
                                anchors.margins: 10
                                contentHeight: logText.implicitHeight
                                contentY: Math.max(0, contentHeight - height)
                                boundsBehavior: Flickable.StopAtBounds
                                Fling { view: logFlick }

                                Text {
                                    id: logText

                                    width: parent.width
                                    wrapMode: Text.Wrap
                                    textFormat: Text.StyledText
                                    text: root.detail.log.map(l => {
                                        const esc = s => s.replace(/&/g, "&amp;").replace(/</g, "&lt;");
                                        const line = (root.longLog ? Qt.formatTime(new Date(l.t * 1000), "hh:mm:ss") + "  " : "") + esc(l.m);
                                        return l.warn ? `<font color="${root.warm}">${line}</font>` : line;
                                    }).join("<br>")
                                    font.family: Theme.tok.fontMono
                                    font.pixelSize: Theme.fs(11)
                                    lineHeight: 17
                                    lineHeightMode: Text.FixedHeight
                                    color: Theme.tok.fgMuted
                                }
                            }
                        }
                    }

                    Grid {
                        id: actionsGrid

                        width: parent.width
                        columns: 2
                        spacing: 6

                        Repeater {
                            model: root.actions()

                            Rectangle {
                                required property var modelData
                                required property int index

                                width: (parent.width - 6) / 2
                                height: 32
                                radius: 16
                                color: index === 0 ? Theme.tok.goBg : Theme.tok.bgField
                                opacity: modelData.enabled === false ? 0.5 : 1

                                Row {
                                    anchors.centerIn: parent
                                    spacing: 6

                                    Icon {
                                        anchors.verticalCenter: parent.verticalCenter
                                        icon: modelData.icon
                                        size: 12
                                        color: index === 0 ? Theme.tok.onAccent : Theme.tok.fg
                                    }
                                    Label {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: modelData.label
                                        font.pixelSize: Theme.fs(12)
                                        font.weight: Font.DemiBold
                                        color: index === 0 ? Theme.tok.onAccent : Theme.tok.fg
                                    }
                                }
                                Hit {
                                    anchors.fill: parent
                                    enabled: modelData.enabled !== false
                                    onClicked: modelData.run()
                                }
                            }
                        }
                    }
                }
            }
        }

        Rectangle {
            width: parent.width
            height: 1
            color: Theme.tok.line
        }

        Row {
            x: 16
            height: 40
            spacing: 16

            Repeater {
                model: [["↵", "run restart"], ["space", "pause"], ["l", "log"], ["e", "edit"], ["ctrl+k", "more"], ["esc", "close"]]

                Row {
                    required property var modelData

                    anchors.verticalCenter: parent.verticalCenter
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
