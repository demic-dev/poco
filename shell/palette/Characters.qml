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
    // What shift+↵ has collected, typed together with the next ↵.
    property var picked: []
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

    readonly property bool glass: Theme.skin === "glass"
    readonly property color goBg: glass ? Theme.tok.accent : Theme.tok.fg
    readonly property color goFg: Theme.tok.onAccent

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
        picked = [];
        search();
    }

    function rowOf(i) {
        const heads = chars.length > 0 ? 1 : 0;
        if (i < chars.length)
            return heads + i;
        return heads + chars.length + 1 + Math.floor((i - chars.length) / cols);
    }

    function insert(copy) {
        if (!current)
            return;
        const text = picked.map(p => p.g).join("") + current.g;
        close();
        Pocod.call(copy ? "chars.copy" : "chars.insert", { g: copy ? current.g : text, base: current.base });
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
        } else if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && shift) {
            if (current)
                picked = picked.concat([current]);
        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            insert(false);
        } else if (ctrl && event.key === Qt.Key_C) {
            insert(true);
        } else {
            return false;
        }
        return true;
    }

    onQueryChanged: search()
    onCatChanged: search()

    // A keycap of a Compose sequence: ◆ is the Compose key, a code is faint.
    component Cap: Rectangle {
        required property string k
        readonly property bool compose: k === "◆"

        width: Math.max(22, capText.implicitWidth + 12)
        height: 22
        radius: 6
        color: compose ? root.goBg : Theme.tok.surface

        Text {
            id: capText

            anchors.centerIn: parent
            text: parent.k
            font.family: Theme.tok.fontMono
            font.pixelSize: 12
            font.weight: Font.Bold
            color: parent.compose ? root.goFg : parent.k.startsWith("U+") ? Theme.tok.fgFaint : Theme.tok.fg
        }
    }

    component Caps: Row {
        property var keys: []

        spacing: 4

        Repeater {
            model: parent.keys

            Cap {
                required property string modelData

                k: modelData
            }
        }
    }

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
                            font.pixelSize: 12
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
                        font.pixelSize: 11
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
                            font.pixelSize: 20
                            color: Theme.tok.fg
                        }
                        Label {
                            x: 48
                            width: parent.width - x - caps.width - 22
                            anchors.verticalCenter: parent.verticalCenter
                            text: parent.c?.name ?? ""
                            font.pixelSize: 13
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
                                root.insert(false);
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
                                    font.pixelSize: 24
                                }
                                Hit {
                                    anchors.fill: parent
                                    onClicked: {
                                        root.selected = parent.at;
                                        root.insert(false);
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
                font.pixelSize: 13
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
                            font.pixelSize: 64
                            color: Theme.tok.fg
                        }
                    }
                    Column {
                        width: parent.width
                        spacing: 2

                        Label {
                            width: parent.width
                            text: root.current?.name ?? ""
                            font.pixelSize: 15
                            font.weight: Font.Bold
                        }
                        Label {
                            width: parent.width
                            text: (root.current?.code ?? "") + (root.current?.html ? " " + root.current.html : "")
                            font.family: Theme.tok.fontMono
                            font.pixelSize: 12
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
                                font.pixelSize: 11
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
                                    font.pixelSize: 12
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
                                    font.pixelSize: 12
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
                        color: root.goBg

                        Row {
                            anchors.centerIn: parent
                            spacing: 6

                            Label {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "Insert"
                                font.pixelSize: 12
                                font.weight: Font.DemiBold
                                color: root.goFg
                            }
                            Key {
                                anchors.verticalCenter: parent.verticalCenter
                                keys: "↵"
                                color: root.goFg
                            }
                        }
                        Hit {
                            anchors.fill: parent
                            onClicked: root.insert(false)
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
                                font.pixelSize: 12
                                font.weight: Font.DemiBold
                            }
                            Key {
                                anchors.verticalCenter: parent.verticalCenter
                                keys: "ctrl+c"
                            }
                        }
                        Hit {
                            anchors.fill: parent
                            onClicked: root.insert(true)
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
                            font.pixelSize: 12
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
