import QtQuick
import Quickshell.Services.SystemTray
import qs
import qs.kit

// All tray items (board HBarExpand): those in the strip, then those behind "+N".
// h moves the selected one between the two and writes strip.tray.shown.
Surface {
    id: root

    property var shownIds: []
    property int selected: 0

    readonly property var shown: SystemTray.items.values.filter(i => shownIds.includes(i.id))
    readonly property var hidden: SystemTray.items.values.filter(i => !shownIds.includes(i.id))
    readonly property var all: shown.concat(hidden)
    readonly property var current: all[selected] ?? null

    signal menu(var item)
    signal done

    function move(by) {
        selected = Math.max(0, Math.min(all.length - 1, selected + by));
    }

    function activate() {
        if (!current)
            return;
        if (current.onlyMenu) {
            menu(current);
        } else {
            current.activate();
            done();
        }
    }

    function toggle() {
        if (!current)
            return;
        const ids = shownIds.includes(current.id) ? shownIds.filter(id => id !== current.id) : shownIds.concat(current.id);
        Pocod.call("config.set", { key: "strip.tray.shown", value: ids });
    }

    width: 330
    height: column.implicitHeight
    radius: 20

    Column {
        id: column

        width: parent.width

        Section {
            text: "In the strip"
            topPadding: 12
        }
        Repeater {
            model: root.shown

            TrayRow {
                required property var modelData
                required property int index

                item: modelData
                isSelected: root.selected === index
            }
        }
        Section {
            visible: root.hidden.length > 0
            text: "Behind +" + root.hidden.length
            topPadding: 10
        }
        Repeater {
            model: root.hidden

            TrayRow {
                required property var modelData
                required property int index

                item: modelData
                faint: true
                isSelected: root.selected === root.shown.length + index
            }
        }
        Item {
            width: 1
            height: 8
        }
        Rectangle {
            width: parent.width
            height: 1
            color: Theme.tok.line
        }
        Row {
            x: 16
            height: 40
            spacing: 14

            Repeater {
                model: [["↵", "open"], ["→", "menu"], ["h", "hide / show"]]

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
                        font.pixelSize: 12
                        color: Theme.tok.fgFaint
                    }
                }
            }
        }
    }

    component Section: Label {
        x: 16
        bottomPadding: 6
        font.pixelSize: 12
        font.weight: Font.Bold
        color: Theme.tok.fgFaint
    }

    component TrayRow: Item {
        id: trayRow

        property var item
        property bool faint
        property bool isSelected

        x: 8
        width: column.width - 16
        height: 44

        Rectangle {
            anchors.fill: parent
            anchors.bottomMargin: 2
            radius: 12
            color: trayRow.isSelected ? Theme.tok.selFill : "transparent"
            border.width: trayRow.isSelected ? 1.5 : 0
            border.color: Theme.tok.selRing

            AppIcon {
                x: 10
                anchors.verticalCenter: parent.verticalCenter
                source: trayRow.item.icon
                fallback: "cube"
                size: 16
                color: trayRow.faint ? Theme.tok.fgFaint : Theme.tok.fgMuted
            }
            Label {
                x: 38
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - 48 - status.implicitWidth
                text: trayRow.item.title || trayRow.item.id
                font.pixelSize: 13
                color: trayRow.faint ? Theme.tok.fgMuted : Theme.tok.fg
            }
            Label {
                id: status

                anchors.right: parent.right
                anchors.rightMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                text: trayRow.item.tooltipTitle !== trayRow.item.title ? trayRow.item.tooltipTitle : ""
                font.pixelSize: 12
                color: Theme.tok.fgFaint
            }

            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                onClicked: mouse => {
                    root.selected = root.all.indexOf(trayRow.item);
                    if (mouse.button === Qt.RightButton)
                        root.menu(trayRow.item);
                    else
                        root.activate();
                }
            }
        }
    }
}
