pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Services.Pipewire

// Which apps capture the screen, a camera or the microphone. PipeWire's active links give
// a mic, a camera or a screencast (a video source with no device behind it, as niri's are)
// feeding an app's stream; pocod adds the apps that open a camera over V4L2 themselves, as
// browsers do. Screen in the urgent colour, camera green and microphone orange.
Singleton {
    id: root

    readonly property var groups: Array.from(Pipewire.linkGroups.values)
    readonly property var order: ["screen", "camera", "mic"]
    // [{ app, kind: "screen" | "camera" | "mic" }], one per app and kind, screen first.
    readonly property var uses: {
        const seen = new Set();
        const out = [];
        const add = (app, kind) => {
            if (seen.has(kind + app))
                return;
            seen.add(kind + app);
            out.push({ app: app, kind: kind });
        };
        for (const g of groups) {
            if (g.state !== PwLinkState.Active || !g.source || !g.target?.isStream)
                continue;
            const source = g.source.properties ?? {};
            const media = source["media.class"] ?? "";
            const video = media === "Video/Source" || media === "Stream/Output/Video";
            const kind = media.startsWith("Audio/Source") ? "mic" : !video ? "" : source["device.api"] ? "camera" : "screen";
            const stream = g.target.properties ?? {};
            // A filter-chain's own capture stream (a DSP between the mic and the apps) runs inside pipewire.
            if (kind === "" || ["pipewire", "wireplumber"].includes(stream["application.process.binary"]))
                continue;
            add(stream["application.name"] || g.target.description || g.target.name, kind);
        }
        for (const app of Pocod.controls.camera ?? [])
            add(app, "camera");
        return out.sort((a, b) => order.indexOf(a.kind) - order.indexOf(b.kind));
    }
    readonly property bool screen: uses.some(u => u.kind === "screen")
    readonly property bool camera: uses.some(u => u.kind === "camera")
    readonly property bool mic: uses.some(u => u.kind === "mic")
    // The dot shows the most telling one: the screen, then a camera, then the microphone.
    readonly property color color: screen ? Theme.tok.urgent : camera ? Theme.tok.ok : Theme.tok.mic

    function icon(kind) {
        return ({ screen: "monitor", camera: "video", mic: "mic" })[kind];
    }
    function tint(kind) {
        return ({ screen: Theme.tok.urgent, camera: Theme.tok.ok, mic: Theme.tok.mic })[kind];
    }
    function label(kind) {
        return ({ screen: "Screen", camera: "Camera", mic: "Microphone" })[kind];
    }

    // A link group's state and a node's properties are only filled in while bound.
    PwObjectTracker {
        objects: root.groups.reduce((nodes, g) => nodes.concat([g, g.source, g.target]), [])
    }
}
