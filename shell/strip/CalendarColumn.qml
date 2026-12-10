import QtQuick
import qs
import qs.kit

// The month, under the clock (board HBarExpand), and today's events from every calendar
// account (board HAccounts), which pocod reads from Evolution Data Server. The week starts on `region.week`.
Column {
    id: root

    readonly property date today: Clock.now
    // Sunday is 0, as in Date.getDay().
    readonly property int weekStart: ({ mon: 1, sun: 0, sat: 6 })[Pocod.config.region?.week ?? "mon"]
    readonly property var days: {
        const first = new Date(today.getFullYear(), today.getMonth(), 1);
        const count = new Date(today.getFullYear(), today.getMonth() + 1, 0).getDate();
        const blanks = (first.getDay() - weekStart + 7) % 7;
        const days = [];
        for (let i = 0; i < blanks; i++)
            days.push(0);
        for (let d = 1; d <= count; d++)
            days.push(d);
        return days;
    }

    property var events: ({ connected: false, items: [] })

    function refresh() {
        Pocod.call("calendar.today", {}, r => root.events = r);
    }

    function isoWeek(d) {
        const t = new Date(Date.UTC(d.getFullYear(), d.getMonth(), d.getDate()));
        t.setUTCDate(t.getUTCDate() + 4 - (t.getUTCDay() || 7));
        return Math.ceil(((t - Date.UTC(t.getUTCFullYear(), 0, 1)) / 86400000 + 1) / 7);
    }

    spacing: 14

    Item {
        width: parent.width
        height: 20

        Label {
            anchors.baseline: parent.bottom
            text: Qt.formatDate(root.today, "MMMM")
            font.pixelSize: Theme.fs(15)
            font.weight: Font.DemiBold
        }
        Label {
            anchors.right: parent.right
            anchors.baseline: parent.bottom
            text: root.today.getFullYear() + ", week " + root.isoWeek(root.today)
            font.pixelSize: Theme.fs(12)
            color: Theme.tok.fgFaint
        }
    }

    Grid {
        id: grid

        readonly property real cell: (width - 6 * 2) / 7

        width: parent.width
        columns: 7
        columnSpacing: 2
        rowSpacing: 2

        Repeater {
            model: ["S", "M", "T", "W", "T", "F", "S"].map((_, i, all) => all[(i + root.weekStart) % 7])

            Label {
                required property string modelData

                width: grid.cell
                height: 22
                horizontalAlignment: Text.AlignHCenter
                text: modelData
                font.pixelSize: Theme.fs(12)
                font.weight: Font.DemiBold
                color: Theme.tok.fgFaint
            }
        }

        Repeater {
            model: root.days

            Rectangle {
                required property int modelData
                readonly property bool isToday: modelData === root.today.getDate()

                width: grid.cell
                height: 30
                radius: 15
                // Today is a pill: the accent in Glass, the text colour in Calm.
                color: isToday ? (Theme.skin === "glass" ? Theme.tok.accent : Theme.tok.fg) : "transparent"

                Label {
                    anchors.centerIn: parent
                    text: parent.modelData > 0 ? parent.modelData : ""
                    font.pixelSize: Theme.fs(12)
                    font.weight: parent.isToday ? Font.Bold : Font.Medium
                    color: parent.isToday ? (Theme.skin === "glass" ? Theme.tok.onAccent : Theme.dark ? "#16171A" : "#FFFFFF") : parent.modelData < root.today.getDate() ? Theme.tok.fgFaint : Theme.tok.fg
                }
            }
        }
    }

    onVisibleChanged: if (visible)
        refresh()

    Timer {
        interval: 60000
        repeat: true
        running: root.visible
        onTriggered: root.refresh()
    }

    Column {
        width: parent.width
        spacing: 6

        Label {
            text: "Today"
            font.pixelSize: Theme.fs(12)
            font.weight: Font.Bold
            color: Theme.tok.fgFaint
        }
        Repeater {
            model: root.events.items.slice(0, 4)

            Row {
                required property var modelData
                required property int index

                width: parent.width
                height: 38
                spacing: 10

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 3
                    height: 26
                    radius: 1.5
                    color: index % 2 === 1 ? Theme.tok.ok : Theme.skin === "glass" ? Theme.tok.accent : Theme.tok.fgMuted
                }
                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - 13

                    Label {
                        width: parent.width
                        text: modelData.title
                        font.pixelSize: Theme.fs(13)
                        font.weight: Font.DemiBold
                    }
                    Label {
                        width: parent.width
                        text: modelData.when + "  " + modelData.source
                        font.pixelSize: Theme.fs(11)
                        color: Theme.tok.fgFaint
                    }
                }
            }
        }
        Label {
            visible: root.events.items.length === 0
            text: root.events.connected ? "Nothing today" : "No calendar connected"
            font.pixelSize: Theme.fs(12)
            color: Theme.tok.fgFaint

            Hit {
                anchors.fill: parent
                enabled: !root.events.connected
                onClicked: Pocod.call("ui", { surface: "settings", section: "Online accounts" })
            }
        }
    }
}
