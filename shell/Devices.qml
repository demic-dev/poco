pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Bluetooth

// What a Bluetooth device or an audio output is, as the canvas icon that draws it. BlueZ names
// a device's icon after its class: "audio-headset" (a headset, or hands-free), "audio-headphones",
// and "audio-card" for every other audio device (loudspeaker, portable, car, hi-fi). The class
// has no earbuds, so earbuds are told by their name.
Singleton {
    id: root

    // The AirPods Tether reaches, empty without Tether.
    readonly property string podsAddress: (Pocod.phone.airpods?.address ?? "").toLowerCase()

    // A pair is AirPods when Tether names its address or its name says so.
    function isPods(d) {
        return podsAddress !== "" && (d.address ?? "").toLowerCase() === podsAddress || /airpods/i.test(d.name ?? "");
    }

    function icon(d) {
        const i = d.icon ?? "";
        if (isPods(d))
            return "airpods";
        if (i === "audio-card")
            return "speaker";
        if (i.startsWith("audio"))
            return /buds|pods|\bWF-/i.test(d.name ?? "") ? "earbuds" : i === "audio-headset" ? "headset" : "headphones";
        return i.includes("keyboard") ? "keyboard" : i.includes("phone") ? "phone" : "bluetooth";
    }

    // An output: its Bluetooth device's icon, found by name as PipeWire describes a Bluetooth
    // sink, else from what PipeWire calls it.
    function sinkIcon(node) {
        const description = node?.description ?? "";
        const device = (Bluetooth.devices.values ?? []).find(d => d.connected && description.includes(d.name));
        if (device)
            return icon(device);
        const s = description + " " + (node?.name ?? "");
        return /hdmi/i.test(s) ? "monitor" : /headset/i.test(s) ? "headset" : /head/i.test(s) ? "headphones" : "speaker";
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
}
