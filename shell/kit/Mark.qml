import QtQuick
import QtQuick.Shapes
import qs

// The poco mark (canvas component Mark): a ring and the accent dot, drawn on 48 units.
Item {
    id: root

    property real size: 16

    readonly property bool calm: Theme.skin === "calm"

    function circle(cx, cy, r) {
        return `M ${cx - r} ${cy} a ${r} ${r} 0 1 0 ${2 * r} 0 a ${r} ${r} 0 1 0 ${-2 * r} 0`;
    }

    implicitWidth: size
    implicitHeight: size

    Shape {
        width: 48
        height: 48
        scale: root.size / 48
        transformOrigin: Item.TopLeft
        preferredRendererType: Shape.CurveRenderer

        ShapePath {
            fillColor: root.calm ? "transparent" : Qt.alpha(Theme.tok.accent, Theme.dark ? .16 : .12)
            strokeColor: Theme.tok.fg
            strokeWidth: root.calm ? 4 : 4.5
            PathSvg {
                path: root.circle(20, 22, 13)
            }
        }
        ShapePath {
            fillColor: Theme.tok.accent
            strokeColor: "transparent"
            PathSvg {
                path: root.circle(39, 38, 6)
            }
        }
        ShapePath {
            fillColor: root.calm ? "transparent" : Qt.rgba(1, 1, 1, .55)
            strokeColor: "transparent"
            PathSvg {
                path: root.circle(37.3, 36.1, 2)
            }
        }
    }
}
