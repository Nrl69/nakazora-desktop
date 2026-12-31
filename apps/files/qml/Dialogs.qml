pragma ComponentBehavior: Bound
import QtQuick
import QtCore

// The windows that ask or tell something: delete confirmation, errors, "file already exists", Properties.
// Everything behind them is blocked; a click outside closes (for the name clash that means cancel).
Item {
    id: root
    anchors.fill: parent
    z: 200
    visible: kind !== ""
    property Item focusReturn
    readonly property bool front: Opener.frontWindow === Window.window // the window that asks and tells about jobs
    property string kind: ""
    property var info: ({})
    property var callback: null
    property string sizeText: ""
    // Properties: checksums ("" not asked, "running", "done", "error") and the programs that have it open
    property string hashState: ""
    property real hashPct: 0
    property var hashes: []
    property string hashErr: ""
    property var holders: []
    property string holdersTicket: ""
    function startHash() { hashState = "running"; hashPct = 0; hashErr = ""; hashes = []; Opener.hashFile(info.url) }
    function stopHash() { Opener.cancelHash(); hashState = "" }
    property real appear: 0
    onKindChanged: {
        if (kind !== "") { appear = 0; offX = 0; offY = 0; appearAnim.restart() }
        else if (waiting.length) Qt.callLater(showWaiting)
    }
    // The question about a name that is taken has to be answered (nothing else is copied until then): what comes up
    // meanwhile is shown after it
    property var waiting: []
    function waits(show) {
        if (kind !== "conflict") return false
        waiting.push(show)
        return true
    }
    function showWaiting() { while (kind === "" && waiting.length) waiting.shift()() }
    Component.onDestruction: if (kind === "conflict") Ops.cancelConflict()
    // how far the card was dragged away from the centre (Properties only; back to the centre on every open)
    property real offX: 0
    property real offY: 0
    NumberAnimation { id: appearAnim; target: root; property: "appear"; from: 0; to: 1; duration: Theme.ms(160); easing.type: Easing.OutCubic }

    function close() {
        if (kind === "conflict")
            Ops.cancelConflict()
        if (kind === "props") {
            Opener.stopMeasuring()
            Opener.cancelHash()
            hashState = ""
        }
        kind = ""
        callback = null
        apps = []
        if (focusReturn)
            focusReturn.forceActiveFocus()
    }
    function askConfirm(title, text, accept, danger, cb) {
        if (waits(() => askConfirm(title, text, accept, danger, cb))) return
        info = { title: title, text: text, accept: accept, danger: danger }
        callback = cb
        kind = "confirm"
        forceActiveFocus()
    }
    function showError(title, text) {
        if (waits(() => showError(title, text))) return
        info = { title: title, text: text }
        kind = "error"
        forceActiveFocus()
    }
    // a locked archive: ask for its password, then extract again with it
    property var pwReq: ({})
    function showPassword(archive, dest, openAfter, wrong) {
        if (waits(() => showPassword(archive, dest, openAfter, wrong))) return
        pwReq = { archive: archive, dest: dest, openAfter: openAfter, wrong: wrong, name: archive.substring(archive.lastIndexOf("/") + 1) }
        kind = "password"
        // the field takes the keys, not the dialog: typing must work without clicking into it first
        if (body.item && body.item.grab) body.item.grab(); else forceActiveFocus()
    }
    function doUnlock(password) {
        if (password === "") return
        const q = pwReq
        close()
        Opener.extractArchive(q.archive, q.dest, q.openAfter, password)
    }
    function showConflict(c) {
        info = c
        kind = "conflict"
        forceActiveFocus()
    }
    function answer(action, all) {
        kind = ""
        if (focusReturn)
            focusReturn.forceActiveFocus()
        Ops.resolveConflict(action, all) // (the next question can come at once)
    }
    // Extract an archive: where to, in a new folder or not, and whether to show the result
    property string exArchive: ""
    property string exName: ""
    property string exBase: ""
    property string exParent: ""
    property bool exNewFolder: true
    property bool exOpen: true
    readonly property string exDest: exNewFolder ? exParent.replace(/\/+$/, "") + "/" + exBase : exParent
    // file names go into styled text: they must not be read as markup
    function esc(s) { return s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;") }
    // what the archive holds, shown in the dialog (read when it opens)
    property var exFiles: []
    property int exTotal: 0
    property string exSummary: ""
    property string exNote: ""
    property bool exReading: false
    function showExtract(url) {
        if (waits(() => showExtract(url))) return
        const path = Opener.pathOf(url)
        exArchive = path
        exFiles = []
        exTotal = 0
        exSummary = ""
        exNote = ""
        exReading = true
        Opener.listArchive(path)
        exName = path.split("/").pop()
        exBase = Opener.archiveFolderName(path)
        exParent = path.substring(0, path.lastIndexOf("/")) || "/"
        exNewFolder = true
        exOpen = true
        kind = "extract"
        forceActiveFocus()
    }
    // Compress: the items into one new archive beside them (the kind and level chosen last are remembered)
    Settings { id: czPrefs; category: "compress" }
    property var czUrls: []
    property var czFormats: []
    property int czFormat: 0        // index into czFormats
    property int czLevel: 2         // 0 none, 1 fast, 2 normal, 3 smallest
    property string czName: ""
    property string czPassword: ""
    property int czSplitMb: 0
    readonly property int czLevelUsed: czKind.lockable ? czLevel : Math.max(1, czLevel)
    readonly property var czKind: czFormats.length > 0 ? czFormats[czFormat] : ({ format: 0, text: "", suffix: "", lockable: false })
    function showCompress(urls) {
        if (waits(() => showCompress(urls))) return
        czUrls = urls
        czFormats = Opener.compressFormats()
        if (czFormats.length === 0) { showError(qsTr("Can't compress"), qsTr("Neither 7z nor bsdtar is installed.")); return }
        czFormat = Math.max(0, czFormats.findIndex(f => f.suffix === String(czPrefs.value("suffix", ".zip"))))
        czLevel = Math.max(0, Math.min(3, Number(czPrefs.value("level", 2))))
        czPassword = ""
        czSplitMb = 0
        czName = czSuggested = ""
        czSuggest()
        kind = "compress"
        if (body.item && body.item.grab) body.item.grab(); else forceActiveFocus()
    }
    function czPick(i) {
        czFormat = i
        czSuggest()
    }
    // A name nothing has yet. One the user hasn't changed follows the kind (another ending may be free under another
    // name); on a network share it comes a moment later.
    property string czSuggested: ""
    property int czAsked: 0
    function czSuggest() {
        const mine = ++czAsked
        Opener.suggestArchiveName(czUrls, czKind.suffix, root, name => {
            if (mine !== root.czAsked) return
            if (root.czName === root.czSuggested) root.czName = name
            root.czSuggested = name
        })
    }
    function doCompress() {
        if (czName.trim() === "") return
        czPrefs.setValue("suffix", czKind.suffix)
        czPrefs.setValue("level", czLevel)
        Opener.compress(czUrls, czName, czKind.format, czLevelUsed, czKind.lockable ? czPassword : "", czKind.lockable ? czSplitMb : 0)
        close()
    }
    function doExtract() {
        Opener.extractArchive(exArchive, exDest, exOpen)
        close()
    }
    Connections {
        target: Opener
        function onFolderPicked(path) { root.exParent = path }
        function onArchiveListed(path, files, total, summary, error) {
            if (path !== root.exArchive) return
            root.exFiles = files
            root.exTotal = total
            root.exSummary = summary
            root.exNote = error
            root.exReading = false
        }
    }
    // "Choose another app…": every installed app, a box to narrow the list, and whether to always use the choice
    property var apps: []
    property string appFilter: ""
    property string appMime: ""
    property var appUrls: []
    property int appPick: -1
    property bool appAlways: false
    readonly property var appsShown: {
        const f = appFilter.trim().toLowerCase()
        return f === "" ? apps : apps.filter(a => a.name.toLowerCase().indexOf(f) >= 0)
    }
    onAppsShownChanged: appPick = appsShown.length > 0 ? 0 : -1
    function showApps(mime, urls) {
        if (waits(() => showApps(mime, urls))) return
        apps = Opener.allApps()
        appMime = mime
        appUrls = urls
        appFilter = ""
        appAlways = false
        kind = "apps"
    }
    function openWithPicked() {
        if (appPick < 0 || appPick >= appsShown.length) return
        const id = appsShown[appPick].id
        if (appAlways) Opener.setDefaultApp(appMime, id)
        Opener.openWith(id, appUrls)
        close()
    }
    // Properties: one item (editable: name, permissions) or several (just the totals)
    property int permBits: 0
    property int permOrig: 0
    property bool permRecursive: false
    property string nameText: ""
    // Apply only shows once something was changed
    readonly property bool propsDirty: info.editable === true
        && ((nameText.trim() !== "" && nameText !== info.name) || permBits !== permOrig || permRecursive)
    function showProperties(target) {
        if (waits(() => showProperties(target))) return
        // a list of selected URLs (a QList is array-like but not a JS Array) or one URL
        const urls = (target && typeof target !== "string" && typeof target.length === "number") ? Array.from(target) : [target]
        const url = urls[0]
        // filled in completely before it is assigned: bindings (propsDirty, Apply) only see a NEW object, not later edits to it
        // on a network share: what the list knows, at once; the rest is filled in when the share answers
        const share = Opener.onShare(url)
        const i = share ? Dir.known(url) : Opener.info(url)
        i.url = url
        i.multi = urls.length > 1
        i.editable = !i.multi && i.isLocal && !i.isTrash
        if (i.multi) {
            i.name = qsTr("%1 items").arg(urls.length)
            i.type = qsTr("Several items")
            i.path = qsTr("Selection in %1").arg(Dir.path)
        }
        info = i
        if (info.multi) {
            sizeText = Opener.formatSize(Dir.selectedSize)
        } else {
            sizeText = info.isDir ? qsTr("Counting…") : Opener.formatSize(info.size)
            if (info.isDir)
                Opener.measureFolder(url)
        }
        Opener.cancelHash()
        hashState = ""; hashes = []; hashErr = ""
        holders = []
        holdersTicket = "props" + Date.now()
        if (info.isLocal && !info.isTrash)
            Opener.findHolders(urls, holdersTicket)
        permBits = info.editable && !share ? Opener.permissionsOf(url) : -1
        permOrig = permBits
        permRecursive = false
        const mine = ++propsAsked
        permWaits = share && info.editable
        if (permWaits)
            Opener.details(url, root, found => { if (mine === root.propsAsked && root.kind === "props") root.fillProperties(found) })
        nameText = info.name
        offX = 0; offY = 0
        kind = "props"
        forceActiveFocus()
    }
    property int propsAsked: 0
    property bool permWaits: false // the permissions of an item on a share are still on their way
    function fillProperties(found) {
        permWaits = false
        if (found.permBits < 0) return // it is gone, or the share is: what the list knew stays
        const typed = nameText !== info.name
        const wasDir = info.isDir
        found.url = info.url
        found.multi = false
        found.editable = true
        info = found
        if (!typed) nameText = found.name
        if (!found.isDir) sizeText = Opener.formatSize(found.size)
        else if (!wasDir) { sizeText = qsTr("Counting…"); Opener.measureFolder(found.url) }
        permBits = permOrig = found.permBits
    }
    function applyProperties() {
        const url = info.url
        const renamed = info.editable && nameText.trim() !== "" && nameText !== info.name
        // ticking "Apply to everything inside" alone pushes the same bits down into the folder
        if (info.editable && (permBits !== permOrig || permRecursive))
            Opener.setPermissions(url, permBits, permRecursive, renamed ? nameText : "")
        else if (renamed)
            Ops.rename(url, nameText)
        close()
    }
    Connections {
        target: Opener
        function onPermissionsChanged(ok, error) { if (!ok && root.front) root.showError(qsTr("Couldn't change the permissions"), error) }
    }
    Connections {
        target: Opener
        function onHashProgress(url, fraction) {
            if (root.kind === "props" && root.hashState === "running" && url.toString() === root.info.url.toString())
                root.hashPct = fraction
        }
        function onHashDone(url, md5, sha1, sha256, error) {
            if (root.kind !== "props" || root.hashState !== "running" || url.toString() !== root.info.url.toString())
                return
            if (error !== "") { root.hashErr = error; root.hashState = "error" }
            else if (md5 !== "") { root.hashes = [["MD5", md5], ["SHA-1", sha1], ["SHA-256", sha256]]; root.hashState = "done" }
        }
        function onHoldersFound(ticket, found) {
            if (ticket === root.holdersTicket)
                root.holders = found
        }
        function onDirSizeReady(url, bytes, files, dirs, done) {
            if (root.kind === "props" && url.toString() === root.info.url.toString())
                root.sizeText = Opener.formatSize(bytes) + qsTr("  (%1 files, %2 folders)").arg(files).arg(dirs) + (done ? "" : qsTr("  · counting…"))
        }
    }
    Keys.onEscapePressed: close()
    Keys.onReturnPressed: { if (kind === "confirm") accept(); else if (kind === "error" || kind === "props") close() }
    function accept() {
        const cb = callback
        kind = ""
        callback = null
        if (focusReturn)
            focusReturn.forceActiveFocus()
        if (cb)
            cb()
    }

    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.AllButtons
        onPressed: root.close()
        onWheel: w => w.accepted = true
        Rectangle { anchors.fill: parent; color: Theme.dim; opacity: root.appear }
    }

    component DlgButton: Rectangle {
        id: b
        property string label
        property bool primary: false
        property bool danger: false
        signal clicked
        implicitWidth: Math.max(84, t.implicitWidth + 28)
        implicitHeight: 32
        radius: 7
        color: b.danger ? (m.containsMouse ? "#f07f83" : Theme.danger) : (b.primary ? (m.containsMouse ? Theme.accentHover : Theme.accent) : (m.containsMouse ? Theme.press : Theme.hover))
        Text {
            id: t
            anchors.centerIn: parent
            text: b.label
            color: (b.primary || b.danger) ? Theme.accentText : Theme.text
            font.family: Theme.font; font.pixelSize: 13
        }
        MouseArea { id: m; anchors.fill: parent; hoverEnabled: true; onClicked: b.clicked() }
    }

    Rectangle {
        id: card
        readonly property real centerX: (root.width - width) / 2
        readonly property real centerY: (root.height - height) / 2
        // stays fully inside the window however far it is dragged (or the window shrinks)
        x: Math.round(Math.max(8, Math.min(root.width - width - 8, centerX + root.offX)))
        y: Math.round(Math.max(8, Math.min(root.height - height - 8, centerY + root.offY)))
        width: root.kind === "extract" ? 520 : 460
        height: body.implicitHeight + 40
        radius: 12
        color: Theme.menuBg
        border.color: Theme.line
        opacity: root.appear
        scale: 0.96 + 0.04 * root.appear
        // clicks on the card itself don't reach the scrim; on Properties a press on the empty card drags it
        // (the name box, tick boxes and buttons sit above this area and keep their presses)
        MouseArea {
            anchors.fill: parent
            property point from
            property real fromX
            property real fromY
            cursorShape: root.kind === "props" && pressed ? Qt.ClosedHandCursor : Qt.ArrowCursor
            onPressed: m => { from = mapToItem(root, m.x, m.y); fromX = card.x; fromY = card.y }
            onPositionChanged: m => {
                if (root.kind !== "props") return
                const p = mapToItem(root, m.x, m.y)
                const nx = Math.max(8, Math.min(root.width - card.width - 8, fromX + p.x - from.x))
                const ny = Math.max(8, Math.min(root.height - card.height - 8, fromY + p.y - from.y))
                root.offX = nx - card.centerX
                root.offY = ny - card.centerY
            }
        }

        Loader {
            id: body
            x: 22; y: 20
            width: parent.width - 44
            sourceComponent: root.kind === "confirm" ? confirmC : root.kind === "error" ? errorC : root.kind === "conflict" ? conflictC : root.kind === "props" ? propsC : root.kind === "extract" ? extractC : root.kind === "compress" ? compressC : root.kind === "apps" ? appsC : root.kind === "password" ? passwordC : null
        }
    }

    Component {
        id: confirmC
        Column {
            spacing: 14
            // The title can carry a file name: wrap it (mid-word too, names often have no spaces) so it stays inside the card.
            Text { width: parent.width; text: root.info.title; color: Theme.text; font.family: Theme.font; font.pixelSize: 16; font.weight: Font.Medium; wrapMode: Text.Wrap; maximumLineCount: 4; elide: Text.ElideRight }
            Text { width: parent.width; text: root.info.text; color: Theme.textDim; wrapMode: Text.Wrap; font.family: Theme.font; font.pixelSize: 13 }
            Row {
                spacing: 10
                anchors.right: parent.right
                DlgButton { label: qsTr("Cancel"); onClicked: root.close() }
                DlgButton { label: root.info.accept; danger: root.info.danger === true; primary: root.info.danger !== true; onClicked: root.accept() }
            }
        }
    }
    Component {
        id: errorC
        Column {
            spacing: 14
            Text { width: parent.width; text: root.info.title; color: Theme.text; font.family: Theme.font; font.pixelSize: 16; font.weight: Font.Medium; wrapMode: Text.Wrap }
            Text { width: parent.width; text: root.info.text; color: Theme.textDim; wrapMode: Text.Wrap; font.family: Theme.font; font.pixelSize: 13 }
            DlgButton { anchors.right: parent.right; label: qsTr("OK"); primary: true; onClicked: root.close() }
        }
    }
    Component {
        id: compressC
        Column {
            spacing: 12
            function grab() { czField.forceActiveFocus(); czField.selectAll() }
            component Choice: Rectangle {
                id: ch
                property string label
                property bool on: false
                signal picked()
                width: chText.implicitWidth + 22; height: 30; radius: 8
                color: on ? Theme.accent : (chArea.containsMouse ? Theme.hover : Theme.field)
                Text { id: chText; anchors.centerIn: parent; text: ch.label; color: ch.on ? Theme.accentText : Theme.text; font.family: Theme.font; font.pixelSize: 12 }
                MouseArea { id: chArea; anchors.fill: parent; hoverEnabled: true; onClicked: ch.picked() }
            }
            Text {
                width: parent.width
                text: root.czUrls.length === 1 ? qsTr("Compress “%1”").arg(decodeURIComponent(root.czUrls[0].toString().split("/").pop())) : qsTr("Compress %1 items").arg(root.czUrls.length)
                elide: Text.ElideMiddle; color: Theme.text; font.family: Theme.font; font.pixelSize: 16; font.weight: Font.Medium
            }
            Text { text: qsTr("Name"); color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 12 }
            Row {
                spacing: 8
                width: parent.width
                Rectangle {
                    width: parent.width - czEnding.implicitWidth - 8; height: 34; radius: 8
                    color: Theme.field
                    border.width: czField.activeFocus ? 1 : 0
                    border.color: Theme.accent
                    TextInput {
                        SoftType {}
                        id: czField
                        anchors.fill: parent
                        anchors.leftMargin: 10; anchors.rightMargin: 10
                        verticalAlignment: TextInput.AlignVCenter
                        text: root.czName
                        onTextEdited: root.czName = text
                        color: Theme.text
                        selectionColor: Theme.selectionLine
                        font.family: Theme.font; font.pixelSize: 13
                        clip: true
                        Keys.onReturnPressed: root.doCompress()
                        Keys.onEscapePressed: root.close()
                    }
                }
                Text { id: czEnding; anchors.verticalCenter: parent.verticalCenter; text: root.czKind.suffix; color: Theme.textDim; font.family: Theme.font; font.pixelSize: 13 }
            }
            Text { text: qsTr("Kind"); color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 12 }
            Flow {
                width: parent.width
                spacing: 6
                Repeater {
                    model: root.czFormats
                    delegate: Choice {
                        required property var modelData
                        required property int index
                        label: modelData.text
                        on: root.czFormat === index
                        onPicked: root.czPick(index)
                    }
                }
            }
            Text { text: qsTr("How hard to squeeze"); color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 12 }
            Row {
                spacing: 6
                Repeater {
                    model: [qsTr("None"), qsTr("Fast"), qsTr("Normal"), qsTr("Smallest")]
                    delegate: Choice {
                        required property string modelData
                        required property int index
                        label: modelData
                        visible: index > 0 || root.czKind.lockable   // the tar kinds can't store without squeezing
                        on: root.czLevelUsed === index
                        onPicked: root.czLevel = index
                    }
                }
            }
            Text { visible: root.czKind.lockable; text: qsTr("Password (leave empty for none)"); color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 12 }
            Rectangle {
                visible: root.czKind.lockable
                width: parent.width; height: 34; radius: 8
                color: Theme.field
                border.width: czPw.activeFocus ? 1 : 0
                border.color: Theme.accent
                TextInput {
                    SoftType {}
                    id: czPw
                    anchors.fill: parent
                    anchors.leftMargin: 10; anchors.rightMargin: 10
                    verticalAlignment: TextInput.AlignVCenter
                    echoMode: czPwShow.checked ? TextInput.Normal : TextInput.Password
                    onTextEdited: root.czPassword = text
                    color: Theme.text
                    selectionColor: Theme.selectionLine
                    font.family: Theme.font; font.pixelSize: 13
                    clip: true
                    Keys.onReturnPressed: root.doCompress()
                    Keys.onEscapePressed: root.close()
                }
            }
            ShowCheck { id: czPwShow; visible: root.czKind.lockable; label: qsTr("Show password") }
            Text { visible: root.czKind.lockable; text: qsTr("Split into parts"); color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 12 }
            Row {
                visible: root.czKind.lockable
                spacing: 6
                Repeater {
                    model: [{ t: qsTr("One file"), mb: 0 }, { t: "25 MB", mb: 25 }, { t: "100 MB", mb: 100 }, { t: "700 MB", mb: 700 }, { t: "2 GB", mb: 2000 }, { t: "4 GB", mb: 4000 }]
                    delegate: Choice {
                        required property var modelData
                        label: modelData.t
                        on: root.czSplitMb === modelData.mb
                        onPicked: root.czSplitMb = modelData.mb
                    }
                }
            }
            Row {
                spacing: 10
                anchors.right: parent.right
                DlgButton { label: qsTr("Cancel"); onClicked: root.close() }
                DlgButton { label: qsTr("Compress"); primary: true; onClicked: root.doCompress() }
            }
        }
    }
    Component {
        id: passwordC
        Column {
            spacing: 12
            function grab() { pwField.forceActiveFocus() }
            Text { width: parent.width; text: qsTr("“%1” is locked").arg(root.pwReq.name); elide: Text.ElideMiddle; color: Theme.text; font.family: Theme.font; font.pixelSize: 16; font.weight: Font.Medium }
            Text {
                width: parent.width
                text: root.pwReq.wrong ? qsTr("That password didn't fit. Try again.") : qsTr("Type its password to extract it.")
                color: root.pwReq.wrong ? "#ff8f8f" : Theme.textDim
                wrapMode: Text.Wrap
                font.family: Theme.font; font.pixelSize: 13
            }
            Rectangle {
                width: parent.width; height: 34; radius: 8
                color: Theme.field
                border.width: pwField.activeFocus ? 1 : 0
                border.color: Theme.accent
                TextInput {
                    SoftType {}
                    id: pwField
                    anchors.fill: parent
                    anchors.leftMargin: 10; anchors.rightMargin: 10
                    verticalAlignment: TextInput.AlignVCenter
                    echoMode: pwShow.checked ? TextInput.Normal : TextInput.Password
                    color: Theme.text
                    selectionColor: Theme.selectionLine
                    font.family: Theme.font; font.pixelSize: 13
                    clip: true
                    Keys.onReturnPressed: root.doUnlock(text)
                    Keys.onEnterPressed: root.doUnlock(text)
                    Keys.onEscapePressed: root.close()
                    Component.onCompleted: forceActiveFocus()
                }
            }
            // remembered until it is turned off again (shared with the archive window's password bar)
            ShowCheck {
                id: pwShow
                label: qsTr("Show password")
                Component.onCompleted: checked = String(pwPrefs.value("show", false)) === "true"
                onCheckedChanged: pwPrefs.setValue("show", checked)
                Settings { id: pwPrefs; category: "passwords" }
            }
            Row {
                spacing: 10
                anchors.right: parent.right
                DlgButton { label: qsTr("Cancel"); onClicked: root.close() }
                DlgButton { label: qsTr("Extract"); primary: true; onClicked: root.doUnlock(pwField.text) }
            }
        }
    }
    Component {
        id: conflictC
        Column {
            spacing: 12
            Text { width: parent.width; text: root.info.isDir ? qsTr("This folder already exists") : qsTr("This file already exists"); color: Theme.text; font.family: Theme.font; font.pixelSize: 16; font.weight: Font.Medium }
            Text {
                width: parent.width
                text: root.info.isDir
                    ? qsTr("A folder called “%1” is already there. Merging puts the new files in it; files with the same name inside will be replaced.").arg(root.info.name)
                    : qsTr("“%1” is already in the destination folder.").arg(root.info.name)
                color: Theme.textDim; wrapMode: Text.Wrap; font.family: Theme.font; font.pixelSize: 13
            }
            Rectangle {
                width: parent.width; height: cols.implicitHeight + 20; radius: 8; color: Theme.field
                Row {
                    id: cols
                    x: 12; y: 10
                    spacing: 20
                    Column {
                        width: (parent.parent.width - 44) / 2
                        spacing: 3
                        Text { text: qsTr("Already there"); color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 11 }
                        Text { text: root.info.isDir ? qsTr("Folder") : Opener.formatSize(root.info.dstSize); color: Theme.text; font.family: Theme.font; font.pixelSize: 13 }
                        Text { text: Qt.formatDateTime(root.info.dstDate, ClockStyle.dateTime); color: Theme.textDim; font.family: Theme.font; font.pixelSize: 12 }
                    }
                    Column {
                        width: (parent.parent.width - 44) / 2
                        spacing: 3
                        Text { text: qsTr("Coming in"); color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 11 }
                        Text { text: root.info.srcSize < 0 ? "" : (root.info.srcIsDir ? qsTr("Folder") : Opener.formatSize(root.info.srcSize)); color: Theme.text; font.family: Theme.font; font.pixelSize: 13 }
                        Text { text: root.info.srcSize < 0 ? "" : Qt.formatDateTime(root.info.srcDate, ClockStyle.dateTime); color: Theme.textDim; font.family: Theme.font; font.pixelSize: 12 }
                    }
                }
            }
            Row {
                visible: root.info.left > 0
                spacing: 8
                Rectangle {
                    id: box
                    property bool on: false
                    width: 18; height: 18; radius: 4
                    color: on ? Theme.accent : "transparent"
                    border.color: on ? Theme.accent : Theme.textFaint
                    Text { anchors.centerIn: parent; visible: box.on; text: "✓"; color: Theme.accentText; font.pixelSize: 12 }
                    MouseArea { anchors.fill: parent; onClicked: box.on = !box.on }
                }
                Text { anchors.verticalCenter: parent.verticalCenter; text: qsTr("Do this for the other %1 as well").arg(root.info.left); color: Theme.textDim; font.family: Theme.font; font.pixelSize: 13 }
            }
            Row {
                spacing: 10
                anchors.right: parent.right
                DlgButton { label: qsTr("Skip"); onClicked: root.answer(1, box.on) }
                DlgButton { label: qsTr("Keep both"); onClicked: root.answer(2, box.on) }
                DlgButton { label: root.info.isDir ? qsTr("Merge and replace") : qsTr("Replace"); danger: true; onClicked: root.answer(0, box.on) }
            }
        }
    }
    Component {
        id: appsC
        Column {
            spacing: 12
            Text { width: parent.width; text: qsTr("Open with"); color: Theme.text; font.family: Theme.font; font.pixelSize: 16; font.weight: Font.Medium }
            Rectangle {
                width: parent.width; height: 34; radius: 8
                color: Theme.field
                border.width: 1
                border.color: Theme.accent
                Icon { x: 10; anchors.verticalCenter: parent.verticalCenter; name: "edit-find"; px: 15; opacity: 0.7 }
                TextInput {
                    SoftType {}
                    id: appSearch
                    anchors.fill: parent
                    anchors.leftMargin: 32; anchors.rightMargin: 10
                    verticalAlignment: TextInput.AlignVCenter
                    color: Theme.text
                    selectionColor: Theme.selectionLine
                    font.family: Theme.font; font.pixelSize: 13
                    clip: true
                    selectByMouse: true
                    onTextChanged: root.appFilter = text
                    Keys.onReturnPressed: root.openWithPicked()
                    Keys.onEnterPressed: root.openWithPicked()
                    Keys.onDownPressed: { root.appPick = Math.min(root.appsShown.length - 1, root.appPick + 1); appList.positionViewAtIndex(root.appPick, ListView.Contain) }
                    Keys.onUpPressed: { root.appPick = Math.max(0, root.appPick - 1); appList.positionViewAtIndex(root.appPick, ListView.Contain) }
                    Component.onCompleted: forceActiveFocus()
                    Text {
                        visible: appSearch.text === ""
                        anchors.verticalCenter: parent.verticalCenter
                        text: qsTr("Search apps")
                        color: Theme.textFaint
                        font.family: Theme.font; font.pixelSize: 13
                    }
                }
            }
            Item {
                width: parent.width
                height: 320
                ListView {
                    id: appList
                    anchors.fill: parent
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    model: root.appsShown
                    delegate: Rectangle {
                        id: appRow
                        required property var modelData
                        required property int index
                        width: appList.width - 12
                        height: 36
                        radius: 6
                        color: index === root.appPick ? Theme.selection : (appArea.containsMouse ? Theme.hover : "transparent")
                        border.width: index === root.appPick ? 1 : 0; border.color: Theme.selectionLine
                        Icon { x: 8; anchors.verticalCenter: parent.verticalCenter; name: appRow.modelData.icon; px: 22; tint: "" }
                        Text {
                            x: 40
                            width: parent.width - 48
                            anchors.verticalCenter: parent.verticalCenter
                            text: appRow.modelData.name
                            elide: Text.ElideRight
                            color: Theme.text
                            font.family: Theme.font; font.pixelSize: 13
                        }
                        MouseArea {
                            id: appArea
                            anchors.fill: parent
                            hoverEnabled: true
                            // the second press of a double click is timed here (Browser's click-watching layer on top
                            // refuses every press, and Qt then reports no double click to what is underneath)
                            property real lastPress: 0
                            onPressed: {
                                const now = Date.now()
                                const twice = root.appPick === appRow.index && now - lastPress <= Application.styleHints.mouseDoubleClickInterval
                                root.appPick = appRow.index
                                lastPress = now
                                if (twice) root.openWithPicked()
                            }
                        }
                    }
                }
                Scroller { target: appList }
            }
            Text {
                visible: root.appsShown.length === 0
                text: qsTr("No app with that name")
                color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 13
            }
            Row {
                spacing: 8
                Rectangle {
                    width: 18; height: 18; radius: 4
                    color: root.appAlways ? Theme.accent : "transparent"
                    border.color: root.appAlways ? Theme.accent : Theme.textFaint
                    Text { anchors.centerIn: parent; visible: root.appAlways; text: "✓"; color: Theme.accentText; font.pixelSize: 12 }
                    MouseArea { anchors.fill: parent; onClicked: root.appAlways = !root.appAlways }
                }
                Text { anchors.verticalCenter: parent.verticalCenter; text: qsTr("Always open this kind of file with the app"); color: Theme.textDim; font.family: Theme.font; font.pixelSize: 13 }
            }
            Row {
                spacing: 10
                anchors.right: parent.right
                DlgButton { label: qsTr("Cancel"); onClicked: root.close() }
                DlgButton { label: qsTr("Open"); primary: true; onClicked: root.openWithPicked() }
            }
        }
    }
    Component {
        id: extractC
        Column {
            spacing: 12
            Text { width: parent.width; text: root.exName; elide: Text.ElideMiddle; color: Theme.text; font.family: Theme.font; font.pixelSize: 16; font.weight: Font.Medium }
            // what is inside
            Text {
                text: root.exReading ? qsTr("Reading the contents…") : root.exNote !== "" ? root.exNote : qsTr("Inside   ·   %1").arg(root.exSummary)
                color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 12
            }
            Rectangle {
                visible: root.exFiles.length > 0
                width: parent.width
                height: Math.min(260, exList.contentHeight + 8)
                radius: 8
                color: Theme.field
                ListView {
                    id: exList
                    anchors.fill: parent
                    anchors.margins: 4
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    model: root.exFiles
                    delegate: Item {
                        id: exRow
                        required property var modelData
                        width: exList.width - 12
                        height: 24
                        // the folder part is dimmed so the file names stand out
                        readonly property int cut: modelData.name.lastIndexOf("/") + 1
                        Text {
                            x: 6
                            width: parent.width - 96
                            anchors.verticalCenter: parent.verticalCenter
                            textFormat: Text.StyledText
                            text: "<font color=\"" + Theme.textFaint + "\">" + root.esc(exRow.modelData.name.substring(0, exRow.cut)) + "</font>" + root.esc(exRow.modelData.name.substring(exRow.cut))
                            elide: Text.ElideMiddle
                            color: Theme.text
                            font.family: Theme.font; font.pixelSize: 12
                        }
                        Text {
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            text: exRow.modelData.size
                            color: Theme.textFaint
                            font.family: Theme.font; font.pixelSize: 12
                        }
                    }
                }
                Scroller { target: exList }
            }
            Text {
                visible: root.exTotal > root.exFiles.length
                text: qsTr("…and %1 more").arg(root.exTotal - root.exFiles.length)
                color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 12
            }
            Text { text: qsTr("Extract to"); color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 12 }
            Row {
                spacing: 8
                width: parent.width
                Rectangle {
                    width: parent.width - 100; height: 34; radius: 8
                    color: Theme.field
                    border.width: exField.activeFocus ? 1 : 0
                    border.color: Theme.accent
                    TextInput {
                        SoftType {}
                        id: exField
                        anchors.fill: parent
                        anchors.leftMargin: 10; anchors.rightMargin: 10
                        verticalAlignment: TextInput.AlignVCenter
                        text: root.exParent
                        onTextChanged: root.exParent = text
                        color: Theme.text
                        selectionColor: Theme.selectionLine
                        font.family: Theme.font; font.pixelSize: 13
                        clip: true
                        selectByMouse: true
                        Keys.onReturnPressed: root.doExtract()
                        Component.onCompleted: forceActiveFocus()
                    }
                }
                DlgButton { label: qsTr("Choose…"); onClicked: Opener.pickFolder(Dir.fromUserInput(root.exParent)) }
            }
            Row {
                spacing: 8
                Rectangle {
                    width: 18; height: 18; radius: 4
                    color: root.exNewFolder ? Theme.accent : "transparent"
                    border.color: root.exNewFolder ? Theme.accent : Theme.textFaint
                    Behavior on color { ColorAnimation { duration: Theme.ms(100) } }
                    Text { anchors.centerIn: parent; visible: root.exNewFolder; text: "✓"; color: Theme.accentText; font.pixelSize: 12 }
                    MouseArea { anchors.fill: parent; onClicked: root.exNewFolder = !root.exNewFolder }
                }
                Text { anchors.verticalCenter: parent.verticalCenter; text: qsTr("Put the files in a new folder called “%1”").arg(root.exBase); color: Theme.textDim; font.family: Theme.font; font.pixelSize: 13 }
            }
            Row {
                spacing: 8
                Rectangle {
                    width: 18; height: 18; radius: 4
                    color: root.exOpen ? Theme.accent : "transparent"
                    border.color: root.exOpen ? Theme.accent : Theme.textFaint
                    Behavior on color { ColorAnimation { duration: Theme.ms(100) } }
                    Text { anchors.centerIn: parent; visible: root.exOpen; text: "✓"; color: Theme.accentText; font.pixelSize: 12 }
                    MouseArea { anchors.fill: parent; onClicked: root.exOpen = !root.exOpen }
                }
                Text { anchors.verticalCenter: parent.verticalCenter; text: qsTr("Show the files when it's done"); color: Theme.textDim; font.family: Theme.font; font.pixelSize: 13 }
            }
            Text { width: parent.width; text: qsTr("The files will be put in %1").arg(root.exDest); wrapMode: Text.WrapAnywhere; color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 12 }
            Row {
                spacing: 10
                anchors.right: parent.right
                DlgButton { label: qsTr("Cancel"); onClicked: root.close() }
                DlgButton { label: qsTr("Extract"); primary: true; onClicked: root.doExtract() }
            }
        }
    }
    Component {
        id: propsC
        Column {
            spacing: 12
            Row {
                spacing: 12
                width: parent.width
                Icon { name: root.info.iconName ? root.info.iconName + "@" + Src.ending(root.info.name) : ""; px: 40 }
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - 52; height: 34; radius: 8
                    color: root.info.editable ? Theme.field : "transparent"
                    border.width: nameInput.activeFocus ? 1 : 0
                    border.color: Theme.accent
                    TextInput {
                        SoftType {}
                        id: nameInput
                        anchors.fill: parent
                        anchors.leftMargin: 10; anchors.rightMargin: 10
                        verticalAlignment: TextInput.AlignVCenter
                        readOnly: !root.info.editable
                        text: root.nameText
                        onTextChanged: root.nameText = text
                        color: Theme.text
                        selectionColor: Theme.selectionLine
                        font.family: Theme.font; font.pixelSize: 16; font.weight: Font.Medium
                        clip: true
                        selectByMouse: true
                        Keys.onReturnPressed: root.applyProperties()
                    }
                }
            }
            Rectangle { width: parent.width; height: 1; color: Theme.line }
            Grid {
                columns: 2
                columnSpacing: 16
                rowSpacing: 7
                Text { text: qsTr("Type"); color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 12 }
                Text { text: root.info.type; color: Theme.text; font.family: Theme.font; font.pixelSize: 13 }
                Text { text: qsTr("Location"); color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 12 }
                Text { width: 330; text: root.info.path; wrapMode: Text.WrapAnywhere; color: Theme.text; font.family: Theme.font; font.pixelSize: 13 }
                Text { text: qsTr("Size"); color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 12 }
                Text { text: root.sizeText; color: Theme.text; font.family: Theme.font; font.pixelSize: 13 }
                Text { visible: !root.info.multi; text: qsTr("Modified"); color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 12 }
                Text { visible: !root.info.multi; text: Qt.formatDateTime(root.info.modified, ClockStyle.dateTime); color: Theme.text; font.family: Theme.font; font.pixelSize: 13 }
                Text { visible: root.info.owner !== undefined && !root.info.multi; text: qsTr("Owner"); color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 12 }
                Text { visible: root.info.owner !== undefined && !root.info.multi; text: (root.info.owner ?? "") + " : " + (root.info.group ?? ""); color: Theme.text; font.family: Theme.font; font.pixelSize: 13 }
                Text { visible: root.info.linkTarget !== undefined; text: qsTr("Links to"); color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 12 }
                Text { visible: root.info.linkTarget !== undefined; width: 330; text: root.info.linkTarget ?? ""; wrapMode: Text.WrapAnywhere; color: Theme.text; font.family: Theme.font; font.pixelSize: 13 }
            }
            // the programs that have it open (Linux lets it be deleted anyway: this says who still uses it)
            Text {
                visible: root.holders.length > 0
                width: 330 + 16 + 70
                wrapMode: Text.Wrap
                text: qsTr("Open in: %1").arg(root.holders.map(h => h.name + " (" + h.pid + ")" + (h.what === "folder" ? qsTr(" working inside") : "")).join(", "))
                color: Theme.textDim; font.family: Theme.font; font.pixelSize: 12
            }
            // checksums of one file, read on demand (a big file takes a while)
            Column {
                visible: !root.info.multi && !root.info.isDir && root.info.isLocal === true
                spacing: 6
                Row {
                    spacing: 10
                    height: 28
                    Text { anchors.verticalCenter: parent.verticalCenter; text: qsTr("Checksums"); color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 12 }
                    DlgButton {
                        anchors.verticalCenter: parent.verticalCenter
                        visible: root.hashState === "" || root.hashState === "error"
                        implicitHeight: 26
                        label: qsTr("Work out")
                        onClicked: root.startHash()
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        visible: root.hashState === "running"
                        text: qsTr("Reading… %1 %").arg(Math.round(root.hashPct * 100))
                        color: Theme.textDim; font.family: Theme.font; font.pixelSize: 12
                    }
                    DlgButton {
                        anchors.verticalCenter: parent.verticalCenter
                        visible: root.hashState === "running"
                        implicitHeight: 26
                        label: qsTr("Stop")
                        onClicked: root.stopHash()
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        visible: root.hashState === "error"
                        text: root.hashErr
                        color: Theme.danger; font.family: Theme.font; font.pixelSize: 12
                    }
                }
                Repeater {
                    model: root.hashes
                    delegate: Row {
                        id: hrow
                        required property var modelData
                        spacing: 8
                        Text { width: 62; text: hrow.modelData[0]; color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 12 }
                        TextEdit {
                            width: 344
                            readOnly: true
                            selectByMouse: true
                            wrapMode: TextEdit.WrapAnywhere
                            text: hrow.modelData[1]
                            color: Theme.text
                            selectionColor: Theme.selectionLine
                            font.family: "monospace"; font.pixelSize: 11
                        }
                    }
                }
            }
            // permissions: who may read, write and run it
            Column {
                visible: root.permBits >= 0 || root.permWaits
                enabled: root.permBits >= 0
                opacity: enabled ? 1 : 0.4
                spacing: 6
                Text { text: qsTr("Permissions"); color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 12 }
                Column {
                    spacing: 8
                    Row {
                        Item { width: 70; height: 1 }
                        Repeater {
                            model: [qsTr("Read"), qsTr("Write"), qsTr("Run")]
                            delegate: Text { required property string modelData; width: 64; horizontalAlignment: Text.AlignHCenter; text: modelData; color: Theme.textDim; font.family: Theme.font; font.pixelSize: 12 }
                        }
                    }
                    Repeater {
                        model: [{ who: qsTr("Owner"), shift: 6 }, { who: qsTr("Group"), shift: 3 }, { who: qsTr("Others"), shift: 0 }]
                        delegate: Row {
                            id: prow
                            required property var modelData
                            Text { width: 70; anchors.verticalCenter: parent.verticalCenter; text: prow.modelData.who; color: Theme.text; font.family: Theme.font; font.pixelSize: 13 }
                            Repeater {
                                model: [4, 2, 1]
                                delegate: Item {
                                    id: cell
                                    required property int modelData
                                    readonly property int bit: modelData << prow.modelData.shift
                                    readonly property bool on: root.permBits >= 0 && (root.permBits & bit) !== 0
                                    width: 64; height: 24
                                    Rectangle {
                                        anchors.centerIn: parent
                                        width: 20; height: 20; radius: 5
                                        color: cell.on ? Theme.accent : "transparent"
                                        border.color: cell.on ? Theme.accent : Theme.textFaint
                                        Behavior on color { ColorAnimation { duration: Theme.ms(100) } }
                                        Text { anchors.centerIn: parent; visible: cell.on; text: "✓"; color: Theme.accentText; font.pixelSize: 13 }
                                    }
                                    MouseArea { anchors.fill: parent; onClicked: root.permBits = cell.on ? (root.permBits & ~cell.bit) : (root.permBits | cell.bit) }
                                }
                            }
                        }
                    }
                }
                Row {
                    visible: root.info.isDir === true
                    spacing: 8
                    Rectangle {
                        width: 18; height: 18; radius: 4
                        color: root.permRecursive ? Theme.accent : "transparent"
                        border.color: root.permRecursive ? Theme.accent : Theme.textFaint
                        Text { anchors.centerIn: parent; visible: root.permRecursive; text: "✓"; color: Theme.accentText; font.pixelSize: 12 }
                        MouseArea { anchors.fill: parent; onClicked: root.permRecursive = !root.permRecursive }
                    }
                    Text { anchors.verticalCenter: parent.verticalCenter; text: qsTr("Apply to everything inside"); color: Theme.textDim; font.family: Theme.font; font.pixelSize: 13 }
                }
            }
            Row {
                spacing: 10
                anchors.right: parent.right
                DlgButton { label: qsTr("Close"); onClicked: root.close() }
                DlgButton {
                    visible: root.propsDirty
                    label: qsTr("Apply")
                    primary: true
                    onClicked: root.applyProperties()
                }
            }
        }
    }
}
