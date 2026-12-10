import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.kit

// What a capture leaves on screen (board HCapture), top right, drawn from pocod's events:
// - {"event":"capture","state":"recording"|"paused"|"idle","seconds","mic"}: the chip that
//   stays for the whole recording and can't be hidden.
// - {"event":"captured","kind":"shot"|"video","path","thumb","bytes","seconds"}: the quiet
//   confirmation, gone after 4 s. `saved` false: a screenshot only on the clipboard
//   (capture.save off), with Save in place of folder.
// While the toast shows, the toast keys are its own: mod+↵ the first action, mod+shift+↵ the
// second (folder, or Save; mod+o is niri's overview), mod+⌫ delete, mod+shift+c copy path.
PanelWindow {
    id: root

    // Pushed down while the strip is on screen, like the toasts.
    property int top: 0
    property string mode: "idle"
    property int seconds: 0
    property bool mic: false
    property var done: null

    readonly property bool glass: Theme.skin === "glass"
    readonly property bool recording: mode !== "idle"
    readonly property bool video: done?.kind === "video"

    function clock(s) {
        return String(Math.floor(s / 60)).padStart(2, "0") + ":" + String(s % 60).padStart(2, "0");
    }

    function short(s) {
        return Math.floor(s / 60) + ":" + String(s % 60).padStart(2, "0");
    }

    // A path under the home folder without it: "Pictures/Screenshots".
    function homeless(path) {
        const home = Quickshell.env("HOME") + "/";
        return path.startsWith(home) ? path.slice(home.length) : path;
    }

    // [keys, label, op], in the toast's order.
    readonly property var actions: !done ? [] : video ? [["mod+↵", "play", "capture.play"], ["mod+shift+↵", "folder", "capture.folder"], ["mod+shift+c", "copy path", "capture.copy"]] : done.saved === false ? [["mod+↵", "edit", "capture.edit"], ["mod+shift+↵", "save", "capture.keep"]] : [["mod+↵", "edit", "capture.edit"], ["mod+shift+↵", "folder", "capture.folder"], ["mod+⌫", "delete", "capture.delete"]]

    function act(op) {
        Pocod.call(op, { path: done.path });
        done = null;
    }

    // `poco ui surface=toast do=…`, from the toast keys.
    function key(what) {
        const keys = { open: "mod+↵", second: "mod+shift+↵", dismiss: "mod+⌫", copy: "mod+shift+c" }[what];
        const action = actions.find(a => a[0] === keys);
        if (action)
            act(action[2]);
        else if (what === "dismiss")
            done = null;
    }

    anchors.top: true
    anchors.right: true
    implicitWidth: 420
    implicitHeight: top + 8 + 36 + 10 + toast.height + 60
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "poco-recording"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    visible: recording || done !== null
    mask: Region {
        item: root.recording ? chip : null

        Region {
            item: root.done ? toast : null
        }
    }
    BackgroundEffect.blurRegion: Region {
        item: root.recording ? chip : null
        radius: chip.radius

        Region {
            item: root.done ? toast : null
            radius: toast.radius
        }
    }

    Connections {
        target: Pocod

        function onEvent(msg) {
            if (msg.event === "capture") {
                root.mode = msg.state;
                root.seconds = msg.seconds ?? 0;
                root.mic = msg.mic ?? false;
            } else if (msg.event === "captured") {
                root.done = msg;
                hold.restart();
            } else if (msg.event === "ui" && msg.surface === "toast" && root.done) {
                root.key(msg.do);
            }
        }
    }

    Timer {
        interval: 1000
        repeat: true
        running: root.mode === "recording"
        onTriggered: root.seconds += 1
    }

    Timer {
        id: hold

        interval: 4000
        onTriggered: root.done = null
    }

    // Recording, or paused: the dot turns into a pause mark and the time stops.
    Surface {
        id: chip

        visible: root.recording
        x: parent.width - 8 - width
        y: root.top + 8
        width: chipRow.implicitWidth + 12
        height: 36
        radius: root.glass ? 24 : 26
        body.border.color: root.mode === "recording" ? Qt.alpha(Theme.tok.urgent, .5) : Theme.tok.line

        Row {
            id: chipRow

            x: 6
            anchors.verticalCenter: parent.verticalCenter
            spacing: 8

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 24
                height: 24
                radius: 12
                color: root.mode === "recording" ? Qt.alpha(Theme.tok.urgent, .22) : Theme.tok.bgField

                Icon {
                    anchors.centerIn: parent
                    icon: root.mode === "recording" ? "record" : "pause"
                    size: 14
                    color: root.mode === "recording" ? Theme.tok.urgent : Theme.tok.fgMuted
                }
            }
            Label {
                anchors.verticalCenter: parent.verticalCenter
                text: root.clock(root.seconds)
                font.family: Theme.tok.fontMono
                font.pixelSize: Theme.fs(12)
                font.weight: Font.Bold
            }
            Icon {
                visible: root.mic
                anchors.verticalCenter: parent.verticalCenter
                icon: "mic"
                size: 14
                color: Theme.tok.fgMuted
            }
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 1
                height: 16
                color: Theme.tok.line
            }
            Hint {
                keys: "mod+shift+p"
                label: root.mode === "recording" ? "pause" : "resume"
            }
            Hint {
                keys: "mod+shift+r"
                label: "stop"
                rightPadding: 8
            }
        }
    }

    // Done: a thumbnail, what happened, and what you usually do next.
    Surface {
        id: toast

        visible: root.done !== null
        x: parent.width - 10 - width
        y: root.top + 10 + (root.recording ? 36 + 8 : 0)
        width: 400
        height: Math.max(70, toastText.implicitHeight) + 24
        radius: root.glass ? 16 : 20

        Rectangle {
            id: thumb

            x: 12
            y: 12
            width: 112
            height: 70
            radius: 10
            color: Theme.tok.desk.base
            border.width: 1
            border.color: Theme.tok.line
            clip: true

            Image {
                anchors.fill: parent
                anchors.margins: 1
                source: root.done ? "file://" + (root.done.thumb ?? root.done.path) : ""
                fillMode: Image.PreserveAspectCrop
                sourceSize: Qt.size(224, 140)
            }
            Rectangle {
                visible: root.video
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.margins: 4
                width: lengthLabel.implicitWidth + 10
                height: lengthLabel.implicitHeight + 2
                radius: 4
                color: Qt.rgba(0, 0, 0, .65)

                Label {
                    id: lengthLabel

                    anchors.centerIn: parent
                    text: root.short(root.done?.seconds ?? 0)
                    font.family: Theme.tok.fontMono
                    font.pixelSize: Theme.fs(10)
                    color: "#FFFFFF"
                }
            }
        }

        Column {
            id: toastText

            anchors.left: thumb.right
            anchors.leftMargin: 12
            anchors.right: parent.right
            anchors.rightMargin: 12
            y: 12
            spacing: 3

            Row {
                spacing: 6

                Icon {
                    anchors.verticalCenter: parent.verticalCenter
                    icon: "check"
                    size: 14
                    color: Theme.tok.ok
                }
                Label {
                    text: root.video ? "Recording saved" : "Screenshot copied"
                    font.pixelSize: Theme.fs(13)
                    font.weight: Font.Bold
                }
            }
            Label {
                width: parent.width
                text: !root.done ? "" : root.video ? root.homeless(root.done.path) + " " + (root.done.bytes / 1e6).toFixed(1) + " MB" : root.done.saved === false ? "Not saved" : "Saved to " + root.homeless(root.done.path.slice(0, root.done.path.lastIndexOf("/")))
                font.pixelSize: Theme.fs(12)
                color: Theme.tok.fgFaint
            }
            Flow {
                width: parent.width
                topPadding: 6
                spacing: 12

                Repeater {
                    model: root.actions

                    Hint {
                        required property var modelData

                        keys: modelData[0]
                        label: modelData[1]
                        onClicked: root.act(modelData[2])
                    }
                }
            }
        }
    }

    // A key and what it does; the toast's are also buttons.
    component Hint: Row {
        id: hint

        property string keys
        property string label

        signal clicked

        spacing: 5

        Key {
            anchors.verticalCenter: parent.verticalCenter
            keys: hint.keys
        }
        Label {
            anchors.verticalCenter: parent.verticalCenter
            text: hint.label
            font.pixelSize: Theme.fs(12)
            color: Theme.tok.fgMuted
        }
        TapHandler {
            cursorShape: Qt.PointingHandCursor
            onTapped: hint.clicked()
        }
    }
}
