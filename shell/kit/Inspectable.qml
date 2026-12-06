import QtQuick
import qs

// A piece the inspector can name: fills its parent and, only while inspecting, rings it on
// hover and picks it on click. `drawnBy` is the QML file under shell/ that draws it.
MouseArea {
    id: root

    property string name
    property string setting: ""
    property string drawnBy
    property string from: ""

    anchors.fill: parent
    z: 1000
    visible: Inspect.on
    hoverEnabled: true
    cursorShape: Qt.CrossCursor
    onClicked: {
        const p = root.mapToItem(null, root.width / 2, root.height);
        Inspect.pick({ name: root.name, setting: root.setting, drawnBy: root.drawnBy, data: root.from, x: p.x, y: p.y });
    }

    Rectangle {
        anchors.fill: parent
        anchors.margins: -2
        radius: (root.parent?.radius ?? 0) + 2
        color: root.containsMouse ? Qt.alpha(Theme.tok.accent, .12) : "transparent"
        border.width: root.containsMouse || Inspect.picked?.name === root.name ? 1.5 : 0
        border.color: Theme.tok.accent
    }
}
