import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import qs.kit

// The inspector's card (board HCustomize): the piece's name, the file and line of its setting,
// the component that draws it and where its data comes from. ↵ opens the file in nvim;
// Override copies the component into ~/.config/poco/override; Reset puts the shipped one and
// the default setting back. Esc stops inspecting.
PanelWindow {
    id: root

    readonly property var piece: Inspect.picked
    property var where: null
    property bool overridden: false

    anchors {
        top: true
        left: true
        right: true
    }
    implicitHeight: 360
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    visible: Inspect.on
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "poco-palette"
    WlrLayershell.keyboardFocus: Inspect.on ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
    mask: Region {
        item: root.piece ? card : hint
    }
    BackgroundEffect.blurRegion: Region {
        item: root.piece ? card.body : hint.body
        radius: root.piece ? card.radius : hint.radius
    }

    onPieceChanged: {
        where = null;
        overridden = false;
        if (!piece)
            return;
        if (piece.setting)
            Pocod.call("config.where", { key: piece.setting }, reply => root.where = reply);
        Pocod.call("override.list", {}, reply => root.overridden = (reply.items ?? []).includes(piece.drawnBy));
        keys.forceActiveFocus();
    }

    function value(key) {
        return key.split(".").reduce((v, k) => v?.[k], Pocod.config);
    }
    function openFile() {
        const file = root.where?.line ? root.where.file : root.overridden ? Pocod.overrideDir + "/" + piece.drawnBy : Quickshell.shellDir + "/" + piece.drawnBy;
        Pocod.call("launch", { argv: ["xdg-terminal-exec", "nvim"].concat(root.where?.line ? ["+" + root.where.line] : [], [file]) });
        Inspect.stop();
    }

    Item {
        id: keys

        focus: true
        Keys.onPressed: event => {
            if (event.key === Qt.Key_Escape)
                Inspect.stop();
            else if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && root.piece)
                root.openFile();
        }
    }

    // While nothing is picked: what to do.
    Surface {
        id: hint

        visible: !root.piece
        x: (parent.width - width) / 2
        y: 64
        width: hintRow.implicitWidth + 28
        height: 36
        radius: 18

        Row {
            id: hintRow

            anchors.centerIn: parent
            spacing: 8

            Icon {
                anchors.verticalCenter: parent.verticalCenter
                icon: "eye"
                size: 14
                color: Theme.tok.fgMuted
            }
            Label {
                anchors.verticalCenter: parent.verticalCenter
                text: "Point at any piece of poco"
                font.pixelSize: Theme.fs(13)
                font.weight: Font.DemiBold
            }
            Key {
                anchors.verticalCenter: parent.verticalCenter
                keys: "esc"
            }
        }
    }

    Surface {
        id: card

        visible: !!root.piece
        x: Math.max(12, Math.min(parent.width - width - 12, (root.piece?.x ?? parent.width / 2) - width / 2))
        y: Math.max(64, Math.min((root.piece?.y ?? 0) + 10, parent.height - height - 12))
        width: 420
        height: cardCol.implicitHeight + 28
        radius: 16

        Column {
            id: cardCol

            x: 14
            y: 14
            width: parent.width - 28
            spacing: 12

            RowLayout {
                width: parent.width
                spacing: 8

                Label {
                    Layout.fillWidth: true
                    text: root.piece?.name ?? ""
                    font.pixelSize: Theme.fs(14)
                    font.weight: Font.Bold
                }
                DevMark {}
                Key {
                    keys: "mod+shift+i"
                }
            }
            GridLayout {
                width: parent.width
                columns: 2
                columnSpacing: 14
                rowSpacing: 6

                Repeater {
                    model: {
                        const p = root.piece;
                        if (!p)
                            return [];
                        const rows = [];
                        if (p.setting) {
                            rows.push(["File", root.where?.line ? `${root.where.file.replace(Quickshell.env("HOME"), "~")}:${root.where.line}` : "the default, not in config.toml"]);
                            rows.push(["Setting", `${p.setting} = ${JSON.stringify(root.value(p.setting))}`]);
                        }
                        rows.push(["Drawn by", `${p.drawnBy} (${root.overridden ? "your override" : "shipped"})`]);
                        if (p.data)
                            rows.push(["Data", p.data]);
                        return [].concat(...rows);
                    }

                    Label {
                        required property string modelData
                        required property int index

                        Layout.fillWidth: index % 2 === 1
                        text: modelData
                        font.family: index % 2 === 1 ? Theme.tok.fontMono : Theme.tok.fontUi
                        font.pixelSize: Theme.fs(index % 2 === 1 ? 11 : 12)
                        color: index % 2 === 1 ? Theme.tok.fg : Theme.tok.fgFaint
                    }
                }
            }
            Row {
                spacing: 8

                CardButton {
                    text: "Open in nvim"
                    keys: "↵"
                    onClicked: root.openFile()
                }
                CardButton {
                    text: "Override"
                    visible: !root.overridden
                    onClicked: {
                        Pocod.call("override.make", { path: root.piece.drawnBy, from: Quickshell.shellDir + "/" + root.piece.drawnBy });
                        Inspect.stop();
                    }
                }
                CardButton {
                    text: "Reset"
                    visible: root.overridden || !!root.where?.line
                    onClicked: {
                        if (root.overridden)
                            Pocod.call("override.reset", { path: root.piece.drawnBy });
                        if (root.where?.line)
                            Pocod.call("config.unset", { key: root.piece.setting });
                        Inspect.stop();
                    }
                }
            }
        }
    }

    component CardButton: Rectangle {
        id: button

        property string text
        property string keys: ""
        signal clicked

        width: buttonRow.implicitWidth + 20
        height: 28
        radius: 9
        color: Theme.tok.bgField

        Hit {
            anchors.fill: parent
            onClicked: button.clicked()
        }
        Row {
            id: buttonRow

            anchors.centerIn: parent
            spacing: 6

            Label {
                anchors.verticalCenter: parent.verticalCenter
                text: button.text
                font.pixelSize: Theme.fs(12)
                font.weight: Font.DemiBold
            }
            Key {
                visible: button.keys !== ""
                anchors.verticalCenter: parent.verticalCenter
                keys: button.keys
            }
        }
    }
}
