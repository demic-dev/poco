import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.kit

// The full player (board HMedia): `poco ui surface=player` (mod+.), the chip or "> player".
// From the chip it opens under it (the event carries the chip's x); otherwise centred.
// Space plays or pauses, ←→ seek 5 s, shift+←→ change track, ↑↓ the app's own volume,
// s shuffle, r repeat, ↵ or the app's name goes to the app, Tab and shift+Tab the next and previous player, Esc closes.
PanelWindow {
    id: root

    property bool open: false
    // The chip's centre, or -1 when opened by a key.
    property real anchorX: -1
    readonly property bool anchored: open && anchorX >= 0

    readonly property var p: Media.active
    readonly property bool glass: Theme.skin === "glass"

    function key(event) {
        if (event.key === Qt.Key_Escape)
            open = false;
        else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
            open = !Media.showApp();
        else
            body.key(event);
    }


    screen: Quickshell.screens[0]
    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    visible: open || card.opacity > 0
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "poco-player"
    WlrLayershell.keyboardFocus: open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    mask: Region {
        item: root.open ? catcher : null
    }
    BackgroundEffect.blurRegion: Region {
        item: card
        radius: card.radius
    }

    Connections {
        target: Pocod

        function onEvent(msg) {
            if (msg.event === "ui" && msg.surface === "player") {
                root.open = !root.open;
                if (!root.open)
                    return;
                root.anchorX = msg.x ?? -1;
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
        id: card

        x: root.anchorX < 0 ? (parent.width - width) / 2 : Math.max(12, Math.min(root.anchorX - width / 2, parent.width - 12 - width))
        // Under the strip, like the status icons' popups, when it opened from the chip.
        y: (root.anchorX < 0 ? 12 : 12 + 40 + 8) + (root.open ? 0 : -Theme.px(12))
        width: 520
        height: column.implicitHeight
        radius: root.glass ? 22 : 24
        opacity: root.open ? 1 : 0

        Behavior on opacity {
            NumberAnimation {
                duration: root.open ? Theme.ms("slow") : Theme.ms("quick")
            }
        }
        Behavior on y {
            NumberAnimation {
                duration: root.open ? Theme.ms("slow") : Theme.ms("quick")
                easing.type: Easing.BezierSpline
                easing.bezierCurve: root.open ? Theme.tok.curveEnter : Theme.tok.curveExit
            }
        }

        MouseArea {
            anchors.fill: parent
        }

        Item {
            id: keys

            focus: true
            Keys.onPressed: event => {
                root.key(event);
                event.accepted = true;
            }
        }

        Column {
            id: column

            width: parent.width

            // Which app is playing; Tab and shift+Tab move between them.
            Item {
                width: parent.width
                height: 40

                Row {
                    x: 6
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 10

                    // The app's name goes to its window.
                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: appRow.implicitWidth + 16
                        height: 28
                        radius: 14
                        color: "transparent"

                        Row {
                            id: appRow

                            x: 8
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 10

                            Icon {
                                anchors.verticalCenter: parent.verticalCenter
                                icon: "speaker"
                                size: 16
                                color: Theme.tok.fgMuted
                            }
                            Label {
                                anchors.verticalCenter: parent.verticalCenter
                                text: root.p?.identity ?? "Player"
                                font.pixelSize: Theme.fs(13)
                                font.weight: Font.Bold
                            }
                            Icon {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: root.p !== null
                                icon: "chevron"
                                size: 14
                                color: Theme.tok.fgFaint
                            }
                        }
                        Hit {
                            anchors.fill: parent
                            enabled: root.p !== null
                            onClicked: root.open = !Media.showApp()
                        }
                    }
                    Label {
                        anchors.verticalCenter: parent.verticalCenter
                        visible: Media.players.length > 1
                        text: (Media.players.indexOf(root.p) + 1) + " of " + Media.players.length + " players"
                        font.pixelSize: Theme.fs(13)
                        color: Theme.tok.fgFaint
                    }
                }
                Row {
                    anchors.right: parent.right
                    anchors.rightMargin: 14
                    anchors.verticalCenter: parent.verticalCenter
                    visible: Media.players.length > 1
                    spacing: 6

                    Key {
                        keys: "tab"
                    }
                    Label {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "switch"
                        font.pixelSize: Theme.fs(12)
                        color: Theme.tok.fgFaint
                    }
                }
                Rectangle {
                    anchors.bottom: parent.bottom
                    width: parent.width
                    height: 1
                    color: Theme.tok.line
                }
            }

            PlayerBody {
                id: body

                width: parent.width
            }
            Rectangle {
                width: parent.width
                height: 1
                color: Theme.tok.line
            }
            Row {
                x: 12
                height: 34
                spacing: 12

                Repeater {
                    model: [["←→", "seek 5 s"], ["↵", "go to app"], ["tab", "next player"]]

                    Row {
                        required property var modelData

                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 5

                        Key {
                            keys: modelData[0]
                        }
                        Label {
                            anchors.verticalCenter: parent.verticalCenter
                            text: modelData[1]
                            font.pixelSize: Theme.fs(12)
                            color: Theme.tok.fgFaint
                        }
                    }
                }
            }
        }
    }

}
