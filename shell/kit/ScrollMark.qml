import QtQuick
import qs

// What shows that a Flickable has more: a thin bar while it scrolls, and a fade over the edge
// while content lies past it. Fill the same area as the view, on top of it.
Item {
    id: root

    required property Flickable view
    property color fade: Theme.tok.frost

    property bool scrolling: false
    readonly property bool more: view.contentHeight > view.height + 1

    Connections {
        target: root.view

        function onContentYChanged() {
            root.scrolling = true;
            hide.restart();
        }
    }
    Timer {
        id: hide

        interval: 900
        onTriggered: root.scrolling = false
    }

    Rectangle {
        visible: root.more && !root.view.atYEnd
        anchors.bottom: parent.bottom
        width: parent.width
        height: 28
        gradient: Gradient {
            GradientStop {
                position: 0
                color: Qt.alpha(root.fade, 0)
            }
            GradientStop {
                position: 1
                color: root.fade
            }
        }
    }
    Rectangle {
        x: parent.width - 6
        y: root.view.height * root.view.visibleArea.yPosition
        width: 3
        height: root.view.height * root.view.visibleArea.heightRatio
        radius: 1.5
        color: Theme.tok.lineStrong
        opacity: root.more && (root.scrolling || root.view.moving) ? 1 : 0

        Behavior on opacity {
            NumberAnimation {
                duration: Theme.ms("quick")
            }
        }
    }
}
