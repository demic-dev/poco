import QtQuick
import QtQuick.Effects
import Quickshell
import qs

// An app's icon (a theme name, a desktop entry id or a path) in one colour, as status
// icons are on the boards. Falls back to one of the canvas's icons.
Item {
    id: root

    property string source
    property string fallback: "bell"
    property real size: 18
    property color color: Theme.tok.fg

    readonly property string path: {
        if (source === "")
            return "";
        if (source.startsWith("/"))
            return "file://" + source;
        if (source.startsWith("file://"))
            return source;
        const entry = DesktopEntries.heuristicLookup(source);
        return Quickshell.iconPath(entry?.icon || source, true);
    }

    implicitWidth: size
    implicitHeight: size

    Image {
        id: image

        anchors.fill: parent
        source: root.path
        sourceSize: Qt.size(root.size * 2, root.size * 2)
        visible: false
        layer.enabled: true
    }

    // The image only shapes a block of the colour.
    Rectangle {
        anchors.fill: parent
        visible: image.status === Image.Ready
        color: root.color
        layer.enabled: true
        layer.effect: MultiEffect {
            maskEnabled: true
            maskSource: image
        }
    }

    Icon {
        anchors.fill: parent
        visible: image.status !== Image.Ready
        icon: root.fallback
        size: root.size
        color: root.color
    }
}
