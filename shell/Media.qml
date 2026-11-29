pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Services.Mpris

// Every app that plays, over MPRIS (board HMedia). `active` is the one that played last;
// Tab in the player moves to the next. Playing and seeking are requests to the app, so
// they go straight to it rather than through pocod.
Singleton {
    id: root

    readonly property var players: Mpris.players.values
    property var last: null
    readonly property var active: players.includes(last) ? last : (players.find(p => p.isPlaying) ?? players[0] ?? null)
    // The chip shows while something plays or is paused.
    readonly property bool showing: active !== null && active.playbackState !== MprisPlaybackState.Stopped

    function cycle() {
        if (players.length > 1)
            last = players[(players.indexOf(active) + 1) % players.length];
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

    // MPRIS doesn't send the position as it moves; ask for it each second while playing.
    Timer {
        interval: 1000
        repeat: true
        running: root.active?.isPlaying ?? false
        onTriggered: root.active.positionChanged()
    }
}
