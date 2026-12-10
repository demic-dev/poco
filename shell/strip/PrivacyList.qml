import QtQuick
import Quickshell
import qs
import qs.kit

// Which app captures the screen, a camera or the microphone, opened from the strip's privacy chip.
Surface {
    id: root

    width: 300
    height: column.implicitHeight
    radius: 20

    Column {
        id: column

        width: parent.width
        topPadding: 8
        bottomPadding: 8

        // Shared through poco's portal, each with Stop (board HPortals).
        Label {
            visible: Pocod.casts.length > 0
            x: 18
            height: 26
            verticalAlignment: Text.AlignVCenter
            text: "In use now"
            font.pixelSize: Theme.fs(11)
            font.weight: Font.Bold
            color: Theme.tok.fgFaint
        }
        Repeater {
            model: Pocod.casts

            Item {
                required property var modelData

                x: 8
                width: column.width - 16
                height: 48

                Rectangle {
                    x: 10
                    anchors.verticalCenter: parent.verticalCenter
                    width: 7
                    height: 7
                    radius: 4
                    color: Theme.tok.ok
                }
                Icon {
                    x: 26
                    anchors.verticalCenter: parent.verticalCenter
                    icon: "monitor"
                    size: 16
                    color: Theme.tok.fgMuted
                }
                Column {
                    x: 52
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - 52 - stop.width - 16

                    Label {
                        width: parent.width
                        text: modelData.what
                        font.pixelSize: Theme.fs(13)
                        font.weight: Font.DemiBold
                    }
                    Label {
                        width: parent.width
                        text: DesktopEntries.heuristicLookup(modelData.app)?.name ?? modelData.app
                        font.pixelSize: Theme.fs(11)
                        color: Theme.tok.fgFaint
                    }
                }
                Rectangle {
                    id: stop

                    anchors.right: parent.right
                    anchors.rightMargin: 6
                    anchors.verticalCenter: parent.verticalCenter
                    width: stopLabel.implicitWidth + 20
                    height: 28
                    radius: 9
                    color: Qt.alpha(Theme.tok.urgent, Theme.dark ? .22 : .16)

                    Hit {
                        anchors.fill: parent
                        onClicked: Pocod.call("portal.stop", { id: modelData.id })
                    }
                    Label {
                        id: stopLabel

                        anchors.centerIn: parent
                        text: "Stop"
                        font.pixelSize: Theme.fs(12)
                        font.weight: Font.Bold
                        color: Theme.tok.urgent
                    }
                }
            }
        }
        Label {
            visible: Privacy.uses.length === 0 && Pocod.casts.length === 0
            x: 16
            width: parent.width - 32
            height: 44
            verticalAlignment: Text.AlignVCenter
            text: "Nothing uses the screen, a camera or the microphone"
            font.pixelSize: Theme.fs(13)
            color: Theme.tok.fgFaint
            elide: Text.ElideRight
        }
        Repeater {
            model: Privacy.uses

            Item {
                required property var modelData

                x: 8
                width: column.width - 16
                height: 44

                Icon {
                    x: 10
                    anchors.verticalCenter: parent.verticalCenter
                    icon: Privacy.icon(modelData.kind)
                    size: 16
                    filled: true
                    color: Privacy.tint(modelData.kind)
                }
                Label {
                    x: 38
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - 48 - kind.implicitWidth
                    text: modelData.app
                    font.pixelSize: Theme.fs(13)
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                }
                Label {
                    id: kind

                    anchors.right: parent.right
                    anchors.rightMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    text: Privacy.label(modelData.kind)
                    font.pixelSize: Theme.fs(12)
                    color: Theme.tok.fgFaint
                }
            }
        }
        Label {
            x: 18
            width: parent.width - 36
            height: 30
            verticalAlignment: Text.AlignVCenter
            text: "Always-allowed apps are listed in Settings › Privacy."
            font.pixelSize: Theme.fs(11)
            color: Theme.tok.fgFaint
            elide: Text.ElideRight
        }
    }
}
