import QtQuick
import qs

// A click area: the hand cursor, and the hover tint (darker while held) over what it covers, in the parent's shape.
MouseArea {
    id: root

    property real radius: parent?.radius ?? 0

    hoverEnabled: true
    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor

    Rectangle {
        anchors.fill: parent
        radius: root.radius
        color: root.pressed ? Theme.tok.press : root.containsMouse && root.enabled ? Theme.tok.hover : "transparent"
    }
}
