import QtQuick
import qs

// Keycaps as the canvas's Key component draws them: "mod+shift+↵" is Super, Shift, ↵, or ⌘ ⇧ ↵.
Row {
    id: root

    property string keys
    property color color: Theme.dark ? "#D9DCE6" : "#2A2E3A"
    // Appearance › Text size; the lock screen keeps its own sizes.
    property real textScale: Theme.textScale

    readonly property var names: Theme.macKeys ? ({ mod: "⌘", ctrl: "⌃", shift: "⇧", alt: "⌥", esc: "Esc", tab: "Tab", space: "Space" }) : ({ mod: "Super", ctrl: "Ctrl", shift: "Shift", alt: "Alt", esc: "Esc", tab: "Tab", space: "Space" })

    spacing: 3

    Repeater {
        model: root.keys.length > 1 && root.keys.indexOf("+") > 0 ? root.keys.split("+") : [root.keys]

        Rectangle {
            id: cap

            required property string modelData
            readonly property string label: root.names[modelData] ?? (modelData.length === 1 ? modelData.toUpperCase() : modelData.charAt(0).toUpperCase() + modelData.slice(1))

            width: Math.max(18, text.implicitWidth + 10)
            height: 18
            radius: 6
            color: Theme.dark ? Qt.rgba(1, 1, 1, .10) : Theme.rgba(20, 24, 40, .07)

            Text {
                id: text

                anchors.centerIn: parent
                text: cap.label
                font.family: Theme.tok.fontUi
                font.pixelSize: Math.round((/^[⌘⌃⌥⇧]$/.test(cap.label) ? 12 : 11) * root.textScale)
                font.weight: Font.DemiBold
                color: root.color
            }
        }
    }
}
