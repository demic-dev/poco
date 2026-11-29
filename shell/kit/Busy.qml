import QtQuick
import QtQuick.Shapes
import qs

// A field's outline while something is being checked: a quarter of it in the accent,
// travelling round the rounded border. Lay it over the field with the field's radius.
Shape {
    id: root

    property bool running: false
    property real radius: 0
    property real stroke: 2
    readonly property real perimeter: 2 * (width + height) - (8 - 2 * Math.PI) * radius

    visible: running

    ShapePath {
        id: path

        strokeColor: Theme.tok.accent
        strokeWidth: root.stroke
        fillColor: "transparent"
        capStyle: ShapePath.RoundCap
        strokeStyle: ShapePath.DashLine
        // The pattern is one lap long, in units of the stroke width.
        dashPattern: [root.perimeter * 0.25 / root.stroke, root.perimeter * 0.75 / root.stroke]

        NumberAnimation on dashOffset {
            running: root.running
            loops: Animation.Infinite
            from: root.perimeter / root.stroke
            to: 0
            duration: 1200
        }

        PathRectangle {
            x: root.stroke / 2
            y: root.stroke / 2
            width: root.width - root.stroke
            height: root.height - root.stroke
            radius: Math.max(0, root.radius - root.stroke / 2)
        }
    }
}
