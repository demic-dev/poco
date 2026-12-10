import QtQuick
import qs
import qs.kit

// The open list of a picker (board GGalleryControls › Picker): the options in a panel, the
// current one marked. ↑↓ and Home/End move, ↵ or Space chooses, a letter jumps to the next
// option starting with it, Esc closes. Over 8 options it scrolls.
Surface {
    id: list

    // [[label, value, sub, reason?]]: an option with a reason can't be chosen.
    required property var choices
    property var value
    // The row it belongs to. "over" puts the current option on the row's middle with the list's
    // right edge on the row's, so nothing jumps; "below" puts the list under the row.
    property Item anchorItem: null
    // What the list stays inside, 8 px from its edges.
    property Item bounds: null
    property string placement: "over"
    readonly property int maxRows: 8
    readonly property int pad: 6
    readonly property int current: choices.findIndex(c => c[1] === value)
    property int lit: -1
    signal chosen(var value)
    signal closed

    radius: Theme.tok.rPanel
    // Over a row of text, so no see-through.
    body.color: Qt.alpha(Theme.tok.surface, 1)
    width: Math.max(200, column.implicitWidth + 2 * pad)
    height: Math.min(column.implicitHeight, maxRows * 32) + 2 * pad
    activeFocusOnTab: false
    focus: true

    // Where the middle of option `i` lies from the top of the list, as it is scrolled.
    function centreOf(i) {
        return pad + i * 32 + 16 - flick.contentY;
    }
    function usable(i) {
        return i >= 0 && i < choices.length && !(choices[i][3] ?? "");
    }
    function move(from, by) {
        for (let i = from + by; i >= 0 && i < choices.length; i += by)
            if (usable(i))
                return i;
        return from;
    }
    function reveal() {
        const top = lit * 32;
        if (top < flick.contentY)
            flick.contentY = top;
        else if (top + 32 > flick.contentY + flick.height)
            flick.contentY = top + 32 - flick.height;
    }
    function choose(i) {
        if (usable(i))
            chosen(choices[i][1]);
    }

    function place() {
        if (!anchorItem || !bounds)
            return;
        const at = anchorItem.mapToItem(bounds, 0, 0);
        const wantX = placement === "over" ? at.x + anchorItem.width - 12 - width : at.x;
        const wantY = placement === "over" ? at.y + anchorItem.height / 2 - centreOf(Math.max(0, current)) : at.y + anchorItem.height;
        x = Math.max(8, Math.min(bounds.width - 8 - width, wantX));
        y = Math.max(8, Math.min(bounds.height - 8 - height, wantY));
    }

    Component.onCompleted: {
        lit = usable(current) ? current : move(-1, 1);
        flick.contentY = Math.max(0, Math.min(flick.contentHeight - flick.height, current * 32 - flick.height / 2 + 16));
        place();
        forceActiveFocus();
    }
    Keys.onShortcutOverride: e => {
        if (e.key === Qt.Key_Escape)
            e.accepted = true;
    }
    Keys.onPressed: e => {
        if (e.key === Qt.Key_Escape) {
            closed();
        } else if (e.key === Qt.Key_Down || e.key === Qt.Key_Up) {
            lit = move(lit, e.key === Qt.Key_Down ? 1 : -1);
            reveal();
        } else if (e.key === Qt.Key_Home || e.key === Qt.Key_End) {
            lit = e.key === Qt.Key_Home ? move(-1, 1) : move(choices.length, -1);
            reveal();
        } else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter || e.key === Qt.Key_Space) {
            choose(lit);
        } else if (e.text.length === 1 && e.text.trim() !== "" && !(e.modifiers & ~Qt.ShiftModifier)) {
            const at = (from, to) => {
                for (let i = from; i < to; i++)
                    if (usable(i) && choices[i][0].toLowerCase().startsWith(e.text.toLowerCase()))
                        return i;
                return -1;
            };
            const next = at(lit + 1, choices.length);
            const found = next >= 0 ? next : at(0, lit);
            if (found >= 0) {
                lit = found;
                reveal();
            }
        } else if (e.key !== Qt.Key_Tab && e.key !== Qt.Key_Backtab) {
            return;
        }
        e.accepted = true;
    }

    Flickable {
        id: flick

        x: list.pad
        y: list.pad
        width: list.width - 2 * list.pad
        height: list.height - 2 * list.pad
        contentHeight: column.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        Fling { view: flick }

        Column {
            id: column

            width: flick.width

            Repeater {
                model: list.choices

                PickOption {
                    required property var modelData
                    required property int index

                    width: column.width
                    label: modelData[0]
                    reason: modelData[3] ?? ""
                    disabled: reason !== ""
                    mark: modelData[1] === list.value ? "check" : ""
                    highlighted: index === list.lit
                    onHovered: list.lit = index
                    onClicked: list.choose(index)
                }
            }
        }
    }
    ScrollMark {
        x: list.pad
        y: list.pad
        width: flick.width
        height: flick.height
        view: flick
    }
}
