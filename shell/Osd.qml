import QtQuick
import Quickshell
import Quickshell.Services.Pipewire
import Quickshell.Wayland
import qs.kit

// The OSD (board HNotify): bottom centre, says what a key just changed (volume, brightness,
// keyboard backlight) and goes 1.2 s after the last change. Muted keeps the level, in grey.
PanelWindow {
    id: root

    property string icon: "volume"
    property int level: 0
    property bool muted: false
    property bool showing: false
    // While the Controls column is open its slider shows the volume already.
    property bool quiet: false

    readonly property var sink: Pipewire.defaultAudioSink

    function show(icon, level, muted) {
        root.icon = icon;
        root.level = level;
        root.muted = muted;
        showing = true;
        hold.restart();
    }

    // 22 px from the bottom, with room above the pill for its shadow.
    anchors.bottom: true
    implicitWidth: pill.width + 120
    implicitHeight: 30 + 42 + 22
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "poco-osd"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    mask: Region {}
    visible: pill.opacity > 0
    BackgroundEffect.blurRegion: Region {
        item: pill
        radius: pill.height / 2
    }

    PwObjectTracker {
        objects: [root.sink]
    }

    Connections {
        target: root.sink?.audio ?? null

        function onVolumeChanged() {
            if (!root.quiet)
                root.show("volume", Math.round(root.sink.audio.volume * 100), root.sink.audio.muted);
        }
        function onMutedChanged() {
            if (!root.quiet)
                root.show(root.sink.audio.muted ? "mute" : "volume", Math.round(root.sink.audio.volume * 100), root.sink.audio.muted);
        }
    }

    // Brightness and keyboard backlight keys, through pocod.
    Connections {
        target: Pocod

        function onEvent(msg) {
            if (msg.event === "osd")
                root.show(msg.icon, msg.level, false);
        }
    }

    Timer {
        id: hold

        interval: Theme.tok.osdHold
        onTriggered: root.showing = false
    }

    Surface {
        id: pill

        x: (parent.width - width) / 2
        y: 30
        width: row.implicitWidth + 26
        height: 42
        radius: 21
        opacity: root.showing ? 1 : 0

        Behavior on opacity {
            NumberAnimation {
                duration: root.showing ? Theme.ms("quick") : Theme.ms("base")
                easing.type: Easing.BezierSpline
                easing.bezierCurve: root.showing ? Theme.tok.curveEnter : Theme.tok.curveExit
            }
        }

        Row {
            id: row

            x: 12
            anchors.verticalCenter: parent.verticalCenter
            spacing: 12

            Icon {
                anchors.verticalCenter: parent.verticalCenter
                icon: root.icon
                level: root.level
                size: 18
                color: root.muted ? Theme.tok.fgFaint : Theme.tok.fg
            }

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 150
                height: 6
                radius: 3
                color: Theme.tok.lineStrong

                Rectangle {
                    width: parent.width * Math.min(root.level, 100) / 100
                    height: parent.height
                    radius: 3
                    color: root.muted ? Theme.tok.fgFaint : Theme.tok.accent

                    Behavior on width {
                        NumberAnimation {
                            duration: Theme.ms("quick")
                        }
                    }
                }
            }

            Label {
                anchors.verticalCenter: parent.verticalCenter
                width: 24
                horizontalAlignment: Text.AlignRight
                text: root.level
                font.family: Theme.tok.fontMono
                font.pixelSize: 12
                color: root.muted ? Theme.tok.fgFaint : Theme.tok.fg
            }
        }
    }
}
