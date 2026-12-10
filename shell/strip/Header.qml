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
// tray, status and the unread count. The same row heads the expanded panel. Each status icon
// opens its own part of Controls, as the media chip opens the player.
Item {
    id: root

    // The open column: "" when the panel is closed.
    property string open

    signal column(string name)
    signal trayList
    signal trayMenu(var item, real x)
    signal privacy(real x)
    // One of Controls' lists on its own, under the icon that was clicked: "wifi", "bt", "volume", "power", "espresso".
    signal section(string view, real x)
    // A right click on a chip: its quick choices (board HMenus).
    signal chipMenu(string view, real x)

    // Tray items in the strip: strip.tray.shown ([] for none), or the first four while it's unset.
    readonly property var trayItems: SystemTray.items.values
    // Peek strip › Segments: the ones listed show.
    readonly property var segments: Pocod.config.strip?.segments ?? ["workspaces", "clock", "status", "unread", "media"]
    readonly property var shownIds: Pocod.config.strip?.tray?.shown ?? trayItems.slice(0, 4).map(i => i.id)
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

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 16
        anchors.rightMargin: 6
        spacing: 14

        DevMark {}

        // Wide is the current workspace, urgent ones take the urgent colour.
        Item {
            visible: root.segments.includes("workspaces")
            implicitWidth: workspaceRow.implicitWidth
            implicitHeight: workspaceRow.implicitHeight

            Row {
                id: workspaceRow

                spacing: 6

                Repeater {
                    model: WindowManager.windowsets.filter(w => w.shouldDisplay)

                    Rectangle {
                        required property var modelData
                        required property int index
                        // strip.names: a pill with the workspace's name, or its number.
                        readonly property bool named: Pocod.config.strip?.names === true

                        anchors.verticalCenter: parent.verticalCenter
                        width: named ? tag.implicitWidth + 12 : modelData.active ? 22 : 8
                        height: named ? 16 : 8
                        radius: height / 2
                        color: named ? (modelData.active ? Theme.tok.selectBg : "transparent") : modelData.urgent ? Theme.tok.urgent : modelData.active ? Theme.tok.fg : Theme.tok.fgFaint

                        Behavior on width {
                            NumberAnimation {
                                duration: Theme.ms("base")
                                easing.type: Easing.BezierSpline
                                easing.bezierCurve: Theme.tok.curveStandard
                            }
                        }

                        Label {
                            id: tag

                            visible: parent.named
                            anchors.centerIn: parent
                            text: parent.modelData.name || String(parent.index + 1)
                            font.pixelSize: Theme.fs(11)
                            font.weight: Font.DemiBold
                            color: parent.modelData.urgent ? Theme.tok.urgent : parent.modelData.active ? Theme.tok.fg : Theme.tok.fgFaint
                        }
                        Hit {
                            anchors.fill: parent
                            anchors.margins: -4
                            onClicked: modelData.activate()
                        }
                    }
                }
            }

            Inspectable {
                name: "Peek strip › workspaces"
                setting: "strip.mode"
                drawnBy: "strip/Header.qml"
                from: "niri, through ext-workspace"
            }
        }

        // Stops short of the clock rather than pushing it.
        Label {
            Layout.maximumWidth: Math.max(0, Math.min(360, clockSegment.x - x - 14))
            text: root.title
            font.pixelSize: Theme.fs(13)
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
                            size: 17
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
                    width: more.implicitWidth + 12
                    height: 26

                    Row {
                        id: more

                        anchors.centerIn: parent
                        spacing: 2

                        Label {
                            visible: root.hiddenTray > 0
                            anchors.verticalCenter: parent.verticalCenter
                            text: "+" + root.hiddenTray
                            font.pixelSize: Theme.fs(11)
                            font.weight: Font.Bold
                            color: Theme.tok.fgFaint
                        }
                        // Dots while nothing is hidden: the list still opens, to hide one.
                        Icon {
                            anchors.verticalCenter: parent.verticalCenter
                            icon: root.hiddenTray > 0 ? "chevron" : "more"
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

        // An app past the CPU limit for minutes (board HActivity): named here until the load
        // drops; a click opens Activity on it.
        Rectangle {
            id: hotChip

            readonly property var hot: Pocod.hot

            visible: hot !== null
            implicitWidth: hotRow.implicitWidth + 22
            implicitHeight: 26
            radius: 13
            color: Theme.tok.bgField

            Row {
                id: hotRow

                x: 10
                anchors.verticalCenter: parent.verticalCenter
                spacing: 8

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 8
                    height: 8
                    radius: 4
                    color: Theme.dark ? "#E8A867" : "#B25E12"
                }
                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    text: hotChip.hot ? (DesktopEntries.heuristicLookup(hotChip.hot.name)?.name ?? hotChip.hot.name) : ""
                    font.pixelSize: Theme.fs(12)
                    font.weight: Font.DemiBold
                }
                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    text: hotChip.hot ? `CPU ${Math.round(hotChip.hot.cpu)}% for ${hotChip.hot.minutes} min` : ""
                    font.pixelSize: Theme.fs(12)
                    color: Theme.tok.fgFaint
                }
                Spark {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 44
                    height: 14
                    values: hotChip.hot?.history ?? []
                    max: 100
                    fill: "transparent"
                }
            }
            Hit {
                anchors.fill: parent
                onClicked: Pocod.call("ui", { surface: "palette", mode: "activity", key: hotChip.hot.key })
            }
        }

        // A service stuck restarting (board HServices), until it settles or you stop it.
        Rectangle {
            id: restartChip

            readonly property var item: (Pocod.services.items ?? []).find(i => i.state === "restart") ?? null

            visible: item !== null
            implicitWidth: restartRow.implicitWidth + 22
            implicitHeight: 26
            radius: 13
            color: Theme.tok.bgField

            Row {
                id: restartRow

                x: 10
                anchors.verticalCenter: parent.verticalCenter
                spacing: 8

                Icon {
                    anchors.verticalCenter: parent.verticalCenter
                    icon: "restart"
                    size: 13
                    color: Theme.dark ? "#E8A867" : "#B25E12"
                }
                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    text: restartChip.item?.name ?? ""
                    font.pixelSize: Theme.fs(12)
                    font.weight: Font.DemiBold
                }
                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    text: restartChip.item?.status ?? ""
                    font.pixelSize: Theme.fs(12)
                    color: Theme.tok.fgFaint
                }
            }
            Hit {
                anchors.fill: parent
                onClicked: Pocod.call("ui", { surface: "palette", mode: "services", unit: restartChip.item.unit })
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
                    model: Privacy.kinds

                    Icon {
                        required property string modelData

                        anchors.verticalCenter: parent.verticalCenter
                        icon: Privacy.icon(modelData)
                        size: 16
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

        Row {
            visible: root.segments.includes("status")
            // While Espresso is on, so you never forget the laptop won't sleep.
            StatusIcon {
                visible: Pocod.controls.espresso.mode > 0
                view: "espresso"

                Icon {
                    anchors.centerIn: parent
                    icon: Pocod.controls.espresso.mode === 2 ? "doppio" : "espresso"
                    size: 19
                    color: Theme.tok.fg
                }
            }
            // A connected headset or speaker (HHeadphones): its peek folds into this icon, drawn as
            // the one the sound goes to, else the first.
            StatusIcon {
                readonly property var headsets: (Bluetooth.devices.values ?? []).filter(d => d.connected && (d.icon ?? "").startsWith("audio"))
                readonly property var shown: headsets.find(d => (Pipewire.defaultAudioSink?.description ?? "").includes(d.name)) ?? headsets[0] ?? null

                visible: headsets.length > 0
                view: "bt"

                Icon {
                    anchors.centerIn: parent
                    icon: parent.shown ? Devices.icon(parent.shown) : "headphones"
                    size: 19
                    color: Theme.tok.fg
                }
            }
            StatusIcon {
                view: "wifi"

                Inspectable {
                    name: "Peek strip › Wi-Fi"
                    drawnBy: "strip/Header.qml"
                    from: "NetworkManager, through Quickshell.Networking"
                }

                Icon {
                    anchors.centerIn: parent
                    icon: "wifi"
                    size: 19
                    level: root.wifi ? Math.round(root.wifi.signalStrength * 100) : 0
                    color: Theme.tok.fg
                }
            }
            StatusIcon {
                visible: root.sink !== null
                view: "volume"

                Inspectable {
                    name: "Peek strip › volume"
                    setting: "sound.enabled"
                    drawnBy: "strip/Header.qml"
                    from: "PipeWire, the default output"
                }

                Icon {
                    anchors.centerIn: parent
                    icon: root.sink?.audio?.muted ? "mute" : "volume"
                    size: 19
                    level: Math.round((root.sink?.audio?.volume ?? 0) * 100)
                    color: Theme.tok.fg
                }
            }
            StatusIcon {
                visible: root.battery.isLaptopBattery
                view: "power"
                width: batteryRow.implicitWidth + 16

                Inspectable {
                    name: "Peek strip › battery"
                    drawnBy: "kit/Battery.qml"
                    from: "UPower, the display device"
                }

                Row {
                    id: batteryRow

                    anchors.centerIn: parent
                    spacing: 5

                    Battery {
                        anchors.verticalCenter: parent.verticalCenter
                        size: 21
                        color: Theme.tok.fg
                    }
                    // Kept when the strip expands, so the row doesn't shift under the pointer. At 10%
                    // and below on battery it turns urgent and says how long is left (board HEdge).
                    Label {
                        readonly property bool low: root.battery.percentage <= 0.1 && root.battery.state === UPowerDeviceState.Discharging
                        readonly property int minutes: Math.round(root.battery.timeToEmpty / 60)

                        anchors.verticalCenter: parent.verticalCenter
                        text: Math.round(root.battery.percentage * 100) + "%" + (low && minutes > 0 ? `  about ${minutes} min` : "")
                        font.pixelSize: Theme.fs(13)
                        font.weight: Font.DemiBold
                        color: low ? Theme.tok.urgent : Theme.tok.fg
                    }
                }
            }
        }

        // A count instead of a bell badge: unread notifications.
        Segment {
            id: unreadSegment

            visible: root.segments.includes("unread")
            filled: true
            onClicked: root.column("notifications")
            onRightClicked: root.chipMenu("notifications", unreadSegment.mapToItem(null, 0, 0).x)

            Inspectable {
                parent: unreadSegment
                name: "Peek strip › unread count"
                setting: "notifications.toast"
                drawnBy: "strip/Header.qml"
                from: "pocod's notification history"
            }

            Row {
                anchors.verticalCenter: parent.verticalCenter
                spacing: 6

                Icon {
                    anchors.verticalCenter: parent.verticalCenter
                    icon: "bell"
                    size: 16
                    color: Theme.tok.fg
                }
                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    text: Pocod.unread
                    font.pixelSize: Theme.fs(13)
                    font.weight: Font.Bold
                }
            }
        }
    }

    // Centred on the strip, so it stays put whatever the title and the tray do.
    Segment {
        id: clockSegment

        visible: root.segments.includes("clock")
        anchors.centerIn: parent
        onClicked: root.column("calendar")

        Inspectable {
            parent: clockSegment
            name: "Peek strip › clock"
            drawnBy: "Clock.qml"
            from: "the system clock, restarted on resume"
        }

        Label {
            anchors.verticalCenter: parent.verticalCenter
            text: (Pocod.config.strip?.date ?? true ? Qt.formatDate(Clock.now, "ddd d MMM") + "  " : "") + Clock.time(Clock.now)
            font.pixelSize: Theme.fs(13)
            font.weight: Font.DemiBold
        }
    }

    // The player's chip, beside the clock while something plays or is paused (HMedia).
    Rectangle {
        visible: Media.showing && root.segments.includes("media")

        Inspectable {
            name: "Peek strip › media chip"
            drawnBy: "strip/Header.qml"
            from: "MPRIS, the active player"
        }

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
                font.pixelSize: Theme.fs(12)
                font.weight: Font.DemiBold
            }
            Label {
                anchors.verticalCenter: parent.verticalCenter
                visible: text !== ""
                width: Math.min(implicitWidth, 100)
                text: Media.active?.trackArtist ?? ""
                font.pixelSize: Theme.fs(12)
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
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            onClicked: mouse => {
                if (mouse.button === Qt.RightButton)
                    root.chipMenu("media", parent.mapToItem(null, 0, 0).x);
                else
                    Pocod.call("ui", { surface: "player", x: parent.mapToItem(null, parent.width / 2, 0).x });
            }
        }
    }

    // A status icon in its own round hit area, which opens `view` under it.
    component StatusIcon: Item {
        id: statusIcon

        property string view

        width: 31
        height: 30

        Hit {
            anchors.fill: parent
            radius: 15
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            onClicked: mouse => {
                if (mouse.button === Qt.RightButton)
                    root.chipMenu(statusIcon.view, statusIcon.mapToItem(null, 0, 0).x);
                else
                    root.section(statusIcon.view, statusIcon.mapToItem(null, statusIcon.width / 2, 0).x);
            }
        }
    }

    // A clickable pill around a segment.
    component Segment: Rectangle {
        id: segment

        default property alias content: inner.data
        property bool filled
        property int pad: 10

        signal clicked
        signal rightClicked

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
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            onClicked: mouse => mouse.button === Qt.RightButton ? segment.rightClicked() : segment.clicked()
        }
    }
}
