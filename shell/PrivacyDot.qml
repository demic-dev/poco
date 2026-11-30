import QtQuick
import Quickshell
import Quickshell.Wayland
import qs

// The privacy dot: top right, over everything, fullscreen windows too, while an app captures
// the screen, a camera or the microphone and the strip, which says so itself, is hidden.
PanelWindow {
    id: root

    property bool hidden: false

    anchors {
        top: true
        right: true
    }
    implicitWidth: 24
    implicitHeight: 20
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "poco-privacy"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    mask: Region {}
    visible: dot.opacity > 0

    Rectangle {
        id: dot

        x: 8
        y: 6
        width: 8
        height: 8
        radius: 4
        color: Privacy.color
        opacity: !root.hidden && Privacy.uses.length > 0 ? 1 : 0

        Behavior on opacity {
            NumberAnimation {
                duration: Theme.ms("base")
            }
        }
    }
}
