import QtQuick
import Quickshell.Services.Mpris
import Quickshell.Widgets
import qs.kit

// The player itself (board HMedia): art and track, seek, transport with keys, the app's
// own volume. The full player window and the Controls column both show it.
Column {
    id: root

    readonly property var p: Media.active
    readonly property bool glass: Theme.skin === "glass"

    // The player's keys; false for a key it doesn't use.
    function key(event) {
        const shift = event.modifiers & Qt.ShiftModifier;
        const k = event.key;
        if (k === Qt.Key_Tab || k === Qt.Key_Backtab)
            Media.cycle(k === Qt.Key_Backtab || shift ? -1 : 1);
        else if (!p)
            return false;
        else if (k === Qt.Key_Space)
            p.togglePlaying();
        else if (k === Qt.Key_Left && shift)
            p.previous();
        else if (k === Qt.Key_Right && shift)
            p.next();
        else if ((k === Qt.Key_Left || k === Qt.Key_Right) && p.canSeek)
            p.seek(k === Qt.Key_Left ? -5 : 5);
        else if ((k === Qt.Key_Up || k === Qt.Key_Down) && p.volumeSupported)
            p.volume = Math.max(0, Math.min(1, p.volume + (k === Qt.Key_Up ? 0.05 : -0.05)));
        else if (k === Qt.Key_S && p.shuffleSupported)
            p.shuffle = !p.shuffle;
        else if (k === Qt.Key_R && p.loopSupported)
            p.loopState = p.loopState === MprisLoopState.None ? MprisLoopState.Playlist : p.loopState === MprisLoopState.Playlist ? MprisLoopState.Track : MprisLoopState.None;
        else
            return false;
        return true;
    }

    Label {
        visible: root.p === null
        padding: 16
        text: "Nothing is playing"
        color: Theme.tok.fgFaint
    }

    Column {
        visible: root.p !== null
        padding: 16
        width: parent.width
        spacing: 16

        Row {
            width: parent.width - 32
            spacing: 16

            // A Rectangle's clip is square: this one cuts the art to its rounded corners.
            ClippingRectangle {
                width: 96
                height: 96
                radius: 8
                color: "transparent"

                Rectangle {
                    anchors.fill: parent
                    gradient: Gradient {
                        GradientStop {
                            position: 0
                            color: Qt.alpha(Theme.tok.accent, root.glass ? .95 : .6)
                        }
                        GradientStop {
                            position: 1
                            color: Qt.alpha(Theme.tok.accent, root.glass ? .45 : .2)
                        }
                    }
                }

                Icon {
                    anchors.centerIn: parent
                    visible: art.status !== Image.Ready
                    icon: "music"
                    size: 36
                    color: "#FFFFFF"
                }
                Image {
                    id: art

                    anchors.fill: parent
                    source: root.p?.trackArtUrl ?? ""
                    fillMode: Image.PreserveAspectCrop
                    sourceSize: Qt.size(192, 192)
                }
            }
            Column {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - 112
                spacing: 2

                Label {
                    width: parent.width
                    text: root.p?.trackTitle ?? ""
                    font.pixelSize: Theme.fs(20)
                    font.weight: Font.Bold
                }
                Label {
                    width: parent.width
                    text: root.p?.trackArtist ?? ""
                    color: Theme.tok.fgMuted
                }
                Label {
                    width: parent.width
                    text: root.p?.trackAlbum ?? ""
                    font.pixelSize: Theme.fs(12)
                    color: Theme.tok.fgFaint
                }
            }
        }

        // ←→ jumps 5 s; the time left is shown, not the length.
        Column {
            visible: root.p?.lengthSupported ?? false
            width: parent.width - 32
            spacing: 6

            Item {
                width: parent.width
                height: 14

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width
                    height: 6
                    radius: 3
                    color: Theme.tok.lineStrong

                    Rectangle {
                        width: parent.width * Math.min(1, (root.p?.position ?? 0) / Math.max(1, root.p?.length ?? 1))
                        height: parent.height
                        radius: 3
                        color: Theme.tok.accent
                    }
                }
                Rectangle {
                    visible: root.glass
                    x: parent.width * Math.min(1, (root.p?.position ?? 0) / Math.max(1, root.p?.length ?? 1)) - 7
                    width: 14
                    height: 14
                    radius: 7
                    color: "#FFFFFF"
                }
                MouseArea {
                    cursorShape: Qt.PointingHandCursor
                    anchors.fill: parent
                    enabled: root.p?.canSeek ?? false
                    onClicked: mouse => root.p.position = mouse.x / width * root.p.length
                }
            }
            Item {
                width: parent.width
                height: 14

                Label {
                    text: Media.time(root.p?.position ?? 0)
                    font.family: Theme.tok.fontMono
                    font.pixelSize: Theme.fs(11)
                    color: Theme.tok.fgFaint
                }
                Label {
                    anchors.right: parent.right
                    text: "−" + Media.time((root.p?.length ?? 0) - (root.p?.position ?? 0))
                    font.family: Theme.tok.fontMono
                    font.pixelSize: Theme.fs(11)
                    color: Theme.tok.fgFaint
                }
            }
        }

        // Round buttons with a bigger play button; each shows its key.
        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: 18

            Transport {
                icon: "shuffle"
                keys: "s"
                on: root.p?.shuffle ?? false
                enabled: root.p?.shuffleSupported ?? false
                onClicked: root.p.shuffle = !root.p.shuffle
            }
            Transport {
                icon: "prev"
                keys: "shift+←"
                enabled: root.p?.canGoPrevious ?? false
                onClicked: root.p.previous()
            }
            Transport {
                icon: root.p?.isPlaying ? "pause" : "play"
                keys: "space"
                main: true
                onClicked: root.p.togglePlaying()
            }
            Transport {
                icon: "next"
                keys: "shift+→"
                enabled: root.p?.canGoNext ?? false
                onClicked: root.p.next()
            }
            Transport {
                icon: "repeat"
                keys: "r"
                on: (root.p?.loopState ?? MprisLoopState.None) !== MprisLoopState.None
                enabled: root.p?.loopSupported ?? false
                onClicked: root.key({ key: Qt.Key_R, modifiers: 0 })
            }
        }

        // This player only: the system volume stays put.
        Rectangle {
            visible: root.p?.volumeSupported ?? false
            width: parent.width - 32
            height: 41
            radius: 16
            color: Theme.tok.bgField

            Row {
                x: 12
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - 24
                spacing: 10

                Icon {
                    anchors.verticalCenter: parent.verticalCenter
                    icon: "volume"
                    level: Math.round((root.p?.volume ?? 0) * 100)
                    size: 16
                    color: Theme.tok.fgMuted
                }
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - 26 - volumeValue.width - volumeKey.width - 30
                    height: 5
                    radius: 2.5
                    color: Theme.tok.lineStrong

                    Rectangle {
                        width: parent.width * (root.p?.volume ?? 0)
                        height: parent.height
                        radius: 2.5
                        color: Theme.tok.fgMuted
                    }
                }
                Label {
                    id: volumeValue

                    anchors.verticalCenter: parent.verticalCenter
                    text: Math.round((root.p?.volume ?? 0) * 100)
                    font.family: Theme.tok.fontMono
                    font.pixelSize: Theme.fs(12)
                }
                Key {
                    id: volumeKey

                    anchors.verticalCenter: parent.verticalCenter
                    keys: "↑↓"
                }
            }
        }
    }


    component Transport: Column {
        id: button

        property string icon
        property string keys
        property bool main
        property bool on

        signal clicked

        spacing: 6
        opacity: enabled ? 1 : 0.4

        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            width: button.main ? 52 : 38
            height: width
            radius: width / 2
            color: button.main ? Theme.tok.accent : button.on ? Qt.alpha(Theme.tok.accent, Theme.dark ? .28 : .18) : "transparent"

            Icon {
                anchors.centerIn: parent
                icon: button.icon
                size: button.main ? 22 : 17
                color: button.main ? Theme.tok.onAccent : button.on ? Theme.tok.accent : Theme.tok.fg
            }
            Hit {
                anchors.fill: parent
                enabled: button.enabled
                onClicked: button.clicked()
            }
        }
        Key {
            anchors.horizontalCenter: parent.horizontalCenter
            keys: button.keys
        }
    }
}
