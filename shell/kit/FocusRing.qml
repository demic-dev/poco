import QtQuick
import qs

// Keyboard focus on a button, a switch, a card or a link: the boards' focus ring, 3 px of the
// accent at .3 (HSettingsGlass t.focusRing), outside the edge, or inside it where the container
// clips. Clicks on these don't take focus, so the ring only follows the keyboard.
Rectangle {
    property bool inside: false

    visible: parent.activeFocus
    anchors.fill: parent
    anchors.margins: inside ? 0 : -3
    radius: (parent.radius ?? 0) + (inside ? 0 : 3)
    color: "transparent"
    border.width: 3
    border.color: Qt.alpha(Theme.tok.accent, .3)
}
