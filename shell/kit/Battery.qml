import QtQuick
import Quickshell.Services.UPower
import qs

// The battery icon at the laptop's charge, as on a phone: the charge in green with a bolt
// while plugged in, and both in yellow on Power saver. While charging, the fill climbs from the
// charge to full in three steps and starts over. Steps, not a sweep: each level change
// rebuilds Icon's shapes, so a smooth sweep would rebuild them every frame.
Row {
    id: root

    property real size: 24
    property color color: "white"
    property int step: 0

    readonly property var device: UPower.displayDevice
    readonly property int charge: Math.round(device.percentage * 100)
    readonly property bool saver: PowerProfiles.profile === PowerProfile.PowerSaver
    readonly property bool plugged: [UPowerDeviceState.Charging, UPowerDeviceState.FullyCharged, UPowerDeviceState.PendingCharge].includes(device.state)

    spacing: 1

    Icon {
        anchors.verticalCenter: parent.verticalCenter
        icon: "battery"
        size: root.size
        level: Math.round(root.charge + (100 - root.charge) * root.step / 3)
        color: root.color
        fillColor: root.saver ? Theme.tok.warn : root.plugged ? Theme.tok.ok : root.color
    }
    Icon {
        anchors.verticalCenter: parent.verticalCenter
        visible: root.plugged
        icon: "bolt"
        size: Math.round(root.size * 0.65)
        color: root.saver ? Theme.tok.warn : Theme.tok.ok
    }

    Timer {
        interval: 500
        repeat: true
        running: root.device.state === UPowerDeviceState.Charging
        onRunningChanged: root.step = 0
        onTriggered: root.step = (root.step + 1) % 4
    }
}
