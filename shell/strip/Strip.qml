import QtQuick
import Quickshell
import Quickshell.Wayland
import qs
import qs.kit

// The peek strip and the panel it opens into (boards HNotify, HBarExpand). Hidden by
// default: touching the top edge or `poco ui surface=peek` (mod+b) peeks, and it goes when
// the pointer leaves. A segment, or `poco ui surface=panel column=…` (mod+n), expands it.
// Only the expanded panel and the tray popups take the keyboard.
PanelWindow {
    id: root

    readonly property string mode: Pocod.config.strip?.mode ?? "hidden"
    property bool peeking: false
    // "", a panel column ("notifications", "calendar"), "tray", "menu", "privacy" or "section",
    // the popup a status icon opens.
    property string open: ""
    property real menuX: 0

    readonly property var columns: ["notifications", "calendar", "controls"]
    // Where the pointer last was over the panel's columns.
    property point pointer: Qt.point(-1, -1)
    readonly property bool panelOpen: columns.includes(open)
    readonly property bool volumeShown: open === "controls" && controls.showsVolume || open === "section" && section.showsVolume
    // Kept shown while a window that opened from it is open (the player, from its chip).
    property bool held: false
    // The pointer is on the strip.
    readonly property bool pointed: barHover.hovered
    readonly property bool shown: mode === "always" || peeking || held || open !== ""
    // The panel's columns share its width in these parts, notifications widest.
    readonly property var weights: [1.6, 0.95, 0.9]
    readonly property real weightSum: weights[0] + weights[1] + weights[2]
    // As tall as the tallest column wants, within bounds: the list scrolls past the top one.
    readonly property real bodyHeight: Math.max(420, Math.min(640, Math.max(notifications.implicitHeight, calendar.implicitHeight, controls.implicitHeight) + 32))
    readonly property real barHeight: panelOpen ? 40 + bodyHeight + 44 : 40

    // A right click on the strip opens the column under the pointer, or closes the panel.
    function columnAt(x) {
        const at = x / bar.width * weightSum;
        return at < weights[0] ? "notifications" : at < weights[0] + weights[1] ? "calendar" : "controls";
    }

    function setOpen(what) {
        open = what;
        if (what === "notifications")
            Pocod.call("notif.read", {});
        if (what !== "")
            keys.forceActiveFocus();
        if (what !== "controls")
            controls.reset();
        if (what !== "section")
            section.reset();
    }

    // The status icon's part of Controls under it; the same icon again closes it.
    function openSection(id, x) {
        const same = open === "section" && section.opened === id;
        setOpen("");
        if (same)
            return;
        menuX = x;
        section.opened = id;
        section.open(id);
        setOpen("section");
    }

    function toggleColumn(name) {
        setOpen(open === name ? "" : name);
    }

    function stepColumn(by) {
        setOpen(columns[(columns.indexOf(open) + by + columns.length) % columns.length]);
    }

    function openMenu(item, x) {
        menu.reset(item);
        menuX = x;
        setOpen("menu");
    }

    // ponytail: the first screen only; follow niri's focused output once a second display matters.
    screen: Quickshell.screens[0]
    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "poco-strip"
    WlrLayershell.keyboardFocus: open !== "" ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    // Hidden, only the top edge takes the pointer; open, everything does, so a click outside closes.
    mask: Region {
        item: root.open !== "" ? veil : root.shown ? bar : edge
    }
    BackgroundEffect.blurRegion: Region {
        x: bar.x
        y: bar.y
        width: root.shown ? bar.width : 0
        height: bar.height
        radius: bar.radius

        Region {
            item: root.open === "tray" ? trayList : root.open === "menu" ? menu : root.open === "privacy" ? privacyList : root.open === "section" ? sectionPopup : null
            radius: Theme.tok.rBox
        }
    }

    Connections {
        target: Pocod

        function onEvent(msg) {
            if (msg.event !== "ui")
                return;
            if (msg.surface === "peek") {
                root.peeking = !root.peeking;
                if (root.peeking)
                    leaveTimer.restart();
            } else if (msg.surface === "panel") {
                root.toggleColumn(msg.column ?? "notifications");
            }
        }
    }

    // Peeking from a key stays for peek.event.hold; from the pointer, until it leaves.
    Timer {
        id: leaveTimer

        interval: Theme.tok.peekEventHold
        onTriggered: if (!barHover.hovered)
            root.peeking = false
    }

    Timer {
        id: hoverTimer

        interval: 300
        onTriggered: if (!barHover.hovered && !edgeHover.hovered)
            root.peeking = false
    }

    Rectangle {
        id: veil

        anchors.fill: parent
        color: root.panelOpen ? Theme.tok.veil : "transparent"

        Behavior on color {
            ColorAnimation {
                duration: Theme.ms("slow")
            }
        }

        MouseArea {
            anchors.fill: parent
            enabled: root.open !== ""
            onClicked: root.setOpen("")
        }
    }

    Item {
        id: edge

        width: parent.width
        height: 1

        HoverHandler {
            id: edgeHover

            onHoveredChanged: if (hovered)
                root.peeking = true
        }
    }

    Surface {
        id: bar

        x: 12
        y: root.shown ? 12 : 12 - Theme.px(8)
        width: parent.width - 24
        height: root.barHeight
        radius: root.panelOpen ? Theme.tok.rPanel : 20

        Behavior on radius {
            NumberAnimation {
                duration: Theme.ms(root.panelOpen ? "slow" : "base")
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.tok.curveStandard
            }
        }
        opacity: root.shown ? 1 : 0
        visible: opacity > 0

        Behavior on y {
            NumberAnimation {
                duration: root.shown ? Theme.ms("base") : Theme.ms("quick")
                easing.type: Easing.BezierSpline
                easing.bezierCurve: root.shown ? Theme.tok.curveEnter : Theme.tok.curveExit
            }
        }
        Behavior on opacity {
            NumberAnimation {
                duration: root.shown ? Theme.ms("base") : Theme.ms("quick")
            }
        }
        Behavior on height {
            NumberAnimation {
                duration: Theme.ms(root.panelOpen ? "slow" : "base")
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.tok.curveStandard
            }
        }

        // A click on the open panel's empty space stays here instead of reaching the veil,
        // which closes it; a right click on the strip's row opens or closes the panel.
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            onClicked: m => {
                if (m.button === Qt.RightButton && m.y < 40)
                    root.setOpen(root.panelOpen ? "" : root.columnAt(m.x));
            }
        }

        HoverHandler {
            id: barHover

            onHoveredChanged: if (!hovered)
                hoverTimer.restart()
        }

        Header {
            id: header

            width: parent.width
            open: root.open
            onColumn: name => root.toggleColumn(name)
            onTrayList: root.setOpen(root.open === "tray" ? "" : "tray")
            onTrayMenu: (item, x) => root.openMenu(item, x)
            onPrivacy: x => {
                root.menuX = x;
                root.setOpen(root.open === "privacy" ? "" : "privacy");
            }
            onSection: (id, x) => root.openSection(id, x)
        }

        Item {
            id: panel

            y: 40
            width: parent.width
            height: parent.height - 40
            clip: true
            visible: root.panelOpen
            // Content fades in after the height has started to grow.
            opacity: root.panelOpen ? 1 : 0

            Behavior on opacity {
                SequentialAnimation {
                    PauseAnimation {
                        duration: root.panelOpen ? 60 : 0
                    }
                    NumberAnimation {
                        duration: Theme.ms("base")
                    }
                }
            }

            Rectangle {
                width: parent.width
                height: 1
                color: Theme.tok.line
            }

            Row {
                y: 1
                height: root.bodyHeight

                PanelColumn {
                    name: "notifications"
                    width: panel.width * root.weights[0] / root.weightSum

                    NotificationsColumn {
                        id: notifications

                        focused: root.open === "notifications"

                        anchors.fill: parent
                        anchors.margins: 16
                    }
                }
                Rectangle {
                    width: 1
                    height: parent.height
                    color: Theme.tok.line
                }
                PanelColumn {
                    name: "calendar"
                    width: panel.width * root.weights[1] / root.weightSum - 1

                    CalendarColumn {
                        id: calendar

                        x: 16
                        y: 16
                        width: parent.width - 32
                    }
                }
                Rectangle {
                    width: 1
                    height: parent.height
                    color: Theme.tok.line
                }
                PanelColumn {
                    name: "controls"
                    width: panel.width * root.weights[2] / root.weightSum - 1

                    ControlsColumn {
                        id: controls

                        focused: root.open === "controls"

                        x: 16
                        y: 16
                        width: parent.width - 32
                        height: parent.height - 32
                        onLeave: root.setOpen("calendar")
                        onRefocus: keys.forceActiveFocus()
                        onClose: root.setOpen("")
                    }
                }
            }

            Rectangle {
                y: parent.height - 44
                width: parent.width
                height: 1
                color: Theme.tok.line
            }

            Row {
                x: 18
                y: parent.height - 44
                height: 44
                spacing: 16

                Repeater {
                    model: [["←→", "column"], ["↑↓", "move"], ["tab", "next column"], ["esc", "close"], ["mod+n", "notifications"], ["mod+c", "controls"]]

                    Row {
                        required property var modelData

                        anchors.verticalCenter: parent.verticalCenter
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
            }
        }
    }

    TrayList {
        id: trayList

        x: parent.width - 12 - width
        y: 12 + 40 + 8
        visible: root.open === "tray"
        shownIds: header.shownIds
        onMenu: item => root.openMenu(item, x + width - 26)
        onDone: root.setOpen("")
    }

    TrayMenu {
        id: menu

        x: Math.max(12, Math.min(root.menuX + 26 - width, parent.width - 12 - width))
        y: 12 + 40 + 8
        visible: root.open === "menu"
        onDone: root.setOpen("")
    }

    PrivacyList {
        id: privacyList

        x: Math.max(12, Math.min(root.menuX - width, parent.width - 12 - width))
        y: 12 + 40 + 8
        visible: root.open === "privacy"
    }

    Surface {
        id: sectionPopup

        x: Math.max(12, Math.min(root.menuX - width / 2, parent.width - 12 - width))
        y: 12 + 40 + 8
        width: Theme.tok.ccWidth
        // As tall as its list, up to 500 px (Espresso's list fits whole); past that it scrolls.
        height: Math.min(section.implicitHeight + 32, 500, parent.height - y - 24)
        visible: root.open === "section"

        ControlsColumn {
            id: section

            // The icon's id ("wifi", "volume", …), so a second click closes the popup.
            property string opened

            single: true
            x: 16
            y: 16
            width: parent.width - 32
            height: parent.height - 32
            onRefocus: keys.forceActiveFocus()
            onClose: root.setOpen("")
        }
    }

    Item {
        id: keys

        focus: true

        Keys.onPressed: event => {
            const shift = event.modifiers & Qt.ShiftModifier;
            const column = root.open === "controls" ? controls : root.open === "section" ? section : null;
            if (column && column.key(event)) {
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_Escape) {
                if (!(root.open === "menu" && menu.back()) && !(column && column.back()))
                    root.setOpen("");
            } else if (root.open === "menu") {
                if (event.key === Qt.Key_Up)
                    menu.move(-1);
                else if (event.key === Qt.Key_Down)
                    menu.move(1);
                else if (event.key === Qt.Key_Right)
                    menu.enter();
                else if (event.key === Qt.Key_Left)
                    menu.back();
                else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
                    menu.activate();
            } else if (root.open === "tray") {
                if (event.key === Qt.Key_Up)
                    trayList.move(-1);
                else if (event.key === Qt.Key_Down)
                    trayList.move(1);
                else if (event.key === Qt.Key_Right && trayList.current)
                    root.openMenu(trayList.current, trayList.x + trayList.width - 26);
                else if (event.key === Qt.Key_H)
                    trayList.toggle();
                else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
                    trayList.activate();
            } else if (root.panelOpen) {
                if (event.key === Qt.Key_Backtab || (event.key === Qt.Key_Tab && shift) || event.key === Qt.Key_Left)
                    root.stepColumn(-1);
                else if (event.key === Qt.Key_Tab || (event.key === Qt.Key_Right && !(root.open === "notifications" && notifications.openGroup())))
                    root.stepColumn(1);
                else if (root.open !== "notifications")
                    return;
                else if (event.key === Qt.Key_Up)
                    notifications.move(-1);
                else if (event.key === Qt.Key_Down)
                    notifications.move(1);
                else if (event.key === Qt.Key_Backspace && shift)
                    Pocod.call("notif.clear", {});
                else if (event.key === Qt.Key_Backspace)
                    notifications.dismiss();
                else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                    notifications.activate();
                    root.setOpen("");
                }
            }
            event.accepted = true;
        }
    }

    // A panel column. The one the keys act on has a faint fill and a short line on top: tinted
    // in Glass, neutral in Calm, which never puts colour behind text.
    component PanelColumn: Item {
        id: column

        property string name
        readonly property bool focused: root.open === name

        height: parent.height

        // The keys follow the pointer into a column, once it moves: a panel opening under a
        // resting pointer keeps the column its key asked for. Leaving Controls this way keeps its
        // open list, unlike ←→, so a stray move doesn't drop a half-typed password.
        HoverHandler {
            onPointChanged: {
                const p = point.scenePosition;
                const moved = root.pointer.x >= 0 && (p.x !== root.pointer.x || p.y !== root.pointer.y);
                root.pointer = p;
                if (!moved || column.focused || !root.panelOpen)
                    return;
                root.open = column.name;
                if (column.name === "notifications")
                    Pocod.call("notif.read", {});
            }
        }

        Rectangle {
            anchors.fill: parent
            color: column.focused ? (Theme.skin === "glass" ? Qt.alpha(Theme.tok.accent, Theme.dark ? .06 : .05) : (Theme.dark ? Qt.rgba(1, 1, 1, .03) : Theme.rgba(20, 22, 28, .025))) : "transparent"

            Behavior on color {
                ColorAnimation {
                    duration: Theme.ms("base")
                }
            }
        }
        Rectangle {
            x: 16
            width: parent.width - 32
            height: 2
            radius: 1
            color: Theme.tok.selRing
            opacity: column.focused ? 1 : 0

            Behavior on opacity {
                NumberAnimation {
                    duration: Theme.ms("base")
                }
            }
        }
    }
}
