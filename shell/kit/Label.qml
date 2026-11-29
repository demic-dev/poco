import QtQuick
import qs

// Text in the interface font, sized and coloured from the tokens unless told otherwise.
Text {
    font.family: Theme.tok.fontUi
    font.pixelSize: Theme.tok.fontSize
    color: Theme.tok.fg
    elide: Text.ElideRight
}
