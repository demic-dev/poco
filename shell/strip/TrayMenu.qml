import QtQuick
import Quickshell
import qs
import qs.kit

// An app's own menu (board HBarExpand): the app supplies the items over dbusmenu and poco
// draws them. → or ↵ opens a submenu in place, ← goes back.
Surface {
    id: root

    property var item: null
    // Submenus entered, innermost last.
    property var path: []
    property int selected: 0

    readonly property var entries: opener.children.values
    readonly property var current: entries[selected] ?? null

    signal done

    function reset(item) {
        root.item = item;
        path = [];
        selected = first(0, 1);
    }

    // The next entry from `from` in direction `by` that isn't a separator.
    function first(from, by) {
        for (let i = from; i >= 0 && i < entries.length; i += by)
            if (!entries[i].isSeparator && entries[i].enabled)
                return i;
        return selected;
    }

    function move(by) {
        selected = first(selected + by, by);
    }

    function enter() {
        if (!current?.hasChildren)
            return false;
        path = path.concat(current);
        selected = first(0, 1);
        return true;
    }

    function back() {
        if (path.length === 0)
            return false;
        path = path.slice(0, -1);
        selected = first(0, 1);
        return true;
    }

    function activate() {
        if (!current || enter())
            return;
        current.triggered();
        done();
    }

    width: 290
    height: column.implicitHeight + 16
    radius: 20

    QsMenuOpener {
        id: opener

        menu: root.path.length > 0 ? root.path[root.path.length - 1] : root.item?.menu ?? null
    }

    Column {
        id: column

        x: 8
        y: 8
        width: parent.width - 16
        spacing: 2

        Item {
            width: parent.width
            height: 40

            AppIcon {
                x: 10
                anchors.verticalCenter: parent.verticalCenter
                source: root.item?.icon ?? ""
                fallback: "cube"
                size: 16
                color: Theme.tok.fg
            }
            Label {
                x: 36
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - 46 - status.implicitWidth
                text: root.path.length > 0 ? root.path[root.path.length - 1].text.replace(/_/g, "") : (root.item?.title || root.item?.id || "")
                font.weight: Font.DemiBold
            }
            Label {
                id: status

                anchors.right: parent.right
                anchors.rightMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                text: root.path.length === 0 && root.item?.tooltipTitle !== root.item?.title ? root.item?.tooltipTitle ?? "" : ""
                font.pixelSize: 12
                color: Theme.tok.fgFaint
            }
        }

        Repeater {
            model: opener.children

            Item {
                id: entry

                required property var modelData
                required property int index
                readonly property bool isSelected: root.selected === index

                width: column.width
                height: modelData.isSeparator ? 9 : 38

                Rectangle {
                    visible: entry.modelData.isSeparator
                    x: 10
                    y: 4
                    width: parent.width - 20
                    height: 1
                    color: Theme.tok.line
                }

                Rectangle {
                    visible: !entry.modelData.isSeparator
                    anchors.fill: parent
                    radius: 12
                    color: entry.isSelected ? Theme.tok.selFill : "transparent"
                    border.width: entry.isSelected ? 1.5 : 0
                    border.color: Theme.tok.selRing
                    opacity: entry.modelData.enabled ? 1 : 0.5

                    Label {
                        x: 10
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - 40
                        // dbusmenu marks the mnemonic with an underscore.
                        text: entry.modelData.text.replace(/_(?!_)/g, "").replace(/__/g, "_")
                        font.pixelSize: 13
                    }
                    Icon {
                        anchors.right: parent.right
                        anchors.rightMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        visible: entry.modelData.checkState === Qt.Checked && !entry.modelData.hasChildren
                        icon: "check"
                        size: 14
                        color: Theme.tok.fgMuted
                    }
                    Label {
                        anchors.right: parent.right
                        anchors.rightMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        text: entry.modelData.hasChildren ? "›" : entry.isSelected ? "↵" : ""
                        font.pixelSize: 12
                        color: Theme.tok.fgFaint
                    }

                    MouseArea {
                        anchors.fill: parent
                        enabled: entry.modelData.enabled
                        onClicked: {
                            root.selected = entry.index;
                            root.activate();
                        }
                    }
                }
            }
        }
    }
}
