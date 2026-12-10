import QtQuick
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Services.Pipewire
import Quickshell.Wayland
import Quickshell.Widgets
import qs.kit

// The OSD (boards HNotify, HMedia): bottom centre, says what a key just changed (volume, the mic,
// brightness, keyboard backlight, the track) and goes soon after. Muted keeps the level, in grey.
// Media keys come as `poco ui surface=media do=toggle|next|prev`. A headset connecting shows
// here too (board HHeadphones' peek, drawn as the OSD): its name, where the sound is, its battery.
// A keyboard layout switch shows the new layout's name, in the headset's shape.
PanelWindow {
    id: root

    property string icon: "volume"
    property int level: 0
    property bool muted: false
    property bool showing: false
    // A media key: says what happened to the track, for 1.5 s instead of 1.2.
    property string media: ""
    // The headset that just connected, shown for 3 s.
    property var headset: null
    // The keyboard layout that was just switched to, shown for 1.5 s.
    property string layout: ""
    // The layouts of the last niri event, to tell a switch from a change of the list.
    property var lastLayouts: null
    // The level pill's width (icon 22, track 200, value 30, gaps 14, padding 16), which every
    // OSD shares.
    readonly property int pillWidth: 312
    // While a volume slider shows (Controls, or the volume popup), it says the level already.
    property bool quiet: false

    readonly property var sink: Pipewire.defaultAudioSink

    function show(icon, level, muted) {
        root.icon = icon;
        root.level = level;
        root.muted = muted;
        media = "";
        headset = null;
        layout = "";
        showing = true;
        hold.interval = Theme.tok.osdHold;
        hold.restart();
    }

    function showMedia(what) {
        media = what;
        headset = null;
        layout = "";
        showing = true;
        hold.interval = 1500;
        hold.restart();
    }

    function showLayout(name) {
        media = "";
        headset = null;
        layout = name;
        showing = true;
        hold.interval = 1500;
        hold.restart();
    }

    // 22 px from the bottom, with room above the pill for its shadow.
    anchors.bottom: true
    implicitWidth: pill.width + 120
    implicitHeight: 30 + pill.height + 22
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

    Instantiator {
        model: Bluetooth.devices

        Connections {
            required property var modelData

            target: modelData

            function onConnectedChanged() {
                if (!modelData.connected || !(modelData.icon ?? "").startsWith("audio"))
                    return;
                root.media = "";
                root.layout = "";
                root.headset = modelData;
                root.showing = true;
                hold.interval = 3000;
                hold.restart();
            }
        }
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

    // Brightness, keyboard backlight and the mic's keys, through pocod.
    Connections {
        target: Pocod

        function onEvent(msg) {
            if (msg.event === "osd")
                root.show(msg.icon, msg.level, msg.muted ?? false);
            else if (msg.event === "niri" && msg.layouts) {
                const last = root.lastLayouts;
                root.lastLayouts = msg.layouts;
                const name = msg.layouts.names[msg.layouts.current] ?? "";
                if (last !== null && name !== "" && JSON.stringify(last.names) === JSON.stringify(msg.layouts.names) && last.current !== msg.layouts.current)
                    root.showLayout(name);
            } else if (msg.event === "ui" && msg.surface === "media" && Media.active) {
                Media.act(msg.do ?? "toggle");
                root.showMedia(msg.do ?? "toggle");
            }
        }
    }

    Timer {
        id: hold

        onTriggered: root.showing = false
    }

    Surface {
        id: pill

        x: (parent.width - width) / 2
        y: parent.height - 22 - height
        width: root.pillWidth
        height: root.media !== "" ? mediaRow.implicitHeight + 24 : 52
        radius: root.media !== "" ? 20 : 26
        opacity: root.showing ? 1 : 0

        Behavior on opacity {
            NumberAnimation {
                duration: root.showing ? Theme.ms("quick") : Theme.ms("base")
                easing.type: Easing.BezierSpline
                easing.bezierCurve: root.showing ? Theme.tok.curveEnter : Theme.tok.curveExit
            }
        }

        // The track that a media key moved to, or paused.
        Row {
            id: mediaRow

            visible: root.media !== ""
            x: 12
            anchors.verticalCenter: parent.verticalCenter
            spacing: 12

            // A Rectangle's clip is square: this one cuts the art to its rounded corners.
            ClippingRectangle {
                width: 48
                height: 48
                radius: 4
                color: "transparent"

                Rectangle {
                    anchors.fill: parent
                    gradient: Gradient {
                        GradientStop {
                            position: 0
                            color: Qt.alpha(Theme.tok.accent, Theme.skin === "glass" ? .95 : .6)
                        }
                        GradientStop {
                            position: 1
                            color: Qt.alpha(Theme.tok.accent, Theme.skin === "glass" ? .45 : .2)
                        }
                    }
                }

                Icon {
                    anchors.centerIn: parent
                    visible: osdArt.status !== Image.Ready
                    icon: "music"
                    size: 22
                    color: "#FFFFFF"
                }
                Image {
                    id: osdArt

                    anchors.fill: parent
                    source: Media.active?.trackArtUrl ?? ""
                    fillMode: Image.PreserveAspectCrop
                    sourceSize: Qt.size(96, 96)
                }
            }
            Column {
                anchors.verticalCenter: parent.verticalCenter
                width: root.pillWidth - 12 - 48 - 12 - 16
                spacing: 8

                Row {
                    width: parent.width
                    spacing: 12

                    Column {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - 28
                        spacing: 0

                        Label {
                            width: parent.width
                            text: Media.active?.trackTitle ?? ""
                            font.pixelSize: Theme.fs(14)
                            font.weight: Font.Bold
                        }
                        Label {
                            width: parent.width
                            visible: text !== ""
                            text: Media.active?.trackArtist ?? ""
                            font.pixelSize: Theme.fs(12)
                            color: Theme.tok.fgMuted
                        }
                    }
                    Icon {
                        anchors.verticalCenter: parent.verticalCenter
                        icon: root.media === "next" ? "next" : root.media === "prev" ? "prev" : Media.active?.isPlaying ? "play" : "pause"
                        size: 16
                        color: Theme.tok.accent
                    }
                }
                Rectangle {
                    width: parent.width
                    height: 4
                    radius: 2
                    color: Theme.tok.lineStrong

                    Rectangle {
                        width: parent.width * Math.min(1, (Media.active?.position ?? 0) / Math.max(1, Media.active?.length ?? 1))
                        height: parent.height
                        radius: 2
                        color: Theme.tok.accent
                    }
                }
            }
        }

        // The headset: its icon, its name over where the sound is, and its battery.
        Row {
            id: headsetRow

            readonly property int battery: root.headset?.batteryAvailable ? Math.round(root.headset.battery * 100) : -1
            // AirPods through Tether: each bud's level, the lower one coloured.
            readonly property var pods: root.headset && Pocod.phone.airpods.address && Pocod.phone.airpods.address.toLowerCase() === root.headset.address.toLowerCase() ? Pocod.phone.airpods : null
            readonly property int low: pods ? Math.min(...[pods.left, pods.right].filter(l => l >= 0), 100) : battery

            visible: root.media === "" && root.headset !== null && root.layout === ""
            x: 16
            width: root.pillWidth - 32
            anchors.verticalCenter: parent.verticalCenter
            spacing: 14

            Icon {
                anchors.verticalCenter: parent.verticalCenter
                icon: root.headset ? Devices.icon(root.headset) : "headphones"
                size: 22
                color: Theme.tok.fg
            }
            Column {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - 22 - 14 - (headsetBattery.visible ? headsetBattery.width + 14 : 0)

                Label {
                    width: parent.width
                    text: root.headset?.name ?? ""
                    font.pixelSize: Theme.fs(14)
                    font.weight: Font.DemiBold
                }
                Label {
                    width: parent.width
                    // The sink is named after the device once PipeWire has moved the sound to it.
                    text: (root.headset && (root.sink?.description ?? "").includes(root.headset.name) ? "Sound moved here" : "Connected") + (headsetRow.pods?.mode ? ", " + ({ off: "off", transparency: "transparency", adaptive: "adaptive", anc: "noise cancel" })[headsetRow.pods.mode] : "")
                    font.pixelSize: Theme.fs(12)
                    color: Theme.tok.fgFaint
                }
            }
            Label {
                id: headsetBattery

                anchors.verticalCenter: parent.verticalCenter
                visible: headsetRow.pods ? headsetRow.pods.left >= 0 || headsetRow.pods.right >= 0 : headsetRow.battery >= 0
                width: Math.max(40, implicitWidth)
                horizontalAlignment: Text.AlignRight
                text: headsetRow.pods ? [headsetRow.pods.left >= 0 ? "L" + headsetRow.pods.left : "", headsetRow.pods.right >= 0 ? "R" + headsetRow.pods.right : ""].filter(x => x).join(" ") : headsetRow.battery + "%"
                font.family: Theme.tok.fontMono
                font.pixelSize: Theme.fs(14)
                color: headsetRow.low <= 20 ? Theme.tok.urgent : Theme.tok.fg
            }
        }

        // The keyboard layout: its icon, its name over what it is.
        Row {
            id: layoutRow

            visible: root.media === "" && root.layout !== ""
            x: 16
            width: root.pillWidth - 32
            anchors.verticalCenter: parent.verticalCenter
            spacing: 14

            Icon {
                anchors.verticalCenter: parent.verticalCenter
                icon: "keyboard"
                size: 22
                color: Theme.tok.fg
            }
            Column {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - 22 - 14

                Label {
                    width: parent.width
                    text: root.layout
                    font.pixelSize: Theme.fs(14)
                    font.weight: Font.DemiBold
                }
                Label {
                    width: parent.width
                    text: "Keyboard layout"
                    font.pixelSize: Theme.fs(12)
                    color: Theme.tok.fgFaint
                }
            }
        }

        Row {
            id: row

            visible: root.media === "" && root.headset === null && root.layout === ""
            x: 16
            anchors.verticalCenter: parent.verticalCenter
            spacing: 14

            Icon {
                anchors.verticalCenter: parent.verticalCenter
                icon: root.icon
                level: root.level
                size: 22
                color: root.muted ? Theme.tok.fgFaint : Theme.tok.fg
            }

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 200
                height: 8
                radius: 4
                color: Theme.tok.lineStrong

                Rectangle {
                    width: parent.width * Math.min(root.level, 100) / 100
                    height: parent.height
                    radius: 4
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
                width: 30
                horizontalAlignment: Text.AlignRight
                text: root.level
                font.family: Theme.tok.fontMono
                font.pixelSize: Theme.fs(14)
                color: root.muted ? Theme.tok.fgFaint : Theme.tok.fg
            }
        }
    }
}
