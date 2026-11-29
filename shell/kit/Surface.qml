import QtQuick
import QtQuick.Effects
import qs

// A panel as the boards draw it: the frosted surface, a hairline border and the skin's shadow.
// Children go inside; `body` is the rounded rectangle, for blur and input regions.
Item {
    id: root

    default property alias content: body.data
    property alias body: body
    property real radius: Theme.tok.rBox
    property bool shadow: true

    RectangularShadow {
        anchors.fill: body
        visible: root.shadow
        radius: root.radius
        offset.y: Theme.tok.shadow.y
        blur: Theme.tok.shadow.blur
        color: Theme.tok.shadow.color
    }

    Rectangle {
        id: body

        anchors.fill: parent
        radius: root.radius
        color: Theme.tok.surface
        border.width: 1
        border.color: Theme.tok.line
    }
}
