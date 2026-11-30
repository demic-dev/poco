import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import qs.kit

// Two layers per screen: the desk on every workspace, and a blurred, dimmed copy that niri
// places in the overview's backdrop (poco.kdl's place-within-backdrop rule for poco-backdrop).
Variants {
    model: Quickshell.screens

    Scope {
        id: output

        required property var modelData

        // Created first, so a compositor without a backdrop stacks it under the wallpaper.
        PanelWindow {
            screen: output.modelData
            anchors {
                top: true
                bottom: true
                left: true
                right: true
            }
            exclusionMode: ExclusionMode.Ignore
            WlrLayershell.layer: WlrLayer.Background
            WlrLayershell.namespace: "poco-backdrop"

            // The blur averages in the empty space past the desk's edges, which lets the
            // window's white background show as a rim: draw the desk a blur radius past them.
            Desk {
                anchors.fill: parent
                anchors.margins: -64
                layer.enabled: true
                layer.effect: MultiEffect {
                    blurEnabled: true
                    blur: 1
                    blurMax: 64
                }
            }
            Rectangle {
                anchors.fill: parent
                color: Qt.rgba(0, 0, 0, .35)
            }
        }

        PanelWindow {
            screen: output.modelData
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
}
