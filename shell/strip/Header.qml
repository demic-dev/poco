import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Networking
import Quickshell.Services.Pipewire
import Quickshell.Services.SystemTray
import Quickshell.Services.UPower
import Quickshell.Wayland
import Quickshell.WindowManager
import qs
import qs.kit

// The strip's segments (board HBarExpand): workspaces, the focused window, the clock, the
// tray, status and the unread count. The same row heads the expanded panel.
Item {
    id: root

    // The open column: "" when the panel is closed.
    property string open

    signal column(string name)
    signal trayList
    signal trayMenu(var item, real x)
    signal privacy(real x)

    // Tray items in the strip: strip.tray.shown, or the first four.
    readonly property var trayItems: SystemTray.items.values
    readonly property var shownIds: {
        const ids = Pocod.config.strip?.tray?.shown ?? [];
        return ids.length > 0 ? ids : trayItems.slice(0, 4).map(i => i.id);
    }
    readonly property var shownTray: trayItems.filter(i => shownIds.includes(i.id))
    readonly property int hiddenTray: trayItems.length - shownTray.length

    readonly property var wifi: {
        for (const device of Networking.devices.values)
            if (device.type === DeviceType.Wifi)
                return device.networks.values.find(n => n.connected) ?? null;
        return null;
    }
    readonly property var sink: Pipewire.defaultAudioSink
    readonly property var battery: UPower.displayDevice

    // An open panel takes the keyboard, so niri reports no focused window: keep the last title.
    readonly property string liveTitle: ToplevelManager.activeToplevel?.title ?? ""
    property string title

    Component.onCompleted: title = liveTitle
    onLiveTitleChanged: if (open === "")
        title = liveTitle
    onOpenChanged: if (open === "")
        title = liveTitle

    // The same row in the strip and the panel: the board's 44 px panel header made every
    // segment jump 2 px as the strip expanded.
    implicitHeight: 40

    PwObjectTracker {
        objects: [root.sink]
    }

    SystemClock {
        id: clock

        precision: SystemClock.Minutes
    }

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 16
        anchors.rightMargin: 6
        spacing: 14

        DevMark {}

        // Wide is the current workspace, urgent ones take the urgent colour.
        Row {
            spacing: 6

            Repeater {
                model: WindowManager.windowsets.filter(w => w.shouldDisplay)

                Rectangle {
                    required property var modelData

                    anchors.verticalCenter: parent.verticalCenter
                    width: modelData.active ? 22 : 8
                    height: 8
                    radius: 4
                    color: modelData.urgent ? Theme.tok.urgent : modelData.active ? Theme.tok.fg : Theme.tok.fgFaint

                    Behavior on width {
                        NumberAnimation {
                            duration: Theme.ms("base")
                            easing.type: Easing.BezierSpline
                            easing.bezierCurve: Theme.tok.curveStandard
                        }
                    }

                    Hit {
                        anchors.fill: parent
                        anchors.margins: -4
                        onClicked: modelData.activate()
                    }
                }
            }
        }

        // Stops short of the clock rather than pushing it.
        Label {
            Layout.maximumWidth: Math.max(0, Math.min(360, clockSegment.x - x - 14))
            text: root.title
            font.pixelSize: 13
            color: Theme.tok.fgMuted
        }

        Item {
            Layout.fillWidth: true
        }

        Rectangle {
            visible: root.trayItems.length > 0
            implicitWidth: trayRow.implicitWidth + 8
            implicitHeight: 30
            radius: 15
            color: Theme.tok.bgField

            Row {
                id: trayRow

                x: 4
                anchors.verticalCenter: parent.verticalCenter
                spacing: 2

                Repeater {
                    model: root.shownTray

                    Item {
                        id: trayItem

                        required property var modelData

                        width: 26
                        height: 26

                        AppIcon {
                            anchors.centerIn: parent
                            source: trayItem.modelData.icon
                            fallback: "cube"
                            size: 15
                            color: Theme.tok.fgMuted
                        }

                        // A dot means the app wants attention.
                        Rectangle {
                            visible: trayItem.modelData.status === Status.NeedsAttention
                            x: parent.width - 9
                            y: 3
                            width: 6
                            height: 6
                            radius: 3
                            color: Theme.skin === "glass" ? Theme.tok.accent : Theme.tok.fg
                        }

                        Hit {
                            radius: 13
                            anchors.fill: parent
                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                            onClicked: mouse => {
                                if (mouse.button === Qt.RightButton || trayItem.modelData.onlyMenu)
                                    root.trayMenu(trayItem.modelData, trayItem.mapToItem(null, 0, 0).x);
                                else
                                    trayItem.modelData.activate();
                            }
                        }
                    }
                }

                Item {
                    visible: root.hiddenTray > 0
                    width: more.implicitWidth + 12
                    height: 26

                    Row {
                        id: more

                        anchors.centerIn: parent
                        spacing: 2

                        Label {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "+" + root.hiddenTray
                            font.pixelSize: 11
                            font.weight: Font.Bold
                            color: Theme.tok.fgFaint
                        }
                        Icon {
                            anchors.verticalCenter: parent.verticalCenter
                            icon: "chevron"
                            size: 11
                            color: Theme.tok.fgFaint
                        }
                    }

                    Hit {
                        radius: height / 2
                        anchors.fill: parent
                        onClicked: root.trayList()
                    }
                }
            }
        }

        // A chip while Espresso is on, so you never forget the laptop won't sleep. Clicking turns it off.
        Rectangle {
            visible: Pocod.controls.espresso.mode > 0
            implicitWidth: espressoRow.implicitWidth + 18
            implicitHeight: 26
            radius: 13
            color: Theme.tok.bgField

            Row {
                id: espressoRow

                x: 8
                anchors.verticalCenter: parent.verticalCenter
                spacing: 6

                Icon {
                    anchors.verticalCenter: parent.verticalCenter
                    icon: Pocod.controls.espresso.mode === 2 ? "doppio" : "espresso"
                    size: 13
                    color: Theme.tok.fg
                }
                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    text: Pocod.controls.espresso.mode === 2 ? "Double espresso" : "Espresso"
                    font.pixelSize: 12
                    font.weight: Font.DemiBold
                }
            }
            Hit {
                anchors.fill: parent
                onClicked: Pocod.call("espresso.set", { mode: 0 })
            }
        }

        // While an app captures the screen, a camera or the microphone: their icons in their colours.
        // Clicking lists which app uses what.
        Rectangle {
            id: privacyChip

            visible: Privacy.uses.length > 0
            implicitWidth: privacyRow.implicitWidth + 16
            implicitHeight: 26
            radius: 13
            color: Theme.tok.bgField

            Row {
                id: privacyRow

                anchors.centerIn: parent
                spacing: 6

                Repeater {
                    model: Privacy.order.filter(kind => Privacy[kind])

                    Icon {
                        required property string modelData

                        anchors.verticalCenter: parent.verticalCenter
                        icon: Privacy.icon(modelData)
                        size: 14
                        filled: true
                        color: Privacy.tint(modelData)
                    }
                }
            }
            Hit {
                anchors.fill: parent
                onClicked: root.privacy(privacyChip.mapToItem(null, privacyChip.width, 0).x)
            }
        }

        Segment {
            pad: 12
            onClicked: root.column("controls")

            Row {
                anchors.verticalCenter: parent.verticalCenter
                spacing: 12

                // A connected headset (HHeadphones): its peek folds into this icon.
                Icon {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: (Bluetooth.devices.values ?? []).some(d => d.connected && (d.icon ?? "").startsWith("audio"))
                    icon: "headphones"
                    size: 16
                    color: Theme.tok.fg
                }
                Icon {
                    anchors.verticalCenter: parent.verticalCenter
                    icon: "wifi"
                    size: 16
                    level: root.wifi ? Math.round(root.wifi.signalStrength * 100) : 0
                    color: Theme.tok.fg
                }
                Icon {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: root.sink !== null
                    icon: root.sink?.audio?.muted ? "mute" : "volume"
                    size: 16
                    level: Math.round((root.sink?.audio?.volume ?? 0) * 100)
                    color: Theme.tok.fg
                }
                Row {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: root.battery.isLaptopBattery
                    spacing: 4

                    Battery {
                        anchors.verticalCenter: parent.verticalCenter
                        size: 18
                        color: Theme.tok.fg
                    }
                    // Kept when the strip expands, so the row doesn't shift under the pointer.
                    Label {
                        anchors.verticalCenter: parent.verticalCenter
                        text: Math.round(root.battery.percentage * 100) + "%"
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                    }
                }
            }
        }

        // A count instead of a bell badge: unread notifications.
        Segment {
            filled: true
            onClicked: root.column("notifications")

            Row {
                anchors.verticalCenter: parent.verticalCenter
                spacing: 6

                Icon {
                    anchors.verticalCenter: parent.verticalCenter
                    icon: "bell"
                    size: 14
                    color: Theme.tok.fg
                }
                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    text: Pocod.unread
                    font.pixelSize: 12
                    font.weight: Font.Bold
                }
            }
        }
    }

    // Centred on the strip, so it stays put whatever the title and the tray do.
    Segment {
        id: clockSegment

        anchors.centerIn: parent
        onClicked: root.column("calendar")

        Label {
            anchors.verticalCenter: parent.verticalCenter
            text: Qt.formatDateTime(clock.date, "ddd d MMM  hh:mm")
            font.pixelSize: 13
            font.weight: Font.DemiBold
        }
    }

    // The player's chip, beside the clock while something plays or is paused (HMedia).
    Rectangle {
        visible: Media.showing
        anchors.left: clockSegment.right
        anchors.leftMargin: 12
        anchors.verticalCenter: parent.verticalCenter
        width: chipRow.implicitWidth + 14
        height: 28
        radius: 14
        color: Theme.tok.bgField
        clip: true

        Row {
            id: chipRow

            x: 4
            anchors.verticalCenter: parent.verticalCenter
            spacing: 8

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 22
                height: 22
                radius: 11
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

                Icon {
                    anchors.centerIn: parent
                    icon: "music"
                    size: 12
                    color: "#FFFFFF"
                }
            }
            Label {
                anchors.verticalCenter: parent.verticalCenter
                // Long titles and artists elide, so the state icon always shows.
                width: Math.min(implicitWidth, 160)
                text: Media.active?.trackTitle ?? ""
                font.pixelSize: 12
                font.weight: Font.DemiBold
            }
            Label {
                anchors.verticalCenter: parent.verticalCenter
                visible: text !== ""
                width: Math.min(implicitWidth, 100)
                text: Media.active?.trackArtist ?? ""
                font.pixelSize: 12
                color: Theme.tok.fgFaint
            }
            Icon {
                anchors.verticalCenter: parent.verticalCenter
                icon: Media.active?.isPlaying ? "pause" : "play"
                size: 13
                color: Theme.tok.fg
            }
        }
        Hit {
            anchors.fill: parent
            onClicked: Pocod.call("ui", { surface: "player" })
        }
    }

    // A clickable pill around a segment.
    component Segment: Rectangle {
        id: segment

        default property alias content: inner.data
        property bool filled
        property int pad: 10

        signal clicked

        implicitWidth: inner.childrenRect.width + 2 * pad
        implicitHeight: 30
        radius: 15
        color: filled ? Theme.tok.bgField : "transparent"

        Item {
            id: inner

            x: segment.pad
            width: childrenRect.width
            height: parent.height
        }

        Hit {
            anchors.fill: parent
            onClicked: segment.clicked()
        }
    }
}
