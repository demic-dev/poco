import QtQuick
import qs
import qs.kit

// The expanded panel's notifications (board HBarExpand): poco's own announcements apart,
// one card per app with a count, and anything older than an hour folded into "Earlier".
Item {
    id: root

    property string filter: "all"
    // The app whose group → opened, shown one card per notification.
    property string openApp: ""
    property bool earlierOpen: false
    // The panel's body never grows past this; a longer list scrolls.
    property real maxHeight: Infinity
    property int selected: 0
    // The panel's keys are on this column; the selection only shows while they are.
    property bool focused: true
    readonly property double now: Clock.now.getTime()

    readonly property var items: Pocod.notifications.slice().reverse()
    // What the column needs to show every card, capped at maxHeight.
    implicitHeight: Math.min(maxHeight, top.height + 10 + list.contentHeight + 14 + keys.height)
    readonly property var cards: rows.filter(r => !r.head)
    readonly property var rows: build(items, filter, openApp, earlierOpen, now)

    function build(items, filter, openApp, earlierOpen, now) {
        const hour = now / 1000 - 3600;
        const recent = items.filter(n => n.time >= hour);
        const earlier = items.length - recent.length;
        const card = (list, count) => ({
                    head: false,
                    app: list[0].app,
                    list: list,
                    n: list[0],
                    count: count,
                    urgent: list.some(n => n.urgency === 2)
                });
        const rows = [];
        const announcements = recent.filter(n => n.app === "poco");
        if (announcements.length > 0 && filter !== "apps") {
            rows.push({ head: true, l: "Announcements", r: "from poco" });
            for (const n of announcements)
                rows.push(card([n], 1));
        }
        const apps = recent.filter(n => n.app !== "poco");
        if (apps.length > 0 && filter !== "announcements") {
            const groups = new Map();
            for (const n of apps)
                groups.set(n.app, (groups.get(n.app) ?? []).concat(n));
            // Critical ones on top, then the newest.
            const ordered = [...groups.values()].sort((a, b) => (b.some(n => n.urgency === 2) - a.some(n => n.urgency === 2)) || b[0].time - a[0].time);
            rows.push({ head: true, l: "Apps", r: "newest first" });
            for (const list of ordered) {
                if (list[0].app === openApp)
                    for (const n of list)
                        rows.push(card([n], 1));
                else
                    rows.push(card(list, list.length));
            }
        }
        if (earlier > 0) {
            rows.push({ head: true, l: "Earlier", r: earlier + " more", earlier: true });
            if (earlierOpen)
                for (const n of items.filter(n => n.time < hour && (filter === "all" || (n.app === "poco") === (filter === "announcements"))))
                    rows.push(card([n], 1));
        }
        // Each card knows its place among the cards: delegates get copies, not these objects.
        let i = 0;
        for (const row of rows)
            if (!row.head)
                row.ci = i++;
        return rows;
    }

    function when(n) {
        const s = now / 1000 - n.time;
        if (s < 60)
            return "now";
        if (s < 3600)
            return Math.floor(s / 60) + " min";
        return Clock.time(new Date(n.time * 1000));
    }

    function move(by) {
        selected = Math.max(0, Math.min(cards.length - 1, selected + by));
        list.positionViewAtIndex(rows.findIndex(r => r.ci === selected), ListView.Contain);
    }

    // → on a group opens it; returns false when there is no group to open.
    function openGroup() {
        const c = cards[selected];
        if (!c || c.count < 2)
            return false;
        openApp = c.app;
        return true;
    }

    function activate() {
        const c = cards[selected];
        if (c && c.n.actions.some(a => a[0] === "default"))
            Pocod.call("notif.action", { n: c.n.id, key: "default" });
    }

    // The selected card's menu (board HMenus), at (x, y) or beside the card.
    function menu(x, y) {
        const c = cards[selected];
        if (c)
            Menus.open({ entries: Menus.notification(c.n), x: x, y: y, from: "strip" });
    }

    function dismiss(ci) {
        const c = cards[ci ?? selected];
        if (!c)
            return;
        for (const n of c.list)
            Pocod.call("notif.remove", { n: n.id });
        selected = Math.max(0, Math.min(selected, cards.length - 2));
    }

    Column {
        id: top

        width: parent.width
        spacing: 10

        Item {
            width: parent.width
            height: 34

            Label {
                anchors.verticalCenter: parent.verticalCenter
                text: "Notifications"
                font.pixelSize: Theme.fs(15)
                font.weight: Font.DemiBold
            }

            // All, Announcements and Apps, each with its count.
            Rectangle {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                width: tabs.implicitWidth + 6
                height: 34
                radius: 12
                color: Theme.tok.bgField

                Row {
                    id: tabs

                    x: 3
                    y: 3
                    spacing: 3

                    Repeater {
                        model: [
                            { key: "all", l: "All " + root.items.length },
                            { key: "announcements", l: "Announcements " + root.items.filter(n => n.app === "poco").length },
                            { key: "apps", l: "Apps " + root.items.filter(n => n.app !== "poco").length }
                        ]

                        Rectangle {
                            required property var modelData
                            readonly property bool on: root.filter === modelData.key

                            width: tabLabel.implicitWidth + 20
                            height: 28
                            radius: 9
                            color: on ? (Theme.dark ? Qt.rgba(1, 1, 1, .14) : "#FFFFFF") : "transparent"

                            Label {
                                id: tabLabel

                                anchors.centerIn: parent
                                text: modelData.l
                                font.pixelSize: Theme.fs(12)
                                font.weight: parent.on ? Font.Bold : Font.Medium
                                color: parent.on ? Theme.tok.fg : Theme.tok.fgMuted
                            }

                            Hit {
                                anchors.fill: parent
                                onClicked: {
                                    root.filter = modelData.key;
                                    root.selected = 0;
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    ListView {
        id: list

        anchors.top: top.bottom
        anchors.topMargin: 10
        anchors.bottom: keys.top
        anchors.bottomMargin: 14
        width: parent.width
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        Fling { view: list }
        spacing: 10
        model: root.rows

        delegate: Item {
            id: row

            required property var modelData
            readonly property bool isSelected: root.focused && !modelData.head && modelData.ci === root.selected

            width: ListView.view.width
            height: modelData.head ? 24 : 72

            Row {
                visible: row.modelData.head
                x: 4
                y: 6
                width: parent.width - 8

                Label {
                    width: parent.width - right.implicitWidth
                    text: row.modelData.l ?? ""
                    font.pixelSize: Theme.fs(12)
                    font.weight: Font.Bold
                    color: Theme.tok.fgFaint
                }
                Label {
                    id: right

                    text: row.modelData.r ?? ""
                    font.pixelSize: Theme.fs(12)
                    font.weight: Font.Medium
                    color: Theme.tok.fgFaint
                }
            }

            Hit {
                visible: row.modelData.earlier === true
                anchors.fill: parent
                onClicked: root.earlierOpen = !root.earlierOpen
            }

            // The small stack edge under a group.
            Rectangle {
                visible: !row.modelData.head && row.modelData.count > 1
                x: 14
                y: parent.height - 7
                width: parent.width - 28
                height: 12
                radius: 6
                color: Theme.tok.bgField
            }

            Rectangle {
                visible: !row.modelData.head
                anchors.fill: parent
                radius: 16
                color: row.isSelected ? Theme.tok.selFill : Theme.tok.bgField
                border.width: row.isSelected ? 1.5 : 0
                border.color: Theme.tok.selRing

                Rectangle {
                    x: 12
                    y: 10
                    width: 30
                    height: 30
                    radius: 10
                    color: Theme.tok.bgField

                    AppIcon {
                        anchors.centerIn: parent
                        source: row.modelData.head ? "" : (row.modelData.n.icon || row.modelData.app)
                        size: 15
                        color: row.modelData.urgent ? Theme.tok.urgent : Theme.tok.fgMuted
                    }
                }

                Column {
                    x: 54
                    y: 10
                    width: parent.width - 66
                    spacing: 1

                    Item {
                        width: parent.width
                        height: 18

                        Row {
                            spacing: 8

                            Label {
                                anchors.verticalCenter: parent.verticalCenter
                                text: row.modelData.app ?? ""
                                font.pixelSize: Theme.fs(12)
                                font.weight: Font.DemiBold
                                color: Theme.tok.fgMuted
                            }
                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: (row.modelData.count ?? 0) > 1
                                width: count.implicitWidth + 14
                                height: 18
                                radius: 9
                                color: Theme.tok.bgField

                                Label {
                                    id: count

                                    anchors.centerIn: parent
                                    text: row.modelData.count ?? ""
                                    font.pixelSize: Theme.fs(11)
                                    font.weight: Font.Bold
                                }
                            }
                        }
                        Label {
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            visible: !cardHover.hovered
                            text: row.modelData.head ? "" : root.when(row.modelData.n)
                            font.pixelSize: Theme.fs(12)
                            color: Theme.tok.fgFaint
                        }
                    }
                    Label {
                        width: parent.width
                        text: row.modelData.n?.summary ?? ""
                        font.pixelSize: Theme.fs(13)
                        font.weight: Font.DemiBold
                    }
                    Label {
                        width: parent.width
                        text: row.modelData.n?.body ?? ""
                        textFormat: Text.StyledText
                        font.pixelSize: Theme.fs(12)
                        color: Theme.tok.fgMuted
                    }
                }

                HoverHandler {
                    id: cardHover
                }
                // A group opens like →; a single notification runs its default action. A right click
                // opens the card's menu.
                Hit {
                    anchors.fill: parent
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    onClicked: mouse => {
                        root.selected = row.modelData.ci;
                        if (mouse.button === Qt.RightButton) {
                            const p = mapToItem(null, mouse.x, mouse.y);
                            root.menu(p.x, p.y);
                        } else if (!root.openGroup()) {
                            root.activate();
                        }
                    }
                }

                // On hover, × dismisses the card (the whole group when it is one).
                Rectangle {
                    visible: cardHover.hovered
                    anchors.right: parent.right
                    anchors.rightMargin: 8
                    y: 6
                    width: 26
                    height: 26
                    radius: 13
                    color: closeHover.hovered ? Theme.tok.selFill : "transparent"

                    Icon {
                        anchors.centerIn: parent
                        icon: "x"
                        size: 14
                        color: closeHover.hovered ? Theme.tok.fg : Theme.tok.fgMuted
                    }
                    HoverHandler {
                        id: closeHover
                    }
                    MouseArea {
                        cursorShape: Qt.PointingHandCursor
                        anchors.fill: parent
                        onClicked: root.dismiss(row.modelData.ci)
                    }
                }
            }
        }
    }

    Label {
        anchors.centerIn: list
        visible: root.rows.length === 0
        text: "Nothing new"
        color: Theme.tok.fgFaint
    }

    Row {
        id: keys

        anchors.bottom: parent.bottom
        spacing: 14

        Repeater {
            model: [["↑↓", "move"], ["→", "open group"], ["⌫", "dismiss"], ["shift+⌫", "clear all"]]

            // "dismiss" and "clear all" are also buttons.
            Row {
                required property var modelData

                spacing: 6

                TapHandler {
                    cursorShape: Qt.PointingHandCursor
                    enabled: modelData[0].endsWith("⌫")
                    onTapped: modelData[0] === "⌫" ? root.dismiss() : Pocod.call("notif.clear", {})
                }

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
