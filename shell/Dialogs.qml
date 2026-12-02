pragma Singleton

import QtQuick
import Quickshell

// The system dialogs (Portal.qml) for the shell's own use, such as Settings choosing a
// wallpaper: `open({kind, who, filters, folder}, uris => …)` shows the same file chooser apps
// get through the portal, and calls back with the chosen files instead of answering D-Bus.
Singleton {
    signal asked(var req)

    function open(fields, done) {
        asked(Object.assign({ kind: "open", app: "", done: done }, fields));
    }
}
