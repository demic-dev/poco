import QtQuick
import qs
import qs.kit

Rectangle {
    id: seg

    property var options: []
    property var value
    property bool dim: false
    property bool waiting: false
    signal picked(var value)

    implicitWidth: segRow.implicitWidth + 6
    implicitHeight: 32
    radius: 10
    color: Theme.tok.bgField
    opacity: dim ? .45 : 1

    Row {
        id: segRow

        x: 3
        y: 3
        spacing: 2

        Repeater {
            model: seg.options

            Rectangle {
                id: option

                required property var modelData
                readonly property bool on: modelData[1] === seg.value

                width: optionLabel.implicitWidth + 18
                height: 26
                radius: 7
                color: on ? Theme.tok.segSel : "transparent"

                Pulse on opacity {
                    waiting: seg.waiting && option.on
                }
                Hit {
                    anchors.fill: parent
                    enabled: !seg.dim
                    onClicked: seg.picked(option.modelData[1])
                }
                Label {
                    id: optionLabel

                    anchors.centerIn: parent
                    text: option.modelData[0]
                    font.pixelSize: Theme.fs(12)
                    font.weight: option.on ? Font.Bold : Font.Medium
                    color: option.on ? Theme.tok.fg : Theme.tok.fgMuted
                }
            }
        }
    }
}
