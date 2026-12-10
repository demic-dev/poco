import QtQuick
import qs
import qs.kit

// The open list of a picker with several choices (board GGalleryControls › Picker, Several
// choices and Longer lists): a checkbox for each option, the chosen ones on top under "Chosen",
// the rest under `heading`. Over 12 choices a filter field sits on top. Space or a click toggles
// and the list stays open; ↵ closes it (with text in the filter, ↵ toggles the lit option);
// Esc clears the filter, then closes.
Surface {
    id: list

    // [[label, value, sub]]
    property var choices: []
    // The chosen values, in order.
    property var chosen: []
    // The value whose change waits for pocod: it pulses, and nothing else toggles meanwhile.
    property string waiting: ""
    // Why the last chosen option can't be unchosen.
    property string keepOne: ""
    property string heading: "All"
    property string noun: "options"
    property string hint: "Filter"
    // The row it opens under, and what it stays inside, 8 px from the edges. The page under it is
    // rebuilt when a choice lands, which destroys the row: the place is read once, on opening.
    property Item anchorItem: null
    property Item bounds: null
    property point origin
    property real below
    readonly property int maxBody: 8 * 32
    readonly property int pad: 6
    readonly property bool filtering: choices.length > 12
    readonly property string query: filter.text.trim().toLowerCase()
    readonly property var matching: choices.filter(c => query === "" || c[0].toLowerCase().includes(query) || c[1].toLowerCase().includes(query) || (c[2] ?? "").toLowerCase().includes(query))
    readonly property var picked: chosen.map(v => matching.find(c => c[1] === v)).filter(c => c)
    readonly property var rest: matching.filter(c => !chosen.includes(c[1]))
    // Headings and options, top to bottom: {head} or {c: [label, value, sub]}.
    readonly property var entries: [...(picked.length ? [{ head: "Chosen" }] : []), ...picked.map(c => ({ c })), ...(rest.length ? [{ head: heading }] : []), ...rest.map(c => ({ c }))]
    property string lit: ""
    signal toggled(string value)
    signal closed

    radius: Theme.tok.rPanel
    body.color: Qt.alpha(Theme.tok.surface, 1)
    height: head.height + Math.min(Math.max(column.implicitHeight, 40), maxBody) + 2 * pad
    activeFocusOnTab: false
    focus: !filtering

    function options() {
        return (entries ?? []).filter(e => e.c).map(e => e.c);
    }
    function reason(c) {
        return chosen.length === 1 && chosen[0] === c[1] ? keepOne : "";
    }
    function toggle(value) {
        const c = choices.find(x => x[1] === value);
        if (waiting === "" && c && reason(c) === "")
            toggled(value);
    }
    function step(by) {
        const all = options().filter(c => reason(c) === "");
        const at = all.findIndex(c => c[1] === lit);
        const next = all[Math.max(0, Math.min(all.length - 1, at + by))];
        if (next) {
            lit = next[1];
            reveal();
        }
    }
    function reveal() {
        const i = entries.findIndex(e => e.c?.[1] === lit);
        if (i < 0)
            return;
        const top = i * 32, bottom = top + 32;
        if (top < flick.contentY)
            flick.contentY = top;
        else if (bottom > flick.contentY + flick.height)
            flick.contentY = bottom - flick.height;
    }
    function key(e) {
        if (e.key === Qt.Key_Escape) {
            if (filter.text !== "")
                filter.text = "";
            else
                closed();
        } else if (e.key === Qt.Key_Down || e.key === Qt.Key_Up) {
            step(e.key === Qt.Key_Down ? 1 : -1);
        } else if (e.key === Qt.Key_Home || e.key === Qt.Key_End) {
            step(e.key === Qt.Key_Home ? -1e6 : 1e6);
        } else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
            if (filter.text !== "")
                toggle(lit);
            else
                closed();
        } else if (e.key === Qt.Key_Space && (!filtering || filter.text === "")) {
            toggle(lit);
        } else if (e.key !== Qt.Key_Tab && e.key !== Qt.Key_Backtab) {
            return;
        }
        e.accepted = true;
    }
    function place() {
        x = Math.max(8, Math.min(bounds.width - 8 - width, origin.x));
        y = Math.max(8, Math.min(bounds.height - 8 - height, below));
    }

    onMatchingChanged: if (!options().some(c => c[1] === lit))
        lit = options()[0]?.[1] ?? ""
    onHeightChanged: place()
    Component.onCompleted: {
        lit = chosen[0] ?? choices[0]?.[1] ?? "";
        origin = anchorItem.mapToItem(bounds, 0, 0);
        below = origin.y + anchorItem.height;
        width = anchorItem.width;
        place();
        (filtering ? filter : list).forceActiveFocus();
    }
    Keys.onShortcutOverride: e => {
        if (e.key === Qt.Key_Escape)
            e.accepted = true;
    }
    Keys.onPressed: e => key(e)

    Item {
        id: head

        x: list.pad
        y: list.pad
        width: list.width - 2 * list.pad
        height: list.filtering ? 40 : 0
        visible: list.filtering

        TextInput {
            id: filter

            anchors.left: parent.left
            anchors.right: count.left
            anchors.leftMargin: 10
            anchors.rightMargin: 8
            anchors.verticalCenter: parent.verticalCenter
            clip: true
            font.family: Theme.tok.fontUi
            font.pixelSize: Theme.fs(13)
            color: Theme.tok.fg
            selectionColor: Theme.tok.accent
            selectedTextColor: Theme.tok.onAccent
            Keys.onShortcutOverride: e => {
                if (e.key === Qt.Key_Escape)
                    e.accepted = true;
            }
            Keys.onPressed: e => list.key(e)

            Ibeam {}
            Label {
                visible: filter.text === ""
                text: list.hint
                font.pixelSize: Theme.fs(13)
                color: Theme.tok.fgFaint
            }
        }
        Label {
            id: count

            anchors.right: parent.right
            anchors.rightMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            text: `${list.matching.length} of ${list.choices.length}`
            font.pixelSize: Theme.fs(12)
            color: Theme.tok.fgFaint
        }
        Rectangle {
            anchors.bottom: parent.bottom
            width: parent.width
            height: 1
            color: Theme.tok.line
        }
    }
    Flickable {
        id: flick

        x: list.pad
        y: list.pad + head.height
        width: list.width - 2 * list.pad
        height: list.height - 2 * list.pad - head.height
        contentHeight: column.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        Fling { view: flick }

        Column {
            id: column

            width: flick.width

            Repeater {
                model: list.entries

                Loader {
                    required property var modelData

                    width: column.width
                    sourceComponent: modelData.head ? headComp : option

                    Component {
                        id: headComp

                        Label {
                            height: 32
                            leftPadding: 10
                            verticalAlignment: Text.AlignVCenter
                            text: modelData.head
                            font.pixelSize: Theme.fs(11)
                            font.weight: Font.Bold
                            color: Theme.tok.fgFaint
                        }
                    }
                    Component {
                        id: option

                        PickOption {
                            readonly property string value: modelData.c[1]

                            width: column.width
                            label: modelData.c[0]
                            reason: list.reason(modelData.c)
                            disabled: reason !== ""
                            box: true
                            mark: list.chosen.includes(value) ? "check" : ""
                            pulsing: list.waiting === value
                            highlighted: list.lit === value
                            onHovered: list.lit = value
                            onClicked: list.toggle(value)
                        }
                    }
                }
            }
        }
        Label {
            visible: list.entries.length === 0
            width: parent.width
            height: 40
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            text: `No ${list.noun} matches “${filter.text.trim()}”`
            font.pixelSize: Theme.fs(13)
            color: Theme.tok.fgFaint
        }
    }
    ScrollMark {
        x: list.pad
        y: flick.y
        width: flick.width
        height: flick.height
        view: flick
    }
}
