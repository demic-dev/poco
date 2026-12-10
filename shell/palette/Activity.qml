import QtQuick
import Quickshell
import Quickshell.Services.Pipewire
import qs
import qs.kit

// The palette's Activity (board HActivity): the machine in one row of meters, then what runs,
// grouped by app, busiest first. shift+↑↓ jumps 10 rows, PgUp/PgDn 8. ↵ shows why the selected app is busy, → its processes, del
// ends it politely, shift+del forces, ctrl+p pauses and resumes, Tab sorts. `sys`, or a click
// on a meter, shows the whole machine as cards. pocod samples once a second while it shows.
Item {
    id: root

    property string query
    property bool active
    property int sort: 0
    property var snap: ({ machine: null, apps: [] })
    property int selected: 0
    // The app whose processes show under it.
    property string expanded
    property bool details: false
    property bool cards: false
    // An app to select once a sample has it: a strip chip's key, or a window's pid.
    property string wantKey
    property int wantPid: 0
    property string problem

    signal close

    readonly property var sorts: ["CPU", "Memory", "Energy"]
    readonly property bool glass: Theme.skin === "glass"
    readonly property bool sys: cards || query.trim() === "sys"
    readonly property var m: snap.machine
    // pids playing sound: the streams PipeWire links to an output.
    readonly property var playing: {
        const out = new Set();
        for (const g of Pipewire.linkGroups.values) {
            const p = g.source?.properties ?? {};
            if (g.state === PwLinkState.Active && p["media.class"] === "Stream/Output/Audio")
                out.add(Number(p["application.process.id"]));
        }
        return out;
    }
    // The order rows show in, as keys: frozen while the list shows, so rows never slide
    // around under the keys or the eyes; only their values change. Taken again by the first
    // sample after opening and whenever the sort changes (Tab). Apps that start meanwhile go
    // to the bottom.
    property var order: []
    // Each app's children by name, frozen the same way.
    property var kidOrder: ({})
    readonly property var apps: {
        const q = query.trim().toLowerCase();
        const list = (snap.apps ?? []).map(a => Object.assign({}, a, look(a))).filter(a => q === "" || q === "sys" || a.title.toLowerCase().includes(q) || a.cmd.toLowerCase().includes(q) || a.pids.some(p => String(p) === q));
        const at = new Map(order.map((k, i) => [k, i]));
        return list.sort((a, b) => (at.get(a.key) ?? 1e9) - (at.get(b.key) ?? 1e9) || compare(a, b));
    }
    readonly property var rows: {
        const out = [];
        for (const [i, a] of apps.entries()) {
            out.push({ app: a, rank: i + 1 });
            if (a.key === expanded)
                for (const k of kidsOf(a))
                    out.push({ app: a, kid: k });
        }
        return out;
    }
    readonly property var current: rows[selected]?.app ?? null

    // By the value as shown, then memory, then a fixed key, so ties keep their places.
    function compare(a, b) {
        const energy = { High: 2, Medium: 1, Low: 0 };
        const cpu = x => Math.round(x.cpu * 10);
        const mb = x => Math.round(x.mem / 1e6);
        const by = [cpu(b) - cpu(a) || mb(b) - mb(a), mb(b) - mb(a) || cpu(b) - cpu(a), energy[b.energy] - energy[a.energy] || cpu(b) - cpu(a) || mb(b) - mb(a)][sort];
        return by || (a.key < b.key ? -1 : a.key > b.key ? 1 : 0);
    }

    function reorder() {
        order = (snap.apps ?? []).slice().sort(compare).map(a => a.key);
        kidOrder = Object.fromEntries((snap.apps ?? []).map(a => [a.key, a.children.map(k => k.name)]));
    }

    // An app's children in the order they were frozen in; new ones go last.
    function kidsOf(a) {
        const at = new Map((kidOrder[a.key] ?? []).map((k, i) => [k, i]));
        return a.children.slice().sort((x, y) => (at.get(x.name) ?? 1e9) - (at.get(y.name) ?? 1e9));
    }

    // How an app shows: its desktop entry's name and icon, else its command; a job inside a
    // terminal's scope says which terminal.
    function look(a) {
        const own = DesktopEntries.heuristicLookup(a.name);
        const scope = a.app ? DesktopEntries.heuristicLookup(a.app) : null;
        const entry = own ?? scope;
        const inside = !own && scope ? "in " + scope.name : "";
        const subs = [inside, a.count > 1 ? `${a.count} processes` : ""].filter(s => s);
        return { title: own?.name ?? a.cmd, sub: subs.join("  "), icon: entry?.icon ?? "", tag: a.paused ? "paused" : a.pids.some(p => playing.has(p)) ? "playing" : a.awake ? "awake" : "" };
    }

    function pct(v) {
        return v >= 10 ? Math.round(v) + "%" : v.toFixed(1) + "%";
    }
    function bytes(b) {
        return b >= 1e9 ? (b / 1e9).toFixed(1) + " GB" : Math.round(b / 1e6) + " MB";
    }
    function rate(b) {
        return b >= 1e6 ? (b / 1e6).toFixed(b >= 1e7 ? 0 : 1) : (b / 1e6).toFixed(2);
    }
    function ago(s) {
        return s < 60 ? "just now" : s < 3600 ? Math.round(s / 60) + " min ago" : s < 86400 ? Math.round(s / 3600) + " h ago" : Math.round(s / 86400) + " d ago";
    }

    function reset(key, pid) {
        selected = 0;
        expanded = "";
        order = [];
        details = !!(key || pid);
        cards = false;
        problem = "";
        wantKey = key ?? "";
        wantPid = pid ?? 0;
        sample();
    }

    function sample() {
        Pocod.call("activity.list", {}, reply => {
            if (reply.error) {
                root.problem = reply.error;
                return;
            }
            const key = root.current?.key;
            const was = root.selected, count = root.rows.length;
            root.snap = reply;
            if (root.order.length === 0)
                root.reorder();
            // Keep the selection on the same app as the order changes.
            const want = root.wantKey !== "" ? root.rows.findIndex(r => !r.kid && r.app.key === root.wantKey) : root.wantPid > 0 ? root.rows.findIndex(r => !r.kid && r.app.pids.includes(root.wantPid)) : key ? root.rows.findIndex(r => !r.kid && r.app.key === key) : -1;
            if (want >= 0) {
                root.selected = want;
                root.wantKey = "";
                root.wantPid = 0;
            }
            root.selected = Math.min(root.selected, Math.max(0, root.rows.length - 1));
            if (root.selected !== was || root.rows.length !== count)
                list.positionViewAtIndex(root.selected, ListView.Contain);
        });
    }

    function act(op) {
        const a = current;
        if (!a)
            return;
        Pocod.call(op, { key: a.key, pids: a.pids, name: a.title, system: a.system, guarded: a.guarded }, reply => {
            root.problem = reply.error ?? "";
            root.sample();
        });
    }

    // The palette's keys while Activity shows; false for the ones it leaves to the palette.
    function key(event) {
        const k = event.key, shift = event.modifiers & Qt.ShiftModifier, ctrl = event.modifiers & Qt.ControlModifier;
        if (k === Qt.Key_Escape && (details || cards)) {
            details = false;
            cards = false;
        } else if (k === Qt.Key_Tab && !shift) {
            sort = (sort + 1) % sorts.length;
            selected = 0;
        } else if (k === Qt.Key_Backtab || (k === Qt.Key_Tab && shift)) {
            sort = (sort + sorts.length - 1) % sorts.length;
            selected = 0;
        } else if (k === Qt.Key_Down || k === Qt.Key_Up || k === Qt.Key_PageDown || k === Qt.Key_PageUp) {
            // shift+↑↓ jumps 10 rows, PgUp/PgDn a page: the 8 that show.
            const step = k === Qt.Key_PageDown || k === Qt.Key_PageUp ? 8 : shift ? 10 : 1;
            const by = k === Qt.Key_Down || k === Qt.Key_PageDown ? step : -step;
            selected = Math.max(0, Math.min(rows.length - 1, selected + by));
        } else if (k === Qt.Key_Right && current) {
            expanded = expanded === current.key ? "" : current.key;
        } else if (k === Qt.Key_Left && expanded !== "") {
            selected = Math.max(0, rows.findIndex(r => r.app.key === expanded));
            expanded = "";
        } else if (k === Qt.Key_Return || k === Qt.Key_Enter) {
            details = !details;
        } else if (k === Qt.Key_Delete) {
            act(shift ? "activity.force" : "activity.end");
        } else if (ctrl && k === Qt.Key_P) {
            act("activity.pause");
        } else {
            return false;
        }
        list.positionViewAtIndex(selected, ListView.Contain);
        return true;
    }

    // A new order starts at its top: the busiest app by it.
    onSortChanged: {
        reorder();
        selected = 0;
        list.positionViewAtBeginning();
    }
    implicitHeight: column.implicitHeight

    PwObjectTracker {
        objects: Pipewire.linkGroups.values.reduce((nodes, g) => nodes.concat([g, g.source]), [])
    }

    Timer {
        interval: 1000
        repeat: true
        running: root.active
        onTriggered: root.sample()
    }

    Column {
        id: column

        width: parent.width

        Rectangle {
            width: parent.width
            height: 1
            color: Theme.tok.line
        }

        // The machine in one row: the last minute of each.
        Row {
            width: parent.width

            Repeater {
                model: root.m ? [
                    { icon: "cube", l: "CPU", v: root.pct(root.m.cpu), sub: root.m.cores.length + " threads", h: root.m.history.cpu, max: 100 },
                    { icon: "server", l: "MEMORY", v: (root.m.memUsed / 1e9).toFixed(1), sub: "of " + Math.round(root.m.memTotal / 1e9) + " GB", h: root.m.history.mem, max: root.m.memTotal / 1e9 },
                    { icon: "folder", l: "DISK", v: root.m.disk ? Math.round(root.m.disk.used / root.m.disk.size * 100) + "%" : "—", sub: root.m.disk ? "of " + Math.round(root.m.disk.size / 1e9) + " GB used" : "", used: root.m.disk ? root.m.disk.used / root.m.disk.size : 0 },
                    { icon: "wifi", l: "NETWORK", v: root.rate(root.m.down), sub: "MB/s ↓", h: root.m.history.net, max: 0 },
                    { icon: "bolt", l: "POWER", v: root.m.watts !== null && root.m.watts > 0 ? root.m.watts.toFixed(0) + " W" : "—", sub: root.m.temp !== null ? Math.round(root.m.temp) + " °C" : "", h: root.m.history.power, max: 0 }
                ] : []

                Item {
                    required property var modelData
                    required property int index

                    width: column.width / 5
                    height: 70

                    Rectangle {
                        visible: index < 4
                        anchors.right: parent.right
                        width: 1
                        height: parent.height
                        color: Theme.tok.line
                    }
                    Column {
                        x: 14
                        y: 10
                        width: parent.width - 28
                        spacing: 2

                        Row {
                            spacing: 6

                            Icon {
                                anchors.verticalCenter: parent.verticalCenter
                                icon: modelData.icon
                                size: 12
                                color: Theme.tok.fgFaint
                            }
                            Label {
                                text: modelData.l
                                font.pixelSize: Theme.fs(11)
                                font.weight: Font.Bold
                                color: Theme.tok.fgFaint
                            }
                        }
                        Row {
                            spacing: 4

                            Label {
                                text: modelData.v
                                font.pixelSize: Theme.fs(15)
                                font.weight: Font.Bold
                            }
                            Label {
                                anchors.baseline: parent.children[0].baseline
                                text: modelData.sub
                                font.pixelSize: Theme.fs(11)
                                color: Theme.tok.fgFaint
                            }
                        }
                        Spark {
                            visible: modelData.used === undefined
                            width: parent.width
                            height: 18
                            values: modelData.h ?? []
                            max: modelData.max ?? 0
                        }
                        // A share of a whole (the disk) reads better as a filled bar.
                        Item {
                            visible: modelData.used !== undefined
                            width: parent.width
                            height: 18

                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width
                                height: 6
                                radius: 3
                                color: Theme.tok.bgField

                                Rectangle {
                                    width: parent.width * (modelData.used ?? 0)
                                    height: 6
                                    radius: 3
                                    color: (modelData.used ?? 0) >= 0.9 ? (Theme.dark ? "#E8A867" : "#B25E12") : root.glass ? Theme.tok.accent : Qt.alpha(Theme.tok.fg, .6)
                                }
                            }
                        }
                    }
                    Hit {
                        anchors.fill: parent
                        onClicked: root.cards = !root.cards
                    }
                }
            }
        }

        Rectangle {
            width: parent.width
            height: 1
            color: Theme.tok.line
        }

        Item {
            visible: root.problem !== ""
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
                        text: root.problem
                        font.pixelSize: Theme.fs(12)
                    }
                }
            }
        }

        Item {
            width: parent.width
            height: 420

            // What runs, grouped by app.
            Item {
                visible: !root.sys
                width: root.details ? parent.width - 300 : parent.width
                height: parent.height

                Label {
                    x: 8 + 4
                    y: 6
                    width: 24
                    height: 26
                    verticalAlignment: Text.AlignVCenter
                    horizontalAlignment: Text.AlignRight
                    text: "#"
                    font.pixelSize: Theme.fs(11)
                    font.weight: Font.Bold
                    color: Theme.tok.fgFaint
                }
                Row {
                    x: 8 + 80
                    y: 6
                    width: parent.width - 16 - 80 - 12
                    height: 26
                    spacing: 12

                    Label {
                        width: parent.width - 96 - 62 - 56 - 36
                        anchors.verticalCenter: parent.verticalCenter
                        text: "APP"
                        font.pixelSize: Theme.fs(11)
                        font.weight: Font.Bold
                        color: Theme.tok.fgFaint
                    }
                    Repeater {
                        model: [["CPU", 96, Text.AlignLeft], ["MEMORY", 62, Text.AlignRight], ["ENERGY", 56, Text.AlignRight]]

                        Label {
                            required property var modelData

                            anchors.verticalCenter: parent.verticalCenter
                            width: modelData[1]
                            horizontalAlignment: modelData[2]
                            text: modelData[0]
                            font.pixelSize: Theme.fs(11)
                            font.weight: Font.Bold
                            color: Theme.tok.fgFaint
                        }
                    }
                }

                ListView {
                    id: list

                    x: 8
                    y: 34
                    width: parent.width - 16
                    height: parent.height - 40
                    clip: true
                    spacing: 2
                    model: root.rows.length
                    currentIndex: root.selected
                    highlightFollowsCurrentItem: false
                    boundsBehavior: Flickable.StopAtBounds
                    Fling { view: list }

                    delegate: Rectangle {
                        id: row

                        required property int index
                        readonly property var r: root.rows[index] ?? { app: {} }
                        readonly property var a: r.app
                        readonly property bool kid: !!r.kid
                        readonly property bool isSelected: index === root.selected
                        readonly property real cpu: kid ? r.kid.cpu : a.cpu ?? 0

                        width: ListView.view.width
                        height: kid ? 30 : 48
                        radius: 12
                        color: isSelected ? Theme.tok.selFill : "transparent"
                        border.width: isSelected ? 1.5 : 0
                        border.color: Theme.tok.selRing

                        // Where the app stands in this order, so you keep your place as rows move.
                        Label {
                            visible: !row.kid
                            x: 4
                            anchors.verticalCenter: parent.verticalCenter
                            width: 24
                            horizontalAlignment: Text.AlignRight
                            text: row.r.rank ?? ""
                            font.family: Theme.tok.fontMono
                            font.pixelSize: Theme.fs(12)
                            color: Theme.tok.fgFaint
                        }
                        Rectangle {
                            visible: !row.kid
                            x: 40
                            anchors.verticalCenter: parent.verticalCenter
                            width: 28
                            height: 28
                            radius: 8
                            color: root.glass ? Qt.alpha(Theme.tok.accent, Theme.dark ? .26 : .18) : (Theme.dark ? Qt.rgba(1, 1, 1, .10) : Theme.rgba(20, 22, 28, .08))

                            AppIcon {
                                anchors.centerIn: parent
                                source: row.a.icon ?? ""
                                fallback: row.a.system ? "server" : "terminal"
                                size: 15
                                color: root.glass ? Theme.tok.accent : Theme.tok.fg
                            }
                        }

                        Column {
                            x: 80
                            anchors.verticalCenter: parent.verticalCenter
                            width: cpuBox.x - x - 12

                            Row {
                                spacing: 6

                                Label {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: row.kid ? (row.r.kid.count > 1 ? `${row.r.kid.name} ×${row.r.kid.count}` : row.r.kid.name) : row.a.title ?? ""
                                    font.pixelSize: Theme.fs(row.kid ? 12 : 13)
                                    font.weight: row.kid ? Font.Medium : Font.DemiBold
                                    color: row.kid ? Theme.tok.fgMuted : Theme.tok.fg
                                }
                                Rectangle {
                                    visible: !row.kid && (row.a.tag ?? "") !== ""
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: tagRow.implicitWidth + 14
                                    height: 18
                                    radius: 9
                                    color: Theme.tok.bgField

                                    Row {
                                        id: tagRow

                                        anchors.centerIn: parent
                                        spacing: 4

                                        Icon {
                                            visible: row.a.tag === "awake"
                                            anchors.verticalCenter: parent.verticalCenter
                                            icon: "espresso"
                                            size: 11
                                            color: Theme.tok.fgMuted
                                        }
                                        Label {
                                            text: row.a.tag ?? ""
                                            font.pixelSize: Theme.fs(10)
                                            font.weight: Font.Bold
                                            color: Theme.tok.fgMuted
                                        }
                                    }
                                }
                            }
                            Label {
                                visible: !row.kid && text !== ""
                                width: parent.width
                                text: row.a.sub ?? ""
                                font.pixelSize: Theme.fs(12)
                                color: Theme.tok.fgFaint
                            }
                        }

                        // A warm bar only past 15% of the whole machine, so most rows stay quiet.
                        Row {
                            id: cpuBox

                            anchors.right: memLabel.left
                            anchors.rightMargin: 12
                            anchors.verticalCenter: parent.verticalCenter
                            width: 96
                            spacing: 8

                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 96 - 8 - 34
                                height: 4
                                radius: 2
                                color: Theme.tok.bgField

                                Rectangle {
                                    width: parent.width * Math.min(1, row.cpu * 4 / 100)
                                    height: 4
                                    radius: 2
                                    color: row.cpu >= 15 ? (Theme.dark ? "#E8A867" : "#B25E12") : root.glass ? Theme.tok.accent : Qt.alpha(Theme.tok.fg, .6)
                                }
                            }
                            Label {
                                width: 34
                                horizontalAlignment: Text.AlignRight
                                text: root.pct(row.cpu)
                                font.pixelSize: Theme.fs(12)
                                color: Theme.tok.fgMuted
                            }
                        }
                        Label {
                            id: memLabel

                            anchors.right: energyLabel.left
                            anchors.rightMargin: 12
                            anchors.verticalCenter: parent.verticalCenter
                            width: 62
                            horizontalAlignment: Text.AlignRight
                            text: row.kid ? "" : root.bytes(row.a.mem ?? 0)
                            font.pixelSize: Theme.fs(12)
                            color: Theme.tok.fgMuted
                        }
                        Label {
                            id: energyLabel

                            anchors.right: parent.right
                            anchors.rightMargin: 12
                            anchors.verticalCenter: parent.verticalCenter
                            width: 56
                            horizontalAlignment: Text.AlignRight
                            text: row.kid ? "" : row.a.energy ?? ""
                            font.pixelSize: Theme.fs(12)
                            font.weight: row.a.energy === "High" ? Font.Bold : Font.Medium
                            color: row.a.energy === "High" ? (Theme.dark ? "#E8A867" : "#B25E12") : Theme.tok.fgMuted
                        }

                        Hit {
                            anchors.fill: parent
                            onClicked: {
                                if (root.selected === row.index)
                                    root.details = !root.details;
                                root.selected = row.index;
                            }
                        }
                    }
                }
            }

            // Why the selected app is busy.
            Item {
                visible: root.details && !root.sys && root.current !== null
                x: parent.width - 300
                width: 300
                height: parent.height

                Rectangle {
                    width: 1
                    height: parent.height
                    color: Theme.tok.line
                }

                Column {
                    x: 16
                    y: 14
                    width: 268
                    spacing: 12

                    Row {
                        spacing: 10

                        Rectangle {
                            width: 34
                            height: 34
                            radius: 10
                            color: root.glass ? Qt.alpha(Theme.tok.accent, Theme.dark ? .26 : .18) : (Theme.dark ? Qt.rgba(1, 1, 1, .10) : Theme.rgba(20, 22, 28, .08))

                            AppIcon {
                                anchors.centerIn: parent
                                source: root.current?.icon ?? ""
                                fallback: root.current?.system ? "server" : "terminal"
                                size: 17
                                color: root.glass ? Theme.tok.accent : Theme.tok.fg
                            }
                        }
                        Column {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 268 - 44

                            Label {
                                width: parent.width
                                text: root.current?.title ?? ""
                                font.pixelSize: Theme.fs(15)
                                font.weight: Font.Bold
                            }
                            Label {
                                width: parent.width
                                visible: text !== ""
                                text: root.current?.cmd !== root.current?.title ? root.current?.cmd ?? "" : root.current?.sub ?? ""
                                font.pixelSize: Theme.fs(12)
                                color: Theme.tok.fgFaint
                            }
                        }
                    }

                    Column {
                        width: parent.width
                        spacing: 4

                        Item {
                            width: parent.width
                            height: 14

                            Label {
                                text: "CPU over the last 60 s"
                                font.pixelSize: Theme.fs(11)
                                font.weight: Font.Bold
                                color: Theme.tok.fgFaint
                            }
                            Label {
                                anchors.right: parent.right
                                text: root.pct(root.current?.cpu ?? 0) + " of machine"
                                font.pixelSize: Theme.fs(11)
                                font.weight: Font.Bold
                            }
                        }
                        Rectangle {
                            width: parent.width
                            height: 64
                            radius: 8
                            color: Theme.tok.bgField
                            clip: true

                            Repeater {
                                model: 3

                                Rectangle {
                                    required property int index

                                    y: (index + 1) * 16
                                    width: parent.width
                                    height: 1
                                    color: Theme.tok.line
                                }
                            }
                            Spark {
                                anchors.fill: parent
                                values: root.current?.history ?? []
                                max: 100
                                lineWidth: 1.6
                            }
                        }
                    }

                    Grid {
                        columns: 2
                        columnSpacing: 12
                        rowSpacing: 8

                        Repeater {
                            model: root.current ? [
                                ["MEMORY", root.bytes(root.current.mem)],
                                ["THREADS", String(root.current.threads)],
                                ["PROCESSES", String(root.current.count)],
                                ["PID", String(root.current.pids[0] ?? "")],
                                ["STARTED", root.ago(root.current.age)],
                                ["KEEPS AWAKE", root.current.awake ? "Yes" : "No"]
                            ] : []

                            Column {
                                required property var modelData

                                width: 128

                                Label {
                                    text: modelData[0]
                                    font.pixelSize: Theme.fs(11)
                                    font.weight: Font.Bold
                                    color: Theme.tok.fgFaint
                                }
                                Label {
                                    text: modelData[1]
                                    font.pixelSize: Theme.fs(13)
                                }
                            }
                        }
                    }

                    Rectangle {
                        visible: (root.current?.children ?? []).length > 0
                        width: parent.width
                        height: kidsColumn.implicitHeight + 16
                        radius: 10
                        color: Theme.tok.bgField

                        Column {
                            id: kidsColumn

                            x: 10
                            y: 8
                            width: parent.width - 20
                            spacing: 4

                            Label {
                                text: "CHILDREN"
                                font.pixelSize: Theme.fs(11)
                                font.weight: Font.Bold
                                color: Theme.tok.fgFaint
                            }
                            Repeater {
                                model: root.current ? root.kidsOf(root.current).slice(0, 3) : []

                                Item {
                                    required property var modelData

                                    width: parent.width
                                    height: 16

                                    Label {
                                        text: modelData.count > 1 ? `${modelData.name} ×${modelData.count}` : modelData.name
                                        font.family: Theme.tok.fontMono
                                        font.pixelSize: Theme.fs(12)
                                    }
                                    Label {
                                        anchors.right: parent.right
                                        text: root.pct(modelData.cpu)
                                        font.pixelSize: Theme.fs(12)
                                        color: Theme.tok.fgMuted
                                    }
                                }
                            }
                        }
                    }

                    Label {
                        width: parent.width
                        text: root.current?.unit ?? ""
                        font.family: Theme.tok.fontMono
                        font.pixelSize: Theme.fs(11)
                        color: Theme.tok.fgFaint
                    }

                    Row {
                        width: parent.width
                        spacing: 8

                        Repeater {
                            model: [
                                { icon: root.current?.paused ? "play" : "pause", l: root.current?.paused ? "Resume" : "Pause", op: "activity.pause", go: false },
                                { icon: "stop", l: "End", op: "activity.end", go: true }
                            ]

                            Rectangle {
                                required property var modelData

                                width: (parent.width - 8) / 2
                                height: 34
                                radius: 17
                                color: modelData.go ? Theme.tok.goBg : Theme.tok.bgField

                                Row {
                                    anchors.centerIn: parent
                                    spacing: 8

                                    Icon {
                                        anchors.verticalCenter: parent.verticalCenter
                                        icon: modelData.icon
                                        size: 13
                                        color: modelData.go ? Theme.tok.onAccent : Theme.tok.fg
                                    }
                                    Label {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: modelData.l
                                        font.pixelSize: Theme.fs(13)
                                        font.weight: Font.DemiBold
                                        color: modelData.go ? Theme.tok.onAccent : Theme.tok.fg
                                    }
                                }
                                Hit {
                                    anchors.fill: parent
                                    onClicked: root.act(modelData.op)
                                }
                            }
                        }
                    }
                }
            }

            // The whole machine, as cards.
            Grid {
                visible: root.sys && root.m !== null
                x: 12
                y: 12
                columns: 3
                spacing: 12

                Repeater {
                    model: ["cpu", "mem", "gpu", "disk", "net", "heat"]

                    Rectangle {
                        id: card

                        required property string modelData
                        readonly property var m: root.m ?? {}
                        readonly property color bar: root.glass ? Theme.tok.accent : Qt.alpha(Theme.tok.fg, .6)
                        readonly property color warm: Theme.dark ? "#E8A867" : "#B25E12"

                        width: (column.width - 24 - 24) / 3
                        height: 190
                        radius: 16
                        color: Theme.dark ? Qt.rgba(1, 1, 1, .035) : Qt.rgba(1, 1, 1, .6)
                        border.width: 1
                        border.color: Theme.tok.line

                        Column {
                            x: 16
                            y: 14
                            width: parent.width - 32
                            spacing: 10

                            Row {
                                width: parent.width
                                spacing: 8

                                Icon {
                                    anchors.verticalCenter: parent.verticalCenter
                                    icon: ({ cpu: "cube", mem: "server", gpu: "monitor", disk: "folder", net: "wifi", heat: "bolt" })[card.modelData]
                                    size: 15
                                    color: Theme.tok.fgMuted
                                }
                                Label {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: parent.width - 23 - big.implicitWidth - 8
                                    text: ({ cpu: "Processor", mem: "Memory", gpu: "Graphics", disk: "Disk", net: "Network", heat: "Heat & power" })[card.modelData]
                                    font.weight: Font.DemiBold
                                }
                                Label {
                                    id: big

                                    anchors.verticalCenter: parent.verticalCenter
                                    textFormat: Text.StyledText
                                    text: {
                                        const m = card.m, unit = u => ` <font color="${Theme.tok.fgFaint}">${u}</font>`;
                                        if (!m.memTotal)
                                            return "";
                                        return ({
                                                cpu: root.pct(m.cpu),
                                                mem: (m.memUsed / 1e9).toFixed(1) + unit("of " + Math.round(m.memTotal / 1e9) + " GB"),
                                                gpu: "—",
                                                disk: m.disk ? Math.round(m.disk.used / m.disk.size * 100) + "%" + unit("used") : "—",
                                                net: root.rate(m.down + m.up) + unit("MB/s"),
                                                heat: m.watts > 0 ? m.watts.toFixed(0) + unit("W") : m.temp !== null ? Math.round(m.temp) + unit("°C") : "—"
                                            })[card.modelData];
                                    }
                                    font.pixelSize: Theme.fs(20)
                                    font.weight: Font.Bold
                                }
                            }

                            // One bar per core, warm past 80%.
                            Row {
                                visible: card.modelData === "cpu"
                                width: parent.width
                                height: 96
                                spacing: 4

                                Repeater {
                                    model: card.m.cores ?? []

                                    Rectangle {
                                        required property real modelData

                                        width: (parent.width - 4 * ((card.m.cores?.length ?? 1) - 1)) / Math.max(1, card.m.cores?.length ?? 1)
                                        height: parent.height
                                        radius: 3
                                        color: Theme.tok.bgField

                                        Rectangle {
                                            anchors.bottom: parent.bottom
                                            width: parent.width
                                            height: parent.height * Math.min(1, modelData / 100)
                                            radius: 3
                                            color: modelData >= 80 ? card.warm : card.bar
                                        }
                                    }
                                }
                            }

                            // Apps, shell and system, cache and free, in one bar; swap in its own.
                            Parts {
                                visible: card.modelData === "mem"
                                width: parent.width
                                total: card.m.memTotal ?? 1
                                parts: card.m.memTotal ? [["Apps", card.m.memApps, card.bar], ["System", card.m.memUsed - card.m.memApps, root.glass ? Qt.alpha(Theme.tok.accent, .6) : Theme.tok.fgFaint], ["Cache", card.m.memCache, root.glass ? Qt.alpha(Theme.tok.accent, .25) : Qt.alpha(Theme.tok.fg, .2)], ["Free", card.m.memFree, Theme.tok.bgField]] : []
                            }
                            Row {
                                visible: card.modelData === "mem" && (card.m.swapTotal ?? 0) > 0
                                width: parent.width
                                spacing: 10

                                Label {
                                    width: 40
                                    text: "Swap"
                                    font.pixelSize: Theme.fs(12)
                                    color: Theme.tok.fgMuted
                                }
                                Rectangle {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: parent.width - 40 - swapText.implicitWidth - 20
                                    height: 6
                                    radius: 3
                                    color: Theme.tok.bgField

                                    Rectangle {
                                        width: parent.width * (card.m.swapTotal ? card.m.swapUsed / card.m.swapTotal : 0)
                                        height: 6
                                        radius: 3
                                        color: card.bar
                                    }
                                }
                                Label {
                                    id: swapText

                                    text: card.m.swapTotal ? `${(card.m.swapUsed / 1e9).toFixed(1)} of ${(card.m.swapTotal / 1e9).toFixed(1)} GB, ${Math.round(card.m.swapUsed / card.m.swapTotal * 100)}%` : ""
                                    font.pixelSize: Theme.fs(12)
                                    color: Theme.tok.fgMuted
                                }
                            }
                            // Used and free space on /.
                            Parts {
                                visible: card.modelData === "disk"
                                width: parent.width
                                total: card.m.disk?.size ?? 1
                                parts: card.m.disk ? [["Used", card.m.disk.used, card.m.disk.used / card.m.disk.size >= 0.9 ? card.warm : card.bar], ["Free", card.m.disk.size - card.m.disk.used, Theme.tok.bgField]] : []
                            }

                            Spark {
                                visible: card.modelData === "net"
                                width: parent.width
                                height: 60
                                values: card.modelData === "net" ? card.m.history?.net ?? [] : card.m.history?.disk ?? []
                            }

                            // The hottest sensor, the fastest fan and the battery's drain.
                            Column {
                                visible: card.modelData === "heat"
                                width: parent.width
                                spacing: 8

                                Repeater {
                                    model: [["Temperature", card.m.temp ? Math.round(card.m.temp) + " °C" : "—", (card.m.temp ?? 0) / 100, false], ["Fan", card.m.fan ? Math.round(card.m.fan) + " rpm" : "none", (card.m.fan ?? 0) / 5000, false], ["Drain", card.m.watts > 0 ? card.m.watts.toFixed(0) + " W" : "—", (card.m.watts ?? 0) / 40, true]]

                                    Row {
                                        required property var modelData

                                        width: parent.width
                                        spacing: 10

                                        Label {
                                            width: 84
                                            text: modelData[0]
                                            font.pixelSize: Theme.fs(12)
                                            color: Theme.tok.fgMuted
                                        }
                                        Rectangle {
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: parent.width - 84 - 64 - 20
                                            height: 4
                                            radius: 2
                                            color: Theme.tok.bgField

                                            Rectangle {
                                                width: parent.width * Math.min(1, modelData[2])
                                                height: 4
                                                radius: 2
                                                color: modelData[3] ? card.warm : card.bar
                                            }
                                        }
                                        Label {
                                            width: 64
                                            horizontalAlignment: Text.AlignRight
                                            text: modelData[1]
                                            font.pixelSize: Theme.fs(12)
                                        }
                                    }
                                }
                            }
                        }

                        // What the number is made of.
                        Label {
                            x: 16
                            anchors.bottom: parent.bottom
                            anchors.bottomMargin: 14
                            width: parent.width - 32
                            text: {
                                const m = card.m;
                                if (!m.memTotal)
                                    return "";
                                const bat = m.battery;
                                return ({
                                        cpu: `${m.cores.length} threads${m.ghz ? "  " + m.ghz.toFixed(1) + " GHz" : ""}  load ${m.load.join(", ")}`,
                                        mem: `Memory pressure ${m.pressure > 0.5 ? m.pressure.toFixed(1) + "%" : "none"}`,
                                        gpu: "This GPU's driver reports no use to read",
                                        disk: `Reading ${root.rate(m.read)}, writing ${root.rate(m.write)} MB/s`,
                                        net: `down ${root.rate(m.down)}, up ${root.rate(m.up)} MB/s`,
                                        heat: !bat ? "No battery" : bat.discharging ? `On battery ${Math.round(bat.percent)}%${bat.hours ? ", about " + Math.floor(Math.round(bat.hours * 60) / 60) + " h " + Math.round(bat.hours * 60) % 60 + " at this rate" : ""}` : `Plugged in, ${Math.round(bat.percent)}%`
                                    })[card.modelData];
                            }
                            font.pixelSize: Theme.fs(12)
                            color: Theme.tok.fgFaint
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
            height: 42
            spacing: 16

            Repeater {
                model: root.sys ? [["esc", "back"]] : [["↵", "details"], ["shift+↑↓", "jump"], ["→", "expand"], ["del", "end"], ["shift+del", "force quit"], ["ctrl+p", "pause"], ["tab", "sort"]]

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

    // A whole split into named parts: one bar, then each part with its size.
    component Parts: Column {
        id: partsColumn

        property var parts: []
        property real total: 1

        spacing: 10

        Row {
            width: parent.width
            height: 14
            spacing: 2

            Repeater {
                model: partsColumn.parts

                Rectangle {
                    required property var modelData

                    width: Math.max(0, (partsColumn.width - 2 * (partsColumn.parts.length - 1)) * modelData[1] / partsColumn.total)
                    height: 14
                    radius: 3
                    color: modelData[2]
                }
            }
        }
        Grid {
            width: parent.width
            columns: 2
            columnSpacing: 12
            rowSpacing: 6

            Repeater {
                model: partsColumn.parts

                Row {
                    required property var modelData

                    width: (partsColumn.width - 12) / 2
                    spacing: 6

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 8
                        height: 8
                        radius: 2
                        color: modelData[2]
                        border.width: 1
                        border.color: Theme.tok.line
                    }
                    Label {
                        width: parent.width - 14 - 56
                        text: modelData[0]
                        font.pixelSize: Theme.fs(12)
                        color: Theme.tok.fgMuted
                    }
                    Label {
                        width: 56
                        horizontalAlignment: Text.AlignRight
                        text: (modelData[1] / 1e9).toFixed(1) + " GB"
                        font.pixelSize: Theme.fs(12)
                        color: Theme.tok.fgMuted
                    }
                }
            }
        }
    }
}
