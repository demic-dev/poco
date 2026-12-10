import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.kit

// The capture bar's next steps (board HCapture): the region selector, then the countdown when
// a delay is set. Drag to draw, a handle to resize, inside to move; arrows move by 10 px (alt
// 1 px), shift+arrows resize; ↵ takes it, Esc goes back to the bar.
PanelWindow {
    id: root

    // "", "region" or "countdown".
    property string step: ""
    property int delay: 0
    property int left: 0
    property rect sel: Qt.rect(0, 0, 0, 0)

    // The region in logical pixels, or null for the bar's window or screen.
    signal picked(var region)
    signal cancelled

    readonly property bool glass: Theme.skin === "glass"
    readonly property real scale: screen?.devicePixelRatio ?? 1

    function selectRegion(delay) {
        root.delay = delay;
        if (sel.width === 0)
            sel = Qt.rect(screen.width / 4, screen.height / 4, screen.width / 2, screen.height / 2);
        step = "region";
        keys.forceActiveFocus();
    }

    // After the region, or straight from the bar for a window or the screen.
    function countdown(region, delay) {
        if (delay === 0) {
            step = "";
            picked(region);
            return;
        }
        pending = region;
        left = delay;
        step = "countdown";
        tick.restart();
        keys.forceActiveFocus();
    }

    property var pending: null

    function cancel() {
        tick.stop();
        step = "";
        cancelled();
    }

    function set(x, y, w, h) {
        w = Math.max(8, Math.min(w, width));
        h = Math.max(8, Math.min(h, height));
        sel = Qt.rect(Math.max(0, Math.min(x, width - w)), Math.max(0, Math.min(y, height - h)), w, h);
    }

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    visible: step !== ""
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "poco-capture"
    WlrLayershell.keyboardFocus: step !== "" ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    Timer {
        id: tick

        interval: 1000
        repeat: true
        onTriggered: {
            root.left -= 1;
            if (root.left > 0)
                return;
            stop();
            root.step = "";
            root.picked(root.pending);
        }
    }

    Item {
        id: keys

        focus: true
        Keys.onPressed: e => {
            const k = e.key, by = e.modifiers & Qt.AltModifier ? 1 : 10, s = root.sel;
            const dx = k === Qt.Key_Left ? -by : k === Qt.Key_Right ? by : 0;
            const dy = k === Qt.Key_Up ? -by : k === Qt.Key_Down ? by : 0;
            if (k === Qt.Key_Escape)
                root.cancel();
            else if (root.step !== "region")
                return;
            else if (k === Qt.Key_Return || k === Qt.Key_Enter)
                root.countdown(root.sel, root.delay);
            else if ((dx || dy) && e.modifiers & Qt.ShiftModifier)
                root.set(s.x, s.y, s.width + dx, s.height + dy);
            else if (dx || dy)
                root.set(s.x + dx, s.y + dy, s.width, s.height);
            else
                return;
            e.accepted = true;
        }
    }

    // The region: the outside dimmed in four bands, a white frame and eight handles.
    Item {
        anchors.fill: parent
        visible: root.step === "region"

        Repeater {
            model: [[0, 0, root.width, root.sel.y], [0, root.sel.y + root.sel.height, root.width, root.height - root.sel.y - root.sel.height], [0, root.sel.y, root.sel.x, root.sel.height], [root.sel.x + root.sel.width, root.sel.y, root.width - root.sel.x - root.sel.width, root.sel.height]]

            Rectangle {
                required property var modelData

                x: modelData[0]
                y: modelData[1]
                width: modelData[2]
                height: modelData[3]
                color: Qt.rgba(0, 0, 0, .45)
            }
        }
        Rectangle {
            x: root.sel.x
            y: root.sel.y
            width: root.sel.width
            height: root.sel.height
            color: "transparent"
            border.width: 2
            border.color: "#FFFFFF"
        }

        MouseArea {
            // What the press grabbed: "new", "move", or the handle's edges ("l", "tr", …).
            property string grab: ""
            property point from
            property rect start

            anchors.fill: parent
            cursorShape: Qt.CrossCursor
            onPressed: m => {
                const s = root.sel, near = 8;
                const l = Math.abs(m.x - s.x) < near, r = Math.abs(m.x - s.x - s.width) < near;
                const t = Math.abs(m.y - s.y) < near, b = Math.abs(m.y - s.y - s.height) < near;
                const inX = m.x > s.x - near && m.x < s.x + s.width + near, inY = m.y > s.y - near && m.y < s.y + s.height + near;
                const edges = (inX && t ? "t" : "") + (inX && b ? "b" : "") + (inY && l ? "l" : "") + (inY && r ? "r" : "");
                grab = edges !== "" ? edges : s.x < m.x && m.x < s.x + s.width && s.y < m.y && m.y < s.y + s.height ? "move" : "new";
                from = Qt.point(m.x, m.y);
                start = s;
            }
            onPositionChanged: m => {
                const dx = m.x - from.x, dy = m.y - from.y, s = start;
                if (grab === "new")
                    root.set(Math.min(from.x, m.x), Math.min(from.y, m.y), Math.abs(dx), Math.abs(dy));
                else if (grab === "move")
                    root.set(s.x + dx, s.y + dy, s.width, s.height);
                else {
                    const x = grab.includes("l") ? s.x + dx : s.x, y = grab.includes("t") ? s.y + dy : s.y;
                    const w = grab.includes("l") ? s.width - dx : grab.includes("r") ? s.width + dx : s.width;
                    const h = grab.includes("t") ? s.height - dy : grab.includes("b") ? s.height + dy : s.height;
                    root.set(x, y, w, h);
                }
            }
            onDoubleClicked: root.countdown(root.sel, root.delay)
        }

        Repeater {
            model: [[0, 0], [.5, 0], [1, 0], [0, .5], [1, .5], [0, 1], [.5, 1], [1, 1]]

            Rectangle {
                required property var modelData

                x: root.sel.x + root.sel.width * modelData[0] - 5
                y: root.sel.y + root.sel.height * modelData[1] - 5
                width: 10
                height: 10
                radius: 5
                color: "#FFFFFF"
                border.width: 2
                border.color: Theme.tok.accent
            }
        }

        // Size and position in real pixels, above the region's top-left corner.
        Rectangle {
            x: root.sel.x
            y: root.sel.y >= 30 ? root.sel.y - 30 : root.sel.y + 8
            width: sizeLabel.implicitWidth + 16
            height: 22
            radius: 6
            color: Theme.tok.accent

            Label {
                id: sizeLabel

                anchors.centerIn: parent
                text: Math.round(root.sel.width * root.scale) + " × " + Math.round(root.sel.height * root.scale) + "   x " + Math.round(root.sel.x * root.scale) + " y " + Math.round(root.sel.y * root.scale)
                font.family: Theme.tok.fontMono
                font.pixelSize: Theme.fs(12)
                color: Theme.tok.onAccent
            }
        }

        // ponytail: no "tab snap to window": Quickshell has no window geometry on niri; add it with niri's IPC through pocod.
        Surface {
            x: (parent.width - width) / 2
            y: parent.height - 18 - height
            width: hints.implicitWidth + 28
            height: 38
            radius: root.glass ? 24 : 26

            Row {
                id: hints

                anchors.centerIn: parent
                spacing: 14

                Repeater {
                    model: [["shift+←→", "resize"], ["↵", "capture"], ["esc", "back"]]

                    Row {
                        required property var modelData

                        spacing: 6

                        Key {
                            anchors.verticalCenter: parent.verticalCenter
                            keys: modelData[0]
                        }
                        Label {
                            anchors.verticalCenter: parent.verticalCenter
                            text: modelData[1]
                            font.pixelSize: Theme.fs(12)
                            color: Theme.tok.fgMuted
                        }
                    }
                }
            }
        }
    }

    // The countdown: the number is the only thing on screen.
    Rectangle {
        anchors.fill: parent
        visible: root.step === "countdown"
        color: Qt.rgba(0, 0, 0, .25)

        Column {
            anchors.centerIn: parent
            spacing: 10

            Surface {
                anchors.horizontalCenter: parent.horizontalCenter
                width: 96
                height: 96
                radius: 48

                Label {
                    anchors.centerIn: parent
                    text: root.left
                    font.family: Theme.tok.fontMono
                    font.pixelSize: Theme.fs(40)
                    font.weight: Font.Bold
                }
            }
            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: 6

                Key {
                    anchors.verticalCenter: parent.verticalCenter
                    keys: "esc"
                }
                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "cancel"
                    font.pixelSize: Theme.fs(12)
                }
            }
        }
    }
}
