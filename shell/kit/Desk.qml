import QtQuick
import QtQuick.Window
import Quickshell
import qs

// appearance.wallpaper, or "blooms" (the desk on every board) when it is "". The wallpaper
// layer and the lock screen both draw it.
Rectangle {
    id: root

    property string path: Pocod.config.appearance?.wallpaper ?? ""
    // Another skin's desk, for a preview of it.
    property var desk: Theme.tok.desk

    color: desk.base

    Canvas {
        id: blooms

        readonly property var desk: root.desk

        anchors.fill: parent
        visible: root.path === ""
        onDeskChanged: requestPaint()
        onPaint: {
            const ctx = getContext("2d");
            // The boards draw the blooms on a 1152 px desk; scale them with the screen.
            const k = width / 1152;
            ctx.clearRect(0, 0, width, height);
            for (const b of desk.blooms) {
                const rx = b.rx * k, ry = b.ry * k;
                const g = ctx.createRadialGradient(0, 0, 0, 0, 0, rx);
                g.addColorStop(0, b.color);
                g.addColorStop(0.7, Qt.alpha(b.color, 0));
                ctx.save();
                ctx.translate(b.x * width, b.y * height);
                ctx.scale(1, ry / rx);
                ctx.fillStyle = g;
                ctx.fillRect(-rx, -rx, 2 * rx, 2 * rx);
                ctx.restore();
            }
        }
    }

    Image {
        anchors.fill: parent
        visible: root.path !== ""
        source: root.path === "" ? "" : "file://" + root.path.replace(/^~/, Quickshell.env("HOME"))
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        sourceSize: Qt.size(width * Screen.devicePixelRatio, height * Screen.devicePixelRatio)
    }
}
