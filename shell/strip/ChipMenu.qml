import QtQuick
import Quickshell.Bluetooth
import Quickshell.Networking
import Quickshell.Services.Pipewire
import Quickshell.Services.UPower
import qs

// A strip chip's quick choices, for its right click (board HMenus): what the chip's part of
// Controls does most, without opening it.
QtObject {
    id: root

    readonly property var sink: Pipewire.defaultAudioSink
    readonly property var espresso: Pocod.controls.espresso
    readonly property var profiles: ["power-saver", "balanced", "performance"]

    function settings(section) {
        return { icon: "sliders", label: section + " settings", run: () => Pocod.call("ui", { surface: "settings", section: section }) };
    }

    // `open(view)` opens the chip's own part of Controls.
    function entries(view, open) {
        if (view === "espresso") {
            const until = (id, label) => ({ label: label, checked: espresso.until === id, run: () => Pocod.call("espresso.set", { mode: Math.max(1, espresso.mode), until: id }) });
            return [
                { icon: "cupidle", label: "Off", key: "0", checked: espresso.mode === 0, run: () => Pocod.call("espresso.set", { mode: 0, until: espresso.until }) },
                { icon: "espresso", label: "Espresso", key: "1", checked: espresso.mode === 1, run: () => Pocod.call("espresso.set", { mode: 1, until: espresso.until }) },
                { icon: "doppio", label: "Double espresso", key: "2", checked: espresso.mode === 2, run: () => Pocod.call("espresso.set", { mode: 2, until: espresso.until }) },
                { sep: true },
                { icon: "timer", label: "Until…", children: [until("forever", "Until I turn it off"), until("1h", "1 hour"), until("3h", "3 hours"), until("plugged", "While plugged in")] },
                { icon: "sliders", label: "Espresso settings", run: () => open("espresso") }
            ];
        }
        if (view === "bt") {
            const headsets = (Bluetooth.devices.values ?? []).filter(d => d.connected && (d.icon ?? "").startsWith("audio"));
            return headsets.map(d => ({ head: d.name })).slice(0, 1).concat(headsets.map(d => ({ icon: "x", label: "Disconnect " + d.name, run: () => Pocod.call("bt.connect", { device: d.dbusPath, on: false }) })), [{ sep: true }, { icon: "bluetooth", label: "Bluetooth devices", run: () => open("bt") }, settings("Network & Bluetooth")]);
        }
        if (view === "wifi") {
            return [
                { icon: "wifi", label: Networking.wifiEnabled ? "Turn Wi-Fi off" : "Turn Wi-Fi on", run: () => Pocod.call("wifi.enable", { on: !Networking.wifiEnabled }) },
                { icon: "globe", label: "Networks", run: () => open("wifi") },
                { sep: true },
                settings("Network & Bluetooth")
            ];
        }
        if (view === "volume") {
            const sinks = Pipewire.nodes.values.filter(n => n.isSink && !n.isStream && n.audio);
            return [
                { icon: sink?.audio?.muted ? "volume" : "mute", label: sink?.audio?.muted ? "Unmute" : "Mute", run: () => Pocod.call("volume.mute", { on: !sink?.audio?.muted }) },
                { icon: "speaker", label: "Output", children: sinks.map(n => ({ label: n.description || n.name, checked: n === sink, run: () => Pocod.call("audio.default", { node: n.id }) })) },
                { sep: true },
                settings("Sound")
            ];
        }
        if (view === "power") {
            const current = profiles[PowerProfiles.profile];
            const p = (id, label) => ({ label: label, checked: current === id, run: () => Pocod.call("power.set", { profile: id }) });
            return [p("power-saver", "Power saver"), p("balanced", "Balanced")].concat(PowerProfiles.hasPerformanceProfile ? [p("performance", "Performance")] : [], [{ sep: true }, settings("Power")]);
        }
        if (view === "notifications") {
            return [
                { icon: "moon", label: Pocod.dnd ? "Turn Do not disturb off" : "Do not disturb", key: "mod+d", run: () => Pocod.call("dnd.toggle", {}) },
                { icon: "trash", label: "Clear all", enabled: Pocod.notifications.length > 0, run: () => Pocod.call("notif.clear", {}) },
                { sep: true },
                settings("Notifications")
            ];
        }
        if (view === "media") {
            const p = Media.active;
            return [
                { icon: p?.isPlaying ? "pause" : "play", label: p?.isPlaying ? "Pause" : "Play", run: () => Media.act("toggle") },
                { icon: "next", label: "Next", enabled: p?.canGoNext ?? false, run: () => Media.act("next") },
                { icon: "prev", label: "Previous", enabled: p?.canGoPrevious ?? false, run: () => Media.act("prev") },
                { sep: true },
                { icon: "window", label: "Go to " + (p?.identity ?? "the app"), run: () => Media.showApp() }
            ];
        }
        return [];
    }
}
