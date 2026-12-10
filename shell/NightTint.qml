import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.kit

// Night light on a display that can't shift its colours (Apple silicon's has no gamma table):
// pocod names the outputs wlsunset couldn't reach (`controls.tint`) and the temperature it
// wants (`controls.kelvin`), and each gets a warm layer over it. niri composites a layer
// source-over, so this can't multiply the picture: white lands partway to the whitepoint and
// black lifts a little.
Scope {
    id: root

    readonly property real kelvin: Pocod.controls.kelvin ?? 6500
    readonly property real strength: Pocod.controls.preview?.tint ?? Pocod.config.nightlight?.tint ?? 0.6
    // The whitepoint of `kelvin` (Tanner Helland's fit of the Planckian locus; red is 1 below 6600 K).
    readonly property real green: Math.min(1, Math.max(0, (99.4708025861 * Math.log(kelvin / 100) - 161.1195681661) / 255))
    readonly property real blue: kelvin <= 1900 ? 0 : Math.min(1, Math.max(0, (138.5177312231 * Math.log(kelvin / 100 - 10) - 305.0447927307) / 255))
    readonly property color tint: Qt.rgba(1, (green - blue) / (1 - blue), 0, strength * (1 - blue))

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
            color: "transparent"
            exclusionMode: ExclusionMode.Ignore
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.namespace: "poco-tint"
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
            mask: Region {}
            visible: (Pocod.controls.tint ?? []).includes(modelData.name) && root.kelvin < 6500

            Rectangle {
                anchors.fill: parent
                color: root.tint

                Behavior on color {
                    // A slider's preview follows the knob; the schedule's changes ease in.
                    ColorAnimation {
                        duration: Pocod.controls.preview ? 0 : Theme.ms("calm")
                    }
                }
            }
        }
    }
}
