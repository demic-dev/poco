import QtQuick
import Quickshell
import Quickshell.Wayland

// appearance.wallpaper, or "blooms" (the desk on every board) when it is "".
Variants {
    model: Quickshell.screens

    PanelWindow {
        id: window

        required property var modelData
        readonly property string path: Pocod.config.appearance?.wallpaper ?? ""

        screen: modelData
        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.layer: WlrLayer.Background
        WlrLayershell.namespace: "poco-wallpaper"
        color: Theme.tok.desk.base

        Canvas {
            id: blooms

            readonly property var desk: Theme.tok.desk

            anchors.fill: parent
            visible: window.path === ""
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
            visible: window.path !== ""
            source: window.path === "" ? "" : "file://" + window.path.replace(/^~/, Quickshell.env("HOME"))
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            sourceSize: Qt.size(width * window.devicePixelRatio, height * window.devicePixelRatio)
        }
    }
}
