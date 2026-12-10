import QtQuick
import Quickshell
import Quickshell.Services.Polkit
import Quickshell.Wayland
import qs.kit

// Administrator access (board HAuth): poco is the polkit agent. The dialog dims the whole
// screen and draws over the strip, which only the shell can do, so an app can't fake it.
// ↵ allows, Esc or Cancel says no. ponytail: password only; fingerprint and choosing among
// several admin accounts come with fprintd.
//
// The agent lives in the shell, not pocod as HBackend puts it: Quickshell's PolkitAgent
// uses polkit's own agent library, so restarting the shell cancels an open request and
// the app asks again.
PanelWindow {
    id: root

    readonly property var flow: agent.flow
    readonly property bool open: agent.isActive && flow !== null
    property bool details: false
    property bool wrong: false
    // Between ↵ and polkit's answer.
    property bool checking: false
    property bool caps: false
    readonly property bool glass: Theme.skin === "glass"

    function submit() {
        if (flow && flow.isResponseRequired && input.text !== "" && !checking) {
            checking = true;
            flow.submit(input.text);
            input.text = "";
        }
    }

    function cancel() {
        if (flow)
            flow.cancelAuthenticationRequest();
    }

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    visible: open
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "poco-auth"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
    BackgroundEffect.blurRegion: Region {
        item: dim
    }

    onOpenChanged: {
        details = false;
        wrong = false;
        checking = false;
        if (open)
            input.forceActiveFocus();
    }

    PolkitAgent {
        id: agent
    }

    Timer {
        id: capsCheck

        interval: 100
        onTriggered: Pocod.call("keyboard.state", {}, reply => root.caps = reply.caps ?? false)
    }

    // Caps Lock, for the icon in the field.
    Timer {
        interval: 500
        repeat: true
        running: root.open
        triggeredOnStart: true
        onTriggered: Pocod.call("keyboard.state", {}, reply => root.caps = reply.caps ?? false)
    }

    Connections {
        target: root.flow

        function onAuthenticationFailed() {
            root.wrong = true;
            root.checking = false;
        }
        function onIsResponseRequiredChanged() {
            if (root.flow.isResponseRequired)
                root.checking = false;
        }
    }

    // The whole screen, the strip included.
    Rectangle {
        id: dim

        anchors.fill: parent
        color: Theme.dark ? Theme.rgba(8, 9, 12, .58) : Theme.rgba(232, 233, 236, .55)

        MouseArea {
            anchors.fill: parent
            onClicked: root.cancel()
        }
    }

    Surface {
        x: (parent.width - width) / 2
        y: 120
        width: 420
        height: column.implicitHeight
        radius: root.glass ? 20 : 24
        Keys.onEscapePressed: root.cancel()

        MouseArea {
            anchors.fill: parent
        }

        Column {
            id: column

            width: parent.width

            Rectangle {
                width: parent.width
                height: 46
                radius: parent.parent.radius
                color: Theme.dark ? Qt.rgba(1, 1, 1, .03) : Theme.rgba(20, 22, 28, .03)

                Row {
                    x: 16
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 10

                    Icon {
                        anchors.verticalCenter: parent.verticalCenter
                        icon: "lock"
                        size: 15
                        color: Theme.tok.fgMuted
                    }
                    Label {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Administrator access"
                        font.pixelSize: Theme.fs(13)
                        font.weight: root.glass ? Font.Bold : Font.DemiBold
                    }
                }
                Rectangle {
                    anchors.bottom: parent.bottom
                    width: parent.width
                    height: 1
                    color: Theme.tok.line
                }
            }

            Column {
                padding: 20
                width: parent.width
                spacing: 18

                // Says what the app wants, in its own words.
                Row {
                    width: parent.width - 40
                    spacing: 14

                    Rectangle {
                        width: 46
                        height: 46
                        radius: 13
                        color: root.glass ? (Theme.dark ? Qt.rgba(1, 1, 1, .12) : Theme.rgba(20, 24, 40, .08)) : (Theme.dark ? Qt.rgba(1, 1, 1, .08) : Theme.rgba(20, 22, 28, .06))

                        AppIcon {
                            anchors.centerIn: parent
                            source: root.flow?.iconName ?? ""
                            fallback: "lock"
                            size: 22
                            color: Theme.tok.fg
                        }
                    }
                    Column {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - 60
                        spacing: 2

                        // pkexec quotes the program GNU-style, `like this': show it in the
                        // monospace font instead, as the board shows a command.
                        Label {
                            width: parent.width
                            textFormat: Text.StyledText
                            text: (root.flow?.message ?? "").replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/`([^']*)'/g, "<font face=\"" + Theme.tok.fontMono + "\">$1</font>")
                            wrapMode: Text.Wrap
                            elide: Text.ElideNone
                            font.pixelSize: Theme.fs(15)
                            lineHeight: 21
                            lineHeightMode: Text.FixedHeight
                        }
                        Label {
                            width: parent.width
                            visible: text !== ""
                            text: root.flow?.supplementaryMessage ?? ""
                            font.pixelSize: Theme.fs(12)
                            color: root.flow?.supplementaryIsError ? Theme.tok.urgent : Theme.tok.fgFaint
                        }
                    }
                }

                Column {
                    width: parent.width - 40
                    spacing: 8

                    Rectangle {
                        width: parent.width
                        height: 48
                        radius: 24
                        color: Theme.tok.bgField
                        border.width: !root.checking && (root.wrong || input.activeFocus) ? 1.5 : 0
                        border.color: root.wrong ? Qt.alpha(Theme.tok.urgent, .7) : Qt.alpha(Theme.tok.accent, .6)

                        Icon {
                            x: 14
                            anchors.verticalCenter: parent.verticalCenter
                            icon: "key"
                            size: 16
                            color: root.wrong ? Theme.tok.urgent : Theme.tok.fgFaint
                        }
                        Busy {
                            anchors.fill: parent
                            radius: parent.radius
                            running: root.checking
                        }
                        TextInput {
                            id: input

                            x: 40
                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.width - 40 - 48 - (root.caps ? 26 : 0)
                            echoMode: root.flow?.responseVisible ? TextInput.Normal : TextInput.Password
                            font.family: Theme.tok.fontUi
                            font.pixelSize: Theme.fs(text === "" ? 14 : 18)
                            color: Theme.tok.fg
                            focus: true
                            activeFocusOnTab: true
                            onTextChanged: root.wrong = false
                            Keys.onPressed: event => {
                                if (event.key === Qt.Key_CapsLock) {
                                    // Shown at once; the LED is read again once it has changed.
                                    root.caps = !root.caps;
                                    capsCheck.restart();
                                } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                                    root.submit();
                                    event.accepted = true;
                                } else if (event.key === Qt.Key_Escape) {
                                    root.cancel();
                                    event.accepted = true;
                                }
                            }
                            Ibeam {}
                        }
                        Label {
                            x: 40
                            anchors.verticalCenter: parent.verticalCenter
                            visible: input.text === ""
                            text: (root.flow?.inputPrompt ?? "").replace(/:\s*$/, "") || "Password"
                            font.pixelSize: Theme.fs(14)
                            color: Theme.tok.fgFaint
                        }
                        Icon {
                            anchors.right: go.left
                            anchors.rightMargin: 8
                            anchors.verticalCenter: parent.verticalCenter
                            visible: root.caps
                            icon: "capslock"
                            size: 16
                            color: Theme.tok.fgMuted
                        }
                        Rectangle {
                            id: go

                            anchors.right: parent.right
                            anchors.rightMargin: 5
                            anchors.verticalCenter: parent.verticalCenter
                            width: 38
                            height: 38
                            radius: 19
                            opacity: root.checking ? 0.5 : 1
                            // Calm keeps colour off it: the text colour, not the accent.
                            color: input.text === "" ? Theme.tok.bgField : root.glass ? Theme.tok.accent : Theme.tok.fg
                            activeFocusOnTab: true
                            Keys.onPressed: e => {
                                if (e.key === Qt.Key_Space || e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
                                    root.submit();
                                    e.accepted = true;
                                }
                            }

                            Icon {
                                anchors.centerIn: parent
                                icon: "chevron"
                                size: 15
                                color: input.text === "" ? Theme.tok.fgFaint : root.glass ? Theme.tok.onAccent : (Theme.dark ? "#16171A" : "#F2F2F3")
                            }
                            Hit {
                                anchors.fill: parent
                                onClicked: root.submit()
                            }
                            FocusRing {}
                        }
                    }
                    Label {
                        visible: root.wrong
                        leftPadding: 14
                        text: "Wrong password"
                        font.pixelSize: Theme.fs(12)
                        font.weight: Font.DemiBold
                        color: Theme.tok.urgent
                    }
                }

                Item {
                    width: parent.width - 40
                    height: 40

                    Row {
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 6

                        Icon {
                            anchors.verticalCenter: parent.verticalCenter
                            icon: "chevron"
                            size: 13
                            rotation: root.details ? 90 : 0
                            color: Theme.tok.fgMuted
                        }
                        Label {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Details"
                            font.pixelSize: Theme.fs(13)
                            font.weight: Font.DemiBold
                            color: Theme.tok.fgMuted
                        }
                    }
                    Hit {
                        width: 90
                        height: parent.height
                        radius: 10
                        activeFocusOnTab: true
                        Keys.onPressed: e => {
                            if (e.key === Qt.Key_Space || e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
                                root.details = !root.details;
                                e.accepted = true;
                            }
                        }
                        onClicked: root.details = !root.details

                        FocusRing {}
                    }

                    Rectangle {
                        anchors.right: parent.right
                        width: cancelLabel.implicitWidth + 32
                        height: 40
                        radius: 20
                        color: Theme.tok.bgField
                        activeFocusOnTab: true
                        Keys.onPressed: e => {
                            if (e.key === Qt.Key_Space || e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
                                root.cancel();
                                e.accepted = true;
                            }
                        }

                        Label {
                            id: cancelLabel

                            anchors.centerIn: parent
                            text: "Cancel"
                            font.pixelSize: Theme.fs(13)
                            font.weight: Font.DemiBold
                        }
                        Hit {
                            anchors.fill: parent
                            onClicked: root.cancel()
                        }
                        FocusRing {}
                    }
                }

                // Details always has the raw action ID.
                Rectangle {
                    visible: root.details
                    width: parent.width - 40
                    height: detailsText.implicitHeight + 24
                    radius: 12
                    color: Theme.tok.bgField

                    Label {
                        id: detailsText

                        x: 14
                        y: 12
                        width: parent.width - 28
                        textFormat: Text.StyledText
                        text: "<font color=\"" + Theme.tok.fgFaint + "\">action</font> " + (root.flow?.actionId ?? "")
                        font.family: Theme.tok.fontMono
                        font.pixelSize: Theme.fs(11)
                        color: Theme.tok.fgMuted
                    }
                }
            }
        }
    }
}
