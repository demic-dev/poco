import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.kit

// Settings › Displays › Identify (`poco ui surface=identify`): each screen's number in its
// centre for 2 s, numbered left to right as the arrangement there is.
Scope {
    id: root

    readonly property var screens: [...Quickshell.screens].sort((a, b) => a.x - b.x || a.name.localeCompare(b.name))

    Connections {
        target: Pocod

        function onEvent(msg) {
            if (msg.event === "ui" && msg.surface === "identify")
                hold.restart();
        }
    }

    Timer {
        id: hold

        interval: 2000
    }

    Variants {
        model: root.screens

        PanelWindow {
            id: output

            required property var modelData

            screen: modelData
            anchors {
                top: true
                bottom: true
                left: true
                right: true
            }
            color: "transparent"
            exclusionMode: ExclusionMode.Ignore
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.namespace: "poco-osd"
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
            mask: Region {}
            visible: box.opacity > 0
            BackgroundEffect.blurRegion: Region {
                item: box
                radius: Theme.tok.rBox
            }

            Surface {
                id: box

                anchors.centerIn: parent
                width: 220
                height: 220
                opacity: hold.running ? 1 : 0

                Behavior on opacity {
                    NumberAnimation {
                        duration: hold.running ? Theme.ms("base") : Theme.ms("quick")
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: hold.running ? Theme.tok.curveEnter : Theme.tok.curveExit
                    }
                }

                Label {
                    anchors.centerIn: parent
                    text: root.screens.indexOf(output.modelData) + 1
                    font.pixelSize: Theme.fs(120)
                    font.weight: Font.Bold
                }
                DevMark {
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 12
                }
            }
        }
    }
}
