import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.kit

// After mod+z (board Interaction-map): a pill at the bottom centre says what came back, and
// offers to redo it with mod+shift+z. After a redo it says what was done again.
PanelWindow {
    id: root

    property string text: ""
    property bool redo: false
    property bool showing: false

    anchors.bottom: true
    implicitWidth: pill.width + 120
    implicitHeight: 30 + 40 + 22
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "poco-osd"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    mask: Region {
        item: root.showing ? pill : null
    }
    visible: pill.opacity > 0
    BackgroundEffect.blurRegion: Region {
        item: pill
        radius: pill.height / 2
    }

    Connections {
        target: Pocod

        function onEvent(msg) {
            if (msg.event !== "undone")
                return;
            root.text = msg.text;
            root.redo = msg.redo;
            root.showing = true;
            hold.restart();
        }
    }

    Timer {
        id: hold

        interval: 4000
        onTriggered: root.showing = false
    }

    Surface {
        id: pill

        x: (parent.width - width) / 2
        y: parent.height - 22 - height
        width: row.implicitWidth + (root.redo ? 22 : 28)
        height: 40
        radius: 20
        opacity: root.showing ? 1 : 0

        Behavior on opacity {
            NumberAnimation {
                duration: root.showing ? Theme.ms("quick") : Theme.ms("base")
                easing.type: Easing.BezierSpline
                easing.bezierCurve: root.showing ? Theme.tok.curveEnter : Theme.tok.curveExit
            }
        }

        Row {
            id: row

            x: 14
            anchors.verticalCenter: parent.verticalCenter
            spacing: 10

            Icon {
                anchors.verticalCenter: parent.verticalCenter
                icon: "restart"
                size: 15
                color: Theme.tok.fgMuted
            }
            Label {
                anchors.verticalCenter: parent.verticalCenter
                text: root.text
                font.pixelSize: Theme.fs(13)
            }
            Rectangle {
                visible: root.redo
                anchors.verticalCenter: parent.verticalCenter
                width: redoRow.implicitWidth + 20
                height: 26
                radius: 13
                color: Theme.tok.bgField

                Hit {
                    anchors.fill: parent
                    onClicked: Pocod.call("redo", {})
                }
                Row {
                    id: redoRow

                    anchors.centerIn: parent
                    spacing: 6

                    Label {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Redo"
                        font.pixelSize: Theme.fs(12)
                        font.weight: Font.DemiBold
                    }
                    Key {
                        anchors.verticalCenter: parent.verticalCenter
                        keys: "mod+shift+z"
                    }
                }
            }
        }
    }
}
