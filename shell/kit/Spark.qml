import QtQuick
import QtQuick.Shapes
import qs

// A sparkline (boards HActivity, HServices): `values` from left to right, scaled to `max`
// (the largest value when 0), with the area under it filled.
Shape {
    id: root

    property var values: []
    property real max: 0
    property color line: Theme.skin === "glass" ? Theme.tok.accent : Qt.alpha(Theme.tok.fg, .8)
    property color fill: Theme.skin === "glass" ? Qt.alpha(Theme.tok.accent, Theme.dark ? .18 : .14) : Qt.alpha(Theme.tok.fg, .08)
    property real lineWidth: 1.5

    readonly property real ceiling: max > 0 ? max : Math.max(1, ...values)
    readonly property var points: values.length < 2 ? [] : values.map((v, i) => Qt.point(i * width / (values.length - 1), height - 1 - Math.max(0, Math.min(1, v / ceiling)) * (height - 3)))

    preferredRendererType: Shape.CurveRenderer

    ShapePath {
        strokeWidth: 0
        strokeColor: "transparent"
        fillColor: root.fill

        PathPolyline {
            path: root.points.length > 0 ? root.points.concat([Qt.point(root.width, root.height), Qt.point(0, root.height)]) : []
        }
    }
    ShapePath {
        strokeWidth: root.lineWidth
        strokeColor: root.line
        fillColor: "transparent"
        joinStyle: ShapePath.RoundJoin

        PathPolyline {
            path: root.points
        }
    }
}
