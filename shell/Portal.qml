import QtQuick
import QtQuick.Layouts
import Qt.labs.folderlistmodel
import Quickshell
import Quickshell.Wayland
import qs.kit

// System dialogs (board HPortals): what apps see when they ask for a file, an app to open
// something with, the screen, the camera, a printer, your name. pocod is the portal backend
// and sends each request as a `portal` event; the answer goes back with `portal.reply`.
// The top line is always the shell's: the app's icon and name and what it asks, with the
// mark at the end. Layer shell can't attach a dialog to the app's window, so it sits in the
// middle of the screen, over a light dim.
PanelWindow {
    id: root

    property var req: null
    readonly property string kind: req?.kind ?? ""
    readonly property bool glass: Theme.skin === "glass"
    readonly property string home: Quickshell.env("HOME")
    readonly property string appName: !req ? "" : req.who ?? DesktopEntries.heuristicLookup(req.app ?? "")?.name ?? (req.app || "An app")
    readonly property color input: Theme.dark ? Qt.rgba(0, 0, 0, glass ? .18 : .14) : Qt.rgba(1, 1, 1, glass ? .7 : .75)
    readonly property color tint: glass ? Qt.alpha(Theme.tok.accent, Theme.dark ? .2 : .12) : (Theme.dark ? Qt.rgba(1, 1, 1, .07) : Theme.rgba(20, 22, 28, .05))
    readonly property color warn: Theme.dark ? (glass ? "#F2C27B" : "#E3C38E") : (glass ? "#9A5B00" : "#8A5A12")
    readonly property color goFg: glass ? Theme.tok.onAccent : Theme.dark ? "#16171A" : "#FFFFFF"

    function answer(fields) {
        if (!req)
            return;
        if (req.done)
            req.done(fields.uris ?? []);
        else
            Pocod.call("portal.reply", Object.assign({ pid: req.id, response: 0 }, fields));
        req = null;
    }
    function cancel() {
        if (!req)
            return;
        if (!req.done)
            Pocod.call("portal.reply", { pid: req.id, response: 1 });
        req = null;
    }
    function tilde(path) {
        return path.startsWith(home) ? "~" + path.slice(home.length) : path;
    }

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    visible: req !== null
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "poco-auth"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
    BackgroundEffect.blurRegion: Region {
        item: card.body
        radius: card.radius
    }

    Connections {
        target: Dialogs

        function onAsked(req) {
            root.req = req;
        }
    }

    Connections {
        target: Pocod

        function onEvent(msg) {
            if (msg.event === "portal")
                root.req = msg;
            else if (msg.event === "portal.close" && root.req?.id === msg.id)
                root.req = null;
        }
    }

    Rectangle {
        anchors.fill: parent
        color: Theme.dark ? Qt.rgba(10 / 255, 11 / 255, 14 / 255, .42) : Qt.rgba(242 / 255, 242 / 255, 243 / 255, .45)

        MouseArea {
            anchors.fill: parent
        }
    }

    Surface {
        id: card

        x: (parent.width - width) / 2
        y: Math.max(40, (parent.height - height) / 2 - 40)
        width: ({ open: 920, save: 920, apps: 480, cast: 780, print: 720 })[root.kind] ?? 440
        height: column.implicitHeight
        radius: root.glass ? 18 : 22

        Column {
            id: column

            width: parent.width

            // The shell's line: who asks, and what.
            Item {
                width: parent.width
                height: 48

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 16
                    anchors.rightMargin: 16
                    spacing: 10

                    Rectangle {
                        implicitWidth: 26
                        implicitHeight: 26
                        radius: 8
                        color: root.glass ? Theme.tok.tileBg : Theme.tok.bgField

                        AppIcon {
                            anchors.centerIn: parent
                            source: root.req?.app ?? ""
                            fallback: "window"
                            size: 14
                        }
                    }
                    Label {
                        text: root.kind === "apps" ? (root.req?.file || root.req?.uri || "This file").replace(/^.*\//, "") : root.appName
                        font.pixelSize: Theme.fs(13)
                        font.weight: Font.Bold
                    }
                    Label {
                        Layout.fillWidth: true
                        text: ({ open: root.req?.directory ? "wants a folder" : root.req?.multiple ? "wants to open files" : "wants to open a file", save: "wants to save a file", apps: "open with", cast: "wants to see your screen", print: "wants to print", access: "", background: "", account: "" })[root.kind] ?? ""
                        font.pixelSize: Theme.fs(13)
                        color: Theme.tok.fgMuted
                    }
                    DevMark {}
                    Mark {
                        size: 13
                    }
                    Label {
                        text: "poco"
                        font.pixelSize: Theme.fs(12)
                        font.weight: Font.DemiBold
                        color: Theme.tok.fgFaint
                    }
                }
                Rectangle {
                    anchors.bottom: parent.bottom
                    width: parent.width
                    height: 1
                    color: Theme.tok.line
                }
            }

            Loader {
                id: body

                width: parent.width
                active: root.req !== null
                sourceComponent: ({ open: fileDialog, save: fileDialog, apps: appsDialog, access: askDialog, background: askDialog, account: askDialog, print: printDialog, cast: castDialog })[root.kind] ?? null
                onLoaded: item.forceActiveFocus()
            }
        }
    }

    // FileChooser, open and save in one dialog: places, the folder, and on top the search (to
    // open) or the name (to save). Tab moves through the top field, the filter, the files and
    // the places, then the buttons; ↓ goes from the field to the files. Saving selects only the
    // name, never the extension, and a clash turns the button into Replace with Keep both beside it.
    Component {
        id: fileDialog

        FocusScope {
            id: op

            readonly property bool saving: root.kind === "save"
            property string folder: root.req.folder || (saving ? root.req.recent?.[0] : "") || (saving ? root.home + "/Documents" : root.home)
            property var picked: []
            property int at: 0
            property int place: 0
            // Where the keys go: "field" (search or name), "list" or "places".
            property string pane: "field"
            property int filter: Math.max(0, (root.req.filters ?? []).findIndex(f => f.name === root.req.filter))
            readonly property var filters: root.req.filters ?? []
            readonly property bool pathMode: !saving && (field.text.startsWith("~") || field.text.startsWith("/"))
            // Only the folders that exist: Qt lists its own working folder for a missing one.
            readonly property var homeDirs: {
                const out = [];
                for (let i = 0; i < homeModel.count; i++)
                    out.push(homeModel.get(i, "fileName"));
                return out;
            }
            readonly property var places: [["home", "Home", root.home]].concat([["folder", "Documents"], ["download", "Downloads"], ["image", "Pictures"], ["music", "Music"], ["video", "Videos"]].filter(p => homeDirs.includes(p[1])).map(p => [p[0], p[1], root.home + "/" + p[1]])).concat((saving ? root.req.recent ?? [] : []).map(r => ["timer", root.tilde(r).replace(/^.*\//, ""), r]))
            readonly property var rows: {
                const q = saving || pathMode ? "" : field.text.toLowerCase();
                const out = [];
                for (let i = 0; i < folderModel.count; i++) {
                    const name = folderModel.get(i, "fileName");
                    if (q === "" || name.toLowerCase().includes(q))
                        out.push({ name: name, path: folderModel.get(i, "filePath"), dir: folderModel.get(i, "fileIsDir"), size: folderModel.get(i, "fileSize"), modified: folderModel.get(i, "fileModified") });
                }
                return out;
            }
            readonly property var current: rows[at] ?? null
            readonly property bool clash: saving && field.text !== "" && rows.some(r => !r.dir && r.name === field.text)

            function go(path) {
                folder = path;
                at = 0;
                if (!saving)
                    field.text = "";
            }
            function up() {
                go(folder.replace(/\/[^/]*$/, "") || "/");
            }
            function size(b) {
                return b > 1e9 ? (b / 1e9).toFixed(1) + " GB" : b > 1e6 ? (b / 1e6).toFixed(1) + " MB" : b > 1e3 ? Math.round(b / 1e3) + " KB" : b + " B";
            }
            function when(d) {
                const days = Math.floor((Date.now() - d.getTime()) / 86400000);
                return days < 1 ? Clock.time(d) : days < 2 ? "Yesterday" : days < 300 ? Qt.formatDate(d, "d MMM") : Qt.formatDate(d, "yyyy");
            }
            function toggle(r) {
                if (!r || saving || (r.dir && !root.req.directory))
                    return;
                const p = "file://" + r.path;
                picked = picked.includes(p) ? picked.filter(x => x !== p) : root.req.multiple ? picked.concat([p]) : [p];
            }
            function keepBoth() {
                const name = field.text, dot = name.lastIndexOf(".");
                const stem = dot > 0 ? name.slice(0, dot) : name, ext = dot > 0 ? name.slice(dot) : "";
                let n = 2;
                while (rows.some(r => r.name === stem + ` (${n})` + ext))
                    n++;
                field.text = stem + ` (${n})` + ext;
            }
            function accept() {
                if (saving) {
                    if (pane === "list" && current?.dir)
                        return go(current.path);
                    if (field.text !== "")
                        root.answer({ uris: ["file://" + folder + "/" + field.text], folder: folder });
                    return;
                }
                if (pathMode) {
                    const path = field.text.replace(/^~/, root.home);
                    field.text = "";
                    if (path.endsWith("/"))
                        go(path.replace(/\/$/, "") || "/");
                    else
                        root.answer({ uris: ["file://" + path] });
                    return;
                }
                if (root.req.directory && picked.length === 0)
                    return root.answer({ uris: ["file://" + (current?.dir ? current.path : folder)] });
                if (current?.dir && picked.length === 0)
                    return go(current.path);
                const uris = picked.length > 0 ? picked : current ? ["file://" + current.path] : [];
                if (uris.length > 0)
                    root.answer({ uris: uris });
            }
            function focusPane(p) {
                pane = p;
                if (p === "field")
                    field.forceActiveFocus();
                else
                    nav.forceActiveFocus();
            }
            // The keys every pane shares; true when one was used.
            function key(e) {
                if (e.key === Qt.Key_Escape) {
                    root.cancel();
                } else if ((e.key === Qt.Key_Tab && pane === "list") || (e.key === Qt.Key_Backtab && pane === "places")) {
                    // Between the files and the places Tab steps inside nav; anywhere else Qt's
                    // order goes on: field, filter, files and places, the buttons, back to the field.
                    focusPane(pane === "list" ? "places" : "list");
                } else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
                    if (pane === "places")
                        go(places[place][2]), focusPane("list");
                    else
                        accept();
                } else {
                    return false;
                }
                return true;
            }

            implicitHeight: 560
            Keys.onEscapePressed: root.cancel()

            FolderListModel {
                id: homeModel

                folder: "file://" + root.home
                showFiles: false
            }
            FolderListModel {
                id: folderModel

                folder: "file://" + op.folder
                showDirsFirst: true
                showDotAndDotDot: false
                showHidden: false
                showFiles: !root.req.directory
                nameFilters: op.filters[op.filter]?.globs ?? []
                sortCaseSensitive: false
            }

            // The top field: search and paths to open, the name to save.
            RowLayout {
                id: searchRow

                x: 16
                y: 12
                width: parent.width - 32
                spacing: 10

                Label {
                    visible: op.saving
                    text: "Name"
                    font.pixelSize: Theme.fs(13)
                    color: Theme.tok.fgMuted
                }
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: 38
                    radius: 12
                    color: op.saving ? root.input : Theme.tok.bgField
                    border.width: field.activeFocus ? 1.5 : 0
                    border.color: Qt.alpha(Theme.tok.accent, .6)

                    MouseArea {
                        anchors.fill: parent
                        onClicked: op.focusPane("field")
                    }
                    Icon {
                        visible: !op.saving
                        x: 12
                        anchors.verticalCenter: parent.verticalCenter
                        icon: "search"
                        size: 16
                        color: Theme.tok.fgFaint
                    }
                    Label {
                        id: crumbs

                        x: 38
                        anchors.verticalCenter: parent.verticalCenter
                        visible: !op.saving && !op.pathMode
                        text: root.tilde(op.folder).split("/").filter(s => s).join(" › ") || "/"
                        font.pixelSize: Theme.fs(13)
                        color: Theme.tok.fgMuted
                    }
                    TextInput {
                        id: field

                        x: op.saving ? 12 : op.pathMode ? 38 : crumbs.x + crumbs.implicitWidth + 10
                        width: parent.width - x - 12
                        anchors.verticalCenter: parent.verticalCenter
                        focus: true
                        text: op.saving ? (root.req.name ?? "Untitled") : ""
                        font.family: op.pathMode ? Theme.tok.fontMono : Theme.tok.fontUi
                        font.pixelSize: Theme.fs(14)
                        color: Theme.tok.fg
                        selectionColor: Qt.alpha(Theme.tok.accent, root.glass ? .4 : .3)
                        selectedTextColor: Theme.tok.fg
                        selectByMouse: true
                        clip: true
                        activeFocusOnTab: true
                        onTextChanged: if (!op.saving)
                            op.at = 0
                        onActiveFocusChanged: if (activeFocus)
                            op.pane = "field"
                        Component.onCompleted: if (op.saving) {
                            const dot = text.lastIndexOf(".");
                            select(0, dot > 0 ? dot : text.length);
                        }
                        // Before the field's own handling, so Space and the arrows reach the files.
                        Keys.priority: Keys.BeforeItem
                        Keys.onPressed: e => {
                            if (op.key(e))
                                e.accepted = true;
                            else if (e.key === Qt.Key_Down) {
                                op.focusPane("list");
                                e.accepted = true;
                            } else if (e.key === Qt.Key_Space && !op.saving && text === "") {
                                op.toggle(op.current);
                                e.accepted = true;
                            } else if (e.key === Qt.Key_Backspace && !op.saving && text === "") {
                                op.up();
                                e.accepted = true;
                            }
                        }
                        Ibeam {}
                    }
                }
                Rectangle {
                    visible: op.filters.length > 0
                    implicitWidth: filterRow.implicitWidth + 20
                    implicitHeight: 38
                    radius: 12
                    color: Theme.tok.bgField
                    activeFocusOnTab: true
                    Keys.onPressed: e => {
                        if (e.key === Qt.Key_Space || e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
                            op.filter = (op.filter + 1) % op.filters.length;
                            e.accepted = true;
                        }
                    }

                    Hit {
                        anchors.fill: parent
                        onClicked: op.filter = (op.filter + 1) % op.filters.length
                    }
                    Row {
                        id: filterRow

                        anchors.centerIn: parent
                        spacing: 8

                        Icon {
                            anchors.verticalCenter: parent.verticalCenter
                            icon: "filter"
                            size: 15
                            color: Theme.tok.fgMuted
                        }
                        Label {
                            anchors.verticalCenter: parent.verticalCenter
                            text: op.filters[op.filter]?.name ?? ""
                            font.pixelSize: Theme.fs(13)
                            font.weight: Font.DemiBold
                        }
                        Icon {
                            anchors.verticalCenter: parent.verticalCenter
                            icon: "chevron"
                            size: 12
                            color: Theme.tok.fgFaint
                        }
                    }
                    FocusRing {}
                }
            }

            // The files and the places take keys through this; the field takes its own.
            Item {
                id: nav

                activeFocusOnTab: true
                // Tab from the field or back from a button lands here: the files, or the places if
                // you left from there.
                onActiveFocusChanged: if (activeFocus && op.pane === "field")
                    op.pane = "list"
                Keys.onPressed: e => {
                    if (op.key(e)) {
                        e.accepted = true;
                        return;
                    }
                    const list = op.pane === "list";
                    if (e.key === Qt.Key_Down)
                        list ? op.at = Math.min(op.rows.length - 1, op.at + 1) : op.place = Math.min(op.places.length - 1, op.place + 1);
                    else if (e.key === Qt.Key_Up && list && op.at === 0)
                        op.focusPane("field");
                    else if (e.key === Qt.Key_Up)
                        list ? op.at = Math.max(0, op.at - 1) : op.place = Math.max(0, op.place - 1);
                    else if (e.key === Qt.Key_Left && list)
                        op.focusPane("places");
                    else if (e.key === Qt.Key_Right && !list)
                        op.focusPane("list");
                    else if (e.key === Qt.Key_Space && list && !op.saving)
                        op.toggle(op.current);
                    else if (e.key === Qt.Key_Space && list && op.current && !op.current.dir)
                        field.text = op.current.name;
                    else if (e.key === Qt.Key_Backspace)
                        op.up();
                    else if (e.text !== "" && !/[\x00-\x1f\x7f]/.test(e.text) && !(e.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier)) && !op.saving) {
                        // Typing in the files goes back to searching.
                        op.focusPane("field");
                        field.insert(field.length, e.text);
                    } else
                        return;
                    e.accepted = true;
                }
            }

            // Places, and the folders this app saved in last.
            Column {
                id: placesCol

                x: 12
                y: searchRow.y + searchRow.height + 12
                width: 180
                spacing: 2

                Repeater {
                    model: op.places

                    Rectangle {
                        required property var modelData
                        required property int index
                        readonly property bool here: op.folder === modelData[2]
                        readonly property bool keyed: op.pane === "places" && nav.activeFocus && index === op.place

                        width: placesCol.width
                        height: 32
                        radius: 10
                        color: here || keyed ? Theme.tok.selectBg : "transparent"
                        border.width: keyed ? 1 : 0
                        border.color: Theme.tok.selRing

                        Hit {
                            anchors.fill: parent
                            onClicked: {
                                op.place = parent.index;
                                op.go(parent.modelData[2]);
                            }
                        }
                        Row {
                            x: 10
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 10

                            Icon {
                                anchors.verticalCenter: parent.verticalCenter
                                icon: parent.parent.modelData[0]
                                size: 15
                                color: parent.parent.here ? (root.glass ? Theme.tok.accent : Theme.tok.fg) : Theme.tok.fgMuted
                            }
                            Label {
                                anchors.verticalCenter: parent.verticalCenter
                                width: placesCol.width - 45
                                text: parent.parent.modelData[1]
                                font.pixelSize: Theme.fs(13)
                                font.weight: parent.parent.here ? Font.Bold : Font.Medium
                            }
                        }
                    }
                }
            }

            // The folder.
            Item {
                id: listBox

                x: placesCol.x + placesCol.width + 12
                y: placesCol.y
                width: parent.width - x - 16 - details.width - 12
                height: op.implicitHeight - y - 60 - (op.clash ? 48 : 0)

                Row {
                    id: head

                    x: 12
                    width: parent.width - 24
                    height: 24

                    Label {
                        width: parent.width - 200
                        text: op.saving ? "Save in " + (root.tilde(op.folder).split("/").filter(s => s).join(" › ") || "/") : "Name"
                        font.pixelSize: Theme.fs(11)
                        font.weight: Font.Bold
                        color: Theme.tok.fgFaint
                    }
                    Label {
                        width: 80
                        text: "Size"
                        font.pixelSize: Theme.fs(11)
                        font.weight: Font.Bold
                        color: Theme.tok.fgFaint
                    }
                    Label {
                        width: 90
                        text: "Modified"
                        font.pixelSize: Theme.fs(11)
                        font.weight: Font.Bold
                        color: Theme.tok.fgFaint
                    }
                }
                ListView {
                    id: list

                    y: head.height
                    width: parent.width
                    height: parent.height - y
                    clip: true
                    model: op.rows
                    currentIndex: op.at
                    boundsBehavior: Flickable.StopAtBounds
                    Fling { view: list }
                    onCurrentIndexChanged: positionViewAtIndex(currentIndex, ListView.Contain)

                    delegate: Rectangle {
                        id: fileRow

                        required property var modelData
                        required property int index
                        readonly property bool sel: op.picked.includes("file://" + modelData.path)
                        readonly property bool keyed: index === op.at && op.pane !== "places"

                        width: list.width
                        height: 36
                        radius: 10
                        color: sel || keyed ? Theme.tok.selectBg : "transparent"
                        border.width: keyed && op.pane === "list" && nav.activeFocus ? 1 : 0
                        border.color: Theme.tok.selRing
                        // Saving: files are there to see what's taken, and to borrow a name.
                        opacity: op.saving && !modelData.dir ? .55 : 1

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                op.at = fileRow.index;
                                op.pane = "list";
                                nav.forceActiveFocus();
                                if (op.saving && !fileRow.modelData.dir)
                                    field.text = fileRow.modelData.name;
                                else
                                    op.toggle(fileRow.modelData);
                            }
                            onDoubleClicked: {
                                op.at = fileRow.index;
                                if (fileRow.modelData.dir)
                                    op.go(fileRow.modelData.path);
                                else
                                    op.accept();
                            }
                        }
                        Row {
                            x: 12
                            width: parent.width - 24
                            anchors.verticalCenter: parent.verticalCenter

                            Row {
                                width: parent.width - 200
                                spacing: 10

                                Icon {
                                    anchors.verticalCenter: parent.verticalCenter
                                    icon: fileRow.modelData.dir ? "folder" : /\.(png|jpe?g|webp|gif|svg)$/i.test(fileRow.modelData.name) ? "image" : "file"
                                    size: 16
                                    color: Theme.tok.fgMuted
                                }
                                Label {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: parent.width - 52
                                    text: fileRow.modelData.name
                                    font.pixelSize: Theme.fs(13)
                                    font.weight: fileRow.sel ? Font.Bold : Font.Medium
                                }
                            }
                            Label {
                                width: 80
                                text: fileRow.modelData.dir ? "" : op.size(fileRow.modelData.size)
                                font.pixelSize: Theme.fs(12)
                                color: Theme.tok.fgFaint
                            }
                            Label {
                                width: 90
                                text: op.when(fileRow.modelData.modified)
                                font.pixelSize: Theme.fs(12)
                                color: Theme.tok.fgFaint
                            }
                            Icon {
                                visible: fileRow.sel
                                icon: "check"
                                size: 16
                                color: root.glass ? Theme.tok.accent : Theme.tok.fg
                            }
                        }
                    }
                }
                Label {
                    visible: op.rows.length === 0
                    anchors.centerIn: parent
                    text: field.text !== "" && !op.pathMode && !op.saving ? `Nothing here matches “${field.text}”` : "This folder is empty"
                    font.pixelSize: Theme.fs(13)
                    color: Theme.tok.fgFaint
                }
            }

            // A clash: the name is taken here.
            Rectangle {
                visible: op.clash
                x: listBox.x
                y: listBox.y + listBox.height + 6
                width: listBox.width
                height: 40
                radius: 10
                color: Qt.alpha(root.warn, Theme.dark ? .14 : .12)

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 12
                    anchors.rightMargin: 6
                    spacing: 8

                    Icon {
                        icon: "alert"
                        size: 15
                        color: root.warn
                    }
                    Label {
                        Layout.fillWidth: true
                        text: "A file with this name is already there."
                        font.pixelSize: Theme.fs(13)
                    }
                    SmallButton {
                        text: "Keep both"
                        onClicked: op.keepBoth()
                    }
                }
            }

            // The file under the keys.
            Rectangle {
                id: details

                x: parent.width - width - 16
                y: placesCol.y
                width: 220
                height: op.implicitHeight - y - 60
                radius: 14
                color: Theme.tok.bgField

                Column {
                    x: 14
                    y: 14
                    width: parent.width - 28
                    spacing: 6

                    Rectangle {
                        width: parent.width
                        height: 150
                        radius: 10
                        color: Theme.dark ? Qt.rgba(1, 1, 1, .04) : Qt.rgba(1, 1, 1, .7)
                        clip: true

                        Image {
                            id: preview

                            anchors.fill: parent
                            visible: status === Image.Ready
                            source: op.current && /\.(png|jpe?g|webp|gif|svg)$/i.test(op.current.name) ? "file://" + op.current.path : ""
                            fillMode: Image.PreserveAspectCrop
                            sourceSize.width: 400
                            asynchronous: true
                        }
                        Icon {
                            anchors.centerIn: parent
                            visible: !preview.visible
                            icon: op.current?.dir ? "folder" : "file"
                            size: 36
                            color: Theme.tok.fgFaint
                        }
                    }
                    Label {
                        width: parent.width
                        text: op.current?.name ?? ""
                        font.pixelSize: Theme.fs(13)
                        font.weight: Font.Bold
                        wrapMode: Text.WrapAnywhere
                        maximumLineCount: 2
                    }
                    Label {
                        visible: !!op.current && !op.current.dir
                        text: op.current ? op.size(op.current.size) : ""
                        font.pixelSize: Theme.fs(12)
                        color: Theme.tok.fgMuted
                    }
                    Label {
                        visible: !!op.current
                        text: !op.current ? "" : "Modified " + (op.when(op.current.modified).includes(":") ? "today" : op.when(op.current.modified).toLowerCase()) + ", " + Clock.time(op.current.modified)
                        font.pixelSize: Theme.fs(12)
                        color: Theme.tok.fgFaint
                    }
                }
            }

            Footer {
                y: op.implicitHeight - height
                note: op.picked.length > 0 ? `${op.picked.length} selected` : ""
                hintKey: "tab"
                hint: op.saving ? "files, places" : root.req.multiple ? "files, places   space select" : "files, places"
                label: op.saving ? (op.clash ? "Replace" : root.req.accept || "Save") : root.req.accept || (root.req.directory ? "Select folder" : op.picked.length > 1 ? `Open ${op.picked.length} files` : "Open")
                danger: op.clash
                onGo: op.saving ? (field.text !== "" && root.answer({ uris: ["file://" + op.folder + "/" + field.text], folder: op.folder })) : op.accept()
            }
        }
    }

    // AppChooser: the usual app first and focused, so ↵ opens it.
    Component {
        id: appsDialog

        FocusScope {
            id: ap

            property int at: 0
            property bool always: false
            activeFocusOnTab: true
            readonly property var choices: {
                const c = (root.req.choices ?? []).slice();
                const last = root.req.last;
                if (last && c.includes(last))
                    c.splice(c.indexOf(last), 1), c.unshift(last);
                return c;
            }

            implicitHeight: apCol.implicitHeight + 12 + 8 + 60
            Keys.onPressed: e => {
                if (e.key === Qt.Key_Escape)
                    root.cancel();
                else if (e.key === Qt.Key_Down)
                    at = Math.min(choices.length - 1, at + 1);
                else if (e.key === Qt.Key_Up)
                    at = Math.max(0, at - 1);
                else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter)
                    root.answer({ choice: choices[at], always: always });
                else
                    return;
                e.accepted = true;
            }

            Column {
                id: apCol

                x: 14
                y: 12
                width: parent.width - 28
                spacing: 2

                Repeater {
                    model: ap.choices

                    Rectangle {
                        required property string modelData
                        required property int index
                        readonly property var entry: DesktopEntries.byId(modelData)

                        width: apCol.width
                        height: 48
                        radius: 12
                        color: index === ap.at ? Theme.tok.selectBg : "transparent"
                        border.width: index === ap.at ? 1 : 0
                        border.color: Theme.tok.selRing

                        Hit {
                            anchors.fill: parent
                            onClicked: ap.at = parent.index
                        }
                        Row {
                            x: 10
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 12

                            Rectangle {
                                width: 32
                                height: 32
                                radius: 9
                                color: Theme.tok.tileBg

                                AppIcon {
                                    anchors.centerIn: parent
                                    source: parent.parent.parent.modelData
                                    fallback: "grid"
                                    size: 18
                                }
                            }
                            Column {
                                anchors.verticalCenter: parent.verticalCenter

                                Label {
                                    text: parent.parent.parent.entry?.name ?? parent.parent.parent.modelData
                                    font.pixelSize: Theme.fs(13)
                                    font.weight: Font.Bold
                                }
                                Label {
                                    text: parent.parent.parent.modelData === root.req.last ? "Usual for this kind of file" : "Installed"
                                    font.pixelSize: Theme.fs(11)
                                    color: Theme.tok.fgFaint
                                }
                            }
                        }
                    }
                }
                Item {
                    width: parent.width
                    height: 8
                }
                RowLayout {
                    visible: !!root.req.type
                    width: parent.width
                    height: 36

                    Label {
                        Layout.fillWidth: true
                        leftPadding: 10
                        text: "Always use for " + (root.req.type ?? "").replace(/^.*\//, "").replace(/^vnd\.oasis\.opendocument\./, "")
                        font.pixelSize: Theme.fs(13)
                    }
                    Switch {
                        on: ap.always
                        onToggled: ap.always = !ap.always
                    }
                }
            }
            Footer {
                y: ap.implicitHeight - height
                label: "Open"
                onGo: root.answer({ choice: ap.choices[ap.at], always: ap.always })
            }
        }
    }

    // Access (camera, location, …), Background and Account: one question, with the answer
    // that leaks less last-to-hand.
    Component {
        id: askDialog

        FocusScope {
            id: ask

            readonly property bool bg: root.kind === "background"
            readonly property bool account: root.kind === "account"
            readonly property string text: (root.req.title ?? "").toLowerCase()
            readonly property bool once: !bg && !account && /camera|microphone|location/.test(text)
            property bool login: true
            property bool picture: !!root.req.picture
            property var picks: {
                const p = {};
                for (const c of root.req.choices ?? [])
                    p[c.id] = c.initial;
                return p;
            }
            readonly property string icon: account ? "" : bg ? "restart" : /camera|video/.test(text) ? "camera" : /microphone/.test(text) ? "mic" : /location/.test(text) ? "globe" : /screenshot|screen/.test(text) ? "monitor" : "lock"

            function grant(once_) {
                if (bg)
                    root.answer({ allow: true, login: login });
                else if (account)
                    root.answer({ picture: picture });
                else
                    root.answer({ choices: picks, once: once_ });
            }

            implicitHeight: askCol.implicitHeight + 40
            Keys.onPressed: e => {
                if (e.key === Qt.Key_Escape)
                    bg ? root.answer({ allow: false }) : root.cancel();
                else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter)
                    grant(false);
                else
                    return;
                e.accepted = true;
            }

            Column {
                id: askCol

                x: 22
                y: 20
                width: parent.width - 44
                spacing: 12

                Rectangle {
                    visible: !ask.account
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: 52
                    height: 52
                    radius: 16
                    color: root.tint

                    Icon {
                        anchors.centerIn: parent
                        icon: ask.icon || "lock"
                        size: 22
                        color: root.glass ? Theme.tok.accent : Theme.tok.fg
                    }
                }
                Label {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.Wrap
                    textFormat: Text.StyledText
                    text: ask.bg ? `<b>${root.appName}</b> wants to keep running after you close it` : ask.account ? `<b>${root.appName}</b> wants your name and picture` : `<b>${root.appName}</b> ${({ camera: "wants to use your camera", mic: "wants to use your microphone", globe: "wants your location" })[ask.icon] ?? (root.req.title || "wants access").replace(/^./, c => c.toLowerCase())}`
                    font.pixelSize: Theme.fs(15)
                }
                Label {
                    visible: text !== ""
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.Wrap
                    text: ask.account ? (root.req.reason ?? "") : [root.req.subtitle, root.req.body].filter(x => x).join(" ")
                    font.pixelSize: Theme.fs(13)
                    color: Theme.tok.fgMuted
                }
                // The camera's place: Quickshell has no camera preview, so it shows where it would be.
                Rectangle {
                    visible: ask.icon === "camera"
                    width: parent.width
                    height: 150
                    radius: 12
                    color: Theme.tok.bgField

                    Icon {
                        anchors.centerIn: parent
                        icon: "video"
                        size: 22
                        color: Theme.tok.fgFaint
                    }
                }
                // Account: exactly what the app gets.
                Column {
                    visible: ask.account
                    anchors.horizontalCenter: parent.horizontalCenter
                    spacing: 6

                    Rectangle {
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: 56
                        height: 56
                        radius: 28
                        color: root.tint
                        clip: true

                        Image {
                            anchors.fill: parent
                            visible: ask.picture && !!root.req.picture
                            source: root.req.picture ? "file://" + root.req.picture : ""
                            fillMode: Image.PreserveAspectCrop
                        }
                        Label {
                            anchors.centerIn: parent
                            visible: !(ask.picture && !!root.req.picture)
                            text: (root.req.name ?? "?").slice(0, 1).toUpperCase()
                            font.pixelSize: Theme.fs(22)
                            font.weight: Font.Bold
                        }
                    }
                    Label {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: root.req.name ?? ""
                        font.pixelSize: Theme.fs(14)
                        font.weight: Font.Bold
                    }
                    Label {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: (root.req.user ?? "") + "@" + (root.req.host ?? "")
                        font.pixelSize: Theme.fs(12)
                        color: Theme.tok.fgFaint
                    }
                }
                Repeater {
                    model: root.req.choices ?? []

                    RowLayout {
                        required property var modelData

                        width: askCol.width

                        Label {
                            Layout.fillWidth: true
                            text: parent.modelData.label
                            font.pixelSize: Theme.fs(13)
                        }
                        Segmented {
                            visible: parent.modelData.options.length > 0
                            options: parent.modelData.options.map(o => [o[1], o[0]])
                            value: ask.picks[parent.modelData.id]
                            onPicked: v => {
                                const p = Object.assign({}, ask.picks);
                                p[parent.modelData.id] = v;
                                ask.picks = p;
                            }
                        }
                        Switch {
                            visible: parent.modelData.options.length === 0
                            on: ask.picks[parent.modelData.id] === "true"
                            onToggled: {
                                const p = Object.assign({}, ask.picks);
                                p[parent.modelData.id] = p[parent.modelData.id] === "true" ? "false" : "true";
                                ask.picks = p;
                            }
                        }
                    }
                }
                RowLayout {
                    visible: ask.bg || (ask.account && !!root.req.picture)
                    width: parent.width

                    Label {
                        Layout.fillWidth: true
                        text: ask.bg ? "Also start at login" : "Include picture"
                        font.pixelSize: Theme.fs(13)
                    }
                    Switch {
                        on: ask.bg ? ask.login : ask.picture
                        onToggled: ask.bg ? ask.login = !ask.login : ask.picture = !ask.picture
                    }
                }
                Item {
                    width: parent.width
                    height: 4
                }
                BigButton {
                    width: parent.width
                    go: true
                    text: ask.account ? "Share" : root.req.grant || "Allow"
                    onClicked: ask.grant(false)
                }
                RowLayout {
                    width: parent.width
                    spacing: 8

                    BigButton {
                        visible: ask.once
                        Layout.fillWidth: true
                        text: "Only this time"
                        onClicked: ask.grant(true)
                    }
                    BigButton {
                        Layout.fillWidth: true
                        text: ask.account ? "Don’t share" : root.req.deny || "Don’t allow"
                        onClicked: ask.bg ? root.answer({ allow: false }) : root.cancel()
                    }
                }
            }
        }
    }

    // Print: the four choices people change; paper, orientation and scale behind More options.
    Component {
        id: printDialog

        FocusScope {
            id: pr

            property int printer: Math.max(0, (root.req.printers ?? []).findIndex(p => p.name === root.req.default))
            property string pages: "all"
            property bool color: true
            property bool duplex: false
            property int copies: 1
            property bool choosing: false
            // More options: the paper, which way round, and the scale.
            property bool more: false
            property string paper: "A4"
            property bool landscape: false
            property bool fit: true
            readonly property var list: root.req.printers ?? []

            function send() {
                if (list.length === 0)
                    return;
                root.answer({ printer: list[printer].name, pages: pages === "all" ? "all" : "ranges", ranges: rangeField.text, color: color, duplex: duplex, copies: copies, paper: paper, landscape: landscape, fit: fit });
            }

            implicitHeight: Math.max(360, printCol.implicitHeight + 18 + 76)
            Keys.onPressed: e => {
                if (e.key === Qt.Key_Escape)
                    root.cancel();
                else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter)
                    send();
                else
                    return;
                e.accepted = true;
            }

            // The page: the app sends the document only after this dialog, so there's no preview yet.
            Rectangle {
                x: 20
                y: 18
                width: pr.landscape ? 200 : 190
                height: pr.landscape ? 150 : 250
                radius: 6
                color: "#FAFAF7"
                border.color: Theme.tok.line

                Column {
                    x: 20
                    y: 24
                    spacing: 9

                    Repeater {
                        model: (pr.landscape ? [150, 160, 120, 160, 140] : [130, 150, 110, 150, 140, 90, 150, 120])

                        Rectangle {
                            required property int modelData

                            width: modelData
                            height: 5
                            radius: 2
                            color: pr.color ? "#C9CCD3" : "#D0D0D0"
                        }
                    }
                }
            }
            Column {
                id: printCol

                x: 232
                y: 18
                width: parent.width - x - 20
                spacing: 10

                Rectangle {
                    id: printerButton

                    width: parent.width
                    height: 48
                    radius: 12
                    color: Theme.tok.bgField
                    activeFocusOnTab: true
                    Keys.onPressed: e => {
                        if (e.key === Qt.Key_Space || e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
                            pr.choosing = !pr.choosing;
                            e.accepted = true;
                        }
                    }

                    Hit {
                        anchors.fill: parent
                        onClicked: pr.choosing = !pr.choosing
                    }
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 12
                        anchors.rightMargin: 12
                        spacing: 10

                        Rectangle {
                            implicitWidth: 8
                            implicitHeight: 8
                            radius: 4
                            color: pr.list[pr.printer]?.ready ? Theme.tok.ok : Theme.tok.lineStrong
                        }
                        Column {
                            Layout.fillWidth: true

                            Label {
                                text: pr.list[pr.printer]?.name ?? "No printer found"
                                font.pixelSize: Theme.fs(13)
                                font.weight: Font.Bold
                            }
                            Label {
                                text: pr.list.length === 0 ? "CUPS lists none" : pr.list[pr.printer]?.state ?? ""
                                font.pixelSize: Theme.fs(11)
                                color: Theme.tok.fgFaint
                            }
                        }
                        Icon {
                            icon: "chevron"
                            size: 13
                            color: Theme.tok.fgFaint
                            rotation: pr.choosing ? 90 : 0
                        }
                    }
                    FocusRing {}
                }
                Repeater {
                    model: pr.choosing ? pr.list : []

                    Rectangle {
                        required property var modelData
                        required property int index

                        width: parent.width
                        height: 32
                        radius: 9
                        color: index === pr.printer ? Theme.tok.selectBg : "transparent"
                        activeFocusOnTab: true
                        Keys.onPressed: e => {
                            if (e.key === Qt.Key_Space || e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
                                pr.printer = index;
                                pr.choosing = false;
                                printerButton.forceActiveFocus();
                                e.accepted = true;
                            }
                        }

                        Hit {
                            anchors.fill: parent
                            onClicked: {
                                pr.printer = parent.index;
                                pr.choosing = false;
                            }
                        }
                        Label {
                            x: 12
                            anchors.verticalCenter: parent.verticalCenter
                            text: parent.modelData.name + "  ·  " + parent.modelData.state
                            font.pixelSize: Theme.fs(12)
                        }
                        FocusRing {}
                    }
                }
                Choice {
                    label: "Pages"
                    options: [["All", "all"], ["Some", "ranges"]]
                    value: pr.pages
                    onPicked: v => pr.pages = v
                }
                RowLayout {
                    visible: pr.pages === "ranges"
                    width: parent.width

                    Label {
                        Layout.fillWidth: true
                        text: "Which"
                        font.pixelSize: Theme.fs(13)
                        color: Theme.tok.fgMuted
                    }
                    Rectangle {
                        implicitWidth: 140
                        implicitHeight: 30
                        radius: 8
                        color: root.input
                        border.width: 1
                        border.color: rangeField.activeFocus ? Theme.tok.accent : Theme.tok.line

                        TextInput {
                            id: rangeField

                            x: 10
                            width: parent.width - 20
                            anchors.verticalCenter: parent.verticalCenter
                            text: "1-3"
                            activeFocusOnTab: true
                            font.family: Theme.tok.fontMono
                            font.pixelSize: Theme.fs(12)
                            color: Theme.tok.fg
                            Ibeam {}
                        }
                    }
                }
                Choice {
                    label: "Colour"
                    options: [["Colour", true], ["Grey", false]]
                    value: pr.color
                    onPicked: v => pr.color = v
                }
                Choice {
                    label: "Two-sided"
                    options: [["Off", false], ["Long edge", true]]
                    value: pr.duplex
                    onPicked: v => pr.duplex = v
                }
                RowLayout {
                    width: parent.width

                    Label {
                        Layout.fillWidth: true
                        text: "Copies"
                        font.pixelSize: Theme.fs(13)
                    }
                    SmallButton {
                        text: "−"
                        onClicked: pr.copies = Math.max(1, pr.copies - 1)
                    }
                    Label {
                        Layout.preferredWidth: 28
                        horizontalAlignment: Text.AlignHCenter
                        text: pr.copies
                        font.pixelSize: Theme.fs(13)
                        font.weight: Font.Bold
                    }
                    SmallButton {
                        text: "+"
                        onClicked: pr.copies += 1
                    }
                }
                Choice {
                    visible: pr.more
                    label: "Paper"
                    options: [["A4", "A4"], ["Letter", "Letter"], ["A5", "A5"]]
                    value: pr.paper
                    onPicked: v => pr.paper = v
                }
                Choice {
                    visible: pr.more
                    label: "Orientation"
                    options: [["Portrait", false], ["Landscape", true]]
                    value: pr.landscape
                    onPicked: v => pr.landscape = v
                }
                Choice {
                    visible: pr.more
                    label: "Scale"
                    options: [["Fit to page", true], ["Actual size", false]]
                    value: pr.fit
                    onPicked: v => pr.fit = v
                }
            }
            Footer {
                y: pr.implicitHeight - height
                note: pr.more ? "Fewer options" : "More options"
                noteLink: true
                onNoteClicked: pr.more = !pr.more
                label: "Print"
                enabled_: pr.list.length > 0
                onGo: pr.send()
            }
        }
    }

    // ScreenCast: one window by default, since it shows less than a whole screen.
    Component {
        id: castDialog

        FocusScope {
            id: ca

            readonly property bool windows: (root.req.types & 2) !== 0
            readonly property bool screens: (root.req.types & 1) !== 0
            property string tab: windows ? "window" : "screen"
            property int at: 0
            property bool pointer: true
            property bool quiet: true
            readonly property var items: tab === "window" ? (root.req.windows ?? []).map(w => ({ id: w.id, icon: w.app_id, title: w.title || w.app_id, app: DesktopEntries.heuristicLookup(w.app_id ?? "")?.name ?? w.app_id })) : (root.req.outputs ?? []).map(o => ({ output: o.name, title: o.label, app: o.name }))
            readonly property var current: items[at] ?? null

            function share() {
                if (!current)
                    return;
                root.answer(Object.assign({ pointer: pointer, quiet: quiet, what: tab === "window" ? "Window shared" : "Screen shared" }, tab === "window" ? { window: current.id } : { output: current.output }));
            }

            implicitHeight: castCol.implicitHeight + 16 + 14 + 60
            Keys.onPressed: e => {
                if (e.key === Qt.Key_Escape)
                    root.cancel();
                else if (e.key === Qt.Key_Right)
                    at = Math.min(items.length - 1, at + 1);
                else if (e.key === Qt.Key_Left)
                    at = Math.max(0, at - 1);
                else if (e.key === Qt.Key_Down)
                    at = Math.min(items.length - 1, at + 3);
                else if (e.key === Qt.Key_Up)
                    at = Math.max(0, at - 3);
                else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter)
                    share();
                else
                    return;
                e.accepted = true;
            }

            Column {
                id: castCol

                x: 18
                y: 16
                width: parent.width - 36
                spacing: 14

                Segmented {
                    options: (ca.windows ? [["Window", "window"]] : []).concat(ca.screens ? [["Entire screen", "screen"]] : [], [["Part of the screen", ""]])
                    value: ca.tab
                    onPicked: v => {
                        if (v !== "") {
                            ca.tab = v;
                            ca.at = 0;
                        }
                    }
                }
                Flickable {
                    id: tilesView

                    readonly property real rowStep: 130

                    width: parent.width
                    // Two rows and a third of the next, so the cut row shows there is more to scroll.
                    height: Math.min(tiles.height, 2 * rowStep + 120 / 3)
                    contentHeight: tiles.height
                    clip: true
                    activeFocusOnTab: true
                    boundsBehavior: Flickable.StopAtBounds
                    Fling { view: tilesView }

                    Connections {
                        function onAtChanged() {
                            const top = Math.floor(ca.at / 3) * tilesView.rowStep;
                            if (top < tilesView.contentY)
                                tilesView.contentY = top;
                            else if (top + 120 > tilesView.contentY + tilesView.height)
                                tilesView.contentY = top + 120 - tilesView.height;
                        }

                        target: ca
                    }
                    Grid {
                        id: tiles

                        width: parent.width
                        columns: 3
                        spacing: 10

                        Repeater {
                            model: ca.items

                            Rectangle {
                                id: tile

                                required property var modelData
                                required property int index
                                readonly property bool on: index === ca.at

                                width: (tiles.width - 20) / 3
                                height: 120
                                radius: 12
                                color: on ? Theme.tok.selectBg : Theme.tok.bgField
                                border.width: on ? (root.glass ? 2 : 1.5) : 0
                                border.color: root.glass ? Theme.tok.accent : Qt.alpha(Theme.tok.accent, .6)

                                Hit {
                                    anchors.fill: parent
                                    onClicked: ca.at = tile.index
                                    onDoubleClicked: ca.share()
                                }
                                // A window drawn small: its bar and a few lines.
                                Rectangle {
                                    x: 12
                                    y: 12
                                    width: parent.width - 24
                                    height: 64
                                    radius: 6
                                    color: Theme.dark ? Qt.rgba(1, 1, 1, .05) : Qt.rgba(1, 1, 1, .8)

                                    Row {
                                        x: 8
                                        y: 7
                                        spacing: 4

                                        Repeater {
                                            model: 3

                                            Rectangle {
                                                width: 5
                                                height: 5
                                                radius: 2.5
                                                color: Theme.tok.lineStrong
                                            }
                                        }
                                    }
                                    Column {
                                        x: 10
                                        y: 22
                                        spacing: 6

                                        Repeater {
                                            model: [.7, .5, .6]

                                            Rectangle {
                                                required property real modelData

                                                width: (tile.width - 44) * modelData
                                                height: 4
                                                radius: 2
                                                color: Theme.tok.line
                                            }
                                        }
                                    }
                                }
                                Row {
                                    x: 12
                                    y: 86
                                    width: parent.width - 24
                                    spacing: 8

                                    AppIcon {
                                        anchors.verticalCenter: parent.verticalCenter
                                        source: tile.modelData.icon ?? ""
                                        fallback: "monitor"
                                        size: 14
                                        color: Theme.tok.fgMuted
                                    }
                                    Label {
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: parent.width - 22
                                        text: tile.modelData.title
                                        font.pixelSize: Theme.fs(12)
                                        font.weight: Font.DemiBold
                                    }
                                }
                            }
                        }
                    }
                }
                Label {
                    visible: ca.items.length === 0
                    text: ca.tab === "window" ? "No windows to share" : "No screens found"
                    font.pixelSize: Theme.fs(13)
                    color: Theme.tok.fgFaint
                }
                Rectangle {
                    width: parent.width
                    height: optCol.implicitHeight
                    radius: 12
                    color: Theme.tok.bgField

                    Column {
                        id: optCol

                        width: parent.width

                        Repeater {
                            model: [["Share this window’s sound", false, true], ["Show the pointer", ca.pointer, false], ["Hide notifications", ca.quiet, false]]

                            Item {
                                required property var modelData
                                required property int index

                                width: optCol.width
                                height: 42
                                opacity: modelData[2] ? .45 : 1

                                Label {
                                    x: 12
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: parent.modelData[0]
                                    font.pixelSize: Theme.fs(13)
                                }
                                Switch {
                                    anchors.right: parent.right
                                    anchors.rightMargin: 12
                                    anchors.verticalCenter: parent.verticalCenter
                                    on: parent.modelData[1]
                                    activeFocusOnTab: !parent.modelData[2]
                                    onToggled: {
                                        if (parent.index === 1)
                                            ca.pointer = !ca.pointer;
                                        else if (parent.index === 2)
                                            ca.quiet = !ca.quiet;
                                    }
                                }
                            }
                        }
                    }
                }
            }
            Footer {
                y: ca.implicitHeight - height
                note: ca.current ? `Only ${ca.current.title} will be visible.` : ""
                label: ca.tab === "window" ? "Share window" : "Share screen"
                enabled_: !!ca.current
                onGo: ca.share()
            }
        }
    }

    component Footer: Item {
        id: footer

        property string note: ""
        property bool noteDim: false
        property string hint: ""
        property string hintKey: ""
        property string label: "OK"
        property bool danger: false
        property bool enabled_: true
        // The note is a link (Print's More options), not just words.
        property bool noteLink: false
        signal go
        signal noteClicked

        width: parent?.width ?? 0
        height: 60

        Rectangle {
            width: parent.width
            height: 1
            color: Theme.tok.line
        }
        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 18
            anchors.rightMargin: 14
            spacing: 10

            Label {
                text: footer.note
                font.pixelSize: Theme.fs(13)
                color: footer.noteDim ? Theme.tok.fgFaint : Theme.tok.fgMuted
                opacity: footer.noteDim ? .6 : 1
                activeFocusOnTab: footer.noteLink && footer.note !== ""
                Keys.onPressed: e => {
                    if (e.key === Qt.Key_Space || e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
                        footer.noteClicked();
                        e.accepted = true;
                    }
                }

                Hit {
                    anchors.fill: parent
                    anchors.margins: -6
                    enabled: footer.noteLink && footer.note !== ""
                    onClicked: footer.noteClicked()
                }
                FocusRing {}
            }
            Row {
                visible: footer.hintKey !== ""
                spacing: 6

                Key {
                    anchors.verticalCenter: parent.verticalCenter
                    keys: footer.hintKey
                }
                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    text: footer.hint
                    font.pixelSize: Theme.fs(12)
                    color: Theme.tok.fgFaint
                }
            }
            Item {
                Layout.fillWidth: true
            }
            BigButton {
                text: "Cancel"
                onClicked: root.kind === "background" ? root.answer({ allow: false }) : root.cancel()
            }
            BigButton {
                text: footer.label
                go: !footer.danger
                danger: footer.danger
                enabled_: footer.enabled_
                onClicked: footer.go()
            }
        }
    }

    component BigButton: Rectangle {
        id: big

        property string text
        property bool go: false
        property bool danger: false
        property bool enabled_: true
        signal clicked

        implicitWidth: bigLabel.implicitWidth + 32
        implicitHeight: 36
        radius: 11
        color: go ? Theme.tok.goBg : danger ? (root.glass ? Theme.tok.urgent : Qt.alpha(Theme.tok.urgent, Theme.dark ? .22 : .16)) : Theme.tok.bgField
        opacity: enabled_ ? 1 : .45
        activeFocusOnTab: enabled_
        Keys.onPressed: e => {
            if (e.key === Qt.Key_Space || e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
                if (enabled_)
                    big.clicked();
                e.accepted = true;
            }
        }

        Hit {
            anchors.fill: parent
            enabled: big.enabled_
            onClicked: big.clicked()
        }
        Label {
            id: bigLabel

            anchors.centerIn: parent
            text: big.text
            font.pixelSize: Theme.fs(13)
            font.weight: big.go || big.danger ? Font.Bold : Font.DemiBold
            color: big.go ? root.goFg : big.danger ? (root.glass ? (Theme.dark ? "#1A0E0C" : "#FFFFFF") : Theme.tok.urgent) : Theme.tok.fg
        }
        FocusRing {}
    }

    component SmallButton: Rectangle {
        id: small

        property string text
        signal clicked

        implicitWidth: Math.max(28, smallLabel.implicitWidth + 18)
        implicitHeight: 28
        radius: 8
        color: Theme.tok.bgField
        activeFocusOnTab: true
        Keys.onPressed: e => {
            if (e.key === Qt.Key_Space || e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
                small.clicked();
                e.accepted = true;
            }
        }

        Hit {
            anchors.fill: parent
            onClicked: small.clicked()
        }
        Label {
            id: smallLabel

            anchors.centerIn: parent
            text: small.text
            font.pixelSize: Theme.fs(12)
            font.weight: Font.DemiBold
        }
        FocusRing {}
    }

    component Switch: Rectangle {
        id: sw

        property bool on
        signal toggled

        implicitWidth: 34
        implicitHeight: 20
        radius: 10
        color: on ? Theme.tok.accent : Theme.tok.lineStrong
        activeFocusOnTab: true
        Keys.onPressed: e => {
            if (e.key === Qt.Key_Space) {
                sw.toggled();
                e.accepted = true;
            }
        }

        Hit {
            anchors.fill: parent
            onClicked: sw.toggled()
        }
        Rectangle {
            x: sw.on ? 16 : 2
            y: 2
            width: 16
            height: 16
            radius: 8
            color: "#FFFFFF"
        }
        FocusRing {}
    }

    component Choice: RowLayout {
        id: choice

        property string label
        property var options: []
        property var value
        signal picked(var value)

        width: parent?.width ?? 0

        Label {
            Layout.fillWidth: true
            text: choice.label
            font.pixelSize: Theme.fs(13)
        }
        Segmented {
            options: choice.options
            value: choice.value
            onPicked: v => choice.picked(v)
        }
    }

    component Segmented: Rectangle {
        id: seg

        property var options: []
        property var value
        signal picked(var value)

        implicitWidth: segRow.implicitWidth + 6
        implicitHeight: 32
        radius: 10
        color: Theme.tok.bgField
        activeFocusOnTab: true
        Keys.onPressed: e => {
            if (e.key !== Qt.Key_Left && e.key !== Qt.Key_Right)
                return;
            const live = options.filter(o => o[1] !== "");
            const next = live[live.findIndex(o => o[1] === value) + (e.key === Qt.Key_Right ? 1 : -1)];
            if (next)
                seg.picked(next[1]);
            e.accepted = true;
        }

        Row {
            id: segRow

            x: 3
            y: 3
            spacing: 2

            Repeater {
                model: seg.options

                Rectangle {
                    id: option

                    required property var modelData
                    readonly property bool on: modelData[1] === seg.value
                    readonly property bool off: modelData[1] === ""

                    width: optionLabel.implicitWidth + 18
                    height: 26
                    radius: 7
                    color: on ? Theme.tok.segSel : "transparent"
                    opacity: off ? .45 : 1

                    Hit {
                        anchors.fill: parent
                        enabled: !option.off
                        onClicked: seg.picked(option.modelData[1])
                    }
                    Label {
                        id: optionLabel

                        anchors.centerIn: parent
                        text: option.modelData[0]
                        font.pixelSize: Theme.fs(12)
                        font.weight: option.on ? Font.Bold : Font.Medium
                        color: option.on ? Theme.tok.fg : Theme.tok.fgMuted
                    }
                }
            }
        }
        FocusRing {}
    }
}
