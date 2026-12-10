import QtQuick
import Quickshell
import Quickshell.Wayland
import qs
import qs.kit

// The privacy dot: top right, over everything, fullscreen windows too, while an app captures
// the screen, a camera or the microphone and the strip, which says so itself, is hidden.
// With more than one in use, it shows each one's colour in turn, 3.5 s each, most telling
// first; one that starts shows at once.
PanelWindow {
    id: root

    property bool hidden: false
    // The kind on show, and the kinds in use when it was picked.
    property string kind
    property var known: []
    // `privacy.names`: the dot sits in a pill that says which app uses it.
    readonly property bool named: Pocod.config.privacy?.names === true

    function pick() {
        const kinds = Privacy.kinds;
        const started = kinds.find(k => !known.includes(k));
        known = kinds;
        if (started) {
            kind = started;
            cycle.restart();
        } else if (kinds.length > 0 && !kinds.includes(kind)) {
            kind = kinds[0];
        }
    }

    anchors {
        top: true
        right: true
    }
    implicitWidth: named ? pill.width + 8 : 24
    implicitHeight: 20
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "poco-privacy"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    mask: Region {}
    visible: dot.opacity > 0

    // A shell reload finds PipeWire's links already there, with no change to hear.
    Component.onCompleted: pick()

    Connections {
        target: Privacy

        function onKindsChanged() {
            root.pick();
        }
    }

    Timer {
        id: cycle

        interval: 3500
        repeat: true
        running: root.visible && Privacy.kinds.length > 1
        onTriggered: root.kind = Privacy.kinds[(Privacy.kinds.indexOf(root.kind) + 1) % Privacy.kinds.length]
    }

    Rectangle {
        id: pill

        visible: root.named
        opacity: dot.opacity
        width: 28 + appName.implicitWidth
        height: 20
        radius: 10
        color: Theme.tok.bg

        Label {
            id: appName

            x: 20
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(implicitWidth, 180)
            text: Privacy.uses.find(u => u.kind === root.kind)?.app ?? ""
            font.pixelSize: Theme.fs(11)
            font.weight: Font.DemiBold
        }
    }
    Rectangle {
        id: dot

        x: root.named ? 6 : 8
        y: 6
        width: 8
        height: 8
        radius: 4
        color: Privacy.tint(root.kind) ?? "transparent"
        opacity: !root.hidden && (Pocod.config.privacy?.dot ?? true) && Privacy.uses.length > 0 ? 1 : 0

        Behavior on opacity {
            NumberAnimation {
                duration: Theme.ms("base")
            }
        }
        // Only while fully shown: a dot fading in or out takes its colour at once.
        Behavior on color {
            enabled: dot.opacity === 1

            ColorAnimation {
                duration: Theme.ms("calm")
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.tok.curveStandard
            }
        }
    }
}
