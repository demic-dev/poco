import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.kit

// The capture bar (board HCapture): `poco ui surface=capture`, `kind=video` for recording,
// `now=region` or `now=window` for a screenshot without the bar. Tab switches screenshot and
// video, 1 2 3 pick region, window or screen, one letter per option (d delay, p pointer; m
// mic, a system audio), ↵ captures, Esc closes. Delay lasts until the shell restarts; pointer,
// mic and system are config.toml's [capture], so Settings › Screenshots & recording shows the
// same choice. A recording counts down capture.countdown seconds.
// If pocod can't capture, the bar comes back and says why.
PanelWindow {
    id: root

    property bool open: false
    property bool video: false
    property int target: 0
    property int delay: 0
    property bool pointer: Pocod.config.capture?.pointer ?? false
    property bool mic: Pocod.config.capture?.mic ?? true
    property bool system: Pocod.config.capture?.system ?? true
    property string why: ""

    readonly property bool glass: Theme.skin === "glass"
    readonly property var targets: [["Region", "region"], ["Window", "window"], ["Screen", "monitor"]]
    readonly property var delays: [0, 3, 5]
    readonly property color tint: Qt.alpha(Theme.tok.accent, Theme.dark ? .2 : .12)

    // Region goes through the selector first; a screenshot's delay counts down on screen.
    function capture() {
        open = false;
        const wait = video ? (Pocod.config.capture?.countdown ?? 3) : delay;
        if (target === 0)
            select.selectRegion(wait);
        else
            select.countdown(null, wait);
    }

    function send(region) {
        const op = video ? "capture.record" : "capture.shot";
        const fields = { target: ["region", "window", "screen"][target], output: select.screen.name, pointer: pointer, mic: mic, system: system };
        if (region)
            fields.region = { output: select.screen.name, x: Math.round(region.x), y: Math.round(region.y), width: Math.round(region.width), height: Math.round(region.height) };
        Pocod.call(op, fields, reply => {
            if (reply.disabled || reply.error) {
                root.why = (reply.why ?? reply.error) + ".";
                reopen();
            }
        });
    }

    function reopen() {
        open = true;
        keys.forceActiveFocus();
    }

    anchors.top: true
    implicitWidth: bar.width + 120
    implicitHeight: bar.height + 8 + 30 + 40
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    visible: open
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "poco-palette"
    WlrLayershell.keyboardFocus: open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    mask: Region {
        item: bar
    }
    BackgroundEffect.blurRegion: Region {
        item: bar
        radius: bar.radius
    }

    CaptureSelect {
        id: select

        screen: root.screen
        onPicked: region => root.send(region)
        onCancelled: root.reopen()
    }

    // pointer, mic and system are config.toml's [capture]: they show at once and pocod saves them.
    function flip(name) {
        root[name] = !root[name];
        Pocod.call("config.set", { key: "capture." + name, value: root[name] }, reply => {
            if (!reply.error)
                return;
            root[name] = Pocod.config.capture?.[name] ?? name !== "pointer";
            root.why = reply.error + ".";
        });
    }

    Connections {
        target: Pocod

        function onConfigChanged() {
            root.pointer = Pocod.config.capture?.pointer ?? false;
            root.mic = Pocod.config.capture?.mic ?? true;
            root.system = Pocod.config.capture?.system ?? true;
        }

        function onEvent(msg) {
            if (msg.event !== "ui" || msg.surface !== "capture")
                return;
            root.video = msg.kind === "video";
            root.why = "";
            if (msg.now) {
                root.video = false;
                root.target = msg.now === "window" ? 1 : 0;
                if (root.target === 0)
                    select.selectRegion(0);
                else
                    select.countdown(null, 0);
                return;
            }
            root.open = true;
            keys.forceActiveFocus();
        }
    }

    Item {
        id: keys

        focus: true
        Keys.onPressed: e => {
            const k = e.key;
            if (k === Qt.Key_Escape)
                root.open = false;
            else if (k === Qt.Key_Tab || k === Qt.Key_Backtab)
                root.video = !root.video;
            else if (k >= Qt.Key_1 && k <= Qt.Key_3)
                root.target = k - Qt.Key_1;
            else if (k === Qt.Key_D && !root.video)
                root.delay = root.delays[(root.delays.indexOf(root.delay) + 1) % root.delays.length];
            else if (k === Qt.Key_P && !root.video)
                root.flip("pointer");
            else if (k === Qt.Key_M && root.video)
                root.flip("mic");
            else if (k === Qt.Key_A && root.video)
                root.flip("system");
            else if (k === Qt.Key_Return || k === Qt.Key_Enter)
                root.capture();
            else
                return;
            e.accepted = true;
        }
    }

    Surface {
        id: bar

        x: (parent.width - width) / 2
        y: 8
        width: row.implicitWidth + 16
        height: 52
        radius: root.glass ? 24 : 26

        // Recording mode marks the bar's bottom edge in red (Calm).
        Rectangle {
            visible: root.video && !root.glass
            anchors.bottom: parent.bottom
            anchors.horizontalCenter: parent.horizontalCenter
            width: parent.width - 2 * bar.radius
            height: 2
            color: Theme.tok.urgent
        }

        Row {
            id: row

            x: 8
            anchors.verticalCenter: parent.verticalCenter
            spacing: 8

            // 1. What: screenshot or video.
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: kinds.implicitWidth + 6
                height: 42
                radius: 14
                color: Theme.tok.bgField

                Row {
                    id: kinds

                    x: 3
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 2

                    Repeater {
                        model: [["Screenshot", "camera", false], ["Video", "video", true]]

                        Cell {
                            required property var modelData

                            label: modelData[0]
                            icon: modelData[1]
                            on: root.video === modelData[2]
                            onBg: root.glass ? Theme.tok.surface : Theme.tok.accent
                            onFg: root.glass ? Theme.tok.fg : Theme.tok.onAccent
                            onTapped: root.video = modelData[2]
                        }
                    }
                    Key {
                        anchors.verticalCenter: parent.verticalCenter
                        leftPadding: 6
                        rightPadding: 6
                        keys: "tab"
                    }
                }
            }
            Divider {}
            // 2. Area.
            Repeater {
                model: root.targets

                Cell {
                    required property var modelData
                    required property int index

                    label: modelData[0]
                    icon: modelData[1]
                    key: String(index + 1)
                    on: root.target === index
                    ring: true
                    onTapped: root.target = index
                }
            }
            Divider {}
            // 3. Options, one letter each.
            Repeater {
                model: root.video ? [["Mic", "mic", root.mic ? "on" : "off", "m", root.mic], ["System", "speaker", root.system ? "on" : "off", "a", root.system]] : [["Delay", "timer", root.delay ? root.delay + " s" : "off", "d", root.delay > 0], ["Pointer", "pointer", root.pointer ? "on" : "off", "p", root.pointer]]

                Cell {
                    required property var modelData

                    label: modelData[0]
                    icon: modelData[1]
                    value: modelData[2]
                    key: modelData[3]
                    on: modelData[4]
                    option: true
                    onTapped: {
                        if (key === "d")
                            root.delay = root.delays[(root.delays.indexOf(root.delay) + 1) % root.delays.length];
                        else if (key === "p")
                            root.flip("pointer");
                        else if (key === "m")
                            root.flip("mic");
                        else
                            root.flip("system");
                    }
                }
            }
            Item {
                width: 6
                height: 1
            }
            // 4. Go.
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: cta.implicitWidth + 22
                height: 40
                radius: 16
                color: root.video ? Theme.tok.urgent : Theme.tok.accent

                Hit {
                    anchors.fill: parent
                    onClicked: root.capture()
                }
                Row {
                    id: cta

                    x: 14
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 8

                    Icon {
                        visible: root.glass
                        anchors.verticalCenter: parent.verticalCenter
                        icon: root.video ? "record" : "camera"
                        size: 15
                        color: root.video ? (Theme.dark ? "#1A0E0C" : "#FFFFFF") : Theme.tok.onAccent
                    }
                    Label {
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.video ? "Record" : "Capture"
                        font.pixelSize: Theme.fs(13)
                        font.weight: Font.Bold
                        color: root.video ? (Theme.dark && root.glass ? "#1A0E0C" : "#FFFFFF") : Theme.tok.onAccent
                    }
                    Key {
                        anchors.verticalCenter: parent.verticalCenter
                        keys: "↵"
                    }
                }
            }
        }
    }

    // Why nothing happened, under the bar, as disabled features say it everywhere.
    Surface {
        visible: root.why !== ""
        x: (parent.width - width) / 2
        y: bar.y + bar.height + 8
        width: whyRow.implicitWidth + 28
        height: 32
        radius: 16
        shadow: false

        Row {
            id: whyRow

            anchors.centerIn: parent
            spacing: 8

            Icon {
                anchors.verticalCenter: parent.verticalCenter
                icon: "alert"
                size: 14
                color: Theme.tok.fgFaint
            }
            Label {
                anchors.verticalCenter: parent.verticalCenter
                text: root.why
                font.pixelSize: Theme.fs(12)
                color: Theme.tok.fgMuted
            }
        }
    }

    component Divider: Rectangle {
        anchors.verticalCenter: parent.verticalCenter
        width: 1
        height: 26
        color: Theme.tok.line
    }

    // A button of the bar: icon (Glass only), label, an optional value and its key.
    component Cell: Rectangle {
        id: cell

        property string label
        property string icon
        property string value: ""
        property string key: ""
        property bool on: false
        property bool ring: false
        property bool option: false
        property color onBg: root.glass ? Qt.alpha(Theme.tok.accent, Theme.dark ? .2 : .12) : Theme.tok.accent
        property color onFg: root.glass ? Theme.tok.fg : Theme.tok.onAccent
        signal tapped

        anchors.verticalCenter: parent.verticalCenter
        width: cellRow.implicitWidth + 18
        height: 36
        radius: 12
        color: option ? (root.glass ? (on ? root.tint : Theme.tok.bgField) : "transparent") : on ? onBg : "transparent"
        border.width: root.glass ? (ring && on ? 1.5 : 0) : (option || ring ? 1 : 0)
        border.color: root.glass ? Qt.alpha(Theme.tok.accent, .7) : (ring && on ? Theme.tok.accent : Theme.tok.line)

        Hit {
            anchors.fill: parent
            onClicked: cell.tapped()
        }
        Row {
            id: cellRow

            x: 10
            anchors.verticalCenter: parent.verticalCenter
            spacing: 7

            Icon {
                visible: root.glass
                anchors.verticalCenter: parent.verticalCenter
                icon: cell.icon
                size: 15
                color: cell.on ? Theme.tok.accent : Theme.tok.fgMuted
            }
            Label {
                anchors.verticalCenter: parent.verticalCenter
                text: cell.label
                font.pixelSize: Theme.fs(13)
                font.weight: cell.option ? Font.Normal : Font.DemiBold
                color: cell.option ? Theme.tok.fg : cell.on ? (root.glass && cell.ring ? Theme.tok.fg : cell.onFg) : cell.ring ? Theme.tok.fg : Theme.tok.fgMuted
            }
            Label {
                visible: cell.value !== ""
                anchors.verticalCenter: parent.verticalCenter
                text: cell.value
                font.pixelSize: Theme.fs(13)
                color: cell.on ? Theme.tok.accent : Theme.tok.fgFaint
            }
            Key {
                visible: cell.key !== ""
                anchors.verticalCenter: parent.verticalCenter
                keys: cell.key
            }
        }
    }
}
