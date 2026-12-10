import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Networking
import Quickshell.Services.Greetd
import Quickshell.Services.UPower
import Quickshell.Wayland
import qs.kit

// The login screen (board HLogin): the lock screen's clock and sheet, without anything
// private. Above the sheet the people (← →; Other… types a name, Tab on to the password) and
// the modes (ctrl+1…9); the sheet has the field (alt+p shows it), restart (mod+r) and shut
// down (mod+p). Holding shift at ↵ starts
// a safe session: poco's defaults, no overrides (board HCustomize). It runs in cage under
// greetd, with a pocod of its own (POCO_GREETER) for the people, modes, look and power.
PanelWindow {
    id: root

    // A layer surface has no window frame. As an xdg toplevel under cage, the login screen
    // got a minimize, maximize and close bar.
    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

    property var state: ({ users: [], sessions: [], last: {}, options: {}, host: "" })
    property int person: 0
    property int mode: 0
    property string password: ""
    property bool showPassword: false
    property bool wrong: false
    property string message: ""
    property int misses: 0
    property double restUntil: 0
    property double now: Date.now()
    property bool safe: false
    property bool typing: false
    property string typedName: ""
    property var keyboard: ({ layout: null, caps: false })

    readonly property bool resting: restUntil > now
    readonly property bool glass: Theme.skin === "glass"
    // greeter.toml's users = "type-name" lists nobody: you type a name.
    readonly property var people: (state.options.users === "type-name" ? [] : state.users).concat([{ user: "", name: "Other…", other: true }])
    readonly property var who: people[person] ?? null
    readonly property string userName: who?.other ? typedName : who?.user ?? ""
    readonly property var modes: state.sessions
    readonly property var current: modes[mode] ?? null
    readonly property bool busy: Greetd.state !== GreetdState.Inactive

    readonly property color glassBg: glass ? (Theme.dark ? Theme.rgba(30, 33, 43, .70) : Theme.rgba(255, 255, 255, .72)) : Theme.tok.surface
    readonly property color fieldStrong: Theme.dark ? Qt.rgba(1, 1, 1, glass ? .10 : .08) : Qt.rgba(1, 1, 1, glass ? .75 : .8)
    readonly property color veil: Theme.dark ? Theme.rgba(10, 12, 18, glass ? .28 : .30) : Theme.rgba(244, 245, 248, glass ? .10 : .15)
    readonly property color clockColor: Theme.dark ? "#FFFFFF" : Theme.tok.fg
    readonly property color clockSub: Theme.dark ? Qt.rgba(1, 1, 1, .85) : Theme.tok.fgMuted
    readonly property color chipBg: Theme.dark ? Qt.rgba(1, 1, 1, glass ? .12 : .08) : Qt.rgba(1, 1, 1, .5)

    function load() {
        Pocod.call("greeter.state", {}, r => {
            root.state = r;
            root.person = 0;
            pickMode();
        });
    }
    // The mode this person used last, else the first.
    function pickMode() {
        const want = state.last?.session?.[who?.user ?? ""];
        const i = modes.findIndex(m => m.id === want);
        mode = i >= 0 ? i : 0;
    }
    function submit(shift) {
        if (busy || resting || !current || userName === "")
            return;
        safe = shift;
        message = "";
        // A shared mode logs in as its own account, which has no password.
        Greetd.createSession(current.account && current.account !== "self" ? current.account : userName);
    }
    function fail(why) {
        password = "";
        wrong = true;
        message = why || "";
        wrongTimer.restart();
        misses += 1;
        if (misses >= 5) {
            restUntil = Date.now() + 30000;
            misses = 0;
        }
        Greetd.cancelSession();
    }
    function key(event) {
        const alt = event.modifiers & Qt.AltModifier, meta = event.modifiers & Qt.MetaModifier, ctrl = event.modifiers & Qt.ControlModifier, shift = event.modifiers & Qt.ShiftModifier;
        // xkb gives Tab the text "\t" and Delete "\x7f": keys like these type nothing.
        const typed = event.text !== "" && !/[\x00-\x1f\x7f]/.test(event.text);
        if (event.key === Qt.Key_CapsLock) {
            keyboard = Object.assign({}, keyboard, { caps: !keyboard.caps });
            capsCheck.restart();
        } else if (event.key === Qt.Key_Escape) {
            password = "";
            typing = false;
        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            if (who?.other && !typing && typedName === "")
                typing = true;
            else if (typing)
                typing = false;
            else
                submit(shift);
        } else if (event.key === Qt.Key_Tab && typing) {
            typing = false;
        } else if (event.key === Qt.Key_Backtab && who?.other && !typing) {
            typing = true;
        } else if (event.key === Qt.Key_Left && password === "" && !typing) {
            person = Math.max(0, person - 1);
            pickMode();
        } else if (event.key === Qt.Key_Right && password === "" && !typing) {
            person = Math.min(people.length - 1, person + 1);
            pickMode();
        } else if (ctrl && event.key >= Qt.Key_1 && event.key <= Qt.Key_9) {
            mode = Math.min(modes.length - 1, event.key - Qt.Key_1);
        } else if (alt && event.key === Qt.Key_P) {
            showPassword = !showPassword;
        } else if (meta && event.key === Qt.Key_R) {
            Pocod.call("session.reboot", {});
        } else if (meta && event.key === Qt.Key_P) {
            Pocod.call("session.poweroff", {});
        } else if (event.key === Qt.Key_Backspace) {
            if (typing)
                typedName = typedName.slice(0, -1);
            else
                password = password.slice(0, -1);
        } else if (typed && !resting && !(event.modifiers & (Qt.ControlModifier | Qt.MetaModifier | Qt.AltModifier))) {
            if (typing)
                typedName += event.text;
            else
                password += event.text;
        } else {
            return;
        }
        event.accepted = true;
    }

    color: "black"

    Component.onCompleted: load()

    Connections {
        target: Pocod

        function onConnectedChanged() {
            if (Pocod.connected)
                root.load();
        }
    }

    Connections {
        target: Greetd

        function onAuthMessage(message, error, responseRequired, echoResponse) {
            if (responseRequired)
                Greetd.respond(root.current?.account && root.current.account !== "self" ? "" : root.password);
            else
                root.message = message;
        }
        function onAuthFailure(message) {
            root.fail(message);
        }
        function onReadyToLaunch() {
            Pocod.call("greeter.remember", { user: root.userName, session: root.current.id });
            Greetd.launch(root.current.exec.split(/\s+/), root.safe ? ["POCO_SAFE=1"] : [], true);
        }
        function onError(error) {
            root.fail(error);
        }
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
    Timer {
        interval: 500
        repeat: true
        running: true
        triggeredOnStart: true
        onTriggered: Pocod.call("keyboard.state", {}, reply => root.keyboard = reply)
    }
    Timer {
        id: capsCheck

        interval: 100
        onTriggered: Pocod.call("keyboard.state", {}, reply => root.keyboard = reply)
    }

    Item {
        anchors.fill: parent
        focus: true
        Keys.onPressed: event => root.key(event)

        Desk {
            anchors.fill: parent
            layer.enabled: true
            layer.effect: MultiEffect {
                blurEnabled: true
                blur: 0.25
                blurMax: 24
            }
        }
        Rectangle {
            anchors.fill: parent
            color: root.veil
        }

        // The ambient clock where the lock screen has it with the sheet up; below it only
        // what isn't private: the network and the keyboard layout.
        Column {
            x: 72
            y: 64
            scale: 0.66
            transformOrigin: Item.TopLeft
            spacing: 2

            Label {
                id: clockLabel

                text: Clock.time(Clock.now)
                font.pixelSize: Theme.fs(200)
                font.weight: Font.Normal
                font.letterSpacing: -8
                color: root.clockColor
            }
            Label {
                leftPadding: 9
                text: Qt.formatDate(Clock.now, "dddd, d MMMM")
                font.pixelSize: Theme.fs(30)
                font.weight: Font.Medium
                color: root.clockSub
            }
            Row {
                leftPadding: 9
                topPadding: 20
                spacing: 24

                Repeater {
                    model: [["wifi", Networking.devices.values.find(d => d.type === DeviceType.Wifi)?.networks.values.find(n => n.connected)?.name ?? ""], ["keyboard", (root.keyboard.layout ?? "").slice(0, 2).toUpperCase()]].filter(g => g[1] !== "")

                    Row {
                        required property var modelData

                        spacing: 10

                        Icon {
                            anchors.verticalCenter: parent.verticalCenter
                            icon: parent.modelData[0]
                            size: 22
                            color: root.clockSub
                        }
                        Label {
                            anchors.verticalCenter: parent.verticalCenter
                            text: parent.modelData[1]
                            font.pixelSize: Theme.fs(22)
                            font.weight: Font.DemiBold
                            color: root.clockSub
                        }
                    }
                }
            }
        }

        // Which computer: where the lock screen shows what's playing.
        Row {
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 28
            spacing: 10

            DevMark {
                anchors.verticalCenter: parent.verticalCenter
            }
            Mark {
                anchors.verticalCenter: parent.verticalCenter
                size: 24
            }
            Label {
                anchors.verticalCenter: parent.verticalCenter
                text: root.state.host
                font.pixelSize: Theme.fs(15)
                font.weight: Font.DemiBold
                color: root.clockColor
            }
        }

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

        // The modes, then the people, above the sheet. Each row hides with only one choice.
        Column {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: sheet.top
            anchors.bottomMargin: 18
            spacing: 14

            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                visible: root.modes.length > 1
                spacing: 10

                Repeater {
                    model: root.modes

                    Rectangle {
                        required property var modelData
                        required property int index
                        readonly property bool on: index === root.mode

                        width: modeRow.implicitWidth + 24
                        height: 46
                        radius: 23
                        color: on ? root.glassBg : root.chipBg
                        border.width: 1
                        border.color: on ? Qt.alpha(Theme.tok.accent, root.glass ? .75 : .55) : Theme.tok.line
                        scale: on ? 1.06 : 1

                        Hit {
                            anchors.fill: parent
                            onClicked: root.mode = parent.index
                        }
                        Row {
                            id: modeRow

                            anchors.centerIn: parent
                            spacing: 10

                            Icon {
                                anchors.verticalCenter: parent.verticalCenter
                                icon: /kodi|media|tv/i.test(parent.parent.modelData.name + parent.parent.modelData.id) ? "tv" : /game|steam/i.test(parent.parent.modelData.name + parent.parent.modelData.id) ? "gamepad" : "grid"
                                size: 17
                                color: Theme.tok.fg
                            }
                            Label {
                                anchors.verticalCenter: parent.verticalCenter
                                text: parent.parent.modelData.name
                                font.pixelSize: Theme.fs(13)
                                font.weight: parent.parent.on ? Font.Bold : Font.DemiBold
                            }
                            Key {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: parent.parent.index < 9
                                keys: "ctrl+" + (parent.parent.index + 1)
                            }
                        }
                    }
                }
            }
            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                visible: root.people.length > 2
                spacing: 10

                Repeater {
                    model: root.people

                    Rectangle {
                        required property var modelData
                        required property int index
                        readonly property bool on: index === root.person

                        width: personRow.implicitWidth + 22
                        height: 40
                        radius: 20
                        color: on ? root.glassBg : root.chipBg
                        border.width: 1
                        border.color: on ? Qt.alpha(Theme.tok.accent, root.glass ? .7 : .5) : Theme.tok.line

                        Hit {
                            anchors.fill: parent
                            onClicked: {
                                root.person = parent.index;
                                root.pickMode();
                            }
                        }
                        Row {
                            id: personRow

                            anchors.centerIn: parent
                            spacing: 8

                            Rectangle {
                                width: 26
                                height: 26
                                radius: 13
                                color: parent.parent.on ? Qt.alpha(Theme.tok.accent, root.glass ? .8 : .5) : Theme.tok.bgField

                                Label {
                                    anchors.centerIn: parent
                                    text: parent.parent.parent.modelData.other ? "+" : parent.parent.parent.modelData.name.charAt(0).toUpperCase()
                                    font.pixelSize: Theme.fs(12)
                                    font.weight: Font.Bold
                                    color: parent.parent.parent.on ? "#FFFFFF" : Theme.tok.fg
                                }
                            }
                            Label {
                                anchors.verticalCenter: parent.verticalCenter
                                text: parent.parent.modelData.name
                                font.pixelSize: Theme.fs(13)
                                font.weight: parent.parent.on ? Font.Bold : Font.Medium
                            }
                        }
                    }
                }
            }
        }

        // The sheet: who, the field, the session, layout and accessibility, restart and shut down.
        Rectangle {
            id: sheet

            anchors.horizontalCenter: parent.horizontalCenter
            y: parent.height - height - 14
            width: 580
            height: sheetColumn.implicitHeight + 40
            radius: 30
            color: root.glassBg
            border.width: 1
            border.color: root.wrong ? Qt.alpha(Theme.tok.urgent, .5) : Theme.tok.line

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
                            text: root.who?.other ? "+" : (root.who?.name ?? "?").charAt(0).toUpperCase()
                            font.pixelSize: Theme.fs(19)
                            font.weight: Font.Bold
                            color: "#FFFFFF"
                        }
                    }
                    Column {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - 62 - power.width - 14

                        Label {
                            text: root.who?.other ? (root.typedName || (root.typing ? "Type a name" : "Other…")) : root.who?.name ?? ""
                            font.pixelSize: Theme.fs(16)
                            font.weight: Font.Bold
                            color: root.typing && root.typedName === "" ? Theme.tok.fgFaint : Theme.tok.fg
                        }
                        Label {
                            width: parent.width
                            visible: text !== ""
                            text: root.resting ? "Try again in 0:" + String(Math.ceil((root.restUntil - root.now) / 1000)).padStart(2, "0") : root.wrong ? "Wrong password." + (root.keyboard.caps ? " Caps Lock is on." : "") : root.message !== "" ? root.message : root.current && root.current.account !== "self" ? root.current.name : ""
                            font.pixelSize: Theme.fs(12)
                            color: root.wrong ? Theme.tok.urgent : Theme.tok.fgFaint
                        }
                    }
                    Row {
                        id: power

                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 6
                        visible: root.state.options.power_buttons !== false

                        Repeater {
                            model: [["restart", "mod+r", "session.reboot"], ["power", "mod+p", "session.poweroff"]]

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

                Rectangle {
                    width: parent.width
                    height: 54
                    radius: 27
                    color: root.fieldStrong
                    opacity: root.resting ? 0.6 : 1
                    border.width: root.resting || root.busy ? 0 : root.wrong || root.glass ? 2 : 1.5
                    border.color: root.wrong ? Qt.alpha(Theme.tok.urgent, .8) : Qt.alpha(Theme.tok.accent, root.glass ? .8 : .6)

                    Busy {
                        anchors.fill: parent
                        radius: parent.radius
                        running: root.busy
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
                        text: root.resting ? "Locked for a moment" : root.current && root.current.account !== "self" ? "No password needed" : root.showPassword ? root.password : "•".repeat(root.password.length)
                        font.family: root.showPassword || root.resting ? Theme.tok.fontUi : Theme.tok.fontMono
                        font.pixelSize: Theme.fs(root.showPassword || root.resting ? 17 : 18)
                        font.letterSpacing: root.showPassword || root.resting ? 0 : 5
                        color: root.resting || (root.current && root.current.account !== "self") ? Theme.tok.fgFaint : Theme.tok.fg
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
                            opacity: root.busy ? 0.5 : 1

                            Icon {
                                anchors.centerIn: parent
                                icon: "chevron"
                                size: 18
                                color: Theme.tok.onAccent
                            }
                            Hit {
                                anchors.fill: parent
                                onClicked: root.submit(false)
                            }
                        }
                    }
                }

                // Where the lock shows Caps Lock: the session, the layout, accessibility.
                Row {
                    spacing: 8

                    Repeater {
                        model: [["grid", root.current?.name ?? "No session"], ["keyboard", (root.keyboard.layout ?? "Layout")], ["eye", "Accessibility", true]]

                        Rectangle {
                            required property var modelData

                            width: chipRow.implicitWidth + 18
                            height: 26
                            radius: 13
                            color: Theme.tok.bgField
                            opacity: modelData[2] ? .5 : 1

                            Hit {
                                anchors.fill: parent
                                enabled: parent.modelData[0] === "grid" && root.modes.length > 1
                                onClicked: root.mode = (root.mode + 1) % root.modes.length
                            }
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
