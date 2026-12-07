import QtQuick
import qs

// Something waiting on an answer: its opacity breathes, 1 to 0.4 and back, while `waiting`
// (not with motion off). Stopping lets the breath finish, so it always ends opaque.
SequentialAnimation {
    property bool waiting: false

    running: waiting && Theme.motion !== "off"
    loops: Animation.Infinite
    alwaysRunToEnd: true

    NumberAnimation {
        to: 0.4
        duration: 600
    }
    NumberAnimation {
        to: 1
        duration: 600
    }
}
