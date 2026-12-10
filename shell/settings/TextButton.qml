import QtQuick
import qs
import qs.kit

Rectangle {
    id: button

    property string icon: ""
    property string text
    property bool flat: false
    property bool small: false
    // The main action, in the accent; a destructive one, in urgent; one that can't run yet, dimmed.
    property bool go: false
    property bool danger: false
    property bool enabled_: true
    // Whether the focus ring shows: a row of buttons draws it on the one its key would run.
    property bool ring: activeFocus
    signal clicked

    implicitWidth: buttonRow.implicitWidth + 24
    implicitHeight: small ? 28 : 34
    radius: small ? 8 : 10
    color: go ? Theme.tok.goBg : flat ? "transparent" : Theme.tok.bgField
    opacity: enabled_ ? 1 : .45
    activeFocusOnTab: enabled_
    Keys.onPressed: e => {
        if (e.key === Qt.Key_Space || e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
            if (enabled_)
                clicked();
            e.accepted = true;
        }
    }

    Hit {
        anchors.fill: parent
        enabled: button.enabled_
        onClicked: button.clicked()
    }
    Row {
        id: buttonRow

        anchors.centerIn: parent
        spacing: 8

        Icon {
            visible: button.icon !== ""
            anchors.verticalCenter: parent.verticalCenter
            icon: button.icon || "code"
            size: 15
            color: Theme.tok.fgMuted
        }
        Label {
            text: button.text
            font.pixelSize: Theme.fs(button.small ? 12 : 13)
            font.weight: button.go ? Font.Bold : Font.DemiBold
            color: button.go ? (Theme.skin === "glass" ? Theme.tok.onAccent : Theme.dark ? "#16171A" : "#FFFFFF") : button.danger ? Theme.tok.urgent : button.flat ? Theme.tok.fgMuted : Theme.tok.fg
        }
    }
    FocusRing {
        visible: button.ring
    }
}
