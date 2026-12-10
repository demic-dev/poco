import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.kit

// A short card in the middle of the screen (board HEdge), for news that needs no answer and
// no history: a monitor unplugged. `poco ui surface=card icon=… title=… body=…`; 3 s.
PanelWindow {
    id: root

    property var card: null

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "poco-osd"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    mask: Region {}
    visible: box.opacity > 0
    BackgroundEffect.blurRegion: Region {
        item: box
        radius: Theme.tok.rBox
    }

    Connections {
        target: Pocod

        function onEvent(msg) {
            if (msg.event !== "ui" || msg.surface !== "card")
                return;
            root.card = msg;
            hold.restart();
        }
    }

    Timer {
        id: hold

        interval: 3000
    }

    Surface {
        id: box

        anchors.centerIn: parent
        width: 380
        height: row.implicitHeight + 32
        opacity: hold.running ? 1 : 0

        Behavior on opacity {
            NumberAnimation {
                duration: hold.running ? Theme.ms("base") : Theme.ms("quick")
                easing.type: Easing.BezierSpline
                easing.bezierCurve: hold.running ? Theme.tok.curveEnter : Theme.tok.curveExit
            }
        }

        Row {
            id: row

            x: 16
            y: 16
            width: parent.width - 32
            spacing: 12

            Rectangle {
                width: 34
                height: 34
                radius: 10
                color: Theme.tok.bgField

                Icon {
                    anchors.centerIn: parent
                    icon: root.card?.icon ?? "alert"
                    size: 17
                    color: Theme.tok.fg
                }
            }
            Column {
                width: parent.width - 46
                spacing: 3

                Label {
                    width: parent.width
                    text: root.card?.title ?? ""
                    font.weight: Font.DemiBold
                }
                Label {
                    width: parent.width
                    text: root.card?.body ?? ""
                    wrapMode: Text.Wrap
                    elide: Text.ElideNone
                    font.pixelSize: Theme.fs(13)
                    lineHeight: 19
                    lineHeightMode: Text.FixedHeight
                    color: Theme.tok.fgMuted
                }
            }
        }
    }
}
