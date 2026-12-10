import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.kit

// Pairing a phone (board HContinuity): `poco ui surface=pair`, "Pair a phone" in the palette
// or Settings › Phone. Three steps: phones found nearby (↑↓, ↵ pairs), the same code on both
// (↵ pairs, Esc rejects), then what to share (↵ or Space switches, Esc done). pocod drives the steps
// through Tether: `phone.nearby` starts a Bluetooth search, and the list is Pocod.phone.nearby
// (iPhones asking over Wi-Fi, and iPhones BlueZ sees). After `phone.pair` come {"event":
// "phone","step":"verify","code"} (Bluetooth only: a Wi-Fi request was already accepted on
// the phone), {"step":"paired"}, or {"step":"failed","why"}.
PanelWindow {
    id: root

    property bool open: false
    // "nearby", "verify" or "done".
    property string step: "nearby"
    readonly property var phones: Pocod.phone.nearby
    property int selected: 0
    // The phone the selection is on, and the one being paired: the list changes while the
    // Bluetooth search runs, so both follow the phone, not its row.
    property string chosen: ""
    property string pairing: ""
    property string name: ""
    property string code: ""
    property string why: ""
    // Clipboard starts off: it's the one that surprises people.
    property var share: ({ notifications: true, messages: true, clipboard: false, files: true })

    readonly property bool glass: Theme.skin === "glass"
    readonly property var shareRows: [["bell", "Notifications", "notifications"], ["note", "Messages", "messages"], ["clipboard", "Clipboard", "clipboard"], ["upload", "Files", "files"]]
    readonly property color chip: Theme.dark ? Qt.rgba(1, 1, 1, glass ? .1 : .07) : Qt.rgba(1, 1, 1, .7)
    readonly property color goBg: glass ? Theme.tok.accent : Theme.tok.fg
    readonly property color goFg: glass ? Theme.tok.onAccent : (Theme.dark ? "#16171A" : "#F2F2F3")

    function show() {
        open = true;
        step = "nearby";
        selected = 0;
        chosen = "";
        pairing = "";
        why = "";
        share = { notifications: true, messages: true, clipboard: false, files: true };
        sheet.forceActiveFocus();
        Pocod.call("phone.nearby", {}, r => {
            if (r.why || r.error)
                root.why = (r.why ?? r.error) + ".";
        });
    }

    function pick(i) {
        selected = i;
        chosen = phones[i]?.id ?? "";
    }

    function pair(i) {
        const p = phones[i];
        if (!p || pairing !== "")
            return;
        pick(i);
        name = p.name;
        pairing = p.id;
        why = "";
        Pocod.call("phone.pair", { id: p.id }, r => {
            if (r.error) {
                root.why = r.error + ".";
                root.pairing = "";
            }
        });
    }

    onPhonesChanged: {
        const i = phones.findIndex(p => p.id === chosen);
        if (step === "nearby" && i >= 0)
            selected = i;
    }

    function answer(accept) {
        Pocod.call(accept ? "phone.accept" : "phone.reject", {});
        if (!accept)
            step = "nearby";
    }

    function finish() {
        Pocod.call("phone.share", share);
        open = false;
    }

    function flip(i) {
        const k = shareRows[i][2];
        share = Object.assign({}, share, { [k]: !share[k] });
    }

    anchors.top: true
    margins.top: 220
    implicitWidth: 400 + 120
    implicitHeight: sheet.height + 60
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    visible: open
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "poco-pair"
    WlrLayershell.keyboardFocus: open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    mask: Region {
        item: sheet
    }
    BackgroundEffect.blurRegion: Region {
        item: sheet
        radius: sheet.radius
    }

    Connections {
        target: Pocod

        function onEvent(msg) {
            if (msg.event === "ui" && msg.surface === "pair") {
                root.show();
            } else if (msg.event === "phone" && root.open) {
                root.code = msg.code ?? "";
                root.why = msg.why ? msg.why : "";
                root.pairing = "";
                root.selected = 0;
                root.step = msg.step === "paired" ? "done" : msg.step === "verify" ? "verify" : "nearby";
            }
        }
    }

    Surface {
        id: sheet

        x: 60
        width: 400
        height: 50 + body.implicitHeight + 32
        radius: root.glass ? 20 : 24
        focus: true
        activeFocusOnTab: root.step !== "verify"
        Keys.onPressed: e => {
            const k = e.key, enter = k === Qt.Key_Return || k === Qt.Key_Enter;
            const count = root.step === "nearby" ? root.phones.length : root.shareRows.length;
            if (k === Qt.Key_Escape && root.step === "verify")
                root.answer(false);
            else if (k === Qt.Key_Escape && root.step === "done")
                root.finish();
            else if (k === Qt.Key_Escape)
                root.open = false;
            else if (k === Qt.Key_Up && root.step === "nearby")
                root.pick(Math.max(0, root.selected - 1));
            else if (k === Qt.Key_Down && root.step === "nearby")
                root.pick(Math.min(count - 1, root.selected + 1));
            else if (k === Qt.Key_Up)
                root.selected = Math.max(0, root.selected - 1);
            else if (k === Qt.Key_Down)
                root.selected = Math.min(count - 1, root.selected + 1);
            else if (enter && root.step === "nearby")
                root.pair(root.selected);
            else if (enter && root.step === "verify")
                root.answer(true);
            else if ((enter || k === Qt.Key_Space) && root.step === "done")
                root.flip(root.selected);
            else
                return;
            e.accepted = true;
        }

        Row {
            x: 16
            height: 50
            spacing: 10

            Icon {
                anchors.verticalCenter: parent.verticalCenter
                icon: "phone"
                size: 16
                color: Theme.tok.fgMuted
            }
            Label {
                anchors.verticalCenter: parent.verticalCenter
                text: root.step === "verify" ? "Pair with " + root.name : root.step === "done" ? root.name + " is paired" : "Pair a phone"
                font.pixelSize: Theme.fs(14)
                font.weight: root.glass ? Font.Bold : Font.DemiBold
            }
        }
        Rectangle {
            y: 50
            width: parent.width
            height: 1
            color: Theme.tok.line
        }

        Column {
            id: body

            x: 16
            y: 50 + 16
            width: parent.width - 32
            spacing: 14

            Label {
                visible: root.step !== "done"
                width: parent.width
                text: root.step === "verify" ? "Check that " + root.name + " shows the same code." : "Open KDE Connect on Android or Tether on iPhone, on the same Wi-Fi."
                wrapMode: Text.Wrap
                elide: Text.ElideNone
                font.pixelSize: Theme.fs(13)
                lineHeight: 19
                lineHeightMode: Text.FixedHeight
                color: Theme.tok.fgMuted
            }

            // Found nearby.
            Rectangle {
                visible: root.step === "nearby" && root.phones.length > 0
                width: parent.width
                height: nearbyList.implicitHeight
                radius: Theme.tok.radiusRow
                color: Theme.tok.bgField

                Column {
                    id: nearbyList

                    width: parent.width

                    Repeater {
                        model: root.phones

                        Rectangle {
                            required property var modelData
                            required property int index

                            width: parent.width
                            height: 56
                            radius: Theme.tok.radiusRow
                            color: root.selected === index ? Theme.tok.selFill : "transparent"
                            border.width: root.selected === index ? 1 : 0
                            border.color: Theme.tok.selRing

                            Icon {
                                x: 14
                                anchors.verticalCenter: parent.verticalCenter
                                icon: "phone"
                                size: 17
                                color: Theme.tok.fgMuted
                            }
                            Column {
                                x: 43
                                anchors.verticalCenter: parent.verticalCenter

                                Label {
                                    text: modelData.name
                                }
                                Label {
                                    text: modelData.via
                                    font.pixelSize: Theme.fs(12)
                                    color: Theme.tok.fgFaint
                                }
                            }
                            Pill {
                                anchors.right: parent.right
                                anchors.rightMargin: 8
                                anchors.verticalCenter: parent.verticalCenter
                                height: 36
                                label: root.pairing === modelData.id ? "Pairing…" : "Pair"
                                busy: root.pairing === modelData.id
                                onClicked: root.pair(index)
                            }
                        }
                    }
                }
            }

            // Why nothing is listed, as disabled features say it everywhere.
            Row {
                visible: root.step === "nearby" && root.why !== ""
                spacing: 8

                Icon {
                    anchors.verticalCenter: parent.verticalCenter
                    icon: "alert"
                    size: 14
                    color: Theme.tok.fgFaint
                }
                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.why
                    font.pixelSize: Theme.fs(12)
                    color: Theme.tok.fgMuted
                }
            }

            // Same code on both.
            Rectangle {
                visible: root.step === "verify"
                width: parent.width
                height: codeLabel.implicitHeight + 40
                radius: Theme.tok.radiusRow
                color: Theme.tok.bgField

                Label {
                    id: codeLabel

                    anchors.centerIn: parent
                    text: root.code
                    font.family: Theme.tok.fontMono
                    font.pixelSize: Theme.fs(26)
                    font.weight: Font.Medium
                    font.letterSpacing: 26 * .12
                }
            }
            Row {
                visible: root.step === "verify"
                spacing: 10

                Pill {
                    width: (body.width - 10) / 2
                    height: 44
                    label: "Reject"
                    fill: Theme.tok.bgField
                    onClicked: root.answer(false)
                }
                Pill {
                    width: (body.width - 10) / 2
                    height: 44
                    label: "Pair"
                    go: true
                    onClicked: root.answer(true)
                }
            }

            // Pick what to share.
            Rectangle {
                visible: root.step === "done"
                width: parent.width
                height: shareList.implicitHeight
                radius: Theme.tok.radiusRow
                color: Theme.tok.bgField

                Column {
                    id: shareList

                    width: parent.width

                    Repeater {
                        model: root.shareRows

                        Rectangle {
                            required property var modelData
                            required property int index
                            readonly property bool on: root.share[modelData[2]]

                            width: parent.width
                            height: 48
                            radius: Theme.tok.radiusRow
                            color: "transparent"
                            border.width: root.selected === index ? 1 : 0
                            border.color: Theme.tok.selRing

                            Hit {
                                anchors.fill: parent
                                onClicked: {
                                    root.selected = index;
                                    root.flip(index);
                                }
                            }
                            Rectangle {
                                visible: index < root.shareRows.length - 1
                                anchors.bottom: parent.bottom
                                width: parent.width
                                height: 1
                                color: Theme.tok.line
                            }
                            Icon {
                                x: 14
                                anchors.verticalCenter: parent.verticalCenter
                                icon: modelData[0]
                                size: 15
                                color: Theme.tok.fgMuted
                            }
                            Label {
                                x: 41
                                anchors.verticalCenter: parent.verticalCenter
                                text: modelData[1]
                            }
                            Rectangle {
                                anchors.right: parent.right
                                anchors.rightMargin: 14
                                anchors.verticalCenter: parent.verticalCenter
                                width: 34
                                height: 20
                                radius: 10
                                color: parent.on ? (root.glass ? Theme.tok.accent : Theme.tok.fg) : Theme.tok.lineStrong

                                Rectangle {
                                    x: parent.parent.on ? parent.width - width - 2 : 2
                                    y: 2
                                    width: 16
                                    height: 16
                                    radius: 8
                                    color: "#FFFFFF"
                                }
                            }
                        }
                    }
                }
            }
            Pill {
                visible: root.step === "done"
                width: parent.width
                height: 44
                label: "Done"
                go: true
                onClicked: root.finish()
            }
        }
    }

    component Pill: Rectangle {
        id: pill

        property string label
        property bool go: false
        property bool busy: false
        property color fill: root.chip

        signal clicked

        width: pillLabel.implicitWidth + 28
        radius: height / 2
        color: go ? root.goBg : fill
        activeFocusOnTab: true
        Keys.onPressed: e => {
            if (e.key === Qt.Key_Space || e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
                pill.clicked();
                e.accepted = true;
            }
        }

        Hit {
            anchors.fill: parent
            onClicked: pill.clicked()
        }
        // Waiting on the phone: the outline travels round the button.
        Busy {
            anchors.fill: parent
            radius: pill.radius
            running: pill.busy
        }
        Label {
            id: pillLabel

            anchors.centerIn: parent
            text: pill.label
            font.pixelSize: Theme.fs(pill.height > 40 ? 14 : 13)
            font.weight: pill.go ? Font.Bold : Font.DemiBold
            color: pill.go ? root.goFg : Theme.tok.fg
        }
        FocusRing {}
    }
}
