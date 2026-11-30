import QtQuick
import qs
import qs.kit

// Which app captures the screen, a camera or the microphone, opened from the strip's privacy chip.
Surface {
    id: root

    width: 300
    height: column.implicitHeight
    radius: 20

    Column {
        id: column

        width: parent.width
        topPadding: 8
        bottomPadding: 8

        Label {
            visible: Privacy.uses.length === 0
            x: 16
            width: parent.width - 32
            height: 44
            verticalAlignment: Text.AlignVCenter
            text: "Nothing uses the screen, a camera or the microphone"
            font.pixelSize: 13
            color: Theme.tok.fgFaint
            elide: Text.ElideRight
        }
        Repeater {
            model: Privacy.uses

            Item {
                required property var modelData

                x: 8
                width: column.width - 16
                height: 44

                Icon {
                    x: 10
                    anchors.verticalCenter: parent.verticalCenter
                    icon: Privacy.icon(modelData.kind)
                    size: 16
                    filled: true
                    color: Privacy.tint(modelData.kind)
                }
                Label {
                    x: 38
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - 48 - kind.implicitWidth
                    text: modelData.app
                    font.pixelSize: 13
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                }
                Label {
                    id: kind

                    anchors.right: parent.right
                    anchors.rightMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    text: Privacy.label(modelData.kind)
                    font.pixelSize: 12
                    color: Theme.tok.fgFaint
                }
            }
        }
    }

}
