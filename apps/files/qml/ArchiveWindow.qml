import QtQuick
import QtCore
import StarViews

// An archive opened like a folder, in a window of its own (as 7-Zip does): go into its folders, open a file from
// inside, drag files and folders out. Whatever is opened or dragged is first unpacked into a hidden folder beside
// the archive (Opener.pullOut) and then handed on as ordinary files. A zip, 7z or plain tar can also be changed:
// Delete removes, F2 renames, files dropped on the list are added to the folder shown.
Window {
    id: aw
    property string archive                 // path of the archive file
    property string inner: ""               // the folder inside it that is shown ("" = the top)
    // the rows shown: sorted and searched in C++ (ArchiveModel), read one at a time with am.get(i)
    readonly property alias count: am.count
    property alias search: am.filter
    property alias sortKey: am.sortKey
    property alias sortDescending: am.sortDescending
    ArchiveModel { id: am; opener: Opener; archive: aw.archive; inner: aw.inner }
    property var sel: ({})                  // row -> true
    property int cur: -1
    property int anchorRow: -1
    property bool reading: true
    property string summary: ""
    property string note: ""                // why the contents can't be shown
    property string busy: ""                // what is being unpacked right now
    property string ticket: ""              // the pull-out that is awaited
    property string ticketFor: ""           // "open" | "drag"
    property bool dragging: false
    property bool needPw: false             // locked: the password bar is showing
    property bool pwWrong: false
    property bool dragReady: false          // the items are unpacked: the next drag starts at once
    property bool editable: false           // a kind that can be changed (Opener.archiveEditable)
    property bool editing: false            // a change this window asked for is running
    property bool afterEdit: false          // the list that arrives next is the changed one: the view stays where it is
    property string reselect: ""            // the path to select in it (the item that was renamed)
    property bool testing: false
    property bool picking: false            // the folder picker is open for "Extract to…"
    property var pickPaths: []
    property string copyDest: ""
    property string lookTicket: ""
    property var lookUrls: []
    // the box on top of the window: "" | "confirm" | "rename" | "info"
    property string box: ""
    property string boxTitle: ""
    property string boxText: ""
    property string boxOk: ""               // "" = only a Close button
    property bool boxDanger: false
    property var boxRun: null
    property var info: ({})
    property string renamePath: ""
    readonly property string name: archive.substring(archive.lastIndexOf("/") + 1)
    readonly property int rowH: 30
    signal extractAll(string archive)

    width: sizePrefs.w
    height: sizePrefs.h
    minimumWidth: 480
    minimumHeight: 320
    visible: true
    color: Theme.bg
    // a window rule can float and centre archive windows by this ending of the title (file manager windows tile)
    title: qsTr("%1 — Archive").arg(name)
    transientParent: null   // a window of its own, not a dialog of the one it was opened from
    Settings {
        id: sizePrefs
        category: "archive-window"
        property int w: 1000
        property int h: 700
    }

    Component.onCompleted: Opener.readArchive(archive)
    onClosing: {
        sizePrefs.w = width
        sizePrefs.h = height
        Qt.callLater(aw.destroy)
    }
    Component.onDestruction: Opener.forgetArchive(archive) // also when it goes with the window it was opened from

    function load() {
        am.reload()
        sel = ({})
        cur = -1
        anchorRow = -1
        list.contentY = 0
    }
    function enter(path) { inner = path; load() }
    function up() {
        if (inner === "") return
        const was = inner
        inner = inner.indexOf("/") < 0 ? "" : inner.substring(0, inner.lastIndexOf("/"))
        load()
        // the folder that was left is the selected one, like going up in the file view
        const i = am.indexOfPath(was)
        if (i >= 0) { selectOnly(i); list.positionViewAtIndex(i, ListView.Contain) }
    }
    function sortBy(key) {
        const keep = cur >= 0 ? am.get(cur).path : ""
        if (sortKey === key) sortDescending = !sortDescending
        else { sortKey = key; sortDescending = false }
        // the item the cursor was on stays the selected one
        const i = keep !== "" ? am.indexOfPath(keep) : -1
        if (i >= 0) { selectOnly(i); list.positionViewAtIndex(i, ListView.Contain) }
        else { sel = ({}); cur = -1; anchorRow = -1 }
    }
    function ask(title, text, okLabel, danger, run) {
        boxTitle = title
        boxText = text
        boxOk = okLabel
        boxDanger = danger
        boxRun = run
        box = "confirm"
        boxKeys.forceActiveFocus()
    }
    function closeBox() { box = ""; boxRun = null; keys.forceActiveFocus() }
    function acceptBox() {
        if (box === "rename") { commitRename(); return }
        const run = boxRun
        closeBox()
        if (run) run()
    }
    // true when a change may start now; says why not in the status line otherwise
    function canEdit() {
        if (editing || busy !== "" || reading) return false
        if (!editable) { note = Opener.archiveInfo(archive).whyNot; return false }
        return true
    }
    function deleteSelected() {
        const rows = Object.keys(sel)
        if (rows.length === 0 || !canEdit()) return
        const paths = selectedPaths()
        // an archive has no recycle bin: always asked
        ask(rows.length === 1 ? qsTr("Delete “%1” from the archive?").arg(am.get(rows[0]).name) : qsTr("Delete %1 items from the archive?").arg(rows.length),
            qsTr("This can't be undone: an archive has no recycle bin."), qsTr("Delete"), true,
            function () { aw.editing = true; aw.busy = qsTr("Deleting…"); Opener.archiveDelete(aw.archive, paths) })
    }
    function renameSelected() {
        if (cur < 0 || cur >= am.count || !canEdit()) return
        const it = am.get(cur)
        selectOnly(cur)
        renamePath = it.path
        boxTitle = qsTr("Rename “%1”").arg(it.name)
        boxText = ""
        box = "rename"
        renameInput.text = it.name
        renameInput.forceActiveFocus()
        // the name without its ending is selected, as in the file view
        const dot = it.dir ? -1 : it.name.lastIndexOf(".")
        renameInput.select(0, dot > 0 ? dot : it.name.length)
    }
    function commitRename() {
        const name = renameInput.text.trim()
        const parent = renamePath.substring(0, renamePath.lastIndexOf("/") + 1)
        if (name === "") return
        if (parent + name === renamePath) { closeBox(); return }
        if (name.indexOf("/") >= 0 || name === "." || name === "..") { boxText = qsTr("That name can't be used."); return }
        if (Opener.archiveHas(archive, parent + name)) { boxText = qsTr("“%1” is already there.").arg(name); return }
        const path = renamePath
        closeBox()
        editing = true
        busy = qsTr("Renaming…")
        reselect = parent + name
        Opener.archiveRename(archive, path, name)
    }
    // files and folders from outside go into the folder shown
    function addFiles(urls, replace) {
        if (urls.length === 0 || !canEdit()) return
        editing = true
        busy = qsTr("Adding…")
        Opener.archiveAdd(archive, inner, urls, replace)
    }
    // Space: a picture, video or song in Nakazora View; anything else in the app for its kind
    function preview() {
        if (cur < 0 || cur >= am.count) return
        const it = am.get(cur)
        if (it.dir) return
        pull([it.path], /^(image|video|audio)-/.test(it.icon) ? "look" : "open", qsTr("Getting “%1” ready…").arg(it.name))
    }
    function extractSelected() {
        const paths = selectedPaths()
        if (paths.length === 0 || busy !== "" || editing) return
        pickPaths = paths
        picking = true
        Opener.pickFolder(Dir.fromUserInput(archive.substring(0, archive.lastIndexOf("/")) || "/"))
    }
    function testArchive() {
        if (testing || busy !== "" || editing) return
        testing = true
        busy = qsTr("Testing the archive…")
        Opener.testArchive(archive)
    }
    function showInfo() {
        info = Opener.archiveInfo(archive)
        boxTitle = name
        boxOk = ""
        boxRun = null
        box = "info"
        boxKeys.forceActiveFocus()
    }
    function showMenu(x, y) {
        const n = Object.keys(sel).length
        const one = n === 1 ? am.get(Object.keys(sel)[0]) : null
        const idle = busy === "" && !editing
        const items = []
        if (n > 0) {
            if (one) items.push({ text: qsTr("Open"), icon: "document-open", enabled: idle, action: () => aw.activate(Number(Object.keys(aw.sel)[0])) })
            if (one && !one.dir) items.push({ text: qsTr("Preview"), icon: "view-preview", enabled: idle, action: () => { aw.cur = Number(Object.keys(aw.sel)[0]); aw.preview() } })
            items.push({ text: qsTr("Extract to…"), icon: "archive-extract", enabled: idle, action: aw.extractSelected })
            items.push({ separator: true })
            if (one) items.push({ text: qsTr("Rename"), icon: "edit-rename", enabled: idle && aw.editable, action: () => { aw.cur = Number(Object.keys(aw.sel)[0]); aw.renameSelected() } })
            items.push({ text: qsTr("Delete"), icon: "edit-delete", danger: true, enabled: idle && aw.editable, action: aw.deleteSelected })
            items.push({ separator: true })
        }
        items.push({ text: qsTr("Extract all…"), icon: "archive-extract", action: () => aw.extractAll(aw.archive) })
        items.push({ text: qsTr("Test the archive"), icon: "dialog-ok-apply", enabled: idle && !aw.reading, action: aw.testArchive })
        items.push({ text: qsTr("About this archive"), icon: "document-properties", enabled: !aw.reading, action: aw.showInfo })
        menu.popup(items, Math.min(x, aw.width - 260), Math.min(y, aw.height - menu.heightOf(items) - 8))
    }
    function selectOnly(i) { const s = {}; s[i] = true; sel = s; cur = i; anchorRow = i }
    function selectedPaths() { return Object.keys(sel).map(i => am.get(i).path) }
    function activate(i) {
        if (i < 0 || i >= am.count) return
        const it = am.get(i)
        if (it.dir) { searchInput.text = ""; enter(it.path); return }
        openedRow = i
        openedInner = inner
        pull([it.path], "open", qsTr("Opening “%1”…").arg(it.name))
    }
    // A picture opened from here would be alone in its folder, with no next or previous one for the image viewer
    // to go to. So the pictures around it follow (nearest first, up to 400 of them or 500 MB); the viewer takes
    // them in as they arrive.
    property int openedRow: -1
    property string openedInner: ""
    function neighbourPictures(i) {
        const out = []
        let bytes = 0
        for (let d = 1; d < am.count && out.length < 400 && bytes < 500e6; d++) {
            for (const k of [i + d, i - d]) {
                if (k < 0 || k >= am.count) continue
                const n = am.get(k)
                if (!n.image) continue
                out.push(n.path)
                bytes += n.bytes
            }
        }
        return out
    }
    function pull(paths, what, text) {
        if (paths.length === 0) return
        ticket = "" + Date.now() + ":" + Math.random()
        ticketFor = what
        busy = text
        note = ""
        Opener.pullOut(archive, paths, ticket)
    }
    Connections {
        target: Opener
        function onArchiveRead(path, summary, error) {
            if (path !== aw.archive) return
            aw.reading = false
            aw.summary = summary
            aw.note = error
            aw.editable = Opener.archiveEditable(aw.archive)
            const keepY = aw.afterEdit ? list.contentY : -1
            aw.afterEdit = false
            aw.load()
            // after a change the folder shown may be gone (its last file was deleted): up to one that is there
            while (keepY >= 0 && am.count === 0 && aw.inner !== "" && aw.search === "") aw.up()
            if (keepY >= 0) list.contentY = Math.max(0, Math.min(keepY, list.contentHeight - list.height))
            if (aw.reselect !== "") {
                const i = am.indexOfPath(aw.reselect)
                aw.reselect = ""
                if (i >= 0) { aw.selectOnly(i); list.positionViewAtIndex(i, ListView.Contain) }
            }
        }
        function onArchiveEdited(path, ok, error) {
            if (path !== aw.archive) return
            aw.editing = false
            aw.busy = ""
            if (ok) { aw.afterEdit = true; aw.note = "" }
            else { aw.reselect = ""; aw.note = error }
        }
        function onArchiveAddAsks(path, inner, urls, alreadyThere) {
            if (path !== aw.archive || !aw.editing) return
            aw.editing = false
            aw.busy = ""
            aw.ask(alreadyThere === 1 ? qsTr("Replace the file that is already there?") : qsTr("Replace %1 files that are already there?").arg(alreadyThere),
                   qsTr("The ones in the archive are written over by the ones you are adding. This can't be undone."), qsTr("Replace"), true,
                   function () { aw.editing = true; aw.busy = qsTr("Adding…"); Opener.archiveAdd(aw.archive, inner, urls, true) })
        }
        function onArchiveTested(path, ok, text) {
            if (path !== aw.archive || !aw.testing) return
            aw.testing = false
            aw.busy = ""
            aw.ask(ok ? qsTr("Nothing wrong with it") : qsTr("The archive has a fault"), text, "", false, null)
        }
        function onFolderPicked(path) {
            if (!aw.picking) return
            aw.picking = false
            aw.copyDest = path
            aw.pull(aw.pickPaths, "copy", qsTr("Getting the chosen items out…"))
        }
        function onFolderPickCanceled() { aw.picking = false }
        function onDragEnded(path) { if (path === aw.archive) aw.dragging = false }
        function onLookFailed(ticket) { if (ticket === aw.lookTicket) Opener.open(aw.lookUrls) }
        function onArchiveLocked(path, wrong) {
            if (path !== aw.archive) return
            aw.needPw = true
            aw.pwWrong = wrong
        }
        function onPulledOut(ticket, urls, error) {
            if (ticket !== aw.ticket) return
            aw.ticket = ""
            aw.busy = ""
            if (error !== "") { aw.note = error; return }
            if (aw.ticketFor === "open") {
                Opener.open(urls)
                const i = aw.openedRow
                if (aw.inner === aw.openedInner && i >= 0 && i < am.count && am.get(i).image) {
                    const more = aw.neighbourPictures(i)
                    if (more.length > 0) aw.pull(more, "more", "")
                }
            } else if (aw.ticketFor === "more") {
                // nothing to do: the viewer has them now
            } else if (aw.ticketFor === "look") {
                aw.lookUrls = urls
                aw.lookTicket = Date.now() + "-" + Math.random() // every window hears Opener's answer: only this one's counts
                Opener.lookWith(urls.map(u => Opener.pathOf(u)), -1, aw.lookTicket)
            } else if (aw.ticketFor === "copy") {
                // the chosen items land in the folder itself (not under the path they have in the archive); a name
                // that is taken there is asked about by the copy, like any other copy
                Ops.copyTo(urls, Dir.fromUserInput(aw.copyDest))
                aw.note = qsTr("Extracted to %1").arg(aw.copyDest)
            } else if (mouse.pressed && mouse.wantDrag) {
                aw.startDrag(urls)
            } else {
                // the button was let go while the files were being unpacked: they are ready for the next try
                aw.dragReady = true
            }
        }
    }
    function startDrag(urls) {
        dragReady = false
        badgeText.text = urls.length === 1 ? decodeURIComponent(urls[0].toString().split("/").pop()) : qsTr("%1 items").arg(urls.length)
        const list = urls.map(u => u.toString()).join("\r\n")
        badge.grabToImage(function (res) {
            aw.dragging = true
            Opener.dragOut(aw.archive, list, res.image, Qt.point(20, 14))
        })
    }

    Item {
        id: keys
        anchors.fill: parent
        focus: true
        Keys.onPressed: e => {
            const ctrl = (e.modifiers & Qt.ControlModifier) !== 0
            e.accepted = true
            switch (e.key) {
            case Qt.Key_Return: case Qt.Key_Enter: aw.activate(aw.cur); break
            case Qt.Key_Backspace: aw.up(); break
            case Qt.Key_Delete: aw.deleteSelected(); break
            case Qt.Key_F2: aw.renameSelected(); break
            case Qt.Key_Space: aw.preview(); break
            case Qt.Key_Menu: aw.showMenu(60, bar.height + head.height + 20); break
            case Qt.Key_Left: if (e.modifiers & Qt.AltModifier) aw.up(); break
            case Qt.Key_Escape: if (aw.search !== "") searchInput.text = ""; else aw.close(); break
            case Qt.Key_F:
                if (ctrl) { searchInput.forceActiveFocus(); searchInput.selectAll() } else e.accepted = false
                break
            case Qt.Key_Up: case Qt.Key_Down: {
                if (am.count === 0) break
                const next = Math.max(0, Math.min(am.count - 1, aw.cur + (e.key === Qt.Key_Down ? 1 : -1)))
                aw.selectOnly(next)
                list.positionViewAtIndex(next, ListView.Contain)
                break
            }
            case Qt.Key_A:
                if (ctrl) { const s = {}; for (let i = 0; i < am.count; i++) s[i] = true; aw.sel = s }
                break
            default:
                // typing a name starts the search with it
                if (e.text.length === 1 && e.text > " " && !ctrl && !(e.modifiers & Qt.AltModifier)) {
                    searchInput.forceActiveFocus()
                    searchInput.text += e.text
                } else e.accepted = false
            }
        }

        // ---- top bar: up, where we are, extract everything
        Item {
            id: bar
            width: parent.width
            height: 48
            Btn {
                id: upBtn
                x: 10
                anchors.verticalCenter: parent.verticalCenter
                icon: "go-up"
                implicitWidth: 32
                enabled: aw.inner !== ""
                onClicked: aw.up()
            }
            Rectangle {
                anchors.left: upBtn.right
                anchors.leftMargin: 8
                anchors.right: searchBox.left
                anchors.rightMargin: 8
                anchors.verticalCenter: parent.verticalCenter
                height: 34
                radius: 8
                color: Theme.field
                clip: true
                Row {
                    id: crumbs
                    // a long path keeps its end in view
                    x: Math.min(8, parent.width - width - 8)
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 2
                    Repeater {
                        model: [aw.name].concat(aw.inner === "" ? [] : aw.inner.split("/"))
                        delegate: Row {
                            id: crumb
                            required property string modelData
                            required property int index
                            spacing: 2
                            Text {
                                visible: crumb.index > 0
                                anchors.verticalCenter: parent.verticalCenter
                                text: "›"
                                color: Theme.textFaint
                                font.family: Theme.font; font.pixelSize: 14
                            }
                            Rectangle {
                                width: crumbText.implicitWidth + 12
                                height: 26
                                radius: 6
                                color: crumbArea.containsMouse ? Theme.hover : "transparent"
                                Text {
                                    id: crumbText
                                    anchors.centerIn: parent
                                    text: crumb.modelData
                                    color: Theme.text
                                    font.family: Theme.font; font.pixelSize: 13
                                }
                                MouseArea {
                                    id: crumbArea
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    onClicked: aw.enter(crumb.index === 0 ? "" : aw.inner.split("/").slice(0, crumb.index).join("/"))
                                }
                            }
                        }
                    }
                }
            }
            // search: every name below the folder shown, while there is text in it (Ctrl+F or just typing)
            Rectangle {
                id: searchBox
                anchors.right: extractBtn.left
                anchors.rightMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                width: 200
                height: 34
                radius: 8
                color: Theme.field
                border.width: searchInput.activeFocus ? 1 : 0
                border.color: Theme.accent
                Icon { x: 9; anchors.verticalCenter: parent.verticalCenter; name: "edit-find"; px: 16 }
                Text {
                    x: 32
                    anchors.verticalCenter: parent.verticalCenter
                    visible: searchInput.text === ""
                    text: qsTr("Search in archive")
                    color: Theme.textFaint
                    font.family: Theme.font; font.pixelSize: 13
                }
                TextInput {
                    SoftType {}
                    id: searchInput
                    anchors.fill: parent
                    anchors.leftMargin: 32; anchors.rightMargin: 8
                    verticalAlignment: TextInput.AlignVCenter
                    color: Theme.text
                    selectionColor: Theme.selectionLine
                    font.family: Theme.font; font.pixelSize: 13
                    clip: true
                    onTextChanged: { aw.search = text; aw.sel = ({}); aw.cur = -1; aw.anchorRow = -1; list.contentY = 0 }
                    Keys.onEscapePressed: { if (text !== "") text = ""; keys.forceActiveFocus() }
                    Keys.onReturnPressed: keys.forceActiveFocus()
                    Keys.onDownPressed: { keys.forceActiveFocus(); if (am.count > 0) aw.selectOnly(0) }
                }
            }
            Btn {
                id: extractBtn
                anchors.right: moreBtn.left
                anchors.rightMargin: 4
                anchors.verticalCenter: parent.verticalCenter
                icon: "archive-extract"
                label: qsTr("Extract all…")
                onClicked: aw.extractAll(aw.archive)
            }
            // everything else that can be done with the archive (the same list a right click shows)
            Btn {
                id: moreBtn
                anchors.right: parent.right
                anchors.rightMargin: 8
                anchors.verticalCenter: parent.verticalCenter
                icon: "application-menu"
                implicitWidth: 32
                onClicked: aw.showMenu(aw.width - 258, bar.height - 4)
            }
        }

        // ---- column titles
        Item {
            id: head
            y: bar.height
            width: parent.width
            height: 28
            // a click sorts by that column, a second click turns it round (0 name, 1 size)
            component HeadTitle: Text {
                required property int key
                required property string title
                anchors.verticalCenter: parent.verticalCenter
                text: title + (aw.sortKey === key ? (aw.sortDescending ? "  ↓" : "  ↑") : "")
                color: aw.sortKey === key ? Theme.text : Theme.textFaint
                font.family: Theme.font; font.pixelSize: 12
                MouseArea {
                    anchors.fill: parent
                    anchors.margins: -6
                    onClicked: aw.sortBy(parent.key)
                }
            }
            HeadTitle { x: 50; key: 0; title: qsTr("Name") }
            HeadTitle { anchors.right: parent.right; anchors.rightMargin: 26; key: 1; title: qsTr("Size") }
            Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: Theme.line }
        }

        // ---- the files
        Item {
            id: body
            y: bar.height + head.height
            width: parent.width
            height: parent.height - y - foot.height
            ListView {
                id: list
                anchors.fill: parent
                anchors.leftMargin: 8
                clip: true
                interactive: false          // the mouse layer below handles presses; the wheel still scrolls
                boundsBehavior: Flickable.StopAtBounds
                model: am
                delegate: Rectangle {
                    id: row
                    required property string name
                    required property string icon
                    required property string sizeText
                    required property string where
                    required property int index
                    width: list.width - 14
                    height: aw.rowH
                    radius: 6
                    // where the icon and name end: a press past it starts a selection rectangle, not a drag
                    readonly property real nameEnd: nameText.x + Math.min(nameText.contentWidth, nameText.width) + 6
                    color: aw.sel[index] ? Theme.selection : (mouse.hoverRow === index ? Theme.hover : "transparent")
                    Icon { x: 10; anchors.verticalCenter: parent.verticalCenter; name: row.icon + "@" + Src.ending(row.name); px: 24 }
                    Text {
                        id: nameText
                        x: 42
                        width: parent.width - 42 - 170
                        anchors.verticalCenter: parent.verticalCenter
                        // a search result also says which folder it is in
                        text: row.where !== "" ? row.name + "   —   " + row.where : row.name
                        textFormat: Text.PlainText
                        elide: Text.ElideMiddle
                        color: Theme.text
                        font.family: Theme.font; font.pixelSize: 13
                    }
                    Text {
                        anchors.right: parent.right
                        anchors.rightMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        text: row.sizeText
                        color: Theme.textFaint
                        font.family: Theme.font; font.pixelSize: 12
                    }
                }
            }
            WheelScroll { anchors.fill: parent; target: list }
            // Click selects (Ctrl adds, Shift takes the range), double click opens, dragging selected items takes
            // them out of the archive. Dragging from empty space or from past a name draws a selection rectangle,
            // as in the file view's list (Ctrl or Shift adds to what is selected; the list scrolls at the edges).
            MouseArea {
                id: mouse
                anchors.fill: parent
                anchors.rightMargin: 14
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                property int hoverRow: -1
                property int pressRow: -1
                property real pressX: 0
                property real pressY: 0
                property bool wantDrag: false       // this press turned into a drag
                property double lastPress: 0
                property int lastPressRow: -1
                property bool bandOnDrag: false     // this press was on empty space or past a name
                property bool rubbing: false
                property real bandFrom: 0           // where the rectangle started, in list content coordinates
                property var baseSel: ({})          // what stays selected under an additive rectangle
                property real lastX: 0
                property real lastY: 0
                function rowAt(y) {
                    const i = Math.floor((y + list.contentY - list.originY) / aw.rowH)
                    return i >= 0 && i < am.count ? i : -1
                }
                function onName(i, x) {
                    const item = i >= 0 ? list.itemAtIndex(i) : null
                    return item !== null && x - list.anchors.leftMargin < item.nameEnd
                }
                function toContentY(y) { return y + list.contentY - list.originY }
                function updateBand() {
                    const y = Math.max(0, toContentY(lastY))
                    const top = Math.min(bandFrom, y), bottom = Math.max(bandFrom, y)
                    const x0 = Math.min(pressX, lastX), x1 = Math.max(pressX, lastX)
                    band.x = x0
                    band.width = x1 - x0
                    band.y = top - (list.contentY - list.originY)
                    band.height = bottom - top
                    // every row the rectangle touches, like the file view's list
                    const s = Object.assign({}, baseSel)
                    const first = Math.max(0, Math.floor(top / aw.rowH)), last = Math.min(am.count - 1, Math.floor(bottom / aw.rowH))
                    for (let k = first; k <= last; k++) s[k] = true
                    aw.sel = s
                    if (last >= first) aw.cur = rowAt(lastY) >= 0 ? rowAt(lastY) : aw.cur
                }
                function startBand(additive) {
                    baseSel = additive ? Object.assign({}, aw.sel) : ({})
                    if (!additive) aw.sel = ({})
                    bandFrom = Math.max(0, toContentY(pressY))
                    rubbing = true
                    pressRow = -1
                    updateBand()
                }
                function endBand() {
                    rubbing = false
                    bandScroll.running = false
                    band.width = 0
                    band.height = 0
                }
                onPositionChanged: m => {
                    hoverRow = rowAt(m.y)
                    lastX = m.x
                    lastY = m.y
                    if (!pressed) return
                    if (rubbing) {
                        updateBand()
                        bandScroll.running = m.y < 28 || m.y > height - 28
                        return
                    }
                    if (pressRow < 0 && !bandOnDrag) return
                    if (wantDrag) return
                    if (Math.abs(m.x - pressX) + Math.abs(m.y - pressY) < 10) return
                    if (bandOnDrag) {
                        startBand((m.modifiers & (Qt.ControlModifier | Qt.ShiftModifier)) !== 0)
                        return
                    }
                    wantDrag = true
                    aw.pull(aw.selectedPaths(), "drag", qsTr("Getting the files ready to drag…"))
                }
                Timer {
                    id: bandScroll
                    interval: 30
                    repeat: true
                    onTriggered: {
                        const step = mouse.lastY < 28 ? -18 : 18
                        const maxY = Math.max(list.originY, list.originY + list.contentHeight - list.height)
                        list.contentY = Math.max(list.originY, Math.min(maxY, list.contentY + step))
                        mouse.updateBand()
                    }
                }
                onExited: hoverRow = -1
                onPressed: m => {
                    keys.forceActiveFocus()
                    const i = rowAt(m.y)
                    if (m.button === Qt.RightButton) {
                        // the menu is for what is selected: an item outside the selection becomes it
                        if (i < 0) aw.sel = ({})
                        else if (!aw.sel[i]) aw.selectOnly(i)
                        pressRow = -1
                        const p = mouse.mapToItem(keys, m.x, m.y)
                        aw.showMenu(p.x, p.y)
                        return
                    }
                    const now = Date.now()
                    const twice = i >= 0 && i === lastPressRow && now - lastPress <= Application.styleHints.mouseDoubleClickInterval
                    lastPress = now
                    lastPressRow = i
                    pressRow = i
                    pressX = m.x
                    pressY = m.y
                    lastX = m.x
                    lastY = m.y
                    wantDrag = false
                    bandOnDrag = i < 0 || !onName(i, m.x)
                    if (i < 0) {
                        // empty space: a click clears the selection, a drag draws a rectangle
                        if (!(m.modifiers & (Qt.ControlModifier | Qt.ShiftModifier))) aw.sel = ({})
                        return
                    }
                    if (twice) { aw.selectOnly(i); aw.activate(i); pressRow = -1; return }
                    if (m.modifiers & Qt.ControlModifier) {
                        const s = Object.assign({}, aw.sel)
                        if (s[i]) delete s[i]; else s[i] = true
                        aw.sel = s
                        aw.cur = i
                        aw.anchorRow = i
                    } else if (m.modifiers & Qt.ShiftModifier && aw.anchorRow >= 0) {
                        const s = {}
                        for (let k = Math.min(aw.anchorRow, i); k <= Math.max(aw.anchorRow, i); k++) s[k] = true
                        aw.sel = s
                        aw.cur = i
                    } else if (!aw.sel[i]) {
                        aw.selectOnly(i)
                    }
                    // (a press on an item that is already selected keeps the selection: it may be the start of a drag)
                }
                onReleased: m => {
                    if (rubbing) {
                        endBand()
                    } else if (!wantDrag && pressRow >= 0 && !(m.modifiers & (Qt.ControlModifier | Qt.ShiftModifier))) {
                        aw.selectOnly(pressRow)
                    }
                    pressRow = -1
                    bandOnDrag = false
                    if (!containsMouse) hoverRow = -1   // a drag ended somewhere else
                }
                onCanceled: { endBand(); pressRow = -1; bandOnDrag = false }
                // the selection rectangle
                Rectangle {
                    id: band
                    visible: mouse.rubbing && width > 2 && height > 2
                    color: Qt.rgba(1, 1, 1, 0.12)
                    border.color: Qt.rgba(1, 1, 1, 0.7)
                    border.width: 1
                    z: 10
                }
            }
            Scroller { target: list }
            // files dragged in from outside are added to the folder shown (not the ones dragged out of this window)
            DropArea {
                id: dropIn
                anchors.fill: parent
                keys: ["text/uri-list"]
                onEntered: d => { d.accepted = aw.editable && !aw.editing && aw.busy === "" && !aw.dragging }
                onDropped: d => {
                    if (aw.dragging) return
                    const urls = []
                    for (const u of d.urls)
                        if (u.toString().indexOf("/.starfiles-view-") < 0) urls.push(u)
                    if (urls.length === 0) return
                    d.accept(Qt.CopyAction)
                    aw.addFiles(urls, false)
                }
                Rectangle {
                    visible: dropIn.containsDrag
                    anchors.fill: parent
                    anchors.margins: 4
                    radius: 8
                    color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.08)
                    border.color: Theme.accent
                    border.width: 2
                }
            }
            Text {
                anchors.centerIn: parent
                visible: aw.reading || (am.count === 0 && aw.note !== "")
                text: aw.reading ? qsTr("Reading the contents…") : aw.note
                color: Theme.textFaint
                font.family: Theme.font; font.pixelSize: 13
            }
        }

        // ---- status line
        Item {
            id: foot
            anchors.bottom: parent.bottom
            width: parent.width
            height: 30
            Rectangle { width: parent.width; height: 1; color: Theme.line }
            Text {
                x: 14
                width: parent.width - 28
                anchors.verticalCenter: parent.verticalCenter
                elide: Text.ElideRight
                text: aw.busy !== "" ? aw.busy
                    : am.count > 0 && aw.note !== "" ? aw.note
                    : aw.dragReady ? qsTr("Ready: drag them again to drop them where you want")
                    : Object.keys(aw.sel).length > 0 ? (aw.editable ? qsTr("%1 selected   ·   double-click opens, drag takes out, Delete removes, F2 renames")
                                                                    : qsTr("%1 selected   ·   double-click opens, drag takes out")).arg(Object.keys(aw.sel).length)
                    : aw.editable && aw.summary !== "" ? qsTr("%1   ·   drop files here to add them").arg(aw.summary)
                    : aw.summary
                color: aw.busy !== "" || aw.dragReady ? Theme.text : Theme.textFaint
                font.family: Theme.font; font.pixelSize: 12
            }
        }
    }

    // ---- a locked archive: its password (kept for as long as Nakazora Files runs)
    Rectangle {
        anchors.fill: parent
        visible: aw.needPw
        color: Qt.rgba(0, 0, 0, 0.55)
        MouseArea { anchors.fill: parent; hoverEnabled: true; acceptedButtons: Qt.AllButtons; onWheel: w => w.accepted = true }
        Rectangle {
            anchors.centerIn: parent
            width: Math.min(420, parent.width - 40)
            height: pwCol.implicitHeight + 36
            radius: 12
            color: Theme.menuBg
            border.color: Theme.line
            Column {
                id: pwCol
                x: 18; y: 18
                width: parent.width - 36
                spacing: 12
                Text { width: parent.width; text: qsTr("This archive is locked"); color: Theme.text; font.family: Theme.font; font.pixelSize: 16; font.weight: Font.Medium }
                Text {
                    width: parent.width
                    text: aw.pwWrong ? qsTr("That password didn't fit. Try again.") : qsTr("Type its password to look inside.")
                    color: aw.pwWrong ? "#ff8f8f" : Theme.textDim
                    font.family: Theme.font; font.pixelSize: 13
                    wrapMode: Text.Wrap
                }
                Rectangle {
                    width: parent.width; height: 34; radius: 8
                    color: Theme.field
                    border.width: 1
                    border.color: Theme.accent
                    TextInput {
                        SoftType {}
                        id: pwInput
                        anchors.fill: parent
                        anchors.leftMargin: 10; anchors.rightMargin: 10
                        verticalAlignment: TextInput.AlignVCenter
                        echoMode: pwShow.checked ? TextInput.Normal : TextInput.Password
                        color: Theme.text
                        selectionColor: Theme.selectionLine
                        font.family: Theme.font; font.pixelSize: 13
                        clip: true
                        Keys.onReturnPressed: aw.unlock()
                        Keys.onEscapePressed: aw.close()
                    }
                }
                // remembered until it is turned off again (shared with the extract dialog's password box)
                ShowCheck {
                    id: pwShow
                    label: qsTr("Show password")
                    onCheckedChanged: pwPrefs.setValue("show", checked)
                    Settings { id: pwPrefs; category: "passwords" }
                }
                Row {
                    spacing: 10
                    anchors.right: parent.right
                    Btn { label: qsTr("Close"); onClicked: aw.close() }
                    Btn { label: qsTr("Unlock"); active: true; onClicked: aw.unlock() }
                }
            }
        }
    }
    // ---- the box for a question, a new name, or the facts about the archive
    Rectangle {
        anchors.fill: parent
        visible: aw.box !== ""
        color: Qt.rgba(0, 0, 0, 0.55)
        MouseArea { anchors.fill: parent; hoverEnabled: true; acceptedButtons: Qt.AllButtons; onWheel: w => w.accepted = true }
        Item {
            id: boxKeys
            anchors.fill: parent
            Keys.onEscapePressed: aw.closeBox()
            Keys.onReturnPressed: aw.acceptBox()
            Keys.onEnterPressed: aw.acceptBox()
        }
        Rectangle {
            anchors.centerIn: parent
            width: Math.min(440, parent.width - 40)
            height: boxCol.implicitHeight + 36
            radius: 12
            color: Theme.menuBg
            border.color: Theme.line
            Column {
                id: boxCol
                x: 18; y: 18
                width: parent.width - 36
                spacing: 12
                Text { width: parent.width; text: aw.boxTitle; elide: Text.ElideMiddle; textFormat: Text.PlainText; color: Theme.text; font.family: Theme.font; font.pixelSize: 16; font.weight: Font.Medium }
                Text {
                    visible: aw.box !== "info" && aw.boxText !== ""
                    width: parent.width
                    text: aw.boxText
                    textFormat: Text.PlainText
                    color: aw.box === "rename" ? "#ff8f8f" : Theme.textDim
                    font.family: Theme.font; font.pixelSize: 13
                    wrapMode: Text.Wrap
                }
                Rectangle {
                    visible: aw.box === "rename"
                    width: parent.width; height: 34; radius: 8
                    color: Theme.field
                    border.width: 1
                    border.color: Theme.accent
                    TextInput {
                        SoftType {}
                        id: renameInput
                        anchors.fill: parent
                        anchors.leftMargin: 10; anchors.rightMargin: 10
                        verticalAlignment: TextInput.AlignVCenter
                        color: Theme.text
                        selectionColor: Theme.selectionLine
                        font.family: Theme.font; font.pixelSize: 13
                        clip: true
                        onTextEdited: aw.boxText = ""
                        Keys.onReturnPressed: aw.commitRename()
                        Keys.onEnterPressed: aw.commitRename()
                        Keys.onEscapePressed: aw.closeBox()
                    }
                }
                Grid {
                    visible: aw.box === "info"
                    columns: 2
                    columnSpacing: 16
                    rowSpacing: 7
                    Repeater {
                        model: aw.box !== "info" ? [] : [
                            [qsTr("Kind"), aw.info.kind], [qsTr("Files"), aw.info.files], [qsTr("Folders"), aw.info.folders],
                            [qsTr("Unpacked"), aw.info.size], [qsTr("Archive"), aw.info.ratio !== "" ? aw.info.packed + "   ·   " + aw.info.ratio : aw.info.packed],
                            [qsTr("Changed"), aw.info.modified], [qsTr("In"), aw.info.where],
                            [qsTr("Password"), aw.info.locked ? qsTr("Locked (unlocked for now)") : qsTr("None asked for")],
                            [qsTr("Can be changed"), aw.info.editable ? qsTr("Yes: Delete, F2, or drop files in") : qsTr("No. %1").arg(aw.info.whyNot)]
                        ].reduce((flat, pair) => flat.concat(pair), [])
                        delegate: Text {
                            required property string modelData
                            required property int index
                            width: index % 2 === 0 ? 110 : boxCol.width - 126
                            text: modelData
                            textFormat: Text.PlainText
                            wrapMode: Text.Wrap
                            color: index % 2 === 0 ? Theme.textFaint : Theme.text
                            font.family: Theme.font; font.pixelSize: 13
                        }
                    }
                }
                Row {
                    spacing: 10
                    anchors.right: parent.right
                    Btn { label: aw.box === "info" || (aw.box === "confirm" && aw.boxOk === "") ? qsTr("Close") : qsTr("Cancel"); onClicked: aw.closeBox() }
                    Btn {
                        visible: aw.box === "rename" || (aw.box === "confirm" && aw.boxOk !== "")
                        label: aw.box === "rename" ? qsTr("Rename") : aw.boxOk
                        active: true
                        onClicked: aw.acceptBox()
                    }
                }
            }
        }
    }
    ContextMenu { id: menu; focusReturn: keys }

    onNeedPwChanged: if (needPw) { pwInput.text = ""; pwShow.checked = String(pwPrefs.value("show", false)) === "true"; pwInput.forceActiveFocus() } else keys.forceActiveFocus()
    function unlock() {
        if (pwInput.text === "") return
        needPw = false
        note = ""
        reading = am.count === 0
        Opener.unlockArchive(archive, pwInput.text)
    }

    // ---- the window used last asks and tells about file jobs, and that can be this one
    Dialogs { id: dialogs; focusReturn: keys }
    Connections {
        target: Ops
        function onConflict(info) { if (dialogs.front) dialogs.showConflict(info) }
        function onFailed(title, text) { if (dialogs.front) dialogs.showError(title, text) }
    }

    // ---- shown beside the mouse while files are dragged out (Opener.dragOut)
    Rectangle {
        id: badge
        x: -2000
        width: badgeText.implicitWidth + 20
        height: 30
        radius: 8
        color: Theme.selection
        border.color: Theme.selectionLine
        Text {
            id: badgeText
            anchors.centerIn: parent
            color: Theme.text
            font.family: Theme.font; font.pixelSize: 13
        }
    }
}
