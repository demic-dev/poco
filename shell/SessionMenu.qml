import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.kit

// The session menu (boards HLogin, Interaction-map): `poco ui surface=session` (mod+esc).
// Lock and suspend run at once; log out, restart and shut down ask for ↵ again.
// ↑↓ move, L S O R P pick by initial, Esc cancels the armed one, then closes.
// ponytail: Switch user waits for poco's greeter.
PanelWindow {
    id: root

    property bool open: false
    property int selected: 0
    property int armed: -1

    readonly property var items: [
        { icon: "lock", l: "Lock", k: "L", op: "session.lock", now: true },
        { icon: "moon", l: "Suspend", k: "S", op: "session.suspend", now: true },
        { icon: "logout", l: "Log out", k: "O", op: "session.logout", ask: "Press ↵ again to log out" },
        { icon: "restart", l: "Restart", k: "R", op: "session.reboot", ask: "Press ↵ again to restart" },
        { icon: "power", l: "Shut down", k: "P", op: "session.poweroff", ask: "Press ↵ again to shut down" }
    ]

    function choose(i) {
        selected = i;
        const item = items[i];
        if (item.now || armed === i) {
            open = false;
            Pocod.call(item.op, {});
        } else {
            armed = i;
        }
    }

    screen: Quickshell.screens[0]
    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    visible: open || menu.opacity > 0
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "poco-session"
    WlrLayershell.keyboardFocus: open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    mask: Region {
        item: root.open ? catcher : null
    }
    BackgroundEffect.blurRegion: Region {
        item: menu
        radius: 18
    }

    Connections {
        target: Pocod

        function onEvent(msg) {
            if (msg.event === "ui" && msg.surface === "session") {
                root.open = !root.open;
                root.selected = 0;
                root.armed = -1;
                if (root.open)
                    keys.forceActiveFocus();
            }
        }
    }

    MouseArea {
        id: catcher

        anchors.fill: parent
        onClicked: root.open = false
    }

    Surface {
        id: menu

        x: (parent.width - width) / 2
        y: 40
        width: 300
        height: column.implicitHeight + 16
        radius: 18
        opacity: root.open ? 1 : 0

        Behavior on opacity {
            NumberAnimation {
                duration: root.open ? Theme.ms("base") : Theme.ms("quick")
                easing.type: Easing.BezierSpline
                easing.bezierCurve: root.open ? Theme.tok.curveEnter : Theme.tok.curveExit
            }
        }

        Item {
            id: keys

            focus: true
            Keys.onPressed: event => {
                const letter = root.items.findIndex(i => i.k === event.text.toUpperCase());
                if (event.key === Qt.Key_Escape) {
                    if (root.armed >= 0)
                        root.armed = -1;
                    else
                        root.open = false;
                } else if (event.key === Qt.Key_Up) {
                    root.selected = Math.max(0, root.selected - 1);
                    root.armed = -1;
                } else if (event.key === Qt.Key_Down) {
                    root.selected = Math.min(root.items.length - 1, root.selected + 1);
                    root.armed = -1;
                } else if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
                    const n = root.items.length;
                    root.selected = (root.selected + (event.key === Qt.Key_Tab ? 1 : n - 1)) % n;
                    root.armed = -1;
                } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                    root.choose(root.selected);
                } else if (letter >= 0) {
                    root.choose(letter);
                }
                event.accepted = true;
            }
        }

        Column {
            id: column

            x: 8
            y: 8
            width: parent.width - 16
            spacing: 2

            Repeater {
                model: root.items

                Rectangle {
                    required property var modelData
                    required property int index
                    readonly property bool isSelected: root.selected === index
                    readonly property bool isArmed: root.armed === index

                    width: parent.width
                    height: 38
                    radius: 10
                    color: isArmed ? Qt.alpha(Theme.tok.urgent, Theme.dark ? .16 : .1) : isSelected ? Theme.tok.selFill : "transparent"
                    border.width: isSelected ? 1.5 : 0
                    border.color: isArmed ? Qt.alpha(Theme.tok.urgent, .6) : Theme.tok.selRing

                    Icon {
                        x: 12
                        anchors.verticalCenter: parent.verticalCenter
                        icon: modelData.icon
                        size: 15
                        color: parent.isArmed ? Theme.tok.urgent : Theme.tok.fgMuted
                    }
                    Label {
                        x: 37
                        anchors.verticalCenter: parent.verticalCenter
                        text: parent.isArmed ? modelData.ask : modelData.l
                        font.pixelSize: Theme.fs(13)
                        color: parent.isArmed ? Theme.tok.urgent : Theme.tok.fg
                    }
                    Label {
                        anchors.right: parent.right
                        anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        text: modelData.k
                        font.family: Theme.tok.fontMono
                        font.pixelSize: Theme.fs(11)
                        color: Theme.tok.fgFaint
                    }
                    Hit {
                        anchors.fill: parent
                        onClicked: root.choose(index)
                    }
                }
            }
        }
    }
}
