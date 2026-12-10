import QtQuick
import Quickshell
import qs

// Shows only while the shell runs from a checkout (Pocod.dev): a dot in the urgent colour and
// "dev" with the checkout's folder, which names the worktree.
Row {
    readonly property string dir: Quickshell.shellDir.replace(/\/shell\/?$/, "")

    visible: Pocod.dev
    spacing: 5

    Rectangle {
        anchors.verticalCenter: parent.verticalCenter
        width: 5
        height: 5
        radius: 2.5
        color: Theme.tok.urgent
    }
    Label {
        anchors.verticalCenter: parent.verticalCenter
        text: "dev " + parent.dir.slice(parent.dir.lastIndexOf("/") + 1)
        font.family: Theme.tok.fontMono
        font.pixelSize: Theme.fs(10)
        color: Theme.tok.fgFaint
    }
}
