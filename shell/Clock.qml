pragma Singleton

import QtQuick
import Quickshell

// The time every surface shows, to the minute. SystemClock waits on a timer that stands still
// while the laptop sleeps, so after a resume it showed the old time for up to a minute: pocod's
// `resumed` event restarts it.
Singleton {
    readonly property date now: clock.date
    readonly property int hours: clock.hours
    readonly property int minutes: clock.minutes

    SystemClock {
        id: clock

        precision: SystemClock.Minutes
    }

    Connections {
        target: Pocod

        function onEvent(msg) {
            if (msg.event !== "resumed")
                return;
            clock.enabled = false;
            clock.enabled = true;
        }
    }
}
