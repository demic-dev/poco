import QtQuick
import qs

// The keycaps of a Compose sequence (board HEmoji): ◆ is the Compose key, a code is faint.
Row {
    property var keys: []

    spacing: 4

    Repeater {
        model: parent.keys

        Rectangle {
            id: cap

            required property string modelData
            readonly property bool compose: modelData === "◆"

            width: Math.max(22, label.implicitWidth + 12)
            height: 22
            radius: 6
            color: compose ? Theme.tok.goBg : Theme.tok.surface

            Text {
                id: label

                anchors.centerIn: parent
                text: cap.modelData
                font.family: Theme.tok.fontMono
                font.pixelSize: Theme.fs(12)
                font.weight: Font.Bold
                color: cap.compose ? Theme.tok.onAccent : cap.modelData.startsWith("U+") ? Theme.tok.fgFaint : Theme.tok.fg
            }
        }
    }
}
