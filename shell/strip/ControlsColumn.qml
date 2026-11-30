import QtQuick
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Networking
import Quickshell.Services.Pipewire
import Quickshell.Services.UPower
import Quickshell.Widgets
import qs
import qs.kit

// The expanded strip's Controls column (boards HBarExpand, HControl): paired toggles, the
// sliders and the player. ↵ or › on Wi-Fi, Bluetooth, Espresso or the volume's device opens
// its list in place, one level deeper; Esc comes back. Every change goes through pocod.
Item {
    id: root

    // "", or the open list: "wifi", "bt", "espresso", "output", "input", "media".
    property string view: ""
    property int selected: 0
    // The panel's keys are on this column; the selection only shows while they are.
    property bool focused: true
    readonly property int at: focused ? selected : -1
    // The network waiting for its password.
    property string asking: ""

    // ← past the left toggles: the panel moves to the previous column.
    signal leave
    // The password field let go of the keyboard.
    signal refocus
    // Settings opened: the panel gives up the keyboard to its window.
    signal close

    onAskingChanged: if (asking === "")
        refocus()

    readonly property bool glass: Theme.skin === "glass"
    readonly property var wifiDevice: Networking.devices.values.find(d => d.type === DeviceType.Wifi) ?? null
    readonly property var network: wifiDevice?.networks.values.find(n => n.connected) ?? null
    readonly property var adapter: Bluetooth.defaultAdapter
    readonly property var sink: Pipewire.defaultAudioSink
    readonly property var source: Pipewire.defaultAudioSource
    readonly property var player: Media.active
    readonly property var espresso: Pocod.controls.espresso
    readonly property var profiles: ["power-saver", "balanced"].concat(PowerProfiles.hasPerformanceProfile ? ["performance"] : [])
    readonly property string profile: ["power-saver", "balanced", "performance"][PowerProfiles.profile] ?? "balanced"
    readonly property var untilLabels: ({ forever: "", "1h": "for 1 hour", "3h": "for 3 hours", plugged: "while plugged in" })

    readonly property var toggles: [
        {
            id: "wifi",
            icon: "wifi",
            level: network ? Math.round(network.signalStrength * 100) : 0,
            label: "Wi-Fi",
            on: Networking.wifiEnabled,
            value: !Networking.wifiHardwareEnabled ? "Blocked (rfkill)" : !Networking.wifiEnabled ? "Off" : network?.name ?? "Not connected",
            list: true,
            disabled: !Networking.wifiHardwareEnabled
        },
        {
            id: "bt",
            icon: "bluetooth",
            level: 100,
            label: "Bluetooth",
            on: adapter?.enabled ?? false,
            value: !adapter ? "No adapter" : adapter.state === BluetoothAdapterState.Blocked ? "Blocked (rfkill)" : !adapter.enabled ? "Off" : connectedCount > 0 ? connectedCount + " connected" : "On",
            list: true,
            disabled: !adapter || adapter.state === BluetoothAdapterState.Blocked
        },
        { id: "dnd", icon: "moon", level: 100, label: "Do not disturb", on: Pocod.dnd, value: Pocod.dnd ? "On" : "Off" },
        { id: "power", icon: "bolt", level: 100, label: "Power", on: true, value: ({ "power-saver": "Saver", balanced: "Balanced", performance: "Performance" })[profile] },
        {
            id: "espresso",
            icon: espresso.mode === 2 ? "doppio" : espresso.mode === 1 ? "espresso" : "cupidle",
            level: 100,
            label: "Espresso",
            on: espresso.mode > 0,
            value: espresso.mode === 0 ? "Off" : [espresso.mode === 2 ? "Double" : "On", untilLabels[espresso.until]].filter(s => s).join(", "),
            list: true
        },
        { id: "night", icon: "sun", level: 100, label: "Night light", on: Pocod.controls.nightlight, value: Pocod.controls.nightlight ? "19:30 to 07:00" : "Off" }
    ]
    readonly property int connectedCount: adapter ? adapter.devices.values.filter(d => d.connected).length : 0
    // The rows ↑↓ walk through: the toggles, then the sliders, then the player.
    property int brightnessBefore: 50
    readonly property var rows: toggles.map(t => t.id).concat(["volume"], source ? ["mic"] : [], Pocod.controls.screen !== null ? ["brightness"] : [], player ? ["media"] : [])

    function toggle(id) {
        if (id === "wifi")
            Pocod.call("wifi.enable", { on: !Networking.wifiEnabled });
        else if (id === "bt" && adapter)
            Pocod.call("bt.power", { adapter: adapter.dbusPath, on: !adapter.enabled });
        else if (id === "dnd")
            Pocod.call("dnd.toggle", {});
        else if (id === "power")
            Pocod.call("power.set", { profile: profiles[(profiles.indexOf(profile) + 1) % profiles.length] });
        else if (id === "espresso")
            Pocod.call("espresso.toggle", {});
        else if (id === "night")
            Pocod.call("nightlight.toggle", {});
        else if (id === "volume")
            Pocod.call("volume.mute", { on: !root.sink?.audio?.muted });
        else if (id === "mic")
            Pocod.call("volume.mute", { input: true, on: !root.source?.audio?.muted });
        else if (id === "media" && player)
            player.togglePlaying();
    }

    function open(id) {
        const lists = { wifi: "wifi", bt: "bt", espresso: "espresso", volume: "output", mic: "input", media: "media" };
        if (!lists[id])
            return toggle(id);
        view = lists[id];
        selected = 0;
        if (id === "wifi")
            Pocod.call("wifi.scan", {});
    }

    // Back to the main view, as the panel closes or moves on.
    function reset() {
        asking = "";
        view = "";
        selected = 0;
    }

    function back() {
        if (asking !== "") {
            asking = "";
            return true;
        }
        if (view === "")
            return false;
        selected = rows.indexOf({ wifi: "wifi", bt: "bt", espresso: "espresso", output: "volume", input: "mic", media: "media" }[view]);
        view = "";
        return true;
    }

    // Keys while the column has focus; false when the panel should handle the key.
    function key(event) {
        const k = event.key, shift = event.modifiers & Qt.ShiftModifier, ctrl = event.modifiers & Qt.ControlModifier;
        if (view === "wifi")
            return wifiList.key(k, ctrl);
        if (view === "bt")
            return btList.key(k);
        if (view === "espresso")
            return espressoList.key(k, event.text);
        if (view === "output")
            return outputList.key(k);
        if (view === "input")
            return inputList.key(k);
        if (view === "media")
            return playerBody.key(event);
        const id = rows[selected];
        const inPairs = selected < toggles.length;
        if (k === Qt.Key_Up)
            selected = inPairs ? Math.max(0, selected - 2) : (selected === toggles.length ? toggles.length - 2 : selected - 1);
        else if (k === Qt.Key_Down)
            selected = inPairs ? Math.min(selected + 2 < toggles.length ? selected + 2 : toggles.length, rows.length - 1) : Math.min(rows.length - 1, selected + 1);
        else if (k === Qt.Key_Left && inPairs && selected % 2 === 0)
            leave();
        else if (k === Qt.Key_Left && inPairs)
            selected -= 1;
        else if (k === Qt.Key_Right && inPairs && selected % 2 === 0)
            selected += 1;
        else if ((k === Qt.Key_Left || k === Qt.Key_Right) && (id === "volume" || id === "mic" || id === "brightness")) {
            const by = (k === Qt.Key_Left ? -1 : 1) * (shift ? 1 : 5);
            if (id === "volume")
                Pocod.call("volume.step", { by: by });
            else if (id === "mic")
                Pocod.call("volume.set", { input: true, value: Math.max(0, Math.min(1, (source?.audio?.volume ?? 0) + by / 100)) });
            else
                Pocod.call("brightness.set", { value: Math.max(0, Math.min(100, Pocod.controls.screen + by)) });
        } else if ((k === Qt.Key_Left || k === Qt.Key_Right) && id === "media" && player)
            k === Qt.Key_Left ? player.previous() : player.next();
        else if (k === Qt.Key_Space)
            toggle(id);
        else if (k === Qt.Key_Return || k === Qt.Key_Enter)
            open(id);
        else
            return k === Qt.Key_Right;
        return true;
    }

    PwObjectTracker {
        objects: [root.sink, root.source]
    }

    // The board's slider colours: a thin track, filled grey in Calm and in the accent in Glass.
    readonly property color track: glass ? (Theme.dark ? Qt.rgba(1, 1, 1, .12) : Theme.rgba(20, 24, 40, .12)) : (Theme.dark ? Qt.rgba(1, 1, 1, .10) : Theme.rgba(20, 22, 28, .10))
    readonly property color fill: glass ? Theme.tok.accent : (Theme.dark ? Theme.rgba(233, 234, 236, .7) : Theme.rgba(20, 22, 28, .55))

    implicitHeight: [main, wifiList, btList, espressoList, outputList, inputList, mediaList].find(v => v.visible)?.implicitHeight ?? 0

    // The main view.
    Column {
        id: main

        visible: root.view === ""
        width: parent.width
        spacing: 10

        Item {
            width: parent.width
            height: 24

            Label {
                id: controlsTitle

                anchors.verticalCenter: parent.verticalCenter
                text: "Controls"
                font.pixelSize: 15
                font.weight: Font.DemiBold
            }
            DevMark {
                anchors.left: controlsTitle.right
                anchors.leftMargin: 10
                anchors.verticalCenter: parent.verticalCenter
            }
            IconButton {
                anchors.right: parent.right
                icon: "sliders"
                size: 16
                onClicked: {
                    Pocod.call("ui", { surface: "settings" });
                    root.close();
                }
            }
        }

        Grid {
            width: parent.width
            columns: 2
            columnSpacing: 8
            rowSpacing: 8

            Repeater {
                model: root.toggles

                Toggle {
                    required property var modelData
                    required property int index

                    width: (parent.width - 8) / 2
                    item: modelData
                    isSelected: root.view === "" && root.at === index
                    onToggled: {
                        root.selected = index;
                        root.toggle(modelData.id);
                    }
                    onOpened: {
                        root.selected = index;
                        root.open(modelData.id);
                    }
                }
            }
        }

        Slider {
            id: volumeSlider

            icon: root.sink?.audio?.muted ? "mute" : "volume"
            value: Math.round((root.sink?.audio?.volume ?? 0) * 100)
            isSelected: root.rows[root.at] === "volume"
            chip: root.sink ? (root.sink.nickname || root.sink.description || root.sink.name) : ""
            chipIcon: (chip).match(/head|buds|XM/i) ? "headphones" : "speaker"
            onMoved: v => Pocod.call("volume.set", { value: v / 100 })
            onIconClicked: root.toggle("volume")
            onChipClicked: root.open("volume")
        }

        // The microphone: its level and, in the chip, the input in use.
        Slider {
            visible: root.source !== null
            icon: root.source?.audio?.muted ? "micoff" : "mic"
            value: Math.round((root.source?.audio?.volume ?? 0) * 100)
            isSelected: root.rows[root.at] === "mic"
            chip: root.source ? (root.source.nickname || root.source.description || root.source.name) : ""
            chipIcon: "mic"
            onMoved: v => Pocod.call("volume.set", { input: true, value: v / 100 })
            onIconClicked: root.toggle("mic")
            onChipClicked: root.open("mic")
        }

        Slider {
            visible: Pocod.controls.screen !== null
            icon: "sun"
            value: Pocod.controls.screen ?? 0
            isSelected: root.rows[root.at] === "brightness"
            onMoved: v => Pocod.call("brightness.set", { value: v })
            // Like mute: to 0, and back to where it was.
            onIconClicked: {
                if (value > 0)
                    root.brightnessBefore = value;
                Pocod.call("brightness.set", { value: value > 0 ? 0 : root.brightnessBefore });
            }
        }

        // The player: compact here, in full on the media board.
        Rectangle {
            visible: root.player !== null
            width: parent.width
            height: 60
            radius: 16
            color: Theme.tok.bgField
            border.width: root.rows[root.at] === "media" ? 1.5 : 0
            border.color: Theme.tok.selRing

            // Under the buttons: the rest of the card opens the player in place.
            Hit {
                anchors.fill: parent
                onClicked: root.open("media")
            }

            // A Rectangle's clip is square: this one cuts the art to its rounded corners.
            ClippingRectangle {
                id: art

                x: 12
                anchors.verticalCenter: parent.verticalCenter
                width: 40
                height: 40
                radius: 4
                color: Theme.tok.bgField

                Icon {
                    anchors.centerIn: parent
                    visible: artImage.status !== Image.Ready
                    icon: "music"
                    size: 17
                    color: Theme.tok.fgMuted
                }
                Image {
                    id: artImage

                    anchors.fill: parent
                    source: root.player?.trackArtUrl ?? ""
                    fillMode: Image.PreserveAspectCrop
                    sourceSize: Qt.size(80, 80)
                }
            }
            Column {
                anchors.left: art.right
                anchors.leftMargin: 12
                anchors.right: buttons.left
                anchors.rightMargin: 8
                anchors.verticalCenter: parent.verticalCenter

                Label {
                    width: parent.width
                    text: root.player?.trackTitle ?? ""
                    font.pixelSize: 13
                    font.weight: Font.DemiBold
                }
                Label {
                    width: parent.width
                    text: root.player?.trackArtist ?? ""
                    font.pixelSize: 12
                    color: Theme.tok.fgFaint
                }
            }
            Row {
                id: buttons

                anchors.right: parent.right
                anchors.rightMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                spacing: 8

                IconButton {
                    icon: "prev"
                    size: 14
                    onClicked: root.player.previous()
                }
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 32
                    height: 32
                    radius: 16
                    color: Theme.tok.bgField

                    Icon {
                        anchors.centerIn: parent
                        icon: root.player?.isPlaying ? "pause" : "play"
                        size: 13
                        color: Theme.tok.fg
                    }
                    Hit {
                        anchors.fill: parent
                        onClicked: root.player.togglePlaying()
                    }
                }
                IconButton {
                    icon: "next"
                    size: 14
                    onClicked: root.player.next()
                }
            }
        }
    }

    // Wi-Fi, one level deeper. A password is one more step here instead of a dialog.
    SubList {
        id: wifiList

        readonly property var networks: {
            const seen = new Set();
            return (root.wifiDevice?.networks.values ?? []).filter(n => n.name !== "" && !seen.has(n.name) && seen.add(n.name)).sort((a, b) => b.connected - a.connected || b.signalStrength - a.signalStrength);
        }

        function key(k, ctrl) {
            const n = networks[root.selected];
            if (root.asking !== "")
                return false;
            if (k === Qt.Key_Up)
                root.selected = Math.max(0, root.selected - 1);
            else if (k === Qt.Key_Down)
                root.selected = Math.min(networks.length - 1, root.selected + 1);
            else if ((k === Qt.Key_Return || k === Qt.Key_Enter) && ctrl && n)
                Pocod.call("wifi.forget", { ssid: n.name });
            else if ((k === Qt.Key_Return || k === Qt.Key_Enter) && n)
                connect(n);
            else if (k === Qt.Key_R && ctrl)
                Pocod.call("wifi.scan", {});
            else
                return false;
            return true;
        }

        function connect(n) {
            if (n.connected)
                return;
            if (n.known || n.security === WifiSecurityType.Open)
                Pocod.call("wifi.connect", { ssid: n.name });
            else {
                root.asking = n.name;
                passwordInput.text = "";
                passwordInput.forceActiveFocus();
            }
        }

        visible: root.view === "wifi"
        title: "Wi-Fi"
        keys: root.asking !== "" ? [["↵", "join"], ["esc", "cancel"]] : [["↵", "join"], ["ctrl+↵", "forget"], ["ctrl+r", "rescan"]]

        Repeater {
            model: wifiList.networks

            ListRow {
                required property var modelData
                required property int index

                isSelected: root.at === index
                icon: "wifi"
                level: Math.round(modelData.signalStrength * 100)
                iconColor: modelData.connected || isSelected ? Theme.tok.accent : Theme.tok.fgMuted
                label: modelData.name
                value: modelData.connected ? "Connected" : modelData.state === ConnectionState.Connecting ? "Joining…" : modelData.known ? "Saved" : modelData.security === WifiSecurityType.Open ? "Open" : ""
                secure: modelData.security !== WifiSecurityType.Open
                onClicked: {
                    root.selected = index;
                    wifiList.connect(modelData);
                }
            }
        }

        Rectangle {
            visible: root.asking !== ""
            width: parent.width
            height: 44
            radius: 12
            color: Theme.tok.bgField
            border.width: 1.5
            border.color: Theme.tok.selRing

            Icon {
                x: 10
                anchors.verticalCenter: parent.verticalCenter
                icon: "lock"
                size: 16
                color: Theme.tok.fgMuted
            }
            TextInput {
                id: passwordInput

                x: 36
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - 46
                echoMode: TextInput.Password
                font.family: Theme.tok.fontUi
                font.pixelSize: 13
                color: Theme.tok.fg
                Keys.onPressed: event => {
                    if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                        Pocod.call("wifi.connect", { ssid: root.asking, psk: text });
                        root.asking = "";
                        event.accepted = true;
                    } else if (event.key === Qt.Key_Escape) {
                        root.asking = "";
                        event.accepted = true;
                    }
                }
            }
            Label {
                x: 36
                anchors.verticalCenter: parent.verticalCenter
                visible: passwordInput.text === ""
                text: "Password for " + root.asking
                font.pixelSize: 13
                color: Theme.tok.fgFaint
            }
        }
    }

    SubList {
        id: btList

        // ponytail: paired devices only; pairing a new one needs a BlueZ agent, later.
        readonly property var devices: (root.adapter?.devices.values ?? []).filter(d => d.paired || d.connected).sort((a, b) => b.connected - a.connected)

        function key(k) {
            const d = devices[root.selected];
            if (k === Qt.Key_Up)
                root.selected = Math.max(0, root.selected - 1);
            else if (k === Qt.Key_Down)
                root.selected = Math.min(devices.length - 1, root.selected + 1);
            else if ((k === Qt.Key_Return || k === Qt.Key_Enter) && d)
                Pocod.call("bt.connect", { device: d.dbusPath, on: !d.connected });
            else
                return false;
            return true;
        }

        function iconFor(d) {
            const i = d.icon ?? "";
            return i.includes("head") || i.includes("audio") ? "headphones" : i.includes("keyboard") ? "keyboard" : i.includes("phone") ? "phone" : "bluetooth";
        }

        visible: root.view === "bt"
        title: "Bluetooth"
        keys: [["↵", "connect or disconnect"]]

        Repeater {
            model: btList.devices

            ListRow {
                required property var modelData
                required property int index

                isSelected: root.at === index
                icon: btList.iconFor(modelData)
                iconColor: modelData.connected || isSelected ? Theme.tok.accent : Theme.tok.fgMuted
                label: modelData.name
                value: [modelData.state === BluetoothDeviceState.Connecting ? "Connecting…" : modelData.connected ? "Connected" : "Paired", modelData.batteryAvailable ? Math.round(modelData.battery * 100) + "%" : ""].filter(s => s).join(" · ")
                onClicked: {
                    root.selected = index;
                    Pocod.call("bt.connect", { device: modelData.dbusPath, on: !modelData.connected });
                }
            }
        }

        Label {
            visible: btList.devices.length === 0
            leftPadding: 10
            text: root.adapter?.enabled ? "No paired devices" : "Bluetooth is off"
            font.pixelSize: 13
            color: Theme.tok.fgFaint
        }
    }

    // Espresso: one of three modes, for how long, and the limits that switch it off.
    SubList {
        id: espressoList

        readonly property var modes: [
            { icon: "cupidle", l: "Off", d: "Sleep and lid close work as usual." },
            { icon: "espresso", l: "Espresso", d: "Stays awake: never sleeps when idle. The screen can still dim and lock. Closing the lid still sleeps." },
            { icon: "doppio", l: "Double espresso", d: "Espresso that also ignores closing the lid, for downloads, builds or music with the lid shut." }
        ]
        readonly property var untils: [["forever", "Until I turn it off"], ["1h", "1 hour"], ["3h", "3 hours"], ["plugged", "While plugged in"]]
        readonly property var safety: [
            { key: "espresso.low_battery", l: "Turn off at 15% battery", d: "Then it sleeps normally, even with the lid closed" },
            { key: "espresso.heat", l: "Turn off if it gets hot", d: "Above 85 °C inside, e.g. in a closed bag" }
        ]
        // ↑↓ walk the modes, the durations, then the switches.
        readonly property int count: modes.length + untils.length + safety.length

        function choose(i) {
            if (i < modes.length)
                Pocod.call("espresso.set", { mode: i, until: root.espresso.until });
            else if (i < modes.length + untils.length)
                Pocod.call("espresso.set", { mode: Math.max(1, root.espresso.mode), until: untils[i - modes.length][0] });
            else {
                const s = safety[i - modes.length - untils.length];
                Pocod.call("config.set", { key: s.key, value: !(Pocod.config.espresso?.[s.key.split(".")[1]] ?? true) });
            }
        }

        function key(k, text) {
            if (k === Qt.Key_Up)
                root.selected = Math.max(0, root.selected - 1);
            else if (k === Qt.Key_Down)
                root.selected = Math.min(count - 1, root.selected + 1);
            else if (k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_Space)
                choose(root.selected);
            else if (["0", "1", "2"].includes(text))
                choose(Number(text));
            else
                return false;
            return true;
        }

        visible: root.view === "espresso"
        title: "Espresso"
        keys: [["0 1 2", "mode"], ["↵", "choose"]]

        Repeater {
            model: espressoList.modes

            Rectangle {
                required property var modelData
                required property int index
                readonly property bool on: root.espresso.mode === index

                width: parent.width
                height: Math.max(58, modeText.implicitHeight + 16)
                radius: 14
                color: on ? Theme.tok.selFill : "transparent"
                border.width: on || root.at === index ? 1.5 : 0
                border.color: Theme.tok.selRing

                Icon {
                    x: 12
                    anchors.verticalCenter: parent.verticalCenter
                    icon: modelData.icon
                    size: 17
                    color: parent.on ? Theme.tok.fg : Theme.tok.fgFaint
                }
                Column {
                    id: modeText

                    x: 41
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - 41 - 64

                    Label {
                        text: modelData.l
                        font.weight: Font.DemiBold
                    }
                    Label {
                        width: parent.width
                        text: modelData.d
                        wrapMode: Text.Wrap
                        elide: Text.ElideNone
                        font.pixelSize: 12
                        lineHeight: 17
                        lineHeightMode: Text.FixedHeight
                        color: Theme.tok.fgFaint
                    }
                }
                Rectangle {
                    anchors.right: modeKey.left
                    anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                    width: 18
                    height: 18
                    radius: 9
                    color: "transparent"
                    border.width: 1.5
                    border.color: parent.on ? (root.glass ? Theme.tok.accent : Theme.tok.fg) : Theme.tok.lineStrong

                    Rectangle {
                        anchors.centerIn: parent
                        visible: parent.parent.on
                        width: 8
                        height: 8
                        radius: 4
                        color: root.glass ? Theme.tok.accent : Theme.tok.fg
                    }
                }
                Key {
                    id: modeKey

                    anchors.right: parent.right
                    anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                    keys: String(index)
                }
                Hit {
                    anchors.fill: parent
                    onClicked: espressoList.choose(index)
                }
            }
        }

        Label {
            topPadding: 6
            leftPadding: 4
            text: "For how long"
            font.pixelSize: 12
            font.weight: Font.Bold
            color: Theme.tok.fgFaint
        }

        Flow {
            width: parent.width
            spacing: 6

            Repeater {
                model: espressoList.untils

                Rectangle {
                    required property var modelData
                    required property int index
                    readonly property bool on: root.espresso.until === modelData[0]

                    width: untilLabel.implicitWidth + 24
                    height: 32
                    radius: 16
                    color: on ? Theme.tok.selFill : Theme.tok.bgField
                    border.width: on || root.at === espressoList.modes.length + index ? 1.5 : 0
                    border.color: Theme.tok.selRing

                    Label {
                        id: untilLabel

                        anchors.centerIn: parent
                        text: modelData[1]
                        font.pixelSize: 12
                        font.weight: parent.on ? Font.Bold : Font.Medium
                    }
                    Hit {
                        anchors.fill: parent
                        onClicked: espressoList.choose(espressoList.modes.length + index)
                    }
                }
            }
        }

        // Only for Double espresso, and it stays while you choose a duration.
        Rectangle {
            visible: root.espresso.mode === 2
            width: parent.width
            height: warning.implicitHeight + 24
            radius: 14
            color: Qt.alpha(Theme.tok.urgent, Theme.dark ? .12 : .08)
            border.width: 1
            border.color: Qt.alpha(Theme.tok.urgent, .35)

            Icon {
                x: 14
                y: 12
                icon: "battery"
                level: 40
                size: 18
                color: Theme.tok.urgent
            }
            Column {
                id: warning

                x: 44
                y: 12
                width: parent.width - 58
                spacing: 4

                Label {
                    text: "Double espresso drains the battery"
                    font.pixelSize: 13
                    font.weight: Font.Bold
                }
                Label {
                    width: parent.width
                    text: "On battery, a closed laptop keeps running in a bag: it gets warm and empties fast. Best with the charger in."
                    wrapMode: Text.Wrap
                    elide: Text.ElideNone
                    font.pixelSize: 12
                    lineHeight: 18
                    lineHeightMode: Text.FixedHeight
                    color: Theme.tok.fgMuted
                }
            }
        }

        Repeater {
            model: espressoList.safety

            Rectangle {
                required property var modelData
                required property int index
                readonly property bool on: Pocod.config.espresso?.[modelData.key.split(".")[1]] ?? true

                width: parent.width
                height: 46
                radius: 12
                color: "transparent"
                border.width: root.at === espressoList.modes.length + espressoList.untils.length + index ? 1.5 : 0
                border.color: Theme.tok.selRing

                Column {
                    x: 8
                    anchors.verticalCenter: parent.verticalCenter

                    Label {
                        text: modelData.l
                        font.pixelSize: 13
                    }
                    Label {
                        text: modelData.d
                        font.pixelSize: 12
                        color: Theme.tok.fgFaint
                    }
                }
                Switch {
                    anchors.right: parent.right
                    anchors.rightMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    on: parent.on
                }
                Hit {
                    anchors.fill: parent
                    onClicked: espressoList.choose(espressoList.modes.length + espressoList.untils.length + index)
                }
            }
        }
    }

    SubList {
        id: outputList

        readonly property var sinks: Pipewire.nodes.values.filter(n => n.isSink && !n.isStream && n.audio)

        function key(k) {
            const n = sinks[root.selected];
            if (k === Qt.Key_Up)
                root.selected = Math.max(0, root.selected - 1);
            else if (k === Qt.Key_Down)
                root.selected = Math.min(sinks.length - 1, root.selected + 1);
            else if ((k === Qt.Key_Return || k === Qt.Key_Enter) && n)
                Pocod.call("audio.default", { node: n.id });
            else
                return false;
            return true;
        }

        visible: root.view === "output"
        title: "Output"
        keys: [["↵", "use it"]]

        Repeater {
            model: outputList.sinks

            ListRow {
                required property var modelData
                required property int index

                isSelected: root.at === index
                icon: (modelData.description ?? "").match(/head|buds|XM/i) ? "headphones" : "speaker"
                iconColor: modelData === root.sink || isSelected ? Theme.tok.accent : Theme.tok.fgMuted
                label: modelData.nickname || modelData.description || modelData.name
                // A Bluetooth headset's battery, from BlueZ (board HHeadphones).
                readonly property var headset: (root.adapter?.devices.values ?? []).find(d => d.connected && d.batteryAvailable && (modelData.description ?? "").includes(d.name)) ?? null
                value: [headset ? Math.round(headset.battery * 100) + "%" : "", modelData === root.sink ? "Current" : ""].filter(v => v !== "").join("  ")
                onClicked: {
                    root.selected = index;
                    Pocod.call("audio.default", { node: modelData.id });
                }
            }
        }
    }

    SubList {
        id: inputList

        readonly property var sources: Pipewire.nodes.values.filter(n => !n.isSink && !n.isStream && n.audio)

        function key(k) {
            const n = sources[root.selected];
            if (k === Qt.Key_Up)
                root.selected = Math.max(0, root.selected - 1);
            else if (k === Qt.Key_Down)
                root.selected = Math.min(sources.length - 1, root.selected + 1);
            else if ((k === Qt.Key_Return || k === Qt.Key_Enter) && n)
                Pocod.call("audio.default", { node: n.id });
            else
                return false;
            return true;
        }

        visible: root.view === "input"
        title: "Input"
        keys: [["↵", "use it"]]

        Repeater {
            model: inputList.sources

            ListRow {
                required property var modelData
                required property int index

                isSelected: root.at === index
                icon: "mic"
                iconColor: modelData === root.source || isSelected ? Theme.tok.accent : Theme.tok.fgMuted
                label: modelData.nickname || modelData.description || modelData.name
                value: modelData === root.source ? "Current" : ""
                onClicked: {
                    root.selected = index;
                    Pocod.call("audio.default", { node: modelData.id });
                }
            }
        }
    }

    // The player, in place of the column, like the Wi-Fi list (board HMedia).
    SubList {
        id: mediaList

        visible: root.view === "media"
        title: root.player?.identity ?? "Player"
        keys: [["space", "play"], ["←→", "seek"], ["tab", "next player"]]

        PlayerBody {
            id: playerBody

            width: parent.width
        }
    }

    // A paired toggle (HBarExpand): on is a lighter fill and a brighter icon; the › half of a
    // split toggle opens its list.
    component Toggle: Rectangle {
        id: toggle

        property var item
        property bool isSelected

        signal toggled
        signal opened

        height: 52
        radius: 16
        opacity: item.disabled ? 0.5 : 1
        color: item.on ? (toggleHover.hovered ? Qt.lighter(Theme.tok.onBg, 1.3) : Theme.tok.onBg) : (toggleHover.hovered ? Qt.lighter(Theme.tok.bgField, 1.6) : Theme.tok.bgField)
        border.width: isSelected ? (root.glass ? 2 : 1.5) : 0
        border.color: Qt.alpha(Theme.tok.accent, root.glass ? .85 : .8)

        HoverHandler {
            id: toggleHover
        }

        Row {
            x: 12
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - 24 - (toggle.item.list ? 34 : 0)
            spacing: 10

            Icon {
                anchors.verticalCenter: parent.verticalCenter
                icon: toggle.item.icon
                level: toggle.item.level
                size: 16
                color: toggle.item.on ? Theme.tok.fg : Theme.tok.fgFaint
            }
            Column {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - 26

                Label {
                    width: parent.width
                    text: toggle.item.label
                    font.pixelSize: 13
                    font.weight: Font.DemiBold
                }
                Label {
                    width: parent.width
                    text: toggle.item.value
                    font.pixelSize: 11
                    color: Theme.tok.fgFaint
                }
            }
        }

        MouseArea {
            cursorShape: Qt.PointingHandCursor
            anchors.fill: parent
            anchors.rightMargin: toggle.item.list ? 34 : 0
            enabled: !toggle.item.disabled
            onClicked: toggle.toggled()
        }

        Item {
            visible: toggle.item.list === true
            anchors.right: parent.right
            width: 34
            height: parent.height

            Rectangle {
                width: 1
                height: parent.height
                color: Theme.tok.line
            }
            Icon {
                anchors.centerIn: parent
                icon: "chevron"
                size: 15
                color: Theme.tok.fgFaint
            }
            MouseArea {
                cursorShape: Qt.PointingHandCursor
                anchors.fill: parent
                enabled: !toggle.item.disabled
                onClicked: toggle.opened()
            }
        }
    }

    // A slider (HBarExpand): the icon, a thin track with a knob, the value; the volume also
    // shows its output device.
    component Slider: Rectangle {
        id: slider

        property string icon
        property int value
        property bool isSelected
        property string chip
        property string chipIcon: "headphones"
        // While dragging the slider follows the pointer, and sends the latest value at most
        // every 60 ms: one request per pixel queued up behind wpctl.
        property bool dragging: false
        property int dragValue: 0
        property bool pending: false
        readonly property int shown: dragging ? dragValue : value

        signal moved(int value)
        signal chipClicked
        signal iconClicked

        function drag(x, width) {
            dragValue = Math.round(Math.max(0, Math.min(1, x / width)) * 100);
            pending = true;
        }

        width: parent.width
        height: 40
        radius: 12
        color: "transparent"
        border.width: isSelected ? 1.5 : 0
        border.color: Theme.tok.selRing

        Timer {
            interval: 60
            repeat: true
            running: slider.dragging || slider.pending
            onTriggered: {
                if (slider.pending)
                    slider.moved(slider.dragValue);
                slider.pending = false;
            }
        }

        Icon {
            id: sliderIcon

            x: 4
            anchors.verticalCenter: parent.verticalCenter
            icon: slider.icon
            level: slider.shown
            size: 16
            color: Theme.tok.fgMuted

            Hit {
                anchors.fill: parent
                anchors.margins: -6
                radius: 8
                onClicked: slider.iconClicked()
            }
        }

        Item {
            id: trackArea

            anchors.left: sliderIcon.right
            anchors.leftMargin: 12
            anchors.right: sliderValue.left
            anchors.rightMargin: 12
            height: parent.height

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width
                height: 4
                radius: 2
                color: root.track

                Rectangle {
                    width: parent.width * Math.min(slider.shown, 100) / 100
                    height: parent.height
                    radius: 2
                    color: root.fill
                }
            }
            Rectangle {
                x: parent.width * Math.min(slider.shown, 100) / 100 - 8
                anchors.verticalCenter: parent.verticalCenter
                width: 16
                height: 16
                radius: 8
                color: "#FFFFFF"
            }
            MouseArea {
                anchors.fill: parent
                onPressed: mouse => {
                    slider.dragging = true;
                    slider.drag(mouse.x, width);
                }
                onPositionChanged: mouse => slider.drag(mouse.x, width)
                onReleased: slider.dragging = false
            }
        }

        Label {
            id: sliderValue

            anchors.right: chipBox.visible ? chipBox.left : parent.right
            anchors.rightMargin: chipBox.visible ? 8 : 4
            anchors.verticalCenter: parent.verticalCenter
            width: 24
            horizontalAlignment: Text.AlignRight
            text: slider.shown
            font.family: Theme.tok.fontMono
            font.pixelSize: 12
            color: Theme.tok.fgMuted
        }

        Rectangle {
            id: chipBox

            visible: slider.chip !== ""
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            // One width for every chip, so the sliders' tracks end together.
            width: 140
            height: 32
            radius: 16
            color: Theme.tok.bgField
            clip: true

            Row {
                id: chipRow

                x: 10
                anchors.verticalCenter: parent.verticalCenter
                spacing: 5

                Icon {
                    anchors.verticalCenter: parent.verticalCenter
                    icon: slider.chipIcon
                    size: 14
                    color: Theme.tok.fgMuted
                }
                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 140 - 20 - 14 - 12 - 10
                    text: slider.chip
                    font.pixelSize: 12
                    font.weight: Font.DemiBold
                }
                Icon {
                    anchors.verticalCenter: parent.verticalCenter
                    icon: "chevron"
                    size: 12
                    color: Theme.tok.fgFaint
                }
            }
            Hit {
                anchors.fill: parent
                onClicked: slider.chipClicked()
            }
        }
    }

    // A list one level deeper: "Controls › title", its rows, and its keys.
    component SubList: Column {
        id: sub

        property string title
        property var keys: []
        default property alias rows: list.data

        width: root.width
        spacing: 10

        Item {
            width: parent.width
            height: 20

            Row {
                spacing: 6

                Label {
                    text: "Controls ›"
                    font.pixelSize: 13
                    color: Theme.tok.fgFaint
                }
                Label {
                    text: sub.title
                    font.pixelSize: 13
                    font.weight: Font.Bold
                }
            }
            Key {
                anchors.right: parent.right
                keys: "esc"
            }
        }

        Column {
            id: list

            width: parent.width
            spacing: 2
        }

        Row {
            spacing: 12

            Repeater {
                model: sub.keys

                Row {
                    required property var modelData

                    spacing: 5

                    Key {
                        keys: modelData[0]
                    }
                    Label {
                        anchors.verticalCenter: parent.verticalCenter
                        text: modelData[1]
                        font.pixelSize: 12
                        color: Theme.tok.fgFaint
                    }
                }
            }
        }
    }

    component ListRow: Rectangle {
        id: listRow

        property bool isSelected
        property string icon
        property int level: 100
        property color iconColor
        property string label
        property string value
        property bool secure

        signal clicked

        width: parent?.width ?? 0
        height: 44
        radius: 12
        color: isSelected ? Theme.tok.selFill : "transparent"
        border.width: isSelected ? 1 : 0
        border.color: Theme.tok.selRing

        Icon {
            x: 10
            anchors.verticalCenter: parent.verticalCenter
            icon: listRow.icon
            level: listRow.level
            size: 18
            color: listRow.iconColor
        }
        Label {
            x: 40
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - 50 - rowValue.implicitWidth - (listRow.secure ? 22 : 0)
            text: listRow.label
            font.pixelSize: 13
        }
        Row {
            anchors.right: parent.right
            anchors.rightMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            spacing: 8

            Label {
                id: rowValue

                anchors.verticalCenter: parent.verticalCenter
                text: listRow.value
                font.pixelSize: 12
                color: Theme.tok.fgFaint
            }
            Icon {
                anchors.verticalCenter: parent.verticalCenter
                visible: listRow.secure
                icon: "lock"
                size: 14
                color: Theme.tok.fgFaint
            }
        }
        Hit {
            anchors.fill: parent
            onClicked: listRow.clicked()
        }
    }

    component IconButton: Item {
        id: iconButton

        property string icon
        property real size: 14

        signal clicked

        anchors.verticalCenter: parent.verticalCenter
        width: 24
        height: 24

        Icon {
            anchors.centerIn: parent
            icon: iconButton.icon
            size: iconButton.size
            color: Theme.tok.fgMuted
        }
        Hit {
            radius: 12
            anchors.fill: parent
            onClicked: iconButton.clicked()
        }
    }

    component Switch: Rectangle {
        property bool on

        width: 34
        height: 20
        radius: 10
        color: on ? (root.glass ? Theme.tok.accent : Theme.tok.fg) : Theme.tok.lineStrong

        Rectangle {
            x: parent.on ? parent.width - width - 2 : 2
            y: 2
            width: 16
            height: 16
            radius: 8
            color: "#FFFFFF"
        }
    }
}
