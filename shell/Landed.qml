import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.kit

// Where you landed (board HWindows): after a switch of workspace, its number, name and place
// among its screen's workspaces, for 600 ms in the middle of the screen.
PanelWindow {
    id: root

    // A switch made from the strip (the pointer is on it) already shows where it went.
    property bool quiet: false
    property var shown: null
    property var focusedId: null

    readonly property var focused: Pocod.niri.workspaces.find(w => w.is_focused) ?? null
    readonly property var siblings: shown ? Pocod.niri.workspaces.filter(w => w.output === shown.output).sort((a, b) => a.idx - b.idx) : []

    // ponytail: niri doesn't say what switched the workspace, so a touchpad swipe shows the pill
    // too; hide it for gestures once niri's IPC reports the cause.
    onFocusedChanged: {
        const id = focused?.id ?? null;
        const moved = focusedId !== null && id !== null && id !== focusedId;
        focusedId = id;
        if (!moved || quiet || Pocod.niri.overview)
            return;
        shown = focused;
        hold.restart();
    }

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
    visible: pill.opacity > 0
    BackgroundEffect.blurRegion: Region {
        item: pill
        radius: 18
    }

    Timer {
        id: hold

        interval: 600
    }

    Surface {
        id: pill

        anchors.centerIn: parent
        width: row.implicitWidth + 40
        height: 52
        radius: 18
        opacity: hold.running ? 1 : 0

        Behavior on opacity {
            NumberAnimation {
                duration: hold.running ? Theme.ms("quick") : Theme.ms("base")
                easing.type: Easing.BezierSpline
                easing.bezierCurve: hold.running ? Theme.tok.curveEnter : Theme.tok.curveExit
            }
        }

        Row {
            id: row

            anchors.centerIn: parent
            spacing: 12

            Label {
                anchors.verticalCenter: parent.verticalCenter
                text: root.shown?.idx ?? ""
                font.family: Theme.tok.fontMono
                font.pixelSize: 20
                font.weight: Font.Bold
                color: Theme.tok.fgFaint
            }
            Label {
                anchors.verticalCenter: parent.verticalCenter
                visible: text !== ""
                text: root.shown?.name ?? ""
                font.pixelSize: 18
                font.weight: Font.Bold
            }
            Row {
                anchors.verticalCenter: parent.verticalCenter
                spacing: 4

                Repeater {
                    model: root.siblings

                    Rectangle {
                        required property var modelData

                        width: modelData.id === root.shown?.id ? 16 : 6
                        height: 6
                        radius: 3
                        color: modelData.id === root.shown?.id ? Theme.tok.fg : Theme.tok.lineStrong
                    }
                }
            }
        }
    }
}
