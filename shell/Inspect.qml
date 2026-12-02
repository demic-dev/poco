pragma Singleton

import QtQuick
import Quickshell

// mod+shift+i (board HCustomize): point at any piece of poco and it says what it is, the
// setting and file behind it, and what draws it. `on` makes every Inspectable answer the
// pointer; `picked` is the piece clicked, with where it was on screen.
Singleton {
    id: root

    property bool on: false
    property var picked: null

    function start() {
        picked = null;
        on = true;
    }
    function stop() {
        on = false;
        picked = null;
    }
    function pick(piece) {
        picked = piece;
    }

    Connections {
        target: Pocod

        function onEvent(msg) {
            if (msg.event === "ui" && msg.surface === "inspect")
                root.on ? root.stop() : root.start();
        }
    }
}
