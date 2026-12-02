import QtQuick
import QtQuick.Effects
import Quickshell
import qs
import "icons.js" as Icons

// An app's icon (a theme name, a desktop entry id, a path or a URL), as HBarExpand says:
// a symbolic icon is recoloured to `color`, a full-colour one is shown desaturated.
// Falls back to the canvas's icon of that name (pocod's own notifications use those), else `fallback`.
Item {
    id: root

    property string source
    property string fallback: "bell"
    property real size: 18
    property color color: Theme.tok.fg

    readonly property string name: {
        if (source === "" || source.startsWith("/") || source.includes("://"))
            return "";
        return DesktopEntries.heuristicLookup(source)?.icon || source;
    }
    readonly property string symbolic: name !== "" ? Quickshell.iconPath(name + "-symbolic", true) : ""
    readonly property string path: {
        if (symbolic !== "")
            return symbolic;
        if (source.startsWith("/"))
            return "file://" + source;
        if (source.includes("://"))
            return source;
        return name !== "" ? Quickshell.iconPath(name, true) : "";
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

    // Symbolic: the image only shapes a block of the colour.
    Rectangle {
        anchors.fill: parent
        visible: image.status === Image.Ready && root.symbolic !== ""
        color: root.color
        layer.enabled: true
        layer.effect: MultiEffect {
            maskEnabled: true
            maskSource: image
        }
    }

    MultiEffect {
        anchors.fill: parent
        visible: image.status === Image.Ready && root.symbolic === ""
        source: image
        saturation: -1
    }

    Icon {
        anchors.fill: parent
        visible: image.status !== Image.Ready
        icon: Icons.set[root.source] ? root.source : root.fallback
        size: root.size
        color: root.color
    }
}
