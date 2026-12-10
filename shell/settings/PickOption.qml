import QtQuick
import qs
import qs.kit

// One option of a dropdown list (board GGalleryControls › Picker, open): a mark slot, the label,
// and a reason on the right for an option that can't be chosen, which is dimmed.
Rectangle {
    id: option

    required property string label
    property string mark: ""
    property string reason: ""
    property bool disabled: false
    property bool highlighted: false
    // A checkbox in the mark slot, for a list of several choices; `pulsing` while its change waits.
    property bool box: false
    property bool pulsing: false
    signal clicked
    signal hovered

    implicitWidth: 10 + 14 + 8 + text.implicitWidth + (reason !== "" ? 16 + hint.implicitWidth : 0) + 10
    implicitHeight: 32
    radius: 9
    color: highlighted ? Theme.tok.selectBg : "transparent"
    border.width: highlighted ? 1 : 0
    border.color: Theme.tok.selRing
    opacity: disabled ? .45 : 1

    Rectangle {
        x: 10
        anchors.verticalCenter: parent.verticalCenter
        visible: option.box
        width: 14
        height: 14
        radius: 4
        color: option.mark === "check" ? Theme.tok.accent : "transparent"
        border.width: option.mark === "check" ? 0 : 1.5
        border.color: Theme.tok.lineStrong

        Icon {
            anchors.centerIn: parent
            visible: option.mark === "check"
            icon: "check"
            size: 10
            color: Theme.tok.onAccent
        }
    }
    Icon {
        x: 10
        anchors.verticalCenter: parent.verticalCenter
        visible: option.mark === "check" && !option.box
        icon: "check"
        size: 14
        color: Theme.tok.accent
    }
    Label {
        id: text

        x: 10 + 14 + 8
        anchors.verticalCenter: parent.verticalCenter
        width: Math.min(implicitWidth, option.width - x - (option.reason !== "" ? 26 + hint.implicitWidth : 10))
        text: option.label
        font.pixelSize: Theme.fs(13)

        Pulse on opacity {
            waiting: option.pulsing
        }
    }
    Label {
        id: hint

        anchors.right: parent.right
        anchors.rightMargin: 10
        anchors.verticalCenter: parent.verticalCenter
        visible: option.reason !== ""
        text: option.reason
        font.pixelSize: Theme.fs(12)
        color: Theme.tok.fgFaint
    }
    MouseArea {
        anchors.fill: parent
        hoverEnabled: true
        enabled: !option.disabled
        cursorShape: option.disabled ? Qt.ArrowCursor : Qt.PointingHandCursor
        onEntered: option.hovered()
        onClicked: option.clicked()
    }
}
