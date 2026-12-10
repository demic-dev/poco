import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Services.Pam
import Quickshell.Services.UPower
import Quickshell.Wayland
import qs.kit

// The lock screen (board HLockGlassAlt): at rest only a clock on the wallpaper; the first
// key slides a sheet up from the bottom edge and is typed into the field. ↵ unlocks, Esc
// clears then hides, a second Esc blanks the display. Also the idle timers: lock after
// idle.lock seconds unless Espresso is on with espresso.lock off; after idle.suspend, suspend
// unless Espresso is on, or turn the displays off while something plays. The screen dims
// after idle.dim seconds, locked or not, and comes back on the first input.
Scope {
    id: root

    property bool sheet: false
    property string password: ""
    property bool showPassword: false
    property bool wrong: false
    property int misses: 0
    property double restUntil: 0
    property double now: Date.now()
    property var keyboard: ({ layout: null, caps: false })

    readonly property bool resting: restUntil > now
    readonly property bool glass: Theme.skin === "glass"
    readonly property string user: Quickshell.env("USER") ?? ""
    readonly property string userName: user.charAt(0).toUpperCase() + user.slice(1)

    // The board's lock colours: a lighter sheet over a darker veil.
    readonly property color glassBg: glass ? (Theme.dark ? Theme.rgba(30, 33, 43, .70) : Theme.rgba(255, 255, 255, .72)) : Theme.tok.surface
    readonly property color fieldStrong: Theme.dark ? Qt.rgba(1, 1, 1, glass ? .10 : .08) : Qt.rgba(1, 1, 1, glass ? .75 : .8)
    readonly property color veil: Theme.dark ? Theme.rgba(10, 12, 18, glass ? .28 : .30) : Theme.rgba(244, 245, 248, glass ? .10 : .15)
    readonly property color clockColor: Theme.dark ? "#FFFFFF" : Theme.tok.fg
    readonly property string notifications: Pocod.config.lock?.notifications ?? "count"
    readonly property color clockSub: Theme.dark ? Qt.rgba(1, 1, 1, .85) : Theme.tok.fgMuted
    readonly property color chipBg: Theme.dark ? Qt.rgba(1, 1, 1, glass ? .12 : .08) : Qt.rgba(1, 1, 1, .5)

    function lock() {
        if (!sessionLock.locked)
            sessionLock.locked = true;
    }

    function submit() {
        if (pam.active || resting || password === "")
            return;
        pam.start();
    }

    function unlock() {
        password = "";
        sheet = false;
        misses = 0;
        sessionLock.locked = false;
        Pocod.call("session.locked", { locked: false });
    }

    // Wrong: the ring turns urgent for 2 s and the field clears; after 5 misses it rests 30 s.
    function fail() {
        password = "";
        wrong = true;
        wrongTimer.restart();
        misses += 1;
        if (misses >= 5) {
            restUntil = Date.now() + 30000;
            misses = 0;
        }
    }

    function key(event) {
        const alt = event.modifiers & Qt.AltModifier, meta = event.modifiers & Qt.MetaModifier;
        // xkb gives Tab the text "\t" and Delete "\x7f": keys like these type nothing.
        const typed = event.text !== "" && !/[\x00-\x1f\x7f]/.test(event.text);
        const wasUp = sheet;
        sheet = true;
        idleSheet.restart();
        if (event.key === Qt.Key_CapsLock) {
            // Shown at once; the LED is read again once it has changed.
            keyboard = Object.assign({}, keyboard, { caps: !keyboard.caps });
            capsCheck.restart();
        } else if (event.key === Qt.Key_Escape) {
            if (password !== "")
                password = "";
            else if (wasUp)
                sheet = false;
            else
                Pocod.call("display.off", {});
        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            submit();
        } else if (alt && event.key === Qt.Key_P) {
            showPassword = !showPassword;
        } else if (meta && event.key === Qt.Key_S) {
            Pocod.call("session.suspend", {});
        } else if (meta && event.key === Qt.Key_P) {
            Pocod.call("session.poweroff", {});
        } else if (event.key === Qt.Key_Backspace) {
            password = password.slice(0, -1);
        } else if (typed && !resting && !(event.modifiers & (Qt.ControlModifier | Qt.MetaModifier | Qt.AltModifier))) {
            password += event.text;
        } else {
            return;
        }
        event.accepted = true;
    }

    PamContext {
        id: pam

        onResponseRequiredChanged: if (responseRequired)
            respond(root.password)
        onCompleted: result => result === PamResult.Success ? root.unlock() : root.fail()
    }

    Connections {
        target: Pocod

        function onEvent(msg) {
            if (msg.event === "ui" && msg.surface === "lock")
                root.lock();
        }
    }

    IdleMonitor {
        enabled: (Pocod.config.idle?.lock ?? 300) > 0 && !sessionLock.locked && (Pocod.controls.espresso.mode === 0 || (Pocod.config.espresso?.lock ?? true))
        timeout: Pocod.config.idle?.lock ?? 300
        respectInhibitors: true
        onIsIdleChanged: if (isIdle)
            root.lock()
    }

    IdleMonitor {
        enabled: (Pocod.config.idle?.dim ?? 120) > 0 && Pocod.controls.espresso.mode === 0
        timeout: Pocod.config.idle?.dim ?? 120
        respectInhibitors: true
        onIsIdleChanged: Pocod.call("brightness.dim", { on: isIdle })
    }

    // Espresso keeps the laptop awake: it never suspends. Neither does it while something
    // plays; the displays go off at the same mark instead. This monitor isn't tied to
    // `playing`, so a player that flips to Paused between tracks doesn't restart its count.
    IdleMonitor {
        enabled: (Pocod.config.idle?.suspend ?? 600) > 0 && Pocod.controls.espresso.mode === 0
        timeout: Pocod.config.idle?.suspend ?? 600
        respectInhibitors: true
        onIsIdleChanged: if (isIdle && Media.playing)
            Pocod.call("display.off", {})
    }

    // Re-armed with the full timeout each time playback stops: smithay starts a
    // notification's timer when it is created.
    IdleMonitor {
        enabled: (Pocod.config.idle?.suspend ?? 600) > 0 && Pocod.controls.espresso.mode === 0 && !Media.playing
        timeout: Pocod.config.idle?.suspend ?? 600
        respectInhibitors: true
        onIsIdleChanged: if (isIdle)
            Pocod.call("session.suspend", {})
    }

    // The sheet drops back after 10 s without a key; the password shown hides after 5.
    Timer {
        id: idleSheet

        interval: 10000
        onTriggered: root.sheet = false
    }
    Timer {
        interval: 5000
        running: root.showPassword
        onTriggered: root.showPassword = false
    }
    // Caps Lock changes after its own key event, so read it a little later, and keep reading.
    Timer {
        interval: 500
        repeat: true
        running: sessionLock.locked && root.sheet
        triggeredOnStart: true
        onTriggered: Pocod.call("keyboard.state", {}, reply => root.keyboard = reply)
    }
    Timer {
        id: capsCheck

        interval: 100
        onTriggered: Pocod.call("keyboard.state", {}, reply => root.keyboard = reply)
    }
    Timer {
        id: wrongTimer

        interval: 2000
        onTriggered: root.wrong = false
    }
    Timer {
        interval: 1000
        repeat: true
        running: root.resting
        onTriggered: root.now = Date.now()
    }

    WlSessionLock {
        id: sessionLock

        onSecureChanged: if (secure)
            Pocod.call("session.locked", { locked: true })

        WlSessionLockSurface {
            id: surface

            color: "black"

            Item {
                anchors.fill: parent
                focus: true
                Keys.onPressed: event => root.key(event)

                Desk {
                    id: desk

                    anchors.fill: parent
                    layer.enabled: true
                    layer.effect: MultiEffect {
                        blurEnabled: true
                        blur: root.sheet || (Pocod.config.lock?.blur ?? false) ? 0.25 : 0
                        blurMax: 24
                    }
                }
                Rectangle {
                    anchors.fill: parent
                    color: root.veil
                }

                MouseArea {
                    anchors.fill: parent
                    hoverEnabled: true
                    onPositionChanged: {
                        root.sheet = true;
                        idleSheet.restart();
                    }
                }

                // At rest the clock is large and centred; with the sheet up it moves to the
                // corner and dims to 55%.
                Column {
                    id: clockColumn

                    x: root.sheet ? 72 : (parent.width - width * scale) / 2
                    y: root.sheet ? 64 : parent.height * 0.26
                    scale: root.sheet ? 0.66 : 1
                    transformOrigin: Item.TopLeft
                    opacity: root.sheet ? 0.55 : 1
                    spacing: 2

                    Behavior on x {
                        NumberAnimation {
                            duration: Theme.motion === "full" ? Theme.ms("slow") : 0
                            easing.type: Easing.BezierSpline
                            easing.bezierCurve: Theme.tok.curveStandard
                        }
                    }
                    Behavior on y {
                        NumberAnimation {
                            duration: Theme.motion === "full" ? Theme.ms("slow") : 0
                            easing.type: Easing.BezierSpline
                            easing.bezierCurve: Theme.tok.curveStandard
                        }
                    }
                    Behavior on scale {
                        NumberAnimation {
                            duration: Theme.motion === "full" ? Theme.ms("slow") : 0
                            easing.type: Easing.BezierSpline
                            easing.bezierCurve: Theme.tok.curveStandard
                        }
                    }
                    Behavior on opacity {
                        NumberAnimation {
                            duration: Theme.ms("slow")
                        }
                    }

                    Label {
                        id: clockLabel

                        text: Clock.time(Clock.now)
                        font.pixelSize: Theme.fs(200)
                        font.weight: Font.Light
                        font.letterSpacing: -8
                        color: root.clockColor
                    }
                    // Centred under the clock at rest, as on the board; left with the sheet up.
                    Label {
                        width: clockLabel.implicitWidth
                        leftPadding: root.sheet ? 9 : 0
                        horizontalAlignment: root.sheet ? Text.AlignLeft : Text.AlignHCenter
                        text: Qt.formatDate(Clock.now, "dddd, d MMMM")
                        font.pixelSize: Theme.fs(30)
                        font.weight: Font.Medium
                        color: root.clockSub
                    }
                    // `lock.notifications`: nothing, the count, or the count with the app and summary
                    // of the three newest unread.
                    Row {
                        visible: root.sheet && Pocod.unread > 0 && root.notifications !== "hide"
                        leftPadding: 6
                        topPadding: 24

                        Rectangle {
                            width: glanceRow.implicitWidth + 30
                            height: 45
                            radius: 22.5
                            color: root.chipBg

                            Row {
                                id: glanceRow

                                x: 12
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 10

                                Icon {
                                    anchors.verticalCenter: parent.verticalCenter
                                    icon: "bell"
                                    size: 22
                                    color: root.clockSub
                                }
                                Label {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: Pocod.unread + (Pocod.unread === 1 ? " notification" : " notifications")
                                    font.pixelSize: Theme.fs(19)
                                    font.weight: Font.DemiBold
                                    color: root.clockSub
                                }
                            }
                        }
                    }
                    Column {
                        visible: root.sheet && Pocod.unread > 0 && root.notifications === "full"
                        leftPadding: 6
                        topPadding: 6
                        spacing: 10

                        Repeater {
                            model: Pocod.notifications.filter(n => n.unread).sort((a, b) => b.time - a.time).slice(0, 3)

                            Column {
                                required property var modelData

                                width: 420
                                spacing: 2

                                Label {
                                    width: parent.width
                                    text: parent.modelData.app
                                    font.pixelSize: Theme.fs(13)
                                    font.weight: Font.DemiBold
                                    color: root.clockSub
                                }
                                Label {
                                    width: parent.width
                                    text: parent.modelData.summary
                                    font.pixelSize: Theme.fs(15)
                                    color: root.clockSub
                                }
                            }
                        }
                    }
                }

                // At rest, a hint that a key opens the sheet.
                Rectangle {
                    visible: !root.sheet
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 48
                    width: 64
                    height: 64
                    radius: 32
                    color: root.chipBg

                    Icon {
                        anchors.centerIn: parent
                        icon: "lock"
                        size: 28
                        color: root.clockSub
                    }
                }

                // Play and pause work while locked; nothing else does.
                Rectangle {
                    visible: Media.showing && (Pocod.config.lock?.media ?? true)
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 24
                    width: mediaRow.implicitWidth + 12
                    height: 40
                    radius: 20
                    color: root.glassBg
                    border.width: 1
                    border.color: Theme.tok.line

                    Row {
                        id: mediaRow

                        x: 6
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 10

                        Rectangle {
                            width: 28
                            height: 28
                            radius: 14
                            color: Qt.alpha(Theme.tok.accent, root.glass ? .8 : .5)

                            Icon {
                                anchors.centerIn: parent
                                icon: "music"
                                size: 14
                                color: "#FFFFFF"
                            }
                        }
                        Label {
                            anchors.verticalCenter: parent.verticalCenter
                            text: Media.active?.trackTitle ?? ""
                            font.pixelSize: Theme.fs(13)
                            font.weight: Font.DemiBold
                        }
                        Rectangle {
                            width: 28
                            height: 28
                            radius: 14
                            color: Theme.tok.bgField

                            Icon {
                                anchors.centerIn: parent
                                icon: Media.active?.isPlaying ? "pause" : "play"
                                size: 12
                                color: Theme.tok.fg
                            }
                            Hit {
                                anchors.fill: parent
                                onClicked: Media.act("toggle")
                            }
                        }
                    }
                }

                // Wi-Fi and battery, drawn with their level.
                Row {
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    anchors.margins: 24
                    spacing: 14

                    Icon {
                        anchors.verticalCenter: parent.verticalCenter
                        icon: "wifi"
                        size: 20
                        color: root.clockSub
                    }
                    Battery {
                        anchors.verticalCenter: parent.verticalCenter
                        visible: UPower.displayDevice.isLaptopBattery
                        size: 23
                        color: root.clockSub
                    }
                    Label {
                        anchors.verticalCenter: parent.verticalCenter
                        visible: UPower.displayDevice.isLaptopBattery
                        text: Math.round(UPower.displayDevice.percentage * 100) + "%"
                        font.pixelSize: Theme.fs(14)
                        font.weight: Font.DemiBold
                        color: root.clockSub
                    }
                }

                // The sheet: who, the field, the keyboard layout and Caps Lock, suspend and power.
                Rectangle {
                    id: sheet

                    anchors.horizontalCenter: parent.horizontalCenter
                    y: root.sheet ? parent.height - height - 14 : parent.height + 20
                    width: 580
                    height: sheetColumn.implicitHeight + 40
                    radius: 30
                    color: root.glassBg
                    border.width: 1
                    border.color: root.wrong ? Qt.alpha(Theme.tok.urgent, .5) : Theme.tok.line

                    Behavior on y {
                        NumberAnimation {
                            duration: Theme.motion === "full" ? Theme.ms("slow") : 0
                            easing.type: Easing.BezierSpline
                            easing.bezierCurve: root.sheet ? Theme.tok.curveEnter : Theme.tok.curveExit
                        }
                    }

                    Column {
                        id: sheetColumn

                        x: 20
                        y: 20
                        width: parent.width - 40
                        spacing: 14

                        Row {
                            width: parent.width
                            spacing: 14

                            Rectangle {
                                width: 48
                                height: 48
                                radius: 24
                                color: Qt.alpha(Theme.tok.accent, root.glass ? .8 : .5)

                                Label {
                                    anchors.centerIn: parent
                                    text: root.userName.charAt(0)
                                    font.pixelSize: Theme.fs(19)
                                    font.weight: Font.Bold
                                    color: "#FFFFFF"
                                }
                            }
                            Column {
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width - 62 - power.width - 14

                                Label {
                                    text: root.userName
                                    font.pixelSize: Theme.fs(16)
                                    font.weight: Font.Bold
                                }
                                Label {
                                    width: parent.width
                                    visible: text !== ""
                                    text: root.resting ? "Try again in 0:" + String(Math.ceil((root.restUntil - root.now) / 1000)).padStart(2, "0") : root.wrong ? "Wrong password." + (root.keyboard.caps ? " Caps Lock is on." : "") : ""
                                    font.pixelSize: Theme.fs(12)
                                    color: root.wrong ? Theme.tok.urgent : Theme.tok.fgFaint
                                }
                            }
                            // Suspend and power off without unlocking, each with its key.
                            Row {
                                id: power

                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 6

                                Repeater {
                                    model: [["moon", "mod+s", "session.suspend"], ["power", "mod+p", "session.poweroff"]]

                                    Rectangle {
                                        required property var modelData

                                        width: powerRow.implicitWidth + 18
                                        height: 34
                                        radius: 17
                                        color: Theme.tok.bgField

                                        Row {
                                            id: powerRow

                                            x: 10
                                            anchors.verticalCenter: parent.verticalCenter
                                            spacing: 7

                                            Icon {
                                                anchors.verticalCenter: parent.verticalCenter
                                                icon: modelData[0]
                                                size: 15
                                                color: Theme.tok.fgMuted
                                            }
                                            Key {
                                                anchors.verticalCenter: parent.verticalCenter
                                                keys: modelData[1]
                                            }
                                        }
                                        Hit {
                                            anchors.fill: parent
                                            onClicked: Pocod.call(modelData[2], {})
                                        }
                                    }
                                }
                            }
                        }

                        // The field: a big pill with a focus ring. The eye shows the password.
                        Rectangle {
                            width: parent.width
                            height: 54
                            radius: 27
                            color: root.fieldStrong
                            opacity: root.resting ? 0.6 : 1
                            border.width: root.resting || pam.active ? 0 : root.wrong || root.glass ? 2 : 1.5
                            border.color: root.wrong ? Qt.alpha(Theme.tok.urgent, .8) : Qt.alpha(Theme.tok.accent, root.glass ? .8 : .6)

                            Busy {
                                anchors.fill: parent
                                radius: parent.radius
                                running: pam.active
                            }
                            Icon {
                                x: 18
                                anchors.verticalCenter: parent.verticalCenter
                                icon: root.resting ? "timer" : root.wrong && root.keyboard.caps ? "capslock" : "key"
                                size: 18
                                color: root.wrong ? Theme.tok.urgent : Theme.tok.fgFaint
                            }
                            Label {
                                x: 48
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width - 48 - 150
                                text: root.resting ? "Locked for a moment" : root.showPassword ? root.password : "•".repeat(root.password.length)
                                font.family: root.showPassword || root.resting ? Theme.tok.fontUi : Theme.tok.fontMono
                                font.pixelSize: Theme.fs(root.showPassword || root.resting ? 17 : 18)
                                font.letterSpacing: root.showPassword || root.resting ? 0 : 5
                                color: root.resting ? Theme.tok.fgFaint : Theme.tok.fg
                            }
                            Row {
                                anchors.right: parent.right
                                anchors.rightMargin: 7
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 8

                                Rectangle {
                                    width: eyeRow.implicitWidth + 16
                                    height: 40
                                    radius: 20
                                    color: root.showPassword ? Qt.alpha(Theme.tok.accent, Theme.dark ? .28 : .18) : Theme.tok.bgField

                                    Row {
                                        id: eyeRow

                                        x: 10
                                        anchors.verticalCenter: parent.verticalCenter
                                        spacing: 7

                                        Icon {
                                            anchors.verticalCenter: parent.verticalCenter
                                            icon: root.showPassword ? "eyeoff" : "eye"
                                            size: 17
                                            color: root.showPassword ? Theme.tok.accent : Theme.tok.fgMuted
                                        }
                                        Key {
                                            anchors.verticalCenter: parent.verticalCenter
                                            keys: "alt+p"
                                        }
                                    }
                                    Hit {
                                        anchors.fill: parent
                                        onClicked: root.showPassword = !root.showPassword
                                    }
                                }
                                Rectangle {
                                    width: 40
                                    height: 40
                                    radius: 20
                                    color: Theme.tok.accent
                                    opacity: pam.active ? 0.5 : 1

                                    Icon {
                                        anchors.centerIn: parent
                                        icon: "chevron"
                                        size: 18
                                        color: Theme.tok.onAccent
                                    }
                                    Hit {
                                        anchors.fill: parent
                                        onClicked: root.submit()
                                    }
                                }
                            }
                        }

                        // Keyboard layout and Caps Lock, always visible.
                        Row {
                            spacing: 8

                            Repeater {
                                model: [["keyboard", root.keyboard.layout ?? "Layout"], ["capslock", root.keyboard.caps ? "CAPS ON" : "caps off"]]

                                Rectangle {
                                    required property var modelData

                                    width: chipRow.implicitWidth + 18
                                    height: 26
                                    radius: 13
                                    color: Theme.tok.bgField

                                    Row {
                                        id: chipRow

                                        x: 8
                                        anchors.verticalCenter: parent.verticalCenter
                                        spacing: 6

                                        Icon {
                                            anchors.verticalCenter: parent.verticalCenter
                                            icon: modelData[0]
                                            size: 13
                                            color: Theme.tok.fgMuted
                                        }
                                        Label {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: modelData[1]
                                            font.pixelSize: Theme.fs(12)
                                            font.weight: Font.DemiBold
                                            color: Theme.tok.fgMuted
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
