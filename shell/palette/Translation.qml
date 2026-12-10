import QtQuick
import qs
import qs.kit

// The palette's `tr` (board HLauncherGlass §3): the text translated on your LibreTranslate
// server, which says what it translates. The source is detected, or the one Tab swapped to;
// the target is English (Italian for English text) until you cycle it with alt+←/→ or a click
// on its chip, which then holds for the shell session. ↵ copies, ctrl+↵ types it into the
// window you came from, ctrl+1 and ctrl+2 copy another wording, alt+l opens Settings.
Item {
    id: root

    property string query
    property bool active
    // The app the result is typed into.
    property string target
    // The source Tab chose, or "" to detect it.
    property string source
    // The target you chose, kept until the shell restarts; "" for the default.
    property string sticky
    // pocod's answer: {text, from, to, detected, alternatives, host}.
    property var answer: null
    // What the server translates: [{code, name, targets}].
    property var languages: []
    property bool waiting: false
    // What ctrl+↵ picked; `send` types it once the window behind has the keyboard.
    property string typing
    property int asking: 0

    // What goes under the input: {text, icon, urgent}, or null to clear it.
    signal say(var message)
    signal close

    // A long text steps down from the board's result size to the body size and scrolls inside
    // its card past 40% of the screen. LibreTranslate's alternatives for a multi-line text are
    // near-duplicates, so they stay hidden.
    readonly property bool multiline: (answer?.text ?? "").includes("\n")
    readonly property bool long: multiline || (answer?.text ?? "").length >= 80
    readonly property var alternatives: waiting || multiline ? [] : (answer?.alternatives ?? []).slice(0, 2)
    // The targets the server offers for the answer's source.
    readonly property var targets: languages.find(l => l.code === answer?.from)?.targets ?? []

    function nameOf(code) {
        return languages.find(l => l.code === code)?.name ?? Theme.languageName(code);
    }

    function reset() {
        answer = null;
        source = "";
        waiting = false;
        typing = "";
        asking++;
        timer.stop();
        if (languages.length === 0)
            Pocod.call("translate.languages", {}, reply => root.languages = reply.languages ?? []);
        if (query.trim() !== "")
            ask();
    }

    function ask() {
        const text = query.trim();
        const id = ++asking;
        timer.stop();
        if (text === "") {
            answer = null;
            waiting = false;
            say(null);
            return;
        }
        waiting = true;
        Pocod.call("translate", { text: text, from: source, to: sticky }, reply => {
            if (id !== root.asking)
                return;
            if (reply.cancelled)
                return;
            root.waiting = false;
            if (reply.disabled || reply.error) {
                root.answer = null;
                root.say({ text: reply.why ?? reply.error, icon: reply.disabled ? "translate" : "alert", urgent: !reply.disabled });
            } else {
                root.answer = reply;
                root.say(null);
            }
        });
    }

    function copy(text) {
        Pocod.call("clip.copy", { text: text });
        close();
    }

    // ctrl+↵: types into the window you came from, which has the keyboard once the palette
    // is gone; without one, copies.
    function paste() {
        if (target === "")
            return copy(answer.text);
        typing = answer.text;
        close();
    }

    // Called when the palette has lost the keyboard.
    function send() {
        if (typing === "")
            return;
        const text = typing;
        typing = "";
        Pocod.call("type", { text: text });
    }

    // The chips change at once; the result says "Translating…" until the server answers. A
    // request still waiting is dropped: pocod stops it when the new one comes.
    function flip() {
        source = answer.to;
        sticky = answer.from;
        answer = Object.assign({}, answer, { from: answer.to, to: answer.from, detected: false });
        ask();
    }

    // The next (or previous) target the server offers for this source.
    function cycle(by) {
        const n = targets.length;
        if (n === 0)
            return;
        const i = targets.indexOf(answer.to);
        pick(targets[(i + by + n) % n]);
    }

    // Sets the target you chose and asks again; the chip and "Translating…" show at once.
    function pick(code) {
        sticky = code;
        answer = Object.assign({}, answer, { to: code });
        ask();
    }

    // The target chip's menu: the server's targets for this source by name, this one checked.
    function openMenu() {
        if (!answer || targets.length === 0)
            return;
        const p = chip.mapToItem(null, 0, chip.height + 4);
        Menus.open({ entries: targets.map(code => ({ icon: "translate", label: nameOf(code), checked: code === answer.to, run: () => root.pick(code) })), x: p.x, y: p.y, from: "palette" });
    }

    // The palette's keys while a translation shows; false for the ones it leaves to the palette.
    // Copying is ignored while a request waits; swapping and changing the target ask again.
    function key(event) {
        const k = event.key, ctrl = event.modifiers & Qt.ControlModifier, alt = event.modifiers & Qt.AltModifier;
        if (k === Qt.Key_L && alt) {
            Pocod.call("ui", { surface: "settings", section: "Region & language" });
            close();
        } else if (alt && (k === Qt.Key_Left || k === Qt.Key_Right)) {
            if (answer)
                cycle(k === Qt.Key_Right ? 1 : -1);
        } else if (k === Qt.Key_Menu || (k === Qt.Key_F10 && (event.modifiers & Qt.ShiftModifier))) {
            openMenu();
        } else if (k === Qt.Key_Tab || k === Qt.Key_Backtab) {
            if (answer)
                flip();
        } else if (k === Qt.Key_Return || k === Qt.Key_Enter) {
            if (answer && !waiting) {
                if (ctrl)
                    paste();
                else
                    copy(answer.text);
            }
        } else if (ctrl && (k === Qt.Key_1 || k === Qt.Key_2)) {
            const wording = alternatives[k - Qt.Key_1];
            if (wording && !waiting)
                copy(wording);
        } else {
            return false;
        }
        return true;
    }

    onQueryChanged: if (active)
        timer.restart()
    implicitHeight: column.implicitHeight

    Timer {
        id: timer

        interval: 300
        onTriggered: root.ask()
    }

    Column {
        id: column

        width: parent.width

        Rectangle {
            width: parent.width
            height: 1
            color: Theme.tok.line
        }

        Column {
            visible: root.answer !== null || root.waiting
            x: 22
            width: parent.width - 44
            topPadding: 16
            bottomPadding: 18
            spacing: 14

            Item {
                visible: root.answer !== null
                width: parent.width
                height: 32

                Row {
                    spacing: 10

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: from.implicitWidth + 24
                        height: 32
                        radius: 9
                        color: Theme.tok.bgField

                        Row {
                            id: from

                            anchors.centerIn: parent
                            spacing: 8

                            Label {
                                anchors.verticalCenter: parent.verticalCenter
                                text: root.nameOf(root.answer?.from ?? "")
                                font.pixelSize: Theme.fs(13)
                                font.weight: Font.Bold
                            }
                            Label {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: root.answer?.detected === true
                                text: "detected"
                                font.pixelSize: Theme.fs(12)
                                color: Theme.tok.fgFaint
                            }
                        }
                    }
                    Icon {
                        anchors.verticalCenter: parent.verticalCenter
                        icon: "swap"
                        size: 16
                        color: Theme.tok.fgFaint
                    }
                    Rectangle {
                        id: chip

                        anchors.verticalCenter: parent.verticalCenter
                        width: to.implicitWidth + 24 + (root.targets.length > 1 ? 18 : 0)
                        height: 32
                        radius: 9
                        color: Theme.tok.bgField

                        Row {
                            anchors.centerIn: parent
                            spacing: 6

                            Label {
                                id: to

                                anchors.verticalCenter: parent.verticalCenter
                                text: root.nameOf(root.answer?.to ?? "")
                                font.pixelSize: Theme.fs(13)
                                font.weight: Font.Bold
                            }
                            Icon {
                                visible: root.targets.length > 1
                                anchors.verticalCenter: parent.verticalCenter
                                icon: "chevron"
                                size: 12
                                color: Theme.tok.fgFaint
                            }
                        }
                        Hit {
                            anchors.fill: parent
                            enabled: root.targets.length > 1
                            onClicked: root.openMenu()
                        }
                    }
                }
                Row {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 14

                    Row {
                        spacing: 6

                        Key {
                            anchors.verticalCenter: parent.verticalCenter
                            keys: "tab"
                        }
                        Label {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "swap"
                            font.pixelSize: Theme.fs(12)
                            color: Theme.tok.fgFaint
                        }
                    }
                    Row {
                        spacing: 6

                        Key {
                            anchors.verticalCenter: parent.verticalCenter
                            keys: "alt+←"
                        }
                        Key {
                            anchors.verticalCenter: parent.verticalCenter
                            keys: "alt+→"
                        }
                        Label {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "language"
                            font.pixelSize: Theme.fs(12)
                            color: Theme.tok.fgFaint
                        }
                    }
                }
            }

            Rectangle {
                width: parent.width
                height: result.height + 30
                radius: 14
                color: Theme.tok.selectBg
                border.width: 1
                border.color: Theme.tok.selRing

                Column {
                    id: result

                    x: 16
                    y: 16
                    width: parent.width - 32
                    spacing: 8

                    Item {
                        width: parent.width
                        height: Math.min(text.implicitHeight, root.Window.height * 0.4)

                        Flickable {
                            id: flick

                            anchors.fill: parent
                            contentHeight: text.implicitHeight
                            clip: true
                            boundsBehavior: Flickable.StopAtBounds
                            Fling { view: flick }

                            Label {
                                id: text

                                width: parent.width
                                text: root.waiting ? "Translating…" : root.answer?.text ?? ""
                                wrapMode: Text.Wrap
                                elide: Text.ElideNone
                                font.pixelSize: root.long ? Theme.tok.fontSize : Theme.fs(22)
                                font.weight: root.long ? Font.Normal : Font.DemiBold
                                lineHeight: root.long ? Math.round(Theme.tok.fontSize * 1.5) : 30
                                lineHeightMode: Text.FixedHeight
                                color: root.waiting ? Theme.tok.accent : Theme.tok.fg

                                Pulse on opacity {
                                    waiting: root.waiting
                                }
                            }
                        }
                        ScrollMark {
                            anchors.fill: parent
                            view: flick
                            fade: Theme.tok.selectBg
                        }
                    }
                    Row {
                        width: parent.width
                        spacing: 8

                        Label {
                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.width - copyKey.width - copyLabel.width - 16
                            text: `via LibreTranslate on ${root.answer?.host ?? ""}`
                            font.pixelSize: Theme.fs(12)
                            color: Theme.tok.fgFaint
                        }
                        Key {
                            id: copyKey

                            anchors.verticalCenter: parent.verticalCenter
                            keys: "↵"
                        }
                        Label {
                            id: copyLabel

                            anchors.verticalCenter: parent.verticalCenter
                            text: "copy"
                            font.pixelSize: Theme.fs(12)
                            color: Theme.tok.fgFaint
                        }
                    }
                }
                Hit {
                    anchors.fill: parent
                    enabled: root.answer !== null && !root.waiting
                    onClicked: root.copy(root.answer.text)
                }
            }

            Column {
                visible: root.alternatives.length > 0
                width: parent.width
                spacing: 2

                Label {
                    x: 4
                    bottomPadding: 4
                    text: "Other ways to say it"
                    font.pixelSize: Theme.fs(12)
                    font.weight: Font.Bold
                    color: Theme.tok.fgFaint
                }
                Repeater {
                    model: root.alternatives

                    Rectangle {
                        required property string modelData
                        required property int index

                        width: parent.width
                        height: 42
                        radius: 12
                        color: "transparent"

                        Label {
                            x: 12
                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.width - 24 - altKey.width - 12
                            text: modelData.replace(/\s*\n\s*/g, " ")
                        }
                        Key {
                            id: altKey

                            anchors.right: parent.right
                            anchors.rightMargin: 12
                            anchors.verticalCenter: parent.verticalCenter
                            keys: "ctrl+" + (index + 1)
                        }
                        Hit {
                            anchors.fill: parent
                            enabled: !root.waiting
                            onClicked: root.copy(parent.modelData)
                        }
                    }
                }
            }
        }

        Rectangle {
            width: parent.width
            height: 1
            color: Theme.tok.line
        }

        Item {
            width: parent.width
            height: 34

            Label {
                id: direction

                x: 20
                anchors.verticalCenter: parent.verticalCenter
                text: root.answer ? `${root.answer.from} → ${root.answer.to}` : ""
                font.pixelSize: Theme.fs(12)
                color: Theme.tok.fgFaint
            }
            DevMark {
                anchors.left: direction.right
                anchors.leftMargin: 12
                anchors.verticalCenter: parent.verticalCenter
            }
            Row {
                anchors.right: parent.right
                anchors.rightMargin: 20
                anchors.verticalCenter: parent.verticalCenter
                spacing: 16

                Repeater {
                    model: (root.answer && root.target !== "" ? [["ctrl+↵", "paste into " + root.target]] : []).concat([["alt+l", "languages"]])

                    Row {
                        required property var modelData

                        spacing: 6

                        Key {
                            keys: modelData[0]
                        }
                        Label {
                            anchors.verticalCenter: parent.verticalCenter
                            text: modelData[1]
                            font.pixelSize: Theme.fs(12)
                            color: Theme.tok.fgFaint
                        }
                    }
                }
            }
        }
    }
}
