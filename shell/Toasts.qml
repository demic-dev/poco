import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import qs.kit

// Toasts (board HNotify). Top right, and never take focus: mod+↵ runs the default action
// of the newest, mod+shift+↵ its second, mod+⌫ dismisses it. One toast shows in full;
// more stack compact, newest on top, three at most. Critical ones never time out.
// A notification with an "inline-reply" action (a message from the phone, through Tether)
// gets a reply field; clicking it gives the toast the keyboard, and it stays while you type.
// One with Tether's "copy-code" shows the one-time code big, with Copy.
Scope {
    id: root

    // Newest first. A toast leaving keeps its place until its exit animation ends.
    property var toasts: []
    property var leaving: []
    property double now: Date.now()
    // Pushed down while the strip is on screen, so the two never overlap.
    property int top: 0
    // While the panel is open its notifications column shows them already.
    property bool hidden: false
    // The toast whose reply field has the keyboard: it doesn't time out.
    property int replying: -1
    // A capture's toast is showing: the toast keys are its own then (Recording.qml).
    property bool yields: false

    readonly property int visibleCount: toasts.filter(t => !leaving.includes(t.id)).length
    readonly property bool stacked: visibleCount > 1

    // The board's compact row: 10 px padding, two 18 px lines and a 1 px border, then a 6 px gap.
    readonly property int compactHeight: 58
    readonly property int edge: 10

    function add(n) {
        toasts = [Object.assign({ shownAt: Date.now() }, n)].concat(toasts.filter(t => t.id !== n.id));
        leaving = leaving.filter(id => id !== n.id);
    }

    function leave(id) {
        const index = toasts.findIndex(t => t.id === id);
        if (index < 0 || leaving.includes(id))
            return;
        // Only the toasts on screen animate out.
        if (index < Theme.tok.toastMaxVisible)
            leaving = leaving.concat(id);
        else
            drop(id);
    }

    function drop(id) {
        toasts = toasts.filter(t => t.id !== id);
        leaving = leaving.filter(l => l !== id);
    }

    // The default action first, then the others in the app's order. The reply field and the
    // code's Copy draw their own.
    function actions(n) {
        const first = n.actions.filter(a => a[0] === "default");
        return first.concat(n.actions.filter(a => !["default", "inline-reply", "copy-code"].includes(a[0]))).map(a => ({
                    key: a[0],
                    label: a[0] === "default" && (a[1] === "" || a[1] === "default") ? "Open" : a[1]
                }));
    }

    function act(n, which) {
        if (which === "dismiss") {
            Pocod.call("notif.dismiss", { n: n.id });
        } else {
            const action = actions(n)[which === "second" ? 1 : 0];
            if (!action)
                return;
            Pocod.call("notif.action", { n: n.id, key: action.key });
        }
        // A resident notification stays open, so no "closed" event comes back.
        leave(n.id);
    }

    function when(n) {
        const s = now / 1000 - n.time;
        if (s < 60)
            return "now";
        if (s < 3600)
            return Math.floor(s / 60) + " min";
        return Clock.time(new Date(n.time * 1000));
    }

    Connections {
        target: Pocod

        function onEvent(msg) {
            if (msg.event === "notification" && msg.toast)
                root.add(msg.n);
            else if (msg.event === "closed")
                root.leave(msg.n);
            else if (msg.event === "ui" && msg.surface === "toast" && !root.yields) {
                const newest = root.toasts.find(t => !root.leaving.includes(t.id));
                if (newest)
                    root.act(newest, msg.do);
            }
        }
    }

    Timer {
        interval: 500
        repeat: true
        running: root.toasts.length > 0
        onTriggered: {
            root.now = Date.now();
            for (const t of root.toasts)
                if (t.urgency < 2 && t.id !== root.replying && root.now - t.shownAt > (Pocod.config.notifications?.toast ?? 6) * 1000)
                    root.leave(t.id);
        }
    }

    Variants {
        model: root.toasts.slice(0, Theme.tok.toastMaxVisible).map(t => t.id)

        PanelWindow {
            id: window

            required property int modelData
            readonly property var n: root.toasts.find(t => t.id === modelData) ?? { actions: [] }
            readonly property int index: root.toasts.findIndex(t => t.id === modelData)
            readonly property bool full: !root.stacked
            readonly property bool critical: n.urgency === 2
            readonly property bool last: index === Math.min(root.toasts.length, Theme.tok.toastMaxVisible) - 1
            readonly property int more: root.toasts.length - Theme.tok.toastMaxVisible
            readonly property bool replies: n.actions.some(a => a[0] === "inline-reply")
            // "482 913": six digits in two halves, as the board shows a code.
            readonly property string code: {
                const c = n.actions.some(a => a[0] === "copy-code") ? (Pocod.phone.code ?? "") : "";
                return /^\d{6}$/.test(c) ? c.slice(0, 3) + " " + c.slice(3) : c;
            }

            anchors {
                top: true
                right: true
            }
            margins.top: root.top + index * (root.compactHeight + 6)
            // Room on the left and below for the single toast's shadow.
            implicitWidth: root.edge + Theme.tok.toastWidth + 60
            implicitHeight: root.edge + content.height + 70
            color: "transparent"
            exclusionMode: ExclusionMode.Ignore
            visible: !root.hidden
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.namespace: "poco-toast"
            WlrLayershell.keyboardFocus: window.replies && window.full ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
            mask: Region {
                item: content
            }
            BackgroundEffect.blurRegion: Region {
                item: card
                radius: Theme.tok.rBox
            }

            Column {
                id: content

                readonly property bool out: root.leaving.includes(window.modelData)

                x: 60 + (out ? Theme.px(12) : 0)
                y: root.edge
                width: Theme.tok.toastWidth
                spacing: 6
                opacity: out ? 0 : 1

                Component.onCompleted: {
                    // Arrive: fade in, 12 px from the right.
                    enter.start();
                }

                ParallelAnimation {
                    id: enter

                    NumberAnimation {
                        target: content
                        property: "opacity"
                        from: 0
                        to: 1
                        duration: Theme.ms("base")
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: Theme.tok.curveEnter
                    }
                    NumberAnimation {
                        target: content
                        property: "x"
                        from: 60 + Theme.px(12)
                        to: 60
                        duration: Theme.ms("base")
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: Theme.tok.curveEnter
                    }
                }

                Behavior on opacity {
                    enabled: content.out
                    NumberAnimation {
                        duration: Theme.ms("quick")
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: Theme.tok.curveExit
                    }
                }
                Behavior on x {
                    enabled: content.out
                    NumberAnimation {
                        duration: Theme.ms("quick")
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: Theme.tok.curveExit
                    }
                }

                Timer {
                    running: content.out
                    interval: Theme.ms("quick")
                    onTriggered: root.drop(window.modelData)
                }

                Item {
                    width: parent.width
                    height: card.height

                    RectangularShadow {
                        anchors.fill: card
                        visible: window.full
                        radius: card.radius
                        offset.y: Theme.tok.shadow.y
                        blur: Theme.tok.shadow.blur
                        color: Theme.tok.shadow.color
                    }

                    Rectangle {
                        id: card

                        width: parent.width
                        height: (window.full ? fullBody.implicitHeight + 28 : root.compactHeight - 2) + 2
                        radius: Theme.tok.rBox
                        color: Theme.tok.surface
                        border.width: 1
                        border.color: window.critical ? Theme.tok.urgBorder : Theme.tok.line

                        // A right click opens its menu beside the pointer, in screen coordinates.
                        Hit {
                            anchors.fill: parent
                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                            onClicked: mouse => {
                                if (mouse.button !== Qt.RightButton) {
                                    root.act(window.n, "default");
                                    return;
                                }
                                const p = mapToItem(null, mouse.x, mouse.y);
                                Menus.open({ entries: Menus.notification(window.n), x: window.screen.width - window.width + p.x, y: window.margins.top + p.y, from: "toast" });
                            }
                        }

                        // Single: tile, app and time, title, body, then the actions with their keys.
                        Row {
                            id: fullBody

                            visible: window.full
                            x: 15
                            y: 15
                            width: parent.width - 30
                            spacing: 12

                            Rectangle {
                                width: 36
                                height: 36
                                radius: 10
                                color: window.critical ? Theme.tok.urgTile : Theme.tok.tileSelBg

                                AppIcon {
                                    anchors.centerIn: parent
                                    source: window.n.icon || window.n.app || ""
                                    size: 18
                                    color: window.critical ? Theme.tok.urgent : Theme.tok.accent
                                }
                            }

                            Column {
                                width: parent.width - 48
                                spacing: 3

                                Item {
                                    width: parent.width
                                    height: 19

                                    Label {
                                        width: parent.width - whenFull.width - 8
                                        text: window.n.app ?? ""
                                        font.pixelSize: Theme.fs(12)
                                        color: Theme.tok.fgFaint
                                        lineHeight: 19
                                        lineHeightMode: Text.FixedHeight
                                    }
                                    Label {
                                        id: whenFull

                                        anchors.right: parent.right
                                        text: root.when(window.n)
                                        font.pixelSize: Theme.fs(12)
                                        color: Theme.tok.fgFaint
                                        lineHeight: 19
                                        lineHeightMode: Text.FixedHeight
                                    }
                                }

                                Label {
                                    width: parent.width
                                    text: window.n.summary ?? ""
                                    font.weight: Theme.tok.weightTitle
                                    lineHeight: 19
                                    lineHeightMode: Text.FixedHeight
                                }

                                Label {
                                    width: parent.width
                                    visible: text !== "" && window.code === ""
                                    text: window.n.body ?? ""
                                    textFormat: Text.StyledText
                                    wrapMode: Text.Wrap
                                    maximumLineCount: 4
                                    color: Theme.tok.fgMuted
                                    lineHeight: 19
                                    lineHeightMode: Text.FixedHeight
                                }

                                // The one-time code, and Copy: pocod copies it without history.
                                Item {
                                    visible: window.code !== ""
                                    width: parent.width
                                    height: 46

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: window.code
                                        font.family: Theme.tok.fontMono
                                        font.pixelSize: Theme.fs(28)
                                        font.weight: Font.Medium
                                        font.letterSpacing: 28 * .08
                                        color: Theme.tok.fg
                                    }
                                    Rectangle {
                                        anchors.right: parent.right
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: copyRow.implicitWidth + 24
                                        height: 38
                                        radius: 19
                                        color: Theme.tok.goBg

                                        Hit {
                                            anchors.fill: parent
                                            onClicked: {
                                                Pocod.call("notif.action", { n: window.n.id, key: "copy-code" });
                                                root.leave(window.n.id);
                                            }
                                        }
                                        Row {
                                            id: copyRow

                                            x: 10
                                            anchors.verticalCenter: parent.verticalCenter
                                            spacing: 6

                                            Icon {
                                                anchors.verticalCenter: parent.verticalCenter
                                                icon: "copy"
                                                size: 14
                                                color: Theme.tok.goFg
                                            }
                                            Label {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: "Copy"
                                                font.pixelSize: Theme.fs(13)
                                                font.weight: Font.Bold
                                                color: Theme.tok.goFg
                                            }
                                        }
                                    }
                                }

                                // Reply in place: ↵ sends, and the toast goes.
                                Item {
                                    visible: window.replies
                                    width: parent.width
                                    height: 8 + 42

                                    Rectangle {
                                        y: 8
                                        width: parent.width
                                        height: 42
                                        radius: 21
                                        color: Theme.tok.bgField
                                        border.width: replyInput.activeFocus ? 1 : 0
                                        border.color: Qt.alpha(Theme.tok.accent, Theme.skin === "glass" ? .6 : .55)

                                        TextInput {
                                            id: replyInput

                                            function send() {
                                                if (text.trim() === "")
                                                    return;
                                                Pocod.call("notif.reply", { n: window.n.id, text: text });
                                                root.leave(window.n.id);
                                            }

                                            x: 14
                                            width: parent.width - x - 44
                                            anchors.verticalCenter: parent.verticalCenter
                                            clip: true
                                            font.family: Theme.tok.fontUi
                                            font.pixelSize: Theme.fs(14)
                                            color: Theme.tok.fg
                                            selectionColor: Qt.alpha(Theme.tok.accent, .4)
                                            onActiveFocusChanged: root.replying = activeFocus ? window.n.id : (root.replying === window.n.id ? -1 : root.replying)
                                            onAccepted: send()
                                            Keys.onEscapePressed: focus = false

                                            Label {
                                                visible: replyInput.text === ""
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: "Reply…"
                                                font.pixelSize: Theme.fs(14)
                                                color: Theme.tok.fgFaint
                                            }
                                            Ibeam {}
                                        }
                                        Rectangle {
                                            anchors.right: parent.right
                                            anchors.rightMargin: 4
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: 34
                                            height: 34
                                            radius: 17
                                            color: Theme.tok.goBg

                                            Hit {
                                                anchors.fill: parent
                                                onClicked: replyInput.send()
                                            }
                                            Icon {
                                                anchors.centerIn: parent
                                                icon: "chevron"
                                                size: 14
                                                color: Theme.tok.goFg
                                            }
                                        }
                                    }
                                }

                                Flow {
                                    width: parent.width
                                    topPadding: 8
                                    spacing: 6

                                    Repeater {
                                        model: root.actions(window.n).slice(0, 2).map((a, i) => ({
                                                    label: a.label,
                                                    keys: i === 0 ? "mod+↵" : "mod+shift+↵",
                                                    which: i === 0 ? "default" : "second"
                                                })).concat([{ label: "Dismiss", keys: "mod+⌫", which: "dismiss" }])

                                        Rectangle {
                                            required property var modelData

                                            width: buttonRow.implicitWidth + 16
                                            height: 28
                                            radius: Theme.tok.rBtn
                                            color: Theme.tok.bgField

                                            Row {
                                                id: buttonRow

                                                x: 10
                                                anchors.verticalCenter: parent.verticalCenter
                                                spacing: 8

                                                Label {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    text: modelData.label
                                                    font.pixelSize: Theme.fs(12)
                                                }
                                                Key {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    keys: modelData.keys
                                                }
                                            }

                                            Hit {
                                                anchors.fill: parent
                                                onClicked: root.act(window.n, modelData.which)
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // Stacked: tile, app and time, and the title on one line.
                        Row {
                            visible: !window.full
                            x: 13
                            y: 11
                            width: parent.width - 26
                            spacing: 12

                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 30
                                height: 30
                                radius: 9
                                color: window.critical ? Theme.tok.urgTile : window.n.urgency === 0 ? Theme.tok.tileBg : Theme.tok.tileSelBg

                                AppIcon {
                                    anchors.centerIn: parent
                                    source: window.n.icon || window.n.app || ""
                                    size: 16
                                    color: window.critical ? Theme.tok.urgent : window.n.urgency === 0 ? Theme.tok.fgMuted : Theme.tok.accent
                                }
                            }

                            Column {
                                width: parent.width - 42

                                Item {
                                    width: parent.width
                                    height: 18

                                    Label {
                                        width: parent.width - whenCompact.width - 8
                                        text: (window.n.app ?? "") + (window.critical ? " critical" : "")
                                        font.pixelSize: Theme.fs(12)
                                        color: Theme.tok.fgFaint
                                        lineHeight: 18
                                        lineHeightMode: Text.FixedHeight
                                    }
                                    Label {
                                        id: whenCompact

                                        anchors.right: parent.right
                                        text: root.when(window.n)
                                        font.pixelSize: Theme.fs(12)
                                        color: Theme.tok.fgFaint
                                        lineHeight: 18
                                        lineHeightMode: Text.FixedHeight
                                    }
                                }

                                Label {
                                    width: parent.width
                                    text: window.n.summary ?? ""
                                    font.weight: Theme.tok.weightTitle
                                    lineHeight: 18
                                    lineHeightMode: Text.FixedHeight
                                }
                            }
                        }
                    }
                }

                // "+2 more", under the last of the three.
                Row {
                    visible: window.last && window.more > 0
                    anchors.right: parent.right
                    spacing: 6

                    Label {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "+" + window.more + " more"
                        font.pixelSize: Theme.fs(12)
                        color: Theme.tok.fgFaint
                    }
                    Key {
                        anchors.verticalCenter: parent.verticalCenter
                        keys: "mod+n"
                    }
                }
            }
        }
    }
}
