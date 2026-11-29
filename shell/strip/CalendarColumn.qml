import QtQuick
import Quickshell
import qs
import qs.kit

// The month, under the clock (board HBarExpand). Weeks start on Monday.
Column {
    id: root

    readonly property date today: clock.date
    readonly property var days: {
        const first = new Date(today.getFullYear(), today.getMonth(), 1);
        const count = new Date(today.getFullYear(), today.getMonth() + 1, 0).getDate();
        const blanks = (first.getDay() + 6) % 7;
        const days = [];
        for (let i = 0; i < blanks; i++)
            days.push(0);
        for (let d = 1; d <= count; d++)
            days.push(d);
        return days;
    }

    function isoWeek(d) {
        const t = new Date(Date.UTC(d.getFullYear(), d.getMonth(), d.getDate()));
        t.setUTCDate(t.getUTCDate() + 4 - (t.getUTCDay() || 7));
        return Math.ceil(((t - Date.UTC(t.getUTCFullYear(), 0, 1)) / 86400000 + 1) / 7);
    }

    spacing: 14

    SystemClock {
        id: clock

        precision: SystemClock.Minutes
    }

    Item {
        width: parent.width
        height: 20

        Label {
            anchors.baseline: parent.bottom
            text: Qt.formatDate(root.today, "MMMM")
            font.pixelSize: 15
            font.weight: Font.DemiBold
        }
        Label {
            anchors.right: parent.right
            anchors.baseline: parent.bottom
            text: root.today.getFullYear() + ", week " + root.isoWeek(root.today)
            font.pixelSize: 12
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
            model: ["M", "T", "W", "T", "F", "S", "S"]

            Label {
                required property string modelData

                width: grid.cell
                height: 22
                horizontalAlignment: Text.AlignHCenter
                text: modelData
                font.pixelSize: 12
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
                    font.pixelSize: 12
                    font.weight: parent.isToday ? Font.Bold : Font.Medium
                    color: parent.isToday ? (Theme.skin === "glass" ? Theme.tok.onAccent : Theme.dark ? "#16171A" : "#FFFFFF") : parent.modelData < root.today.getDate() ? Theme.tok.fgFaint : Theme.tok.fg
                }
            }
        }
    }
}
