import QtQuick
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Networking
import Quickshell.Services.Pipewire
import Quickshell.Services.UPower
import Quickshell.Widgets
import QtQuick.Layouts
import qs
import qs.kit

// The expanded strip's Controls column (boards HBarExpand, HControl): paired toggles, the
// sliders and the player. ↵ or › on Wi-Fi, Bluetooth, Espresso or the volume's device opens
// its list in place, one level deeper; Esc or its × comes back. Every change goes through pocod.
// With `single`, it is one of those lists on its own, in the popup a strip icon opens.
Item {
    id: root

    // "", or the open list: "wifi", "bt", "espresso", "output", "input", "media", "power".
    property string view: ""
    // One list on its own: Esc closes the popup instead of coming back to the toggles.
    property bool single: false
    // A volume slider shows: the main view's, or the output list's own when on its own.
    readonly property bool showsVolume: view === "" || view === "output" && single
    property int selected: 0
    // The panel's keys are on this column; the selection only shows while they are.
    property bool focused: true
    readonly property int at: focused ? selected : -1
    // The network waiting for its password.
    property string asking: ""
    // Wi-Fi: the network being joined, the last one that failed and why, and a scan in flight.
    property string joining: ""
    property var wifiFailed: ({ ssid: "", why: "" })
    property bool scanning: false
    // Quickshell's Wi-Fi scanner runs: from Scan, or 5 s after the list opens.
    property bool wifiScan: false
    // A Bluetooth search ran since the list opened.
    property bool btSearched: false
    property string scanError: ""
    // Bluetooth: the device an action waits on and what it says meanwhile, the last failure,
    // and the pairing agent's question ({kind: "confirm" or "show", device, code}).
    property var btBusy: ({ device: "", text: "" })
    property var btFailed: ({ device: "", why: "" })
    property var agent: null
    // Wi-Fi or Bluetooth turning on or off: which ("wifi", "bt") and to what, until the radio
    // says so. A failure says why on the tile until the next try.
    property var turning: ({ id: "", on: false })
    property var turnFailed: ({ id: "", why: "" })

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

    // The control center's rows in the user's order, without the hidden ones (control.order and
    // control.hidden, which edit mode writes: board HCustomize). Tiles stay above the sliders.
    readonly property var order: Pocod.config.control?.order ?? []
    readonly property var hidden: Pocod.config.control?.hidden ?? []
    readonly property var toggles: order.map(id => allToggles.find(t => t.id === id)).filter(t => t && !hidden.includes(t.id))
    readonly property var allToggles: [
        {
            id: "wifi",
            icon: "wifi",
            level: network ? Math.round(network.signalStrength * 100) : 0,
            label: "Wi-Fi",
            on: Networking.wifiEnabled,
            value: !Networking.wifiHardwareEnabled ? "Blocked (rfkill)" : turning.id === "wifi" ? (turning.on ? "Turning on…" : "Turning off…") : turnFailed.id === "wifi" ? turnFailed.why : !Networking.wifiEnabled ? "Off" : wifiDevice?.state === ConnectionState.Connecting ? "Connecting…" : network?.name ?? "Not connected",
            busy: turning.id === "wifi" || Networking.wifiEnabled && wifiDevice?.state === ConnectionState.Connecting,
            bad: turnFailed.id === "wifi",
            list: true,
            disabled: !Networking.wifiHardwareEnabled
        },
        {
            id: "bt",
            icon: "bluetooth",
            level: 100,
            label: "Bluetooth",
            on: adapter?.enabled ?? false,
            value: !adapter ? "No adapter" : adapter.state === BluetoothAdapterState.Blocked ? "Blocked (rfkill)" : turning.id === "bt" ? (turning.on ? "Turning on…" : "Turning off…") : adapter.state === BluetoothAdapterState.Enabling ? "Turning on…" : adapter.state === BluetoothAdapterState.Disabling ? "Turning off…" : turnFailed.id === "bt" ? turnFailed.why : !adapter.enabled ? "Off" : connectedCount > 0 ? connectedCount + " connected" : "On",
            busy: turning.id === "bt" || adapter?.state === BluetoothAdapterState.Enabling || adapter?.state === BluetoothAdapterState.Disabling,
            bad: turnFailed.id === "bt",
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
    // The AirPods (board HHeadphones): Tether's view of them, empty without Tether, and the
    // paired ones BlueZ knows, connected first. A pair is AirPods when Tether names its
    // address or its name says so, as Settings tells them apart.
    readonly property var pods: Pocod.phone.airpods ?? ({})
    readonly property bool podsExtras: (pods.address ?? "") !== ""
    readonly property var podsDevices: (adapter?.devices.values ?? []).filter(d => (d.paired || d.connected) && isPods(d)).sort((a, b) => b.connected - a.connected)
    readonly property var podsModes: [["Off", "off"], ["Transparency", "transparency"], ["Adaptive", "adaptive"], ["Noise cancel", "anc"]]
    // The key hints while the keys are on the AirPods' listening mode or ear detection.
    readonly property var podsKeys: ({ mode: [["←→", "listening mode"]], ear: [["↵", "ear detection"]] })
    // A listening mode or ear detection change waiting on the AirPods: which ("mode", "ear") and
    // to what, until Tether reports it.
    property var podsWait: ({ item: "", value: null })
    readonly property string podsMode: podsWait.item === "mode" ? podsWait.value : pods.mode ?? ""
    readonly property bool podsEar: podsWait.item === "ear" ? podsWait.value : pods.ear_pause === true
    // The rows ↑↓ walk through: the toggles, then the sliders, then the player.
    property int brightnessBefore: 50
    readonly property var rows: toggles.map(t => t.id).concat(["volume"], source ? ["mic"] : [], Pocod.controls.screen !== null ? ["brightness"] : [], player ? ["media"] : []).filter(id => !hidden.includes(id))

    function toggle(id) {
        if (id === "wifi" || id === "bt")
            turn(id);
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

    // Turns Wi-Fi or Bluetooth on or off; a second press waits for the first.
    function turn(id) {
        if (turning.id === id || id === "bt" && !adapter)
            return;
        const on = !(id === "wifi" ? Networking.wifiEnabled : adapter.enabled);
        turning = { id: id, on: on };
        turnFailed = { id: "", why: "" };
        turnLimit.restart();
        const done = r => {
            if (!r.error)
                return;
            if (turning.id === id)
                turning = { id: "", on: false };
            turnFailed = { id: id, why: on ? "Couldn't turn on" : "Couldn't turn off" };
        };
        if (id === "wifi")
            Pocod.call("wifi.enable", { on: on }, done);
        else
            Pocod.call("bt.power", { adapter: adapter.dbusPath, on: on }, done);
    }

    function open(id) {
        const lists = { wifi: "wifi", bt: "bt", espresso: "espresso", volume: "output", mic: "input", media: "media", power: "power" };
        if (!lists[id])
            return toggle(id);
        view = lists[id];
        const list = { wifi: wifiList, bt: btList, espresso: espressoList, volume: outputList, mic: inputList, power: powerList }[id];
        selected = Math.max(0, list?.active ?? -1);
        if (id === "wifi" || id === "bt")
            autoScan.restart();
    }

    // Wi-Fi and Bluetooth scan when asked (Scan, Search, ctrl+r), or by themselves this long
    // after their list opens.
    Timer {
        id: autoScan

        interval: 5000
        onTriggered: root.view === "wifi" ? wifiList.start() : root.view === "bt" ? btList.discover() : undefined
    }

    // A ceiling: the radio normally reports well before it. Past it, the tile shows the real
    // state again.
    Timer {
        id: turnLimit

        interval: 10000
        onTriggered: root.turning = { id: "", on: false }
    }
    Connections {
        target: Networking

        function onWifiEnabledChanged() {
            root.settled("wifi");
        }
    }
    Connections {
        target: root.adapter

        function onEnabledChanged() {
            root.settled("bt");
        }
    }

    // A ceiling for the AirPods, as for the radios.
    Timer {
        id: podsLimit

        interval: 10000
        onTriggered: root.podsWait = { item: "", value: null }
    }
    onPodsChanged: {
        if (podsWait.item === "mode" ? pods.mode === podsWait.value : podsWait.item === "ear" && (pods.ear_pause === true) === podsWait.value)
            podsWait = { item: "", value: null };
    }

    // The radio changed, from here or elsewhere: whatever waited on it is over.
    function settled(id) {
        if (turning.id === id)
            turning = { id: "", on: false };
        if (turnFailed.id === id)
            turnFailed = { id: "", why: "" };
    }

    function stopScans() {
        autoScan.stop();
        wifiScan = false;
        btSearched = false;
    }

    // Back to the main view, as the panel closes or moves on.
    function reset() {
        stopScans();
        asking = "";
        view = "";
        selected = 0;
        wifiFailed = { ssid: "", why: "" };
        scanError = "";
        btFailed = { device: "", why: "" };
        turnFailed = { id: "", why: "" };
    }

    function back() {
        if (asking !== "") {
            asking = "";
            return true;
        }
        if (agent?.kind === "confirm") {
            answer(false);
            return true;
        }
        if (view === "" || single)
            return false;
        selected = Math.max(0, rows.indexOf({ wifi: "wifi", bt: "bt", espresso: "espresso", output: "volume", input: "mic", media: "media" }[view]));
        stopScans();
        view = "";
        return true;
    }

    // Keys while the column has focus; false when the panel should handle the key.
    function key(event) {
        const k = event.key, shift = event.modifiers & Qt.ShiftModifier, ctrl = event.modifiers & Qt.ControlModifier;
        if (view === "edit")
            return editView.key(k, shift);
        if (view === "wifi")
            return wifiList.key(k, ctrl);
        if (view === "bt")
            return btList.key(k, ctrl);
        if (view === "power")
            return powerList.key(k);
        if (view === "espresso")
            return espressoList.key(k, event.text);
        if (view === "output")
            return outputList.key(k);
        if (view === "input")
            return inputList.key(k);
        if (view === "media" && (k === Qt.Key_Return || k === Qt.Key_Enter)) {
            if (Media.showApp())
                close();
            return true;
        }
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

    // Joins `ssid`, with `psk` for a network not saved yet or whose password was wrong.
    function join(ssid, psk) {
        joining = ssid;
        wifiFailed = { ssid: "", why: "" };
        Pocod.call("wifi.connect", psk === undefined ? { ssid: ssid } : { ssid: ssid, psk: psk }, r => {
            joining = "";
            if (r.error)
                wifiFailed = { ssid: ssid, why: "Couldn't join" };
        });
    }

    function isPods(d) {
        const address = (pods.address ?? "").toLowerCase();
        return address !== "" && (d.address ?? "").toLowerCase() === address || /airpods/i.test(d.name ?? "");
    }

    // A headset's battery as its row shows it: each bud's and the case's from Tether for the
    // AirPods it reaches (or what keeps Tether from them), else BlueZ's one figure.
    function batteryOf(d) {
        if (podsExtras && (d.address ?? "").toLowerCase() === pods.address.toLowerCase())
            return pods.busy || [["left", "L"], ["right", "R"], ["case", "case"]].filter(k => (pods[k[0]] ?? -1) >= 0).map(k => `${k[1]} ${pods[k[0]]}%`).join(" ");
        return d.batteryAvailable ? Math.round(d.battery * 100) + "%" : "";
    }

    // Asks the AirPods for a listening mode or ear detection; a second ask waits for the first.
    function podsSet(item, value) {
        if (podsWait.item === item || (item === "mode" ? podsMode === value : podsEar === value))
            return;
        podsWait = { item: item, value: value };
        podsLimit.restart();
        Pocod.call(item === "mode" ? "headphones.mode" : "headphones.ear", item === "mode" ? { mode: value } : { on: value }, r => {
            if (r.error && podsWait.item === item)
                podsWait = { item: "", value: null };
        });
    }

    // ←→ steps the AirPods' listening mode, as Settings steps a choice; ↵ or Space switches ear
    // detection. `item` is "mode" or "ear".
    function podsKey(item, k) {
        if (item === "mode" && (k === Qt.Key_Left || k === Qt.Key_Right)) {
            const i = podsModes.findIndex(m => m[1] === podsMode);
            podsSet("mode", podsModes[Math.max(0, Math.min(podsModes.length - 1, i + (k === Qt.Key_Left ? -1 : 1)))][1]);
        } else if (item === "ear" && (k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_Space))
            podsSet("ear", !podsEar);
        else
            return false;
        return true;
    }

    // Connects a paired device or disconnects it, or pairs one found nearby.
    function btAct(d) {
        if (btBusy.device !== "")
            return;
        btBusy = { device: d.dbusPath, text: !d.paired ? "Pairing…" : d.connected ? "Disconnecting…" : "Connecting…" };
        btFailed = { device: "", why: "" };
        Pocod.call(d.paired ? "bt.connect" : "bt.pair", { device: d.dbusPath, on: !d.connected }, r => {
            btBusy = { device: "", text: "" };
            if (r.error)
                btFailed = { device: d.dbusPath, why: btWhy(r.error) };
        });
    }

    // BlueZ's errors in words, from replies such as "org.bluez.Error.Failed: br-connection-page-timeout".
    function btWhy(error) {
        if (/page-timeout|host-down|NotAvailable|does not exist/i.test(error))
            return "Not in range";
        if (/AuthenticationFailed|AuthenticationRejected|Rejected|Canceled/i.test(error))
            return "Pairing refused";
        if (/Timeout/i.test(error))
            return "No answer";
        return "Couldn't connect";
    }

    // Scrolls the open list so that `item` shows, as the keys move onto it.
    function reveal(item) {
        let flick = item.parent;
        while (flick && !flick.revealer)
            flick = flick.parent;
        // Still being laid out, as a popup grows to its list: scrolling now would overshoot.
        if (!flick || flick.height < item.height)
            return;
        const y = item.mapToItem(flick.contentItem, 0, 0).y;
        if (y < flick.contentY)
            flick.contentY = y;
        else if (y + item.height > flick.contentY + flick.height)
            flick.contentY = y + item.height - flick.height;
    }

    function answer(accept) {
        Pocod.call("bt.answer", { accept: accept });
        agent = null;
    }

    PwObjectTracker {
        objects: [root.sink, root.source]
    }

    Connections {
        target: Pocod

        function onEvent(msg) {
            if (msg.event === "bt.agent")
                root.agent = msg.kind === "done" ? null : msg;
        }
    }

    // The board's slider colours: a thin track, filled grey in Calm and in the accent in Glass.
    readonly property color track: glass ? (Theme.dark ? Qt.rgba(1, 1, 1, .12) : Theme.rgba(20, 24, 40, .12)) : (Theme.dark ? Qt.rgba(1, 1, 1, .10) : Theme.rgba(20, 22, 28, .10))
    readonly property color fill: glass ? Theme.tok.accent : (Theme.dark ? Theme.rgba(233, 234, 236, .7) : Theme.rgba(20, 22, 28, .55))

    // In the panel, the main view's height, kept while a list is open: lists fill it and
    // scroll. On its own, the open list's whole height, which the popup caps.
    property real mainHeight: 0
    Binding on mainHeight {
        when: main.visible
        value: main.implicitHeight
        restoreMode: Binding.RestoreNone
    }
    implicitHeight: single ? ([wifiList, btList, espressoList, outputList, inputList, mediaList, powerList].find(v => v.visible)?.naturalHeight ?? 0) : view === "edit" ? Math.max(mainHeight, editView.implicitHeight) : mainHeight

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

                    Inspectable {
                        name: "Control center › " + parent.modelData.label
                        setting: "control.order"
                        drawnBy: "strip/ControlsColumn.qml"
                        from: ({ wifi: "NetworkManager", bt: "BlueZ", dnd: "pocod", power: "power-profiles-daemon", espresso: "logind inhibitors, through pocod", night: "wlsunset, through pocod" })[parent.modelData.id] ?? ""
                    }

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

        // The phone, under the toggles (board HContinuity): its battery and what it can do
        // over the links that are up. A file dropped on the card goes to it while it's on Wi-Fi. Tether can't ring an iPhone, so Ring
        // doesn't show. The rest of the card opens Settings › Phone.
        Rectangle {
            id: phoneCard

            readonly property var p: Pocod.phone.phones[0] ?? null
            // [icon, label, what it does]: Messages over Bluetooth (Tether's own window),
            // files and the clipboard over Wi-Fi.
            readonly property var actions: !p ? [] : (p.bluetooth_link ? [["note", "Messages", ["tether-gtk", "--messages"]]] : []).concat(p.wifi ? [["upload", "Send file", "phone.send"], ["clipboard", "Clipboard", "phone.clipboard"]] : p.bluetooth_link ? [["book", "Contacts", ["tether-gtk", "--contacts"]]] : [])

            visible: p !== null
            width: parent.width
            height: 14 + 40 + (actions.length > 0 ? 12 + 62 : 0) + 14
            radius: 16
            color: Theme.tok.bgField
            border.width: drop.containsDrag ? 1.5 : 0
            border.color: Theme.tok.selRing

            Hit {
                anchors.fill: parent
                onClicked: {
                    Pocod.call("ui", { surface: "settings", section: "Phone" });
                    root.close();
                }
            }
            DropArea {
                id: drop

                anchors.fill: parent
                enabled: phoneCard.p?.wifi === true
                keys: ["text/uri-list"]
                onDropped: e => Pocod.call("phone.send", { paths: e.urls.map(u => decodeURIComponent(u.toString().replace(/^file:\/\//, ""))) })
            }
            Rectangle {
                x: 14
                y: 14
                width: 40
                height: 40
                radius: 12
                color: Theme.tok.onBg

                Icon {
                    anchors.centerIn: parent
                    icon: "phone"
                    size: 19
                    color: Theme.skin === "glass" ? Theme.tok.accent : Theme.tok.fg
                }
            }
            Column {
                x: 14 + 40 + 12
                y: 14 + (40 - height) / 2
                width: parent.width - x - 40

                Label {
                    width: parent.width
                    text: phoneCard.p?.name ?? ""
                    font.pixelSize: 14
                    font.weight: Theme.tok.weightTitle
                }
                Label {
                    width: parent.width
                    // Tether's figure from the hands-free indicator is a 20% step.
                    readonly property string battery: !phoneCard.p || phoneCard.p.battery < 0 ? "" : phoneCard.p.battery_step ? ` ${phoneCard.p.battery - 20}–${phoneCard.p.battery}%` : ` ${phoneCard.p.battery}%`
                    text: !phoneCard.p?.connected ? "Not connected" : (phoneCard.p.wifi && phoneCard.p.bluetooth_link ? "Wi-Fi and Bluetooth" : phoneCard.p.wifi ? "Wi-Fi" : "Bluetooth") + battery
                    font.pixelSize: 12
                    color: Theme.tok.fgFaint
                }
            }
            Icon {
                anchors.right: parent.right
                anchors.rightMargin: 14
                y: 14 + 13
                icon: "chevron"
                size: 14
                color: Theme.tok.fgFaint
            }
            Row {
                x: 14
                y: 14 + 40 + 12
                spacing: 8

                Repeater {
                    model: phoneCard.actions

                    Rectangle {
                        required property var modelData

                        width: (phoneCard.width - 28 - 8 * (phoneCard.actions.length - 1)) / phoneCard.actions.length
                        height: 62
                        radius: 16
                        color: Theme.tok.bgField

                        Hit {
                            anchors.fill: parent
                            onClicked: {
                                const what = parent.modelData[2];
                                if (Array.isArray(what))
                                    Pocod.call("launch", { argv: what });
                                else
                                    Pocod.call(what, {});
                                if (what !== "phone.clipboard")
                                    root.close();
                            }
                        }
                        Column {
                            anchors.centerIn: parent
                            spacing: 6

                            Icon {
                                anchors.horizontalCenter: parent.horizontalCenter
                                icon: modelData[0]
                                size: 17
                                color: Theme.tok.fgMuted
                            }
                            Label {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: modelData[1]
                                font.pixelSize: 12
                                font.weight: Font.DemiBold
                            }
                        }
                    }
                }
            }
        }

        Slider {
            id: volumeSlider

            visible: !root.hidden.includes("volume")

            Inspectable {
                name: "Control center › volume"
                setting: "control.hidden"
                drawnBy: "strip/ControlsColumn.qml"
                from: "PipeWire, the default output"
            }
            icon: root.sink?.audio?.muted ? "mute" : "volume"
            value: Math.round((root.sink?.audio?.volume ?? 0) * 100)
            isSelected: root.rows[root.at] === "volume"
            chip: root.sink ? (root.sink.nickname || root.sink.description || root.sink.name) : ""
            chipIcon: /airpods/i.test(chip) ? "airpods" : chip.match(/head|buds|pods|XM/i) ? "headphones" : "speaker"
            onMoved: v => Pocod.call("volume.set", { value: v / 100 })
            onIconClicked: root.toggle("volume")
            onChipClicked: root.open("volume")
        }

        // The microphone: its level and, in the chip, the input in use.
        Slider {
            visible: root.source !== null && !root.hidden.includes("mic")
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
            visible: Pocod.controls.screen !== null && !root.hidden.includes("brightness")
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
            visible: root.player !== null && !root.hidden.includes("media")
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

    // Edit mode (board HCustomize): the rows in order, each one shown or hidden. Shift+↑↓ or
    // j k move a tile, Space shows or hides a row; it writes control.order and control.hidden.
    Column {
        id: editView

        readonly property var tiles: root.order.filter(id => root.allToggles.some(t => t.id === id))
        readonly property var items: tiles.concat(["volume", "mic", "brightness", "media"])
        readonly property var names: ({ volume: ["volume", "Volume"], mic: ["mic", "Microphone"], brightness: ["sun", "Brightness"], media: ["music", "Player"] })

        function info(id) {
            const t = root.allToggles.find(x => x.id === id);
            return t ? [t.icon, t.label] : names[id];
        }
        function move(by) {
            const id = items[root.selected];
            const i = tiles.indexOf(id);
            if (i < 0 || i + by < 0 || i + by >= tiles.length)
                return;
            const next = tiles.slice();
            next.splice(i, 1);
            next.splice(i + by, 0, id);
            Pocod.call("config.set", { key: "control.order", value: next.concat(root.order.filter(x => !next.includes(x))) });
            root.selected += by;
        }
        function hide(id) {
            Pocod.call("config.set", { key: "control.hidden", value: root.hidden.includes(id) ? root.hidden.filter(x => x !== id) : root.hidden.concat([id]) });
        }
        function key(k, shift) {
            if ((k === Qt.Key_Up && shift) || k === Qt.Key_K)
                move(-1);
            else if ((k === Qt.Key_Down && shift) || k === Qt.Key_J)
                move(1);
            else if (k === Qt.Key_Up)
                root.selected = Math.max(0, root.selected - 1);
            else if (k === Qt.Key_Down)
                root.selected = Math.min(items.length - 1, root.selected + 1);
            else if (k === Qt.Key_Space || k === Qt.Key_H)
                hide(items[root.selected]);
            else if (k === Qt.Key_Return || k === Qt.Key_Enter)
                root.back();
            else
                return false;
            return true;
        }

        visible: root.view === "edit"
        width: parent.width
        spacing: 4

        RowLayout {
            width: parent.width
            height: 24
            spacing: 8

            Icon {
                icon: "pencil"
                size: 14
                color: Theme.tok.fgMuted
            }
            Label {
                text: "Editing control center"
                font.pixelSize: 13
                font.weight: Font.Bold
            }
            Item {
                Layout.fillWidth: true
            }
            Label {
                text: "~/.config/poco/config.toml"
                font.family: Theme.tok.fontMono
                font.pixelSize: 11
                color: Theme.tok.fgFaint
            }
        }
        Repeater {
            model: editView.items

            Rectangle {
                id: editRow

                required property string modelData
                required property int index
                readonly property bool off: root.hidden.includes(modelData)
                readonly property bool tile: editView.tiles.includes(modelData)

                width: editView.width
                height: 36
                radius: 12
                color: index === root.at ? Theme.tok.bgField : "transparent"
                border.width: index === root.at ? 1.5 : 0
                border.color: Theme.tok.selRing

                Hit {
                    anchors.fill: parent
                    onClicked: root.selected = editRow.index
                }
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    anchors.rightMargin: 6
                    spacing: 10

                    Column {
                        opacity: editRow.tile ? 1 : 0
                        spacing: 2

                        Repeater {
                            model: 3

                            Rectangle {
                                width: 10
                                height: 1.5
                                radius: 1
                                color: Theme.tok.fgFaint
                            }
                        }
                    }
                    Icon {
                        icon: editView.info(editRow.modelData)[0]
                        size: 15
                        color: Theme.tok.fgMuted
                        opacity: editRow.off ? .45 : 1
                    }
                    Label {
                        Layout.fillWidth: true
                        text: editView.info(editRow.modelData)[1]
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                        opacity: editRow.off ? .45 : 1
                    }
                    Item {
                        implicitWidth: 24
                        implicitHeight: 24

                        IconButton {
                            icon: editRow.off ? "eyeoff" : "eye"
                            size: 15
                            onClicked: editView.hide(editRow.modelData)
                        }
                    }
                }
            }
        }
        RowLayout {
            width: parent.width
            spacing: 8

            Label {
                Layout.fillWidth: true
                text: "Shift ↑↓ moves a tile, Space hides"
                font.pixelSize: 11
                color: Theme.tok.fgFaint
            }
            Label {
                text: "Reset to default"
                font.pixelSize: 12
                font.weight: Font.DemiBold
                color: Theme.tok.fgMuted

                Hit {
                    anchors.fill: parent
                    anchors.margins: -6
                    onClicked: {
                        Pocod.call("config.unset", { key: "control.order" });
                        Pocod.call("config.unset", { key: "control.hidden" });
                    }
                }
            }
            Rectangle {
                implicitWidth: doneRow.implicitWidth + 20
                implicitHeight: 28
                radius: 9
                color: Theme.tok.goBg

                Hit {
                    anchors.fill: parent
                    onClicked: root.back()
                }
                Row {
                    id: doneRow

                    anchors.centerIn: parent
                    spacing: 6

                    Label {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Done"
                        font.pixelSize: 12
                        font.weight: Font.Bold
                        color: root.glass ? Theme.tok.onAccent : Theme.dark ? "#16171A" : "#FFFFFF"
                    }
                    Key {
                        anchors.verticalCenter: parent.verticalCenter
                        keys: "↵"
                    }
                }
            }
        }
    }

    // Wi-Fi, one level deeper. A password is one more step here instead of a dialog.
    SubList {
        id: wifiList

        readonly property var all: {
            const seen = new Set();
            return (root.wifiDevice?.networks.values ?? []).filter(n => n.name !== "" && !seen.has(n.name) && seen.add(n.name)).sort((a, b) => b.connected - a.connected || b.signalStrength - a.signalStrength);
        }
        readonly property var saved: all.filter(n => n.known || n.connected)
        // The others show once scanning has started: before that Quickshell hides them anyway.
        readonly property var others: root.wifiScan ? all.filter(n => !n.known && !n.connected) : []
        // In the order ↑↓ walks them.
        readonly property var networks: saved.concat(others)
        readonly property int active: networks.findIndex(n => n.connected)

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
                start();
            else
                return false;
            return true;
        }

        function connect(n) {
            if (n.connected || root.joining !== "")
                return;
            if (n.known || n.security === WifiSecurityType.Open)
                root.join(n.name);
            else
                ask(n.name);
        }

        function ask(ssid) {
            root.asking = ssid;
            passwordInput.text = "";
            passwordInput.forceActiveFocus();
            Qt.callLater(root.reveal, passwordBox);
        }

        // Turns the scanner on and scans at once.
        function start() {
            autoScan.stop();
            root.wifiScan = true;
            rescan();
        }

        // Waits for pocod's reply, which comes once NetworkManager has the new list.
        function rescan() {
            if (root.scanning)
                return;
            root.scanning = true;
            root.scanError = "";
            Pocod.call("wifi.scan", {}, r => {
                root.scanning = false;
                if (r.error)
                    root.scanError = r.error.replace(/^[\w.]+: /, "");
            });
        }

        // Quickshell lists a network that is neither saved nor connected only while its scanner
        // runs (src/network/nm/wireless.cpp), which also rescans now and then.
        Binding {
            when: wifiList.visible && root.wifiScan && root.wifiDevice !== null
            target: root.wifiDevice
            property: "scannerEnabled"
            value: true
        }

        visible: root.view === "wifi"
        title: "Wi-Fi"
        power: root.turning.id === "wifi" ? root.turning.on : Networking.wifiEnabled
        powerWaiting: root.turning.id === "wifi"
        powerDisabled: !Networking.wifiHardwareEnabled
        onPowerToggled: root.toggle("wifi")
        action: root.scanning ? "Scanning…" : root.wifiScan ? "Rescan" : "Scan"
        acting: root.scanning
        onActed: start()
        keys: root.asking !== "" ? [["↵", "join"]] : [["↵", "join"], ["ctrl+↵", "forget"], ["ctrl+r", "rescan"]]

        SectionLabel {
            visible: wifiList.saved.length > 0
            text: "Saved networks"
        }
        Group {
            visible: wifiList.saved.length > 0

            Repeater {
                model: wifiList.saved

                NetworkRow {
                    required property var modelData
                    required property int index

                    network: modelData
                    at: index
                    first: index === 0
                }
            }
        }

        SectionLabel {
            visible: root.wifiScan && Networking.wifiEnabled
            text: "Other networks"
            note: wifiList.others.length > 0 ? "" : root.scanning ? "None yet" : "None found"
        }
        Group {
            visible: wifiList.others.length > 0

            Repeater {
                model: wifiList.others

                NetworkRow {
                    required property var modelData
                    required property int index

                    network: modelData
                    at: wifiList.saved.length + index
                    first: index === 0
                }
            }
        }

        Rectangle {
            id: passwordBox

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
                        root.join(root.asking, text);
                        root.asking = "";
                        event.accepted = true;
                    } else if (event.key === Qt.Key_Escape) {
                        root.asking = "";
                        event.accepted = true;
                    }
                }
                Ibeam {}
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

        Label {
            visible: root.scanError !== ""
            width: parent.width
            leftPadding: 10
            text: "Couldn't scan: " + root.scanError
            wrapMode: Text.Wrap
            elide: Text.ElideNone
            font.pixelSize: 12
            color: Theme.tok.urgent
        }
        Label {
            visible: !Networking.wifiEnabled
            leftPadding: 10
            text: "Wi-Fi is off"
            font.pixelSize: 13
            color: Theme.tok.fgFaint
        }
    }

    SubList {
        id: btList

        readonly property var all: root.adapter?.devices.values ?? []
        readonly property var paired: all.filter(d => (d.paired || d.connected) && !root.isPods(d)).sort((a, b) => b.connected - a.connected)
        // Not paired yet, once BlueZ knows a name (it also lists nameless beacons), and only once
        // a search started here: BlueZ keeps what an earlier search found for a while.
        readonly property var nearby: root.btSearched ? all.filter(d => !d.paired && !d.connected && d.deviceName !== "") : []
        readonly property var extras: root.podsExtras ? ["mode", "ear"] : []
        // What ↑↓ walk, in the order they show: the AirPods, their listening mode and ear
        // detection, my devices, then nearby ones.
        readonly property var items: root.podsDevices.concat(extras, paired, nearby)
        readonly property int active: items.findIndex(d => d.connected === true)
        readonly property string agentName: all.find(d => d.dbusPath === root.agent?.device)?.name ?? "the device"

        function key(k, ctrl) {
            const d = items[root.selected];
            if (root.agent?.kind === "confirm" && (k === Qt.Key_Return || k === Qt.Key_Enter))
                root.answer(true);
            else if (k === Qt.Key_Up)
                root.selected = Math.max(0, root.selected - 1);
            else if (k === Qt.Key_Down)
                root.selected = Math.min(items.length - 1, root.selected + 1);
            else if (k === Qt.Key_R && ctrl)
                discover();
            else if (typeof d === "string")
                return root.podsKey(d, k);
            else if ((k === Qt.Key_Return || k === Qt.Key_Enter) && d)
                root.btAct(d);
            else
                return false;
            return true;
        }

        // pocod searches for 30 s; the adapter's `discovering` says while it does.
        function discover() {
            autoScan.stop();
            root.btSearched = true;
            if (root.adapter?.enabled && !root.adapter.discovering)
                Pocod.call("bt.discover", { adapter: root.adapter.dbusPath });
        }

        function iconFor(d) {
            const i = d.icon ?? "";
            return root.isPods(d) ? "airpods" : i.includes("head") || i.includes("audio") ? "headphones" : i.includes("keyboard") ? "keyboard" : i.includes("phone") ? "phone" : "bluetooth";
        }

        visible: root.view === "bt"
        title: "Bluetooth"
        power: root.turning.id === "bt" ? root.turning.on : root.adapter?.enabled ?? false
        powerWaiting: root.turning.id === "bt"
        powerDisabled: !root.adapter || root.adapter.state === BluetoothAdapterState.Blocked
        onPowerToggled: root.toggle("bt")
        action: root.adapter?.discovering ? "Searching…" : "Search"
        acting: root.adapter?.discovering ?? false
        onActed: discover()
        keys: root.agent?.kind === "confirm" ? [["↵", "pair"]] : root.podsKeys[items[root.at]] ?? [["↵", "connect or pair"], ["ctrl+r", "search"]]

        // The pairing agent: a code to compare, or to type on the device.
        Rectangle {
            visible: root.agent !== null
            onVisibleChanged: if (visible)
                root.reveal(this)
            width: parent.width
            height: agentColumn.implicitHeight + 24
            radius: 14
            color: Theme.tok.selFill
            border.width: 1.5
            border.color: Theme.tok.selRing

            Column {
                id: agentColumn

                x: 14
                y: 12
                width: parent.width - 28
                spacing: 8

                Label {
                    width: parent.width
                    text: root.agent?.kind === "show" ? "Type this code on " + btList.agentName + ", then press its Enter key" : "Pair with " + btList.agentName + "?"
                    wrapMode: Text.Wrap
                    elide: Text.ElideNone
                    font.pixelSize: 13
                    font.weight: Font.DemiBold
                }
                Label {
                    visible: (root.agent?.code ?? null) !== null
                    text: root.agent?.code ?? ""
                    font.family: Theme.tok.fontMono
                    font.pixelSize: 24
                    font.letterSpacing: 4
                }
                Label {
                    visible: root.agent?.kind === "confirm" && (root.agent?.code ?? null) !== null
                    text: "Pair only if the device shows the same code."
                    font.pixelSize: 12
                    color: Theme.tok.fgFaint
                }
                Row {
                    visible: root.agent?.kind === "confirm"
                    spacing: 8

                    PillButton {
                        text: "Pair"
                        primary: true
                        onClicked: root.answer(true)
                    }
                    PillButton {
                        text: "Cancel"
                        onClicked: root.answer(false)
                    }
                }
            }
        }

        SectionLabel {
            visible: root.podsDevices.length > 0
            text: "AirPods"
        }
        Group {
            visible: root.podsDevices.length > 0

            Repeater {
                model: root.podsDevices

                BtRow {
                    required property var modelData
                    required property int index

                    device: modelData
                    pods: true
                    at: index
                    first: index === 0
                }
            }
            PodsRows {
                at: root.podsDevices.length
            }
        }

        SectionLabel {
            visible: btList.paired.length > 0
            text: "My devices"
        }
        Group {
            visible: btList.paired.length > 0

            Repeater {
                model: btList.paired

                BtRow {
                    required property var modelData
                    required property int index

                    device: modelData
                    at: root.podsDevices.length + btList.extras.length + index
                    first: index === 0
                }
            }
        }

        SectionLabel {
            visible: root.btSearched && (root.adapter?.enabled ?? false)
            text: "Nearby"
            note: btList.nearby.length > 0 ? "" : root.adapter?.discovering ? "No devices yet" : "None found"
        }
        Group {
            visible: btList.nearby.length > 0

            Repeater {
                model: btList.nearby

                BtRow {
                    required property var modelData
                    required property int index

                    device: modelData
                    at: root.podsDevices.length + btList.extras.length + btList.paired.length + index
                    first: index === 0
                }
            }
        }

        Label {
            visible: !(root.adapter?.enabled ?? false)
            leftPadding: 10
            text: "Bluetooth is off"
            font.pixelSize: 13
            color: Theme.tok.fgFaint
        }
    }

    // Espresso: one of three modes, for how long, whether the screen locks, and the limits that switch it off.
    SubList {
        id: espressoList

        readonly property var modes: [
            { icon: "cupidle", l: "Off", d: "Sleep and lid close work as usual." },
            { icon: "espresso", l: "Espresso", d: "Stays awake: never sleeps when idle. " + ((Pocod.config.espresso?.lock ?? true) ? "The screen can still dim and lock. " : "The screen can still dim, but doesn't lock. ") + "Closing the lid still sleeps." },
            { icon: "doppio", l: "Double espresso", d: "Espresso that also ignores closing the lid, for downloads, builds or music with the lid shut." }
        ]
        readonly property var untils: [["forever", "Until I turn it off"], ["1h", "1 hour"], ["3h", "3 hours"], ["plugged", "While plugged in"]]
        // Config switches, all true by default.
        readonly property var safety: [
            { key: "espresso.lock", l: "Lock the screen when idle", d: "Off: it stays unlocked until you lock it" },
            { key: "espresso.low_battery", l: "Turn off at 15% battery", d: "Then it sleeps normally, even with the lid closed" },
            { key: "espresso.heat", l: "Turn off if it gets hot", d: "Above 85 °C inside, e.g. in a closed bag" }
        ]
        // ↑↓ walk the modes, the durations, then the switches.
        readonly property int count: modes.length + untils.length + safety.length
        readonly property int active: root.espresso.mode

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

        Group {
            Repeater {
                model: espressoList.modes

                GroupRow {
                    id: modeRow

                    required property var modelData
                    required property int index
                    readonly property bool on: root.espresso.mode === index

                    isSelected: root.at === index
                    first: index === 0
                    height: Math.max(58, modeText.implicitHeight + 16)
                    onClicked: espressoList.choose(index)

                    Icon {
                        x: 10
                        anchors.verticalCenter: parent.verticalCenter
                        icon: modeRow.modelData.icon
                        size: 17
                        color: modeRow.on ? Theme.tok.fg : Theme.tok.fgFaint
                    }
                    Column {
                        id: modeText

                        x: 39
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - 39 - 64

                        Label {
                            text: modeRow.modelData.l
                            font.weight: Font.DemiBold
                        }
                        Label {
                            width: parent.width
                            text: modeRow.modelData.d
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
                        border.color: modeRow.on ? (root.glass ? Theme.tok.accent : Theme.tok.fg) : Theme.tok.lineStrong

                        Rectangle {
                            anchors.centerIn: parent
                            visible: modeRow.on
                            width: 8
                            height: 8
                            radius: 4
                            color: root.glass ? Theme.tok.accent : Theme.tok.fg
                        }
                    }
                    Key {
                        id: modeKey

                        anchors.right: parent.right
                        anchors.rightMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        keys: String(modeRow.index)
                    }
                }
            }
        }

        SectionLabel {
            text: "For how long"
        }

        // One segmented control, as Settings draws a choice of a few.
        Rectangle {
            width: parent.width
            height: 36
            radius: 12
            color: Theme.tok.bgField

            RowLayout {
                anchors.fill: parent
                anchors.margins: 3
                spacing: 2

                Repeater {
                    model: espressoList.untils

                    Rectangle {
                        id: untilOption

                        required property var modelData
                        required property int index
                        readonly property bool on: root.espresso.until === modelData[0]
                        readonly property bool sel: root.at === espressoList.modes.length + index

                        onSelChanged: if (sel)
                            root.reveal(this)

                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.preferredWidth: untilLabel.implicitWidth + 16
                        radius: 9
                        color: on ? Theme.tok.segSel : "transparent"
                        border.width: sel ? 1 : 0
                        border.color: Theme.tok.selRing

                        Hit {
                            anchors.fill: parent
                            onClicked: espressoList.choose(espressoList.modes.length + untilOption.index)
                        }
                        Label {
                            id: untilLabel

                            anchors.centerIn: parent
                            text: untilOption.modelData[1]
                            font.pixelSize: 12
                            font.weight: untilOption.on ? Font.Bold : Font.Medium
                            color: untilOption.on ? Theme.tok.fg : Theme.tok.fgMuted
                        }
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

        Group {
            Repeater {
                model: espressoList.safety

                GroupRow {
                    id: safetyRow

                    required property var modelData
                    required property int index

                    isSelected: root.at === espressoList.modes.length + espressoList.untils.length + index
                    first: index === 0
                    height: 52
                    onClicked: espressoList.choose(espressoList.modes.length + espressoList.untils.length + index)

                    Column {
                        x: 10
                        anchors.verticalCenter: parent.verticalCenter

                        Label {
                            text: safetyRow.modelData.l
                            font.pixelSize: 13
                        }
                        Label {
                            text: safetyRow.modelData.d
                            font.pixelSize: 12
                            color: Theme.tok.fgFaint
                        }
                    }
                    Switch {
                        anchors.right: parent.right
                        anchors.rightMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        on: Pocod.config.espresso?.[safetyRow.modelData.key.split(".")[1]] ?? true
                    }
                }
            }
        }
    }

    SubList {
        id: outputList

        readonly property var sinks: Pipewire.nodes.values.filter(n => n.isSink && !n.isStream && n.audio)
        // The AirPods' outputs, matched by name as PipeWire describes a Bluetooth sink.
        readonly property var podsSinks: sinks.filter(n => root.podsDevices.some(d => d.connected && (n.description ?? "").includes(d.name)))
        readonly property var otherSinks: sinks.filter(n => !podsSinks.includes(n))
        readonly property var extras: podsSinks.length > 0 && root.podsExtras ? ["mode", "ear"] : []
        // What ↑↓ walk, in the order they show.
        readonly property var items: podsSinks.concat(extras, otherSinks)
        readonly property int active: items.indexOf(root.sink)

        function key(k) {
            const n = items[root.selected];
            if (k === Qt.Key_Up)
                root.selected = Math.max(0, root.selected - 1);
            else if (k === Qt.Key_Down)
                root.selected = Math.min(items.length - 1, root.selected + 1);
            else if (typeof n === "string")
                return root.podsKey(n, k);
            else if ((k === Qt.Key_Return || k === Qt.Key_Enter) && n)
                Pocod.call("audio.default", { node: n.id });
            else
                return false;
            return true;
        }

        visible: root.view === "output"
        title: "Output"
        keys: root.podsKeys[items[root.at]] ?? [["↵", "use it"]]

        // On its own the list has no volume slider above it: it brings its own.
        Slider {
            visible: root.single
            icon: root.sink?.audio?.muted ? "mute" : "volume"
            value: Math.round((root.sink?.audio?.volume ?? 0) * 100)
            onMoved: v => Pocod.call("volume.set", { value: v / 100 })
            onIconClicked: root.toggle("volume")
        }

        SectionLabel {
            visible: outputList.podsSinks.length > 0
            text: "AirPods"
        }
        Group {
            visible: outputList.podsSinks.length > 0

            Repeater {
                model: outputList.podsSinks

                SinkRow {
                    required property var modelData
                    required property int index

                    node: modelData
                    pods: true
                    at: index
                    first: index === 0
                }
            }
            PodsRows {
                visible: outputList.extras.length > 0
                at: outputList.podsSinks.length
            }
        }
        // A heading only beside the AirPods' own.
        SectionLabel {
            visible: outputList.podsSinks.length > 0 && outputList.otherSinks.length > 0
            text: "Other outputs"
        }
        Group {
            visible: outputList.otherSinks.length > 0

            Repeater {
                model: outputList.otherSinks

                SinkRow {
                    required property var modelData
                    required property int index

                    node: modelData
                    at: outputList.podsSinks.length + outputList.extras.length + index
                    first: index === 0
                }
            }
        }
    }

    SubList {
        id: inputList

        readonly property var sources: Pipewire.nodes.values.filter(n => !n.isSink && !n.isStream && n.audio)
        readonly property int active: sources.findIndex(n => n === root.source)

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

        Group {
            Repeater {
                model: inputList.sources

                ListRow {
                    required property var modelData
                    required property int index

                    isSelected: root.at === index
                    first: index === 0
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
    }

    // The battery and the power profiles, from the strip's battery.
    SubList {
        id: powerList

        readonly property var battery: UPower.displayDevice
        readonly property var names: ({ "power-saver": "Power saver", balanced: "Balanced", performance: "Performance" })
        readonly property int active: root.profiles.indexOf(root.profile)

        function key(k) {
            const p = root.profiles[root.selected];
            if (k === Qt.Key_Up)
                root.selected = Math.max(0, root.selected - 1);
            else if (k === Qt.Key_Down)
                root.selected = Math.min(root.profiles.length - 1, root.selected + 1);
            else if ((k === Qt.Key_Return || k === Qt.Key_Enter) && p)
                Pocod.call("power.set", { profile: p });
            else
                return false;
            return true;
        }

        function duration(seconds) {
            const h = Math.floor(seconds / 3600), m = Math.round(seconds % 3600 / 60);
            return (h > 0 ? h + " h " : "") + m + " min";
        }

        visible: root.view === "power"
        title: "Power"
        keys: [["↵", "use it"]]

        Item {
            visible: powerList.battery.isLaptopBattery
            width: parent.width
            height: 56

            Battery {
                id: powerBattery

                x: 8
                anchors.verticalCenter: parent.verticalCenter
                size: 30
                color: Theme.tok.fg
            }
            Column {
                anchors.left: powerBattery.right
                anchors.leftMargin: 12
                anchors.verticalCenter: parent.verticalCenter

                Label {
                    text: Math.round(powerList.battery.percentage * 100) + "%"
                    font.pixelSize: 20
                    font.weight: Font.DemiBold
                }
                Label {
                    readonly property var b: powerList.battery
                    text: b.state === UPowerDeviceState.Charging ? (b.timeToFull > 0 ? "Charging, full in " + powerList.duration(b.timeToFull) : "Charging") : b.state === UPowerDeviceState.FullyCharged ? "Full" : b.state === UPowerDeviceState.PendingCharge ? "Plugged in, not charging" : b.timeToEmpty > 0 ? powerList.duration(b.timeToEmpty) + " left" : "On battery"
                    font.pixelSize: 12
                    color: Theme.tok.fgFaint
                }
            }
        }

        SectionLabel {
            text: "Power mode"
        }
        Group {
            Repeater {
                model: root.profiles

                ListRow {
                    required property string modelData
                    required property int index

                    isSelected: root.at === index
                    first: index === 0
                    icon: "bolt"
                    iconColor: modelData === root.profile || isSelected ? Theme.tok.accent : Theme.tok.fgMuted
                    label: powerList.names[modelData]
                    value: modelData === root.profile ? "Current" : ""
                    onClicked: {
                        root.selected = index;
                        Pocod.call("power.set", { profile: modelData });
                    }
                }
            }
        }
    }

    // The player, in place of the column, like the Wi-Fi list (board HMedia).
    SubList {
        id: mediaList

        visible: root.view === "media"
        title: root.player?.identity ?? "Player"
        action: root.player ? "Go to app" : ""
        keys: [["space", "play"], ["←→", "seek"], ["↵", "go to app"], ["tab", "next player"]]
        onActed: if (Media.showApp())
            root.close()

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

        Rectangle {
            anchors.fill: parent
            radius: parent.radius
            color: toggleArea.pressed || openArea.pressed ? Theme.tok.press : "transparent"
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
                    color: toggle.item.bad ? Theme.tok.urgent : toggle.item.busy ? Theme.tok.accent : Theme.tok.fgFaint

                    Pulse on opacity {
                        waiting: toggle.item.busy === true
                    }
                }
            }
        }

        MouseArea {
            id: toggleArea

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
                id: openArea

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
                cursorShape: Qt.PointingHandCursor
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
            anchors.rightMargin: 4
            anchors.verticalCenter: parent.verticalCenter
            // One width for every chip, so the sliders' tracks end together.
            width: 140
            height: 32
            // The slider's 12px radius less the 4px inset, as the value label's margin.
            radius: 8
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

    // A list one level deeper: "Controls › title", its rows, and its keys. A list with `power`
    // has its on/off switch in the header; one with `action` a button such as Rescan. It takes
    // the column's height and its rows scroll, so a growing list never resizes the panel.
    component SubList: Item {
        id: sub

        property string title
        property var keys: []
        property var power: undefined
        property bool powerDisabled: false
        property bool powerWaiting: false
        property string action
        property bool acting
        default property alias rows: list.data
        // The height that shows every row without scrolling.
        readonly property real naturalHeight: subHeader.height + 10 + list.implicitHeight + 10 + subKeys.height

        signal powerToggled
        signal acted

        width: root.width
        height: root.height

        // Each time a list opens it starts at the top.
        onVisibleChanged: if (visible)
            subFlick.contentY = 0

        Item {
            id: subHeader

            width: parent.width
            height: 28

            Row {
                anchors.verticalCenter: parent.verticalCenter
                spacing: 6

                Label {
                    visible: !root.single
                    text: "Controls ›"
                    font.pixelSize: 13
                    color: Theme.tok.fgFaint
                }
                Label {
                    text: sub.title
                    font.pixelSize: root.single ? 15 : 13
                    font.weight: root.single ? Font.DemiBold : Font.Bold
                }
            }
            Row {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: 10

                PillButton {
                    visible: sub.action !== "" && sub.power !== false && !sub.powerWaiting
                    anchors.verticalCenter: parent.verticalCenter
                    height: 26
                    text: sub.action
                    faint: sub.acting
                    onClicked: sub.acted()
                }
                Switch {
                    visible: sub.power !== undefined
                    anchors.verticalCenter: parent.verticalCenter
                    on: sub.power === true
                    waiting: sub.powerWaiting
                    opacity: sub.powerDisabled ? 0.5 : 1

                    Hit {
                        anchors.fill: parent
                        anchors.margins: -4
                        radius: 14
                        enabled: !sub.powerDisabled
                        onClicked: sub.powerToggled()
                    }
                }
                IconButton {
                    icon: "x"
                    size: 16
                    onClicked: {
                        while (root.back()) {}
                        if (root.single)
                            root.close();
                    }
                }
            }
        }

        Flickable {
            id: subFlick

            // What root.reveal looks for.
            readonly property bool revealer: true

            y: subHeader.height + 10
            width: parent.width
            height: subKeys.y - y - 10
            contentHeight: list.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            Fling { view: subFlick }

            Column {
                id: list

                width: parent.width
                spacing: 8
            }
        }

        Row {
            id: subKeys

            y: parent.height - height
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

    // Rows that belong together, on one card as Settings draws them. Its rows are GroupRows.
    component Group: Rectangle {
        default property alias rows: groupRows.data

        width: parent.width
        height: groupRows.implicitHeight + 8
        radius: 14
        color: Theme.tok.bgField

        Column {
            id: groupRows

            x: 4
            y: 4
            width: parent.width - 8
        }
    }

    // A row on a Group's card: a hairline above it unless `first`, the hover tint and the keys'
    // selection, both inset with radii that follow the card's.
    component GroupRow: Rectangle {
        id: groupRow

        property bool isSelected
        property bool first
        property bool clickable: true

        signal clicked

        onIsSelectedChanged: if (isSelected)
            root.reveal(groupRow)

        width: parent?.width ?? 0
        radius: 10
        color: isSelected ? Theme.tok.selectBg : "transparent"
        border.width: isSelected ? 1 : 0
        border.color: Theme.tok.selRing

        Rectangle {
            visible: !groupRow.first && !groupRow.isSelected
            x: 8
            width: parent.width - 16
            height: 1
            color: Theme.tok.line
        }
        Hit {
            anchors.fill: parent
            enabled: groupRow.clickable
            onClicked: groupRow.clicked()
        }
    }

    component ListRow: GroupRow {
        id: listRow

        property string icon
        property int level: 100
        property color iconColor
        property string label
        property string value
        property bool secure
        // A second line under the label, as the board's output rows carry a headset's battery.
        property string note
        // Waiting on an action: the value pulses. A failure shows its value in the urgent colour.
        property bool busy
        property bool bad

        height: note !== "" ? 54 : 44

        Icon {
            x: 10
            anchors.verticalCenter: parent.verticalCenter
            icon: listRow.icon
            level: listRow.level
            size: 18
            color: listRow.iconColor
        }
        Column {
            x: 40
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - 50 - rowValue.implicitWidth - (listRow.secure ? 22 : 0)

            Label {
                width: parent.width
                text: listRow.label
                font.pixelSize: 13
            }
            Label {
                visible: listRow.note !== ""
                width: parent.width
                text: listRow.note
                font.pixelSize: 12
                color: Theme.tok.fgFaint
            }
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
                color: listRow.bad ? Theme.tok.urgent : listRow.busy ? Theme.tok.accent : Theme.tok.fgFaint

                Pulse on opacity {
                    waiting: listRow.busy
                }
            }
            Icon {
                anchors.verticalCenter: parent.verticalCenter
                visible: listRow.secure
                icon: "lock"
                size: 14
                color: Theme.tok.fgFaint
            }
        }
    }

    // A Bluetooth device in the list: its state, what an action waits on, or why it failed.
    component BtRow: ListRow {
        property var device
        property int at
        // In the AirPods section: the battery on a line of its own, per bud from Tether.
        property bool pods
        readonly property bool waiting: root.btBusy.device === device.dbusPath
        readonly property bool failed: root.btFailed.device === device.dbusPath
        readonly property string status: device.state === BluetoothDeviceState.Connecting ? "Connecting…" : device.state === BluetoothDeviceState.Disconnecting ? "Disconnecting…" : device.pairing ? "Pairing…" : device.connected ? "Connected" : device.paired ? "Paired" : ""

        isSelected: root.at === at
        icon: btList.iconFor(device)
        iconColor: device.connected || isSelected ? Theme.tok.accent : Theme.tok.fgMuted
        label: device.name
        note: pods ? root.batteryOf(device) : ""
        busy: waiting || status.endsWith("…")
        bad: failed && !busy
        value: waiting ? root.btBusy.text : busy ? status : [failed ? root.btFailed.why : status, pods ? "" : root.batteryOf(device)].filter(s => s).join(" · ")
        onClicked: {
            root.selected = at;
            root.btAct(device);
        }
    }

    // An output in the list: its battery when it is a Bluetooth headset, and whether it's in use.
    component SinkRow: ListRow {
        property var node
        property int at
        // In the AirPods section: the battery on a line of its own.
        property bool pods
        readonly property var headset: (root.adapter?.devices.values ?? []).find(d => d.connected && (node.description ?? "").includes(d.name)) ?? null
        readonly property string battery: headset ? root.batteryOf(headset) : ""

        isSelected: root.at === at
        icon: pods ? "airpods" : (node.description ?? "").match(/head|buds|pods|XM/i) ? "headphones" : "speaker"
        iconColor: node === root.sink || isSelected ? Theme.tok.accent : Theme.tok.fgMuted
        label: node.nickname || node.description || node.name
        note: pods ? battery : ""
        value: [pods ? "" : battery, node === root.sink ? "Current" : ""].filter(v => v !== "").join("  ")
        onClicked: {
            root.selected = at;
            Pocod.call("audio.default", { node: node.id });
        }
    }

    // The AirPods' listening mode and ear detection, in their section of the Bluetooth and
    // Output lists while Tether reaches them. `at` is the listening mode's place in the list's
    // keys; ear detection is the next.
    component PodsRows: Column {
        id: podsRows

        property int at

        visible: root.podsExtras
        width: parent?.width ?? 0

        GroupRow {
            isSelected: root.at === podsRows.at
            clickable: false
            height: 44

            RowLayout {
                anchors.fill: parent
                anchors.margins: 4
                spacing: 2

                Repeater {
                    model: root.podsModes

                    Rectangle {
                        id: podsMode

                        required property var modelData
                        readonly property bool on: root.podsMode === modelData[1]

                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.preferredWidth: podsModeLabel.implicitWidth + 16
                        // Concentric with the row's 10 px corners, 4 px in.
                        radius: 6
                        color: on ? Theme.tok.segSel : "transparent"

                        Hit {
                            anchors.fill: parent
                            onClicked: {
                                root.selected = podsRows.at;
                                root.podsSet("mode", podsMode.modelData[1]);
                            }
                        }
                        Label {
                            id: podsModeLabel

                            anchors.centerIn: parent
                            text: podsMode.modelData[0]
                            font.pixelSize: 12
                            font.weight: podsMode.on ? Font.Bold : Font.Medium
                            color: podsMode.on ? Theme.tok.fg : Theme.tok.fgMuted

                            Pulse on opacity {
                                waiting: podsMode.on && root.podsWait.item === "mode"
                            }
                        }
                    }
                }
            }
        }
        GroupRow {
            isSelected: root.at === podsRows.at + 1
            height: 52
            onClicked: {
                root.selected = podsRows.at + 1;
                root.podsSet("ear", !root.podsEar);
            }

            Column {
                x: 10
                anchors.verticalCenter: parent.verticalCenter

                Label {
                    text: "Ear detection"
                    font.pixelSize: 13
                }
                Label {
                    text: "Pause when you take one out."
                    font.pixelSize: 12
                    color: Theme.tok.fgFaint
                }
            }
            Switch {
                anchors.right: parent.right
                anchors.rightMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                on: root.podsEar
                waiting: root.podsWait.item === "ear"
            }
        }
    }

    // A small heading over part of a list; `note` beside it in a lighter weight, as "None yet".
    component SectionLabel: Row {
        id: sectionLabel

        property string text
        property string note

        topPadding: 6
        leftPadding: 4
        spacing: 8

        Label {
            text: sectionLabel.text
            font.pixelSize: 12
            font.weight: Font.Bold
            color: Theme.tok.fgFaint
        }
        Label {
            visible: sectionLabel.note !== ""
            text: sectionLabel.note
            font.pixelSize: 12
            color: Theme.tok.fgFaint
        }
    }

    // A Wi-Fi network in the list: joining, why it failed, or whether it is open.
    component NetworkRow: ListRow {
        id: networkRow

        property var network
        property int at
        readonly property bool failed: root.wifiFailed.ssid === network.name

        isSelected: root.at === at
        icon: "wifi"
        level: Math.round(network.signalStrength * 100)
        iconColor: network.connected || isSelected ? Theme.tok.accent : Theme.tok.fgMuted
        label: network.name
        busy: root.joining === network.name || network.state === ConnectionState.Connecting
        bad: failed && !busy
        value: busy ? "Joining…" : network.connected ? "Connected" : failed ? root.wifiFailed.why : !network.known && network.security === WifiSecurityType.Open ? "Open" : ""
        secure: network.security !== WifiSecurityType.Open
        onClicked: {
            root.selected = at;
            wifiList.connect(network);
        }

        // NetworkManager gave up after joining began: a wrong password asks again.
        Connections {
            target: networkRow.network

            function onConnectionFailed(reason) {
                const why = { [ConnectionFailReason.NoSecrets]: "Wrong password", [ConnectionFailReason.WifiAuthTimeout]: "No answer", [ConnectionFailReason.WifiNetworkLost]: "Out of range" };
                root.wifiFailed = { ssid: networkRow.network.name, why: why[reason] ?? "Couldn't join" };
                if (reason === ConnectionFailReason.NoSecrets && networkRow.network.security !== WifiSecurityType.Open)
                    wifiList.ask(networkRow.network.name);
            }
        }
    }

    // A rounded text button; `primary` fills it as Glass fills with the accent, Calm with the text colour.
    component PillButton: Rectangle {
        id: pill

        property string text
        property bool primary
        property bool faint

        signal clicked

        width: pillLabel.implicitWidth + 28
        height: 32
        radius: height / 2
        color: primary ? (root.glass ? Theme.tok.accent : Theme.tok.fg) : Theme.tok.bgField

        Label {
            id: pillLabel

            anchors.centerIn: parent
            text: pill.text
            font.pixelSize: 12
            font.weight: Font.DemiBold
            color: pill.primary ? Theme.tok.onAccent : pill.faint ? Theme.tok.fgFaint : Theme.tok.fg
        }
        Hit {
            anchors.fill: parent
            onClicked: pill.clicked()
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
        id: sw

        property bool on
        property bool waiting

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

            Pulse on opacity {
                waiting: sw.waiting
            }
        }
    }
}
