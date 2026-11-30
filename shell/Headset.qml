import QtQuick
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Services.Pipewire
import Quickshell.Wayland
import qs.kit

// A headset connects (board HHeadphones): a peek drops below the top strip with its name and
// battery, then folds into the strip's headphones icon after four seconds. Without LibrePods
// it shows one battery and no listening modes.
PanelWindow {
    id: root

    property var device: null
    property bool showing: false
    // Below the strip while it shows.
    property real top: 12

    readonly property bool glass: Theme.skin === "glass"
    readonly property int battery: device?.batteryAvailable ? Math.round(device.battery * 100) : -1
    readonly property var sink: Pipewire.defaultAudioSink

    anchors.top: true
    implicitWidth: 400 + 120
    implicitHeight: top + card.height + 60
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "poco-headset"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    mask: Region {
        item: root.showing ? card : null
    }
    visible: card.opacity > 0
    BackgroundEffect.blurRegion: Region {
        item: card
        radius: card.radius
    }

    Instantiator {
        model: Bluetooth.devices

        Connections {
            required property var modelData

            target: modelData

            function onConnectedChanged() {
                if (!modelData.connected || !(modelData.icon ?? "").startsWith("audio"))
                    return;
                root.device = modelData;
                root.showing = true;
                hold.restart();
            }
        }
    }

    PwObjectTracker {
        objects: [root.sink]
    }

    Timer {
        id: hold

        interval: 4000
        onTriggered: root.showing = false
    }

    Surface {
        id: card

        x: (parent.width - width) / 2
        y: root.showing ? root.top : root.top - Theme.px(8)
        width: 400
        height: content.implicitHeight + 36
        radius: root.glass ? 20 : 24
        opacity: root.showing ? 1 : 0

        Behavior on y {
            NumberAnimation {
                duration: Theme.ms("base")
                easing.type: Easing.BezierSpline
                easing.bezierCurve: root.showing ? Theme.tok.curveEnter : Theme.tok.curveExit
            }
        }
        Behavior on opacity {
            NumberAnimation {
                duration: root.showing ? Theme.ms("base") : Theme.ms("slow")
            }
        }

        MouseArea {
            cursorShape: Qt.PointingHandCursor
            anchors.fill: parent
            onClicked: root.showing = false
        }

        Column {
            id: content

            x: 18
            y: 18
            width: parent.width - 36
            spacing: 16

            Row {
                width: parent.width
                spacing: 12

                Rectangle {
                    width: 40
                    height: 40
                    radius: 12
                    color: root.glass ? Theme.tok.accent : (Theme.dark ? Qt.rgba(1, 1, 1, .14) : Theme.rgba(20, 22, 28, .10))

                    Icon {
                        anchors.centerIn: parent
                        icon: "headphones"
                        size: 19
                        color: root.glass ? Theme.tok.onAccent : Theme.tok.fg
                    }
                }
                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - 52

                    Label {
                        width: parent.width
                        text: root.device?.name ?? ""
                        font.pixelSize: 15
                        font.weight: root.glass ? Font.Bold : Font.DemiBold
                    }
                    Label {
                        width: parent.width
                        // The sink is named after the device once PipeWire has moved the sound to it.
                        text: root.device && (root.sink?.description ?? "").includes(root.device.name) ? "Sound moved here" : "Connected"
                        font.pixelSize: 12
                        color: Theme.tok.fgFaint
                    }
                }
            }

            // The board's per-bud tiles need LibrePods; BlueZ knows one battery.
            Rectangle {
                visible: root.battery >= 0
                width: parent.width
                height: batteryColumn.implicitHeight + 24
                radius: 16
                color: Theme.tok.bgField

                Column {
                    id: batteryColumn

                    x: 10
                    y: 12
                    width: parent.width - 20
                    spacing: 6

                    Label {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: "Battery"
                        font.pixelSize: 12
                        font.weight: Font.Bold
                        color: Theme.tok.fgMuted
                    }
                    Label {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: root.battery + "%"
                        font.pixelSize: 22
                        font.weight: root.glass ? Font.Normal : Font.Light
                    }
                    Rectangle {
                        width: parent.width
                        height: 4
                        radius: 2
                        color: root.glass ? (Theme.dark ? Qt.rgba(1, 1, 1, .12) : Theme.rgba(20, 24, 40, .10)) : (Theme.dark ? Qt.rgba(1, 1, 1, .10) : Theme.rgba(20, 22, 28, .10))

                        Rectangle {
                            width: parent.width * Math.max(0, root.battery) / 100
                            height: 4
                            radius: 2
                            color: root.battery <= 20 ? Theme.tok.urgent : root.glass ? Theme.tok.accent : Theme.tok.fgMuted
                        }
                    }
                }
            }
        }
    }
}
