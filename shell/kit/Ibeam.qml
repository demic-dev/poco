import QtQuick

// The I-beam over a TextInput, which keeps the arrow. Put it last among the input's children, so it is on top.
MouseArea {
    anchors.fill: parent
    acceptedButtons: Qt.NoButton
    hoverEnabled: true
    cursorShape: Qt.IBeamCursor
}
