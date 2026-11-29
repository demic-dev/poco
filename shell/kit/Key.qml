import QtQuick
import qs

// Keycaps as the canvas's Key component draws them: "mod+shift+↵" is Super, Shift, ↵.
Row {
    id: root

    property string keys

    readonly property var names: ({ mod: Theme.tok.mod, ctrl: "Ctrl", shift: "Shift", alt: "Alt", esc: "Esc", tab: "Tab", space: "Space" })

    spacing: 3

    Repeater {
        model: root.keys.length > 1 && root.keys.indexOf("+") > 0 ? root.keys.split("+") : [root.keys]

        Rectangle {
            id: cap

            required property string modelData
            readonly property string label: root.names[modelData] ?? (modelData.length === 1 ? modelData.toUpperCase() : modelData)

            width: Math.max(18, text.implicitWidth + 10)
            height: 18
            radius: 6
            color: Theme.dark ? Qt.rgba(1, 1, 1, .10) : Theme.rgba(20, 24, 40, .07)

            // The board's inset 0 -1px shadow, the cap's bottom edge.
            Rectangle {
                anchors.bottom: parent.bottom
                anchors.horizontalCenter: parent.horizontalCenter
                width: parent.width - 2 * cap.radius
                height: 1
                color: Theme.dark ? Qt.rgba(0, 0, 0, .35) : Theme.rgba(20, 24, 40, .12)
            }

            Text {
                id: text

                anchors.centerIn: parent
                text: cap.label
                font.family: Theme.tok.fontUi
                font.pixelSize: /^[⌘⌃⌥⇧]$/.test(cap.label) ? 12 : 11
                font.weight: Font.DemiBold
                color: Theme.dark ? "#D9DCE6" : "#2A2E3A"
            }
        }
    }
}
