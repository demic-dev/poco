pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Services.Mpris
import Quickshell.Wayland

// Every app that plays, over MPRIS (board HMedia). `active` is the one that played last;
// Tab in the player moves to the next, shift+Tab back. Playing and seeking are requests to the app, so
// they go straight to it rather than through pocod.
Singleton {
    id: root

    readonly property var players: Mpris.players.values
    property var last: null
    readonly property var active: players.includes(last) ? last : (players.find(p => p.isPlaying) ?? players[0] ?? null)
    // Something plays: idle turns the displays off instead of suspending (Lock.qml).
    readonly property bool playing: players.some(p => p.isPlaying)
    // The chip shows while something plays or is paused.
    readonly property bool showing: active !== null && active.playbackState !== MprisPlaybackState.Stopped

    // by: 1 the next player, -1 the one before.
    function cycle(by) {
        if (players.length > 1)
            last = players[(players.indexOf(active) + by + players.length) % players.length];
    }

    // What a media key did: `toggle`, `next` or `prev`.
    function act(what) {
        if (!active)
            return;
        if (what === "next" && active.canGoNext)
            active.next();
        else if (what === "prev" && active.canGoPrevious)
            active.previous();
        else if (what === "toggle" && active.canTogglePlaying)
            active.togglePlaying();
    }

    // Focuses the active player's app: its window, matched on the desktop entry or name, or
    // MPRIS Raise when no window matches, which compositors may refuse. False if neither applies.
    function showApp() {
        if (!active)
            return false;
        const ids = [active.desktopEntry, active.identity].filter(s => s).map(s => s.toLowerCase());
        const window = ToplevelManager.toplevels.values.find(t => ids.includes(t.appId.toLowerCase()));
        if (window)
            window.activate();
        else if (active.canRaise)
            active.raise();
        else
            return false;
        return true;
    }

    function time(seconds) {
        const s = Math.max(0, Math.round(seconds));
        return Math.floor(s / 60) + ":" + String(s % 60).padStart(2, "0");
    }

    Instantiator {
        model: Mpris.players

        Connections {
            required property var modelData

            target: modelData

            function onIsPlayingChanged() {
                if (modelData.isPlaying)
                    root.last = modelData;
            }
        }
    }

    // A headset dropping mid-song (board HEdge): playback pauses at once instead of moving to
    // the speakers, and pocod says so. Coming back by itself, it stays paused.
    Instantiator {
        model: Bluetooth.devices

        Connections {
            required property var modelData

            target: modelData

            function onConnectedChanged() {
                if (modelData.connected || !(modelData.icon ?? "").startsWith("audio"))
                    return;
                const playing = root.players.filter(p => p.isPlaying);
                if (playing.length === 0)
                    return;
                for (const p of playing)
                    if (p.canPause)
                        p.pause();
                Pocod.call("edge.headset", { name: modelData.name, title: playing[0].trackTitle ?? "", device: modelData.dbusPath });
            }
        }
    }

    // MPRIS doesn't send the position as it moves; ask for it each second while playing.
    Timer {
        interval: 1000
        repeat: true
        running: root.active?.isPlaying ?? false
        onTriggered: root.active.positionChanged()
    }
}
