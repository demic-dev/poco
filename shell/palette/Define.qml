import QtQuick
import qs
import qs.kit

// The palette's `?` (board HLauncherGlass §3): one card for the word, with its senses, similar
// and opposite words and its translations. English comes from WordNet, other languages from the
// dictionaries Settings › Region & language downloads; pocod reads both. ↵ copies the sense,
// Tab and ↑↓ move between senses, alt+l asks again in the next language that has the word.
Item {
    id: root

    property string query
    property bool active
    // The language asked for with alt+l; "" lets pocod pick, English first.
    property string lang
    property int selected: 0
    // pocod's answer: {word, lang, source, pron, senses, translations, others, form}. `form` is
    // {of, also} when the word asked for is an inflected form of `word`.
    property var answer: null
    // A lookup waits on pocod, from the first key.
    property bool loading: false

    // What goes under the input: {text, icon, urgent}, or null to clear it.
    signal say(var message)
    signal close
    // ↵ on a word with no entry hands it to Translate.
    signal translate(string text)

    readonly property bool glass: Theme.skin === "glass"
    readonly property var senses: answer?.senses ?? []
    readonly property var current: senses[selected] ?? null
    readonly property var others: answer?.others ?? []
    readonly property bool serverSet: (Pocod.config.translate?.url ?? "") !== ""
    // "Offline WordNet", or "Italian → English, FreeDict" for a dictionary's name.
    readonly property string sourceText: {
        const s = answer?.source ?? "";
        if (s === "")
            return "";
        if (s === "WordNet")
            return "Offline WordNet";
        const wik = s.startsWith("wikdict:");
        const [a, b] = (wik ? s.slice(8) : s).split("-");
        return `${Theme.languageName(a)} → ${Theme.languageName(b)}, ${wik ? "WikDict" : "FreeDict"}`;
    }

    function reset() {
        loading = false;
        answer = null;
        lang = "";
        selected = 0;
        timer.stop();
        if (query.trim() !== "")
            ask();
    }

    function ask() {
        const word = query.trim();
        if (word === "") {
            answer = null;
            loading = false;
            say(null);
            return;
        }
        loading = true;
        Pocod.call("define", { word: word, lang: lang }, reply => {
            if (word !== root.query.trim())
                return;
            root.loading = false;
            if (reply.disabled || reply.error) {
                root.answer = null;
                root.say({ text: reply.why ?? reply.error, icon: reply.disabled ? "book" : "alert", urgent: !reply.disabled });
            } else if (reply.senses.length === 0) {
                root.answer = null;
                root.say({ text: `No entry for “${word}” in WordNet or your dictionaries`, icon: "book" });
            } else {
                root.answer = reply;
                root.selected = 0;
                root.say(null);
            }
        });
    }

    function copy(text) {
        Pocod.call("clip.copy", { text: text });
        close();
    }

    function step(by, wrap) {
        const n = senses.length;
        if (n > 0)
            selected = wrap ? (selected + by + n) % n : Math.max(0, Math.min(n - 1, selected + by));
    }

    function nextLanguage() {
        if (others.length > 0) {
            lang = others[0];
            ask();
        }
    }

    // The palette's keys while a word shows; false for the ones it leaves to the palette.
    function key(event) {
        const k = event.key, shift = event.modifiers & Qt.ShiftModifier, alt = event.modifiers & Qt.AltModifier;
        if (k === Qt.Key_Tab && !shift) {
            step(1, true);
        } else if (k === Qt.Key_Backtab || (k === Qt.Key_Tab && shift)) {
            step(-1, true);
        } else if (k === Qt.Key_Down) {
            step(1, false);
        } else if (k === Qt.Key_Up) {
            step(-1, false);
        } else if (k === Qt.Key_Return || k === Qt.Key_Enter) {
            if (current)
                copy(current.def);
            else if (serverSet && query.trim() !== "")
                translate(query.trim());
        } else if (k === Qt.Key_L && alt) {
            nextLanguage();
        } else {
            return false;
        }
        return true;
    }

    // Keeps the selected sense in view.
    function reveal() {
        const item = senseRows.itemAt(selected);
        if (!item)
            return;
        const y = item.mapToItem(content, 0, 0).y;
        if (y < flick.contentY + 8)
            flick.contentY = Math.max(0, y - 16);
        else if (y + item.height > flick.contentY + flick.height - 8)
            flick.contentY = Math.min(flick.contentHeight - flick.height, y + item.height - flick.height + 16);
    }

    onSelectedChanged: reveal()
    onQueryChanged: {
        lang = "";
        if (active) {
            loading = query.trim() !== "";
            timer.restart();
        }
    }
    implicitHeight: column.implicitHeight

    Timer {
        id: timer

        interval: 120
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

        Item {
            visible: root.answer !== null || root.loading
            width: parent.width
            height: Math.min(content.height, Math.max(200, root.Window.height * 0.7 - 200))

            Flickable {
                id: flick

                anchors.fill: parent
                contentHeight: content.height
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                Fling { view: flick }

                Column {
                    id: content

                    x: 22
                    width: parent.width - 44
                    topPadding: 16
                    bottomPadding: 18
                    spacing: 14

                    Label {
                        visible: root.loading && root.answer === null
                        text: "Looking up…"
                        color: Theme.tok.accent
                        font.pixelSize: Theme.fs(13)

                        Pulse on opacity {
                            waiting: root.loading
                        }
                    }

                    Column {
                        visible: root.answer !== null
                        width: parent.width
                        spacing: 14
                        opacity: root.loading ? 0.45 : 1

                        Row {
                            spacing: 12

                            Label {
                                anchors.verticalCenter: parent.verticalCenter
                                text: root.answer?.word ?? ""
                                font.pixelSize: Theme.fs(28)
                                font.weight: Font.Bold
                                font.letterSpacing: -0.28
                            }
                            Label {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: text !== ""
                                text: root.answer?.pron ?? ""
                                font.family: Theme.tok.fontMono
                                font.pixelSize: Theme.fs(13)
                                color: Theme.tok.fgFaint
                            }
                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: pos.text !== ""
                                width: pos.implicitWidth + 16
                                height: pos.implicitHeight + 4
                                radius: 7
                                color: Theme.tok.bgField

                                Label {
                                    id: pos

                                    anchors.centerIn: parent
                                    text: root.current?.pos ?? ""
                                    font.pixelSize: Theme.fs(12)
                                    font.weight: Font.DemiBold
                                    color: Theme.tok.fgMuted
                                }
                            }
                        }

                        Label {
                            visible: !!root.answer?.form
                            width: parent.width
                            textFormat: Text.StyledText
                            wrapMode: Text.Wrap
                            font.pixelSize: Theme.fs(13)
                            color: Theme.tok.fgFaint
                            text: {
                                const f = root.answer?.form;
                                if (!f)
                                    return "";
                                const bold = w => `<font color="${Theme.tok.fgMuted}">${w}</font>`;
                                const also = f.also.length > 0 ? `, also ${f.also.map(bold).join(", ")}` : "";
                                return `${bold(root.query.trim().toLowerCase())}: form of ${bold(f.of)}${also}`;
                            }
                        }

                        Column {
                            width: parent.width
                            spacing: 4

                            Repeater {
                                id: senseRows

                                model: root.senses.length

                                Rectangle {
                                    id: sense

                                    required property int index
                                    readonly property var s: root.senses[index] ?? ({})
                                    readonly property bool isSelected: index === root.selected

                                    width: parent.width
                                    height: body.implicitHeight + 16
                                    radius: 12
                                    color: isSelected ? Theme.tok.selectBg : "transparent"
                                    border.width: isSelected ? 1 : 0
                                    border.color: Theme.tok.selRing

                                    Label {
                                        x: 10
                                        y: 8
                                        width: 18
                                        text: sense.index + 1
                                        font.family: Theme.tok.fontMono
                                        font.pixelSize: Theme.fs(12)
                                        lineHeight: 20
                                        lineHeightMode: Text.FixedHeight
                                        color: Theme.tok.fgFaint
                                    }
                                    Column {
                                        id: body

                                        x: 40
                                        y: 8
                                        width: parent.width - 50
                                        spacing: 2

                                        Label {
                                            width: parent.width
                                            text: sense.s.def ?? ""
                                            wrapMode: Text.Wrap
                                            elide: Text.ElideNone
                                            lineHeight: 20
                                            lineHeightMode: Text.FixedHeight
                                        }
                                        Label {
                                            visible: text !== ""
                                            width: parent.width
                                            text: sense.s.ex ?? ""
                                            wrapMode: Text.Wrap
                                            elide: Text.ElideNone
                                            font.pixelSize: Theme.fs(13)
                                            font.italic: true
                                            color: Theme.tok.fgFaint
                                        }
                                    }
                                    Hit {
                                        anchors.fill: parent
                                        onClicked: root.selected = sense.index
                                    }
                                }
                            }
                        }

                        Repeater {
                            model: [["Similar", root.current?.similar ?? []], ["Opposite", root.current?.opposite ?? []]]

                            Row {
                                required property var modelData

                                visible: modelData[1].length > 0
                                spacing: 8

                                Label {
                                    text: modelData[0]
                                    font.pixelSize: Theme.fs(13)
                                    color: Theme.tok.fgFaint
                                }
                                Label {
                                    text: modelData[1].join(", ")
                                    font.pixelSize: Theme.fs(13)
                                    color: Theme.tok.fgMuted
                                }
                            }
                        }

                        Grid {
                            visible: (root.answer?.translations ?? []).length > 0
                            width: parent.width
                            columns: 2
                            spacing: 6

                            Repeater {
                                model: root.answer?.translations ?? []

                                Rectangle {
                                    required property var modelData

                                    width: (parent.width - 6) / 2
                                    height: 34
                                    radius: 9
                                    color: Theme.tok.bgField

                                    Row {
                                        x: 10
                                        anchors.verticalCenter: parent.verticalCenter
                                        spacing: 10

                                        Label {
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: 22
                                            text: modelData.to.toUpperCase()
                                            font.family: Theme.tok.fontMono
                                            font.pixelSize: Theme.fs(11)
                                            font.weight: Font.Bold
                                            color: Theme.tok.fgFaint
                                        }
                                        Label {
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: parent.parent.width - 52
                                            text: modelData.text
                                        }
                                    }
                                    Hit {
                                        anchors.fill: parent
                                        onClicked: root.copy(parent.modelData.text)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            ScrollMark {
                anchors.fill: parent
                view: flick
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
                id: source

                x: 20
                anchors.verticalCenter: parent.verticalCenter
                text: root.sourceText
                font.pixelSize: Theme.fs(12)
                color: Theme.tok.fgFaint
            }
            DevMark {
                anchors.left: source.right
                anchors.leftMargin: 12
                anchors.verticalCenter: parent.verticalCenter
            }
            Row {
                visible: root.answer !== null
                anchors.right: parent.right
                anchors.rightMargin: 20
                anchors.verticalCenter: parent.verticalCenter
                spacing: 16

                Repeater {
                    model: [["↵", "copy"], ["tab", "next sense"]].concat(root.others.length > 0 ? [["alt+l", Theme.languageName(root.others[0]).toLowerCase()]] : [])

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
