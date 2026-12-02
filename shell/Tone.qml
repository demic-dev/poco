import QtQuick
import Quickshell
import Quickshell.Wayland

// A clear surface over the windows, never taking input. niri gives its whole background the
// skin's saturation and grain (the poco-tone layer rule in poco.kdl), so the screen keeps one
// tone whatever the strip above it shows.
PanelWindow {
    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    mask: Region {}
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "poco-tone"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
}
