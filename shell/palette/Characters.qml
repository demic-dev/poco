import QtQuick
import qs
import qs.kit

// The palette's `;` mode (board HEmoji): categories, characters with their Compose keys, an
// emoji grid, and how to type the focused one without the palette. pocod searches and types.
Item {
    id: root

    property string query
    // The app the character goes into, as "into Mail" says.
    property string target
    property int cat: 0
    property int selected: 0
    // pocod is typing a shift+↵ into the window behind, which needs the keyboard meanwhile.
    property bool typing: false
    // What ↵ and shift+↵ picked and pocod hasn't typed yet, as [glyph, base].
    property var burst: []
    property var result: ({ chars: [], emoji: [] })
    // What pocod said instead of a result, such as the data not being there.
    property string problem

    signal close

    readonly property var cats: ["All", "Recent", "Arrows", "Smileys", "People", "Nature", "Food", "Symbols", "Math", "Currency", "Letters"]
    readonly property var chars: result.chars ?? []
    readonly property var emoji: result.emoji ?? []
    readonly property var current: selected < chars.length ? chars[selected] : (emoji[selected - chars.length] ?? null)
    readonly property int cols: 8
    // The list's rows: headings, one row per character, one per eight emoji.
    readonly property var rows: {
        const rows = [];
        if (chars.length > 0)
            rows.push({ head: "CHARACTERS" });
        for (let i = 0; i < chars.length; i++)
            rows.push({ char: i });
        if (emoji.length > 0)
            rows.push({ head: "EMOJI" });
        for (let i = 0; i < emoji.length; i += cols)
            rows.push({ emoji: i });
        return rows;
    }

    function search() {
        const q = query, c = cats[cat];
        Pocod.call("chars.search", { q: q, cat: c }, reply => {
            if (q !== root.query || c !== root.cats[root.cat])
                return;
            root.problem = reply.error ?? "";
            root.result = reply.error ? { chars: [], emoji: [] } : reply;
            root.selected = 0;
        });
    }

    function reset() {
        typing = false;
        burst = [];
        burstTimer.stop();
        held.stop();
        search();
    }

    function rowOf(i) {
        const heads = chars.length > 0 ? 1 : 0;
        if (i < chars.length)
            return heads + i;
        return heads + chars.length + 1 + Math.floor((i - chars.length) / cols);
    }

    // ↵ closes the palette; shift+↵ adds to a burst, typed once the presses pause. Either way
    // `send` types once the window behind has the keyboard, since pocod's keys go to whatever
    // has it. The palette keeps the keyboard through a burst, so a fast or held shift+↵ never
    // reaches the app, where it might send a message.
    function insert(copy, keep) {
        if (!current || typing)
            return;
        const part = [current.g, current.base];
        if (copy) {
            close();
            Pocod.call("chars.copy", { g: part[0], base: part[1] });
        } else if (keep) {
            burst = burst.concat([part]);
            burstTimer.restart();
        } else {
            burstTimer.stop();
            burst = burst.concat([part]);
            close();
        }
    }

    // Called when the palette has lost the keyboard: types the burst, then takes it back.
    function send() {
        burstTimer.stop();
        if (burst.length === 0)
            return;
        const parts = burst;
        burst = [];
        Pocod.call("chars.insert", { g: parts.map(p => p[0]).join(""), parts: parts }, () => root.typing = false);
    }

    function release(event) {
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            held.stop();
            held.interval = 600;
        }
    }

    // Qt sends this window no key repeats (none reached it in nested niri 26.04), so a held
    // shift+↵ repeats here on niri's default timing: after 600 ms, 25 a second.
    Timer {
        id: held

        interval: 600
        repeat: true
        onTriggered: {
            interval = 40;
            root.insert(false, true);
        }
    }

    Timer {
        id: burstTimer

        interval: 300
        onTriggered: root.typing = true
    }

    // The keys the list takes from the input; false leaves the key to the input.
    function key(event) {
        const n = chars.length + emoji.length;
        const inGrid = selected >= chars.length;
        const ctrl = event.modifiers & Qt.ControlModifier;
        const shift = event.modifiers & Qt.ShiftModifier;
        if (event.key === Qt.Key_Down) {
            selected = inGrid ? (selected + cols < n ? selected + cols : selected) : Math.min(n - 1, selected + 1);
        } else if (event.key === Qt.Key_Up) {
            selected = inGrid && selected - cols >= chars.length ? selected - cols : inGrid ? Math.max(0, chars.length - 1) : Math.max(0, selected - 1);
        } else if (inGrid && event.key === Qt.Key_Right) {
            selected = Math.min(n - 1, selected + 1);
        } else if (inGrid && event.key === Qt.Key_Left) {
            selected = Math.max(chars.length, selected - 1);
        } else if (event.key === Qt.Key_Backtab || (event.key === Qt.Key_Tab && shift)) {
            cat = (cat + cats.length - 1) % cats.length;
        } else if (event.key === Qt.Key_Tab) {
            cat = (cat + 1) % cats.length;
        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            insert(false, shift);
            if (shift)
                held.start();
        } else if (ctrl && event.key === Qt.Key_C) {
            insert(true, false);
        } else {
            return false;
        }
        return true;
    }

    onQueryChanged: search()
    onCatChanged: search()

    implicitHeight: column.implicitHeight

    Column {
        id: column

        width: parent.width

        // Categories: Tab moves through them.
        Rectangle {
            width: parent.width
            height: 1
            color: Theme.tok.line
        }
        Item {
            width: parent.width
            height: 40

            Row {
                x: 12
                anchors.verticalCenter: parent.verticalCenter
                spacing: 4

                Repeater {
                    model: root.cats

                    Rectangle {
                        required property string modelData
                        required property int index
                        readonly property bool on: index === root.cat

                        width: catLabel.implicitWidth + 18
                        height: 26
                        radius: 8
                        color: on ? Theme.tok.bgField : "transparent"

                        Label {
                            id: catLabel

                            anchors.centerIn: parent
                            text: parent.modelData
                            font.pixelSize: Theme.fs(12)
                            font.weight: parent.on ? Font.Bold : Font.Medium
                            color: parent.on ? Theme.tok.fg : Theme.tok.fgMuted
                        }
                        Hit {
                            anchors.fill: parent
                            onClicked: root.cat = parent.index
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
            height: 392

            ListView {
                id: list

                x: 8
                y: 6
                width: parent.width - 290 - 16
                height: parent.height - 14
                clip: true
                model: root.rows.length
                currentIndex: root.rowOf(root.selected)
                highlightFollowsCurrentItem: false
                boundsBehavior: Flickable.StopAtBounds
                Fling { view: list }
                onCurrentIndexChanged: positionViewAtIndex(currentIndex, ListView.Contain)

                delegate: Item {
                    id: row

                    required property int index
                    readonly property var r: root.rows[index] ?? ({})

                    width: ListView.view.width
                    height: r.head ? (index === 0 ? 26 : 28) : r.emoji !== undefined ? 48 : 41

                    Label {
                        x: 10
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 4
                        visible: !!row.r.head
                        text: row.r.head ?? ""
                        font.pixelSize: Theme.fs(11)
                        font.weight: Font.Bold
                        font.letterSpacing: 0.4
                        color: Theme.tok.fgFaint
                    }

                    // A character: the glyph, its name and its Compose keys.
                    Rectangle {
                        readonly property var c: row.r.char !== undefined ? root.chars[row.r.char] : null
                        readonly property bool on: row.r.char === root.selected

                        visible: c !== null
                        width: parent.width
                        height: 40
                        radius: 10
                        color: on ? Theme.tok.selFill : "transparent"
                        border.width: on ? 1.5 : 0
                        border.color: Theme.tok.selRing

                        Text {
                            x: 10
                            width: 26
                            anchors.verticalCenter: parent.verticalCenter
                            horizontalAlignment: Text.AlignHCenter
                            text: parent.c?.g ?? ""
                            font.family: Theme.tok.fontUi
                            font.pixelSize: Theme.fs(20)
                            color: Theme.tok.fg
                        }
                        Label {
                            x: 48
                            width: parent.width - x - caps.width - 22
                            anchors.verticalCenter: parent.verticalCenter
                            text: parent.c?.name ?? ""
                            font.pixelSize: Theme.fs(13)
                        }
                        Caps {
                            id: caps

                            anchors.right: parent.right
                            anchors.rightMargin: 10
                            anchors.verticalCenter: parent.verticalCenter
                            keys: parent.c ? (parent.c.compose.length > 0 ? ["◆"].concat(parent.c.compose) : [parent.c.code]) : []
                        }
                        Hit {
                            anchors.fill: parent
                            onClicked: {
                                root.selected = row.r.char;
                                root.insert(false, false);
                            }
                        }
                    }

                    // Eight emoji.
                    Row {
                        x: 4
                        visible: row.r.emoji !== undefined
                        spacing: 4

                        Repeater {
                            model: row.r.emoji !== undefined ? Math.min(root.cols, root.emoji.length - row.r.emoji) : 0

                            Rectangle {
                                required property int index
                                readonly property int at: root.chars.length + row.r.emoji + index
                                readonly property bool on: at === root.selected

                                width: (list.width - 8 - 4 * (root.cols - 1)) / root.cols
                                height: 44
                                radius: 10
                                color: on ? Theme.tok.selFill : Theme.tok.bgField
                                border.width: on ? 1.5 : 0
                                border.color: Theme.tok.selRing

                                Text {
                                    anchors.centerIn: parent
                                    text: root.emoji[row.r.emoji + parent.index]?.g ?? ""
                                    font.family: Theme.tok.fontUi
                                    font.pixelSize: Theme.fs(24)
                                }
                                Hit {
                                    anchors.fill: parent
                                    onClicked: {
                                        root.selected = parent.at;
                                        root.insert(false, false);
                                    }
                                }
                            }
                        }
                    }
                }
            }

            Label {
                x: 20
                y: 14
                visible: root.rows.length === 0
                text: root.problem !== "" ? root.problem : root.query !== "" ? "No matches for “" + root.query + "”" : root.cats[root.cat] === "Recent" ? "Nothing inserted yet" : ""
                font.pixelSize: Theme.fs(13)
                color: Theme.tok.fgMuted
            }

            Rectangle {
                x: parent.width - 290
                width: 1
                height: parent.height
                color: Theme.tok.line
            }

            // The focused one, and how to type it without the palette.
            Item {
                x: parent.width - 290 + 16
                y: 16
                width: 290 - 32
                height: parent.height - 32
                visible: root.current !== null

                Column {
                    width: parent.width
                    spacing: 12

                    Rectangle {
                        width: parent.width
                        height: 110
                        radius: 14
                        color: Theme.tok.bgField

                        Text {
                            anchors.centerIn: parent
                            text: root.current?.g ?? ""
                            font.family: Theme.tok.fontUi
                            font.pixelSize: Theme.fs(64)
                            color: Theme.tok.fg
                        }
                    }
                    Column {
                        width: parent.width
                        spacing: 2

                        Label {
                            width: parent.width
                            text: root.current?.name ?? ""
                            font.pixelSize: Theme.fs(15)
                            font.weight: Font.Bold
                        }
                        Label {
                            width: parent.width
                            text: (root.current?.code ?? "") + (root.current?.html ? " " + root.current.html : "")
                            font.family: Theme.tok.fontMono
                            font.pixelSize: Theme.fs(12)
                            color: Theme.tok.fgFaint
                        }
                    }
                    Rectangle {
                        visible: (root.current?.compose ?? []).length > 0 || (root.current?.code ?? " ").indexOf(" ") < 0
                        width: parent.width
                        height: how.implicitHeight + 20
                        radius: 12
                        color: Theme.tok.bgField

                        Column {
                            id: how

                            x: 12
                            y: 10
                            width: parent.width - 24
                            spacing: 8

                            Label {
                                text: "TYPE IT WITHOUT THE PALETTE"
                                font.pixelSize: Theme.fs(11)
                                font.weight: Font.Bold
                                color: Theme.tok.fgFaint
                            }
                            Item {
                                visible: (root.current?.compose ?? []).length > 0
                                width: parent.width
                                height: 22

                                Label {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "Compose"
                                    font.pixelSize: Theme.fs(12)
                                    color: Theme.tok.fgMuted
                                }
                                Caps {
                                    anchors.right: parent.right
                                    keys: ["◆"].concat(root.current?.compose ?? [])
                                }
                            }
                            // ctrl+shift+u types one code point, so only single ones show it.
                            Item {
                                readonly property string code: root.current?.code ?? ""

                                visible: code !== "" && code.indexOf(" ") < 0
                                width: parent.width
                                height: 22

                                Label {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "Unicode"
                                    font.pixelSize: Theme.fs(12)
                                    color: Theme.tok.fgMuted
                                }
                                Caps {
                                    anchors.right: parent.right
                                    keys: ["ctrl+shift+u", parent.code.slice(2), "↵"]
                                }
                            }
                        }
                    }
                }

                Row {
                    anchors.bottom: parent.bottom
                    width: parent.width
                    spacing: 6

                    Rectangle {
                        width: (parent.width - 6) / 2
                        height: 32
                        radius: 16
                        color: Theme.tok.goBg

                        Row {
                            anchors.centerIn: parent
                            spacing: 6

                            Label {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "Insert"
                                font.pixelSize: Theme.fs(12)
                                font.weight: Font.DemiBold
                                color: Theme.tok.onAccent
                            }
                            Key {
                                anchors.verticalCenter: parent.verticalCenter
                                keys: "↵"
                                color: Theme.tok.onAccent
                            }
                        }
                        Hit {
                            anchors.fill: parent
                            onClicked: root.insert(false, false)
                        }
                    }
                    Rectangle {
                        width: (parent.width - 6) / 2
                        height: 32
                        radius: 16
                        color: Theme.tok.bgField

                        Row {
                            anchors.centerIn: parent
                            spacing: 6

                            Label {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "Copy"
                                font.pixelSize: Theme.fs(12)
                                font.weight: Font.DemiBold
                            }
                            Key {
                                anchors.verticalCenter: parent.verticalCenter
                                keys: "ctrl+c"
                            }
                        }
                        Hit {
                            anchors.fill: parent
                            onClicked: root.insert(true, false)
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
            height: 40

            Row {
                x: 16
                anchors.verticalCenter: parent.verticalCenter
                spacing: 16

                Repeater {
                    model: [["↵", "insert"], ["shift+↵", "insert, keep open"], ["ctrl+c", "copy"], ["tab", "category"], ["esc", "close"]]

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
                DevMark {
                    anchors.verticalCenter: parent.verticalCenter
                }
            }
        }
    }
}
