import QtQuick
import qs

// Keyboard focus on a button, a switch, a card or a link: the boards' focus ring, 3 px of the
// accent at .3 (HSettingsGlass t.focusRing), 5 px with Accessibility's thicker ring, outside the
// edge, or inside it where the container clips. Clicks on these don't take focus, so the ring
// only follows the keyboard.
Rectangle {
    property bool inside: false
    readonly property int thickness: Theme.focusThick ? 5 : 3

    visible: parent.activeFocus
    anchors.fill: parent
    anchors.margins: inside ? 0 : -thickness
    radius: (parent.radius ?? 0) + (inside ? 0 : thickness)
    color: "transparent"
    border.width: thickness
    border.color: Qt.alpha(Theme.tok.accent, .3)
}
