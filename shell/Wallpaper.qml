import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.kit

Variants {
    model: Quickshell.screens

    PanelWindow {
        required property var modelData

        screen: modelData
        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.layer: WlrLayer.Background
        WlrLayershell.namespace: "poco-wallpaper"

        Desk {
            anchors.fill: parent
        }
    }
}
