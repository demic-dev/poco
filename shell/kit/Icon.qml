import QtQuick
import QtQuick.Shapes
import "icons.js" as Icons

// An icon from the canvas's set, drawn from its 24 px paths in one colour.
// level dims the arcs of wifi and volume and fills the battery, as on the boards.
Item {
    id: root

    property string icon: "alert"
    property real size: 24
    property color color: "white"
    // The filled parts only: the battery's charge.
    property color fillColor: color
    property int level: 100

    implicitWidth: size
    implicitHeight: size

    Repeater {
        model: Icons.elements(root.icon, root.level)

        Shape {
            required property var modelData

            width: 24
            height: 24
            scale: root.size / 24
            transformOrigin: Item.TopLeft
            opacity: modelData.opacity
            preferredRendererType: Shape.CurveRenderer

            ShapePath {
                fillColor: modelData.fill ? root.fillColor : "transparent"
                strokeColor: modelData.stroke ? root.color : "transparent"
                strokeWidth: modelData.stroke ? modelData.width : -1
                capStyle: ShapePath.RoundCap
                joinStyle: ShapePath.RoundJoin

                PathSvg {
                    path: modelData.d
                }
            }
        }
    }
}
