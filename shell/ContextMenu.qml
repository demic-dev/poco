import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.kit

// The context menu every poco surface opens (board HMenus), drawn from `Menus.spec`. It opens
// beside the point, flipping near the screen's edges; any letter filters it, reaching into
// submenus; a submenu slides in place of the menu, with a back row on top. ↑↓ move, → or ↵
// opens a submenu, ← or ⌫ goes back, ↵ runs the row, Esc backs out, then closes. A click
// outside closes it; the pointer drifting away never does.
PanelWindow {
    id: root

    readonly property var spec: Menus.spec
    // The spec last shown, which keeps the menu in place while it fades out.
    property var last: null
    // The menu and the submenus entered, innermost last: {title, entries, handle}.
    property var levels: []
    property string filter: ""
    property int selected: 0

    readonly property var level: levels.length > 0 ? levels[levels.length - 1] : null
    readonly property var levelEntries: !level ? [] : level.handle ? (levels.length === 1 && last?.head ? [{ head: last.head }] : []).concat(fromDbus(opener.children.values)) : level.entries
    readonly property var entries: filter === "" ? levelEntries : matches(filter.toLowerCase())
    // What the keys move through: each tile, then each row that runs.
    readonly property var nav: {
        const out = [];
        entries.forEach((e, i) => {
            if (e.tiles)
                e.tiles.forEach((t, j) => out.push({ entry: t, row: i, tile: j }));
            else if (!e.sep && e.head === undefined && e.enabled !== false)
                out.push({ entry: e, row: i, tile: -1 });
        });
        return out;
    }
    readonly property var current: nav[selected] ?? null
    // How many rows the filter searches.
    readonly property int total: count(levelEntries)
    // Long menus show the filter before you type, so you know it's there.
    readonly property bool filterShown: filter !== "" || (levels.length === 1 && nav.length >= 8)
    // The warm colour: destructive actions, and only as a tile.
    readonly property color warm: Theme.dark ? "#E8A867" : "#B25E12"

    // The focused window's menu (mod+m): niri's actions on it. Without niri, only what the
    // toplevel protocol can do.
    function windowEntries() {
        const niri = Pocod.niri;
        const w = niri.windows.find(x => x.is_focused);
        if (!w) {
            const t = ToplevelManager.activeToplevel;
            if (!t)
                return [{ label: "No window is focused", enabled: false }];
            return [{ tiles: [{ icon: "expand", label: "Full", run: () => t.fullscreen = !t.fullscreen }, { icon: "x", label: "Close", danger: true, run: () => t.close() }] }];
        }
        const act = action => () => Pocod.call("niri.action", { action: action });
        const ws = niri.workspaces.find(s => s.id === w.workspace_id);
        const used = id => niri.windows.some(x => x.workspace_id === id);
        const others = niri.workspaces.filter(s => s.output === ws?.output && s.id !== w.workspace_id).sort((a, b) => a.idx - b.idx);
        const screens = [...new Set(niri.workspaces.map(s => s.output))].filter(o => o !== ws?.output);
        return [
            { tiles: [
                    { icon: "window", label: w.is_floating ? "Tile" : "Float", run: act({ ToggleWindowFloating: { id: w.id } }) },
                    { icon: "expand", label: "Full", run: act({ FullscreenWindow: { id: w.id } }) },
                    { icon: "x", label: "Close", danger: true, run: act({ CloseWindow: { id: w.id } }) }
                ] },
            { icon: "grid", label: "Move to workspace", children: others.map(s => ({
                        label: s.name ? s.name : used(s.id) ? `Workspace ${s.idx}` : "A new workspace",
                        note: s.name ? `${s.idx}` : "",
                        key: s.idx < 10 ? `${s.idx}` : "",
                        run: act({ MoveWindowToWorkspace: { window_id: w.id, reference: { Id: s.id }, focus: false } })
                    })) },
            { icon: "swap", label: "Swap with next", run: act({ SwapWindowRight: {} }) },
            { icon: "monitor", label: "Other screen", enabled: screens.length > 0, run: act({ MoveWindowToMonitor: { id: w.id, output: screens[0] ?? "" } }) },
            { sep: true },
            { icon: "alert", label: "Window info", sub: `${w.app_id ?? ""}  PID ${w.pid ?? "?"}`, run: () => Pocod.call("ui", { surface: "palette", mode: "activity", pid: w.pid }) }
        ];
    }

    function fromDbus(list) {
        return list.map(e => e.isSeparator ? { sep: true } : {
                label: e.text.replace(/_(?!_)/g, "").replace(/__/g, "_"),
                app: e.icon,
                enabled: e.enabled,
                checked: e.checkState === Qt.Checked,
                children: e.hasChildren ? e : null,
                run: () => e.triggered()
            });
    }

    function count(list) {
        let n = 0;
        for (const e of list) {
            if (e.tiles)
                n += e.tiles.length;
            else if (!e.sep && e.head === undefined)
                n += 1 + (Array.isArray(e.children) ? count(e.children) : 0);
        }
        return n;
    }

    // Rows whose label holds `q`, from this level and the submenus under it.
    function matches(q) {
        const out = [];
        const visit = (list, parent) => {
            for (const e of list) {
                if (e.tiles) {
                    visit(e.tiles, parent);
                    continue;
                }
                if (e.sep || e.head !== undefined)
                    continue;
                const at = (e.label ?? "").toLowerCase().indexOf(q);
                if (at >= 0)
                    out.push(Object.assign({}, e, { at: at, len: q.length, sub: parent !== "" ? "in " + parent : e.sub ?? "" }));
                if (Array.isArray(e.children))
                    visit(e.children, e.label);
            }
        };
        visit(levelEntries, "");
        return out;
    }

    function firstRow() {
        return Math.max(0, nav.findIndex(n => n.tile < 0));
    }

    // Where a menu opens: on its checked row, else the first.
    function startRow() {
        const checked = nav.findIndex(n => n.tile < 0 && n.entry.checked);
        return checked >= 0 ? checked : firstRow();
    }

    function move(by) {
        if (current?.tile >= 0) {
            if (by > 0)
                selected = firstRow();
            return;
        }
        let j = selected + by;
        if (nav[j]?.tile >= 0)
            j = nav.findIndex(n => n.tile >= 0);
        if (j >= 0 && j < nav.length)
            selected = j;
    }

    function moveTile(by) {
        if (nav[selected + by]?.tile >= 0)
            selected += by;
    }

    function enter(e) {
        if (!e?.children)
            return false;
        const list = Array.isArray(e.children);
        levels = levels.concat([{ title: e.label, entries: list ? e.children : [], handle: list ? null : e.children }]);
        filter = "";
        selected = startRow();
        slide.from = Theme.px(16);
        slide.restart();
        return true;
    }

    function back() {
        if (levels.length < 2)
            return false;
        levels = levels.slice(0, -1);
        filter = "";
        selected = firstRow();
        slide.from = -Theme.px(16);
        slide.restart();
        return true;
    }

    function activate(n) {
        if (!n || n.entry.enabled === false || enter(n.entry))
            return;
        Menus.close();
        n.entry.run?.();
    }

    onSpecChanged: {
        // Closing keeps the levels, so the menu fades out as it was.
        if (!spec)
            return;
        last = spec;
        filter = "";
        levels = [{ title: "", entries: spec.entries ?? [], handle: spec.handle ?? null }];
        selected = startRow();
        keys.forceActiveFocus();
    }
    // Reads `nav` after the filter's bindings have updated: an onFilterChanged handler would
    // run before them and see the old rows.
    function setFilter(text) {
        filter = text;
        selected = firstRow();
    }

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    visible: card.opacity > 0
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "poco-menu"
    WlrLayershell.keyboardFocus: spec ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    mask: Region {
        item: root.spec ? catcher : null
    }
    BackgroundEffect.blurRegion: Region {
        item: card
        radius: 16
    }

    Connections {
        target: Pocod

        function onEvent(msg) {
            if (msg.event === "ui" && msg.surface === "menu" && msg.of === "window")
                Menus.open({ entries: root.windowEntries(), from: "window", width: 300 });
        }
    }

    QsMenuOpener {
        id: opener

        menu: root.level?.handle ?? null
    }

    MouseArea {
        id: catcher

        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onClicked: Menus.close()
    }

    Surface {
        id: card

        readonly property real wantX: root.last?.x ?? (root.width - width) / 2
        readonly property real wantY: root.last?.y ?? (root.height - height) / 3
        // Opens with a 4 px slide from the point.
        property real lift: root.spec ? 0 : -Theme.px(4)

        // Below and to the right of the point, flipped where it would leave the screen.
        x: Math.max(8, wantX + width + 8 > root.width ? wantX - width : wantX)
        y: Math.max(8, wantY + height + 8 > root.height ? wantY - height : wantY)
        transform: Translate {
            y: card.lift
        }
        width: root.last?.width ?? 280
        height: Math.min(column.implicitHeight + 12, root.height * 0.7)
        radius: 16
        opacity: root.spec ? 1 : 0

        Behavior on opacity {
            NumberAnimation {
                duration: Theme.motion === "full" || !root.spec ? Theme.ms("quick") : 0
                easing.type: Easing.BezierSpline
                easing.bezierCurve: root.spec ? Theme.tok.curveEnter : Theme.tok.curveExit
            }
        }
        Behavior on lift {
            NumberAnimation {
                duration: Theme.ms("quick")
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.tok.curveEnter
            }
        }

        // Clicks on the menu stay on it.
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton | Qt.RightButton
        }

        Flickable {
            id: flick

            x: 6
            y: 6
            width: parent.width - 12
            height: parent.height - 12
            contentHeight: column.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            Fling { view: flick }

            Column {
                id: column

                width: parent.width
                spacing: 1

                ParallelAnimation {
                    id: slide

                    property real from: 0

                    NumberAnimation {
                        target: column
                        property: "x"
                        from: slide.from
                        to: 0
                        duration: Theme.ms("base")
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: Theme.tok.curveStandard
                    }
                    NumberAnimation {
                        target: column
                        property: "opacity"
                        from: 0
                        to: 1
                        duration: Theme.ms("base")
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: Theme.tok.curveStandard
                    }
                }

                // Back out of the submenu.
                Item {
                    visible: root.levels.length > 1 && root.filter === ""
                    width: parent.width
                    height: visible ? 38 : 0

                    Rectangle {
                        y: 33
                        width: parent.width
                        height: 1
                        color: Theme.tok.line
                    }
                    Row {
                        x: 8
                        height: 34
                        spacing: 8

                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 22
                            height: 22
                            radius: 7
                            color: Theme.tok.bgField

                            Label {
                                anchors.centerIn: parent
                                text: "‹"
                                font.pixelSize: Theme.fs(14)
                                color: Theme.tok.fgMuted
                            }
                        }
                        Label {
                            anchors.verticalCenter: parent.verticalCenter
                            text: root.level?.title ?? ""
                            font.pixelSize: Theme.fs(13)
                            font.weight: Font.Bold
                        }
                    }
                    Key {
                        anchors.right: parent.right
                        anchors.rightMargin: 8
                        y: 8
                        keys: "←"
                        color: Theme.tok.fgFaint
                    }
                    Hit {
                        width: parent.width
                        height: 34
                        radius: 9
                        onClicked: root.back()
                    }
                }

                // The filter: any letter typed into the menu goes here.
                Item {
                    visible: root.filterShown
                    width: parent.width
                    height: visible ? 36 : 0

                    Rectangle {
                        width: parent.width
                        height: 32
                        radius: 9
                        color: Theme.tok.bgField
                        border.width: root.filter !== "" ? 1.5 : 0
                        border.color: Theme.tok.selRing

                        Icon {
                            x: 10
                            anchors.verticalCenter: parent.verticalCenter
                            icon: "search"
                            size: 13
                            color: Theme.tok.fgFaint
                        }
                        Label {
                            id: filterText

                            x: 31
                            anchors.verticalCenter: parent.verticalCenter
                            text: root.filter !== "" ? root.filter : "Type to filter"
                            font.pixelSize: Theme.fs(13)
                            color: root.filter !== "" ? Theme.tok.fg : Theme.tok.fgFaint
                        }
                        Rectangle {
                            visible: root.filter !== ""
                            x: filterText.x + filterText.implicitWidth + 1
                            anchors.verticalCenter: parent.verticalCenter
                            width: 1.5
                            height: 16
                            color: Theme.tok.accent
                        }
                        Label {
                            anchors.right: parent.right
                            anchors.rightMargin: 8
                            anchors.verticalCenter: parent.verticalCenter
                            text: root.filter !== "" ? `${root.entries.length} of ${root.total}` : "or just type"
                            font.pixelSize: Theme.fs(11)
                            color: Theme.tok.fgFaint
                        }
                    }
                }

                Label {
                    visible: root.filter !== "" && root.entries.length === 0
                    x: 10
                    height: visible ? 32 : 0
                    verticalAlignment: Text.AlignVCenter
                    text: "Nothing matches"
                    font.pixelSize: Theme.fs(13)
                    color: Theme.tok.fgMuted
                }

                Repeater {
                    model: root.entries

                    Item {
                        id: entry

                        required property var modelData
                        required property int index
                        readonly property var e: modelData
                        readonly property bool isSelected: root.current?.row === index && root.current?.tile < 0

                        width: column.width
                        height: e.tiles ? 60 : e.sep ? 9 : e.head !== undefined ? 25 : e.sub ? 44 : 32

                        // The common actions, each with its word.
                        Row {
                            visible: !!entry.e.tiles
                            y: 2
                            spacing: 4

                            Repeater {
                                model: entry.e.tiles ?? []

                                Rectangle {
                                    id: tile

                                    required property var modelData
                                    required property int index
                                    readonly property bool isSelected: root.current?.row === entry.index && root.current?.tile === index
                                    readonly property color fg: modelData.danger ? root.warm : Theme.tok.fg

                                    width: (column.width - 4 * (entry.e.tiles.length - 1)) / entry.e.tiles.length
                                    height: 52
                                    radius: 11
                                    color: isSelected ? Theme.tok.selFill : Theme.tok.bgField
                                    border.width: isSelected ? 1.5 : 0
                                    border.color: Theme.tok.selRing

                                    Column {
                                        anchors.centerIn: parent
                                        spacing: 5

                                        Icon {
                                            anchors.horizontalCenter: parent.horizontalCenter
                                            icon: tile.modelData.icon
                                            size: 16
                                            color: tile.fg
                                        }
                                        Label {
                                            anchors.horizontalCenter: parent.horizontalCenter
                                            text: tile.modelData.label
                                            font.pixelSize: Theme.fs(11)
                                            font.weight: Font.DemiBold
                                            color: tile.fg
                                        }
                                    }
                                    Hit {
                                        anchors.fill: parent
                                        onEntered: root.selected = root.nav.findIndex(n => n.row === entry.index && n.tile === tile.index)
                                        onClicked: root.activate(root.nav.find(n => n.row === entry.index && n.tile === tile.index))
                                    }
                                }
                            }
                        }

                        Rectangle {
                            visible: !!entry.e.sep
                            x: 8
                            y: 4
                            width: parent.width - 16
                            height: 1
                            color: Theme.tok.line
                        }

                        Label {
                            visible: entry.e.head !== undefined
                            x: 10
                            y: 8
                            text: (entry.e.head ?? "").toUpperCase()
                            font.pixelSize: Theme.fs(11)
                            font.weight: Font.Bold
                            font.letterSpacing: 0.42
                            color: Theme.tok.fgFaint
                        }

                        Rectangle {
                            id: row

                            readonly property bool isItem: !entry.e.tiles && !entry.e.sep && entry.e.head === undefined
                            readonly property color fg: entry.e.danger ? root.warm : Theme.tok.fg

                            visible: isItem
                            anchors.fill: parent
                            radius: 9
                            color: entry.isSelected ? Theme.tok.selFill : "transparent"
                            border.width: entry.isSelected ? 1.5 : 0
                            border.color: Theme.tok.selRing
                            opacity: entry.e.enabled === false ? 0.5 : 1

                            Icon {
                                id: rowIcon

                                x: 10
                                anchors.verticalCenter: parent.verticalCenter
                                visible: !!entry.e.icon && !entry.e.app
                                icon: entry.e.icon ?? ""
                                size: 15
                                color: entry.e.danger ? root.warm : Theme.tok.fgMuted
                            }
                            AppIcon {
                                x: 10
                                anchors.verticalCenter: parent.verticalCenter
                                visible: !!entry.e.app
                                source: entry.e.app ?? ""
                                fallback: ""
                                size: 15
                                color: Theme.tok.fgMuted
                            }

                            Column {
                                x: entry.e.icon || entry.e.app ? 35 : 10
                                anchors.verticalCenter: parent.verticalCenter
                                width: trailing.x - x - 8

                                // The part that matches the filter in bold, in the accent.
                                Label {
                                    width: parent.width
                                    textFormat: Text.StyledText
                                    text: {
                                        const t = entry.e.label ?? "";
                                        const esc = s => s.replace(/&/g, "&amp;").replace(/</g, "&lt;");
                                        if (entry.e.at === undefined)
                                            return esc(t);
                                        return esc(t.slice(0, entry.e.at)) + "<b><font color=\"" + Theme.tok.accent + "\">" + esc(t.substr(entry.e.at, entry.e.len)) + "</font></b>" + esc(t.slice(entry.e.at + entry.e.len));
                                    }
                                    font.pixelSize: Theme.fs(13)
                                    color: row.fg
                                }
                                Label {
                                    width: parent.width
                                    visible: !!entry.e.sub
                                    text: entry.e.sub ?? ""
                                    font.pixelSize: Theme.fs(11)
                                    color: Theme.tok.fgFaint
                                }
                            }

                            Row {
                                id: trailing

                                anchors.right: parent.right
                                anchors.rightMargin: 8
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 8

                                Label {
                                    anchors.verticalCenter: parent.verticalCenter
                                    visible: !!entry.e.note
                                    text: entry.e.note ?? ""
                                    font.pixelSize: Theme.fs(11)
                                    color: Theme.tok.fgFaint
                                }
                                Icon {
                                    anchors.verticalCenter: parent.verticalCenter
                                    visible: !!entry.e.checked
                                    icon: "check"
                                    size: 13
                                    color: Theme.tok.fgMuted
                                }
                                Key {
                                    anchors.verticalCenter: parent.verticalCenter
                                    visible: !!entry.e.key
                                    keys: entry.e.key ?? ""
                                    color: Theme.tok.fgFaint
                                }
                                Icon {
                                    anchors.verticalCenter: parent.verticalCenter
                                    visible: !!entry.e.children
                                    icon: "chevron"
                                    size: 12
                                    color: Theme.tok.fgFaint
                                }
                            }

                            Hit {
                                anchors.fill: parent
                                enabled: entry.e.enabled !== false
                                onEntered: root.selected = root.nav.findIndex(n => n.row === entry.index && n.tile < 0)
                                onClicked: root.activate(root.nav.find(n => n.row === entry.index && n.tile < 0))
                            }
                        }
                    }
                }
            }
        }
    }

    Item {
        id: keys

        focus: true

        Keys.onPressed: event => {
            const k = event.key;
            if (k === Qt.Key_Escape) {
                if (root.filter !== "")
                    root.setFilter("");
                else if (!root.back())
                    Menus.close();
            } else if (k === Qt.Key_Down) {
                root.move(1);
            } else if (k === Qt.Key_Up) {
                root.move(-1);
            } else if (k === Qt.Key_Tab) {
                root.move(1);
            } else if (k === Qt.Key_Backtab) {
                root.move(-1);
            } else if (k === Qt.Key_Right) {
                if (root.current?.tile >= 0)
                    root.moveTile(1);
                else
                    root.enter(root.current?.entry);
            } else if (k === Qt.Key_Left) {
                if (root.current?.tile >= 0)
                    root.moveTile(-1);
                else
                    root.back();
            } else if (k === Qt.Key_Return || k === Qt.Key_Enter) {
                root.activate(root.current);
            } else if (k === Qt.Key_Backspace) {
                if (root.filter !== "")
                    root.setFilter(root.filter.slice(0, -1));
                else
                    root.back();
            } else if (!(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier)) && event.text.length === 1 && event.text > " ") {
                // A row's own one-character key runs it; any other letter filters.
                const t = event.text.toLowerCase();
                const hit = root.filter === "" ? root.nav.find(n => n.tile < 0 && n.entry.key === t) : null;
                if (hit)
                    root.activate(hit);
                else
                    root.setFilter(root.filter + event.text);
            } else {
                return;
            }
            event.accepted = true;
        }
    }
}
