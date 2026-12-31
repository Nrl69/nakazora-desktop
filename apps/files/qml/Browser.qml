pragma ComponentBehavior: Bound
import QtQuick
import QtCore

Item {
    id: win
    objectName: "browser"
    anchors.fill: parent

    // Tabs glide into their places only when a tab was opened, closed or moved. A change of the window's width moves
    // them at once: a glide that is already running when the next width comes in would trail behind the window.
    property bool tabGlide: false
    function glide() { tabGlide = true; glideOff.restart() }
    Timer { id: glideOff; interval: 320; onTriggered: win.tabGlide = false }

    // F5 / Ctrl+R look at the folder again. A Shortcut, not the key handler: that one only hears the keys while the file
    // list has the focus, not while the search box or the address bar does.
    Shortcut { sequences: ["F5", "Ctrl+R"]; onActivated: Dir.reload() }

    // A click anywhere else puts the search box and the address bar away (a text box keeps the focus otherwise).
    // This layer only looks: it refuses every press, so the click still goes to whatever was clicked.
    // (A PointHandler can't do this: it never sees a press that a MouseArea underneath took.)
    MouseArea {
        z: 40
        anchors.fill: parent
        acceptedButtons: Qt.AllButtons
        propagateComposedEvents: true
        onPressed: m => {
            m.accepted = false
            const inside = it => { const q = mapToItem(it, m.x, m.y); return q.x >= 0 && q.y >= 0 && q.x <= it.width && q.y <= it.height }
            if (addressBar.editing && !inside(addressBar) && !(addressBar.popup.visible && inside(addressBar.popup))) addressBar.stopEdit()
            if (search.input.activeFocus && !inside(search)) keys.forceActiveFocus()
        }
    }

    // "" = the file manager itself; "open", "save" or "dir" = Nakazora Files answering another app's file dialog
    property string mode: ""
    property bool multiple: true
    property string acceptLabel: ""
    property string heading: ""
    property string suggestedName: ""
    property var filters: []           // [{name, globs: [], mimes: []}]
    property int filterIndex: 0
    property string settingsCategory: "ui"
    readonly property bool chooser: mode !== ""
    readonly property string windowTitle: chooser ? qsTr("Nakazora Files — %1").arg(heading) : (pcPage ? qsTr("Your PC") : Dir.title) + " — Nakazora Files"

    // "This PC" (ThisPC.qml) is shown in place of the folder; the folder underneath stays where it was
    property bool pcPage: false
    property bool pcOpening: false     // a drive was just opened from the page
    property string pcOpened: ""       // … this one: Back from it returns to the page
    function showPc() {
        if (chooser) return
        search.text = ""
        pcPage = true
        keys.forceActiveFocus()
        Dir.warmIndex()   // a search from this page looks on every drive: its name index is made ready
    }
    // A search typed on the "This PC" page looks everywhere (the name index of every drive), not below one folder.
    // The page makes way for the results; emptying the search box brings it back.
    property bool pcSearch: false
    property real preSearchY: -1       // where the folder was scrolled to when a search began
    function goBack() {
        if (pcPage) { pcPage = false; return }
        // Back out of a search: the same folder as before it, where it was scrolled to
        if (Dir.filter !== "") {
            restoreY = preSearchY
            preSearchY = -1
            search.text = ""
            Dir.filter = ""
            keys.forceActiveFocus()
            tryRestoreScroll(false)
            restoreGiveUp.restart()
            return
        }
        const fromPc = pcOpened !== "" && Dir.url.toString() === pcOpened
        if (Dir.canBack) Dir.back()
        if (fromPc) { pcOpened = ""; showPc() }
    }
    // above the top folder is This PC, like Explorer
    function goUp() {
        if (pcPage) return
        if (Dir.isLocal && Dir.path === "/") showPc()
        else Dir.up()
    }
    // the items cut to the clipboard, as a set: they are drawn dimmed until pasted (or Esc)
    readonly property var cutSet: {
        const o = {}
        if (Ops.clipboardIsCut)
            for (const u of Ops.cutUrls) o[u] = true
        return o
    }
    // room left on the drive of the folder being shown (status bar)
    property string freeText: ""
    // "Copy to…" / "Move to…": what to do with the folder picked next
    property var pickAction: null
    function pickAndTransfer(move) {
        pickAction = { move: move, urls: selUrls() }
        Opener.pickFolder(Dir.url)
    }
    // the back / forward buttons on the side of the mouse
    MouseArea {
        z: 41
        anchors.fill: parent
        acceptedButtons: Qt.BackButton | Qt.ForwardButton
        onPressed: m => { if (m.button === Qt.BackButton) win.goBack(); else if (!win.pcPage) Dir.forward() }
    }
    // Every window hears the same file-job signals; only the one used last asks the question or shows the message.
    readonly property bool front: Opener.frontWindow === Window.window
    // the chooser asks for the result with these
    signal chosen(var urls, string filterName)
    signal canceled
    signal closeRequested

    Settings {
        id: cfg
        category: win.settingsCategory
        property string view: "grid"
        property int iconSize: 96
        property int sidebarW: 200
        property bool showHidden: false
        property int sortKey: 0
        property bool sortDesc: false
        property bool groupByDate: false
        property bool animations: true
        property real animSpeed: 1.25
        property real wheelStep: 2.8
        property bool showLength: false
        property bool rememberTabs: false
        property string colWidths: ""   // details view: column widths dragged by hand (JSON by column)
        property string session: ""     // the open tabs, for next time (JSON)
        property bool perFolderView: true
        property bool folderSizes: false  // folders get their size counted for the Size column // each folder keeps its own view and sort (the values above are the defaults)
    }
    // lengths of videos/songs are only read while they are wanted (sorting by length, or the column is on)
    Binding { target: Dir; property: "wantLengths"; value: cfg.showLength || Dir.sortKey === 4 }
    Binding { target: Dir; property: "countFolderSizes"; value: cfg.folderSizes }
    Binding { target: Theme; property: "animOn"; value: cfg.animations }
    Binding { target: Theme; property: "animSpeed"; value: cfg.animSpeed }

    // the view of the folder on show: its own (Opener.folderView) or the defaults in cfg
    property string curView: cfg.view
    property int curIcon: cfg.iconSize
    property bool applyingView: false
    readonly property string viewMode: curView
    function applyFolderView() {
        applyingView = true
        const m = cfg.perFolderView && !pcPage && Dir.url.toString() !== "" ? Opener.folderView(Dir.url) : ({})
        curView = m.view ?? cfg.view
        curIcon = m.icon ?? cfg.iconSize
        Dir.sortKey = m.sort ?? cfg.sortKey
        Dir.sortDescending = m.desc ?? cfg.sortDesc
        Dir.groupByDate = m.group ?? cfg.groupByDate
        applyingView = false
    }
    // a change of view or sort: kept for this folder, or (per-folder memory off) for every folder
    function viewEdited() {
        if (applyingView) return
        if (cfg.perFolderView && !pcPage && Dir.url.toString() !== "") {
            Opener.setFolderView(Dir.url, { view: curView, icon: curIcon, sort: Dir.sortKey, desc: Dir.sortDescending, group: Dir.groupByDate })
        } else {
            cfg.view = curView; cfg.iconSize = curIcon
            cfg.sortKey = Dir.sortKey; cfg.sortDesc = Dir.sortDescending; cfg.groupByDate = Dir.groupByDate
        }
    }
    function useViewEverywhere() {
        cfg.view = curView; cfg.iconSize = curIcon
        cfg.sortKey = Dir.sortKey; cfg.sortDesc = Dir.sortDescending; cfg.groupByDate = Dir.groupByDate
        Opener.forgetFolderViews()
    }
    Connections {
        target: Dir
        function onSortChanged() { win.viewEdited() }
        function onGroupByDateChanged() { win.viewEdited() }
    }
    readonly property var view: viewLoader.item
    property int renameRow: -1
    property bool renameNext: false
    property int anchorRow: -1
    property string typeBuffer: ""
    property var scrollMemory: ({})
    // where the folder being opened is to be scrolled to once its items are there (-1: nowhere).
    // A tab comes back where it was left (tabRestoreY, set right before its folder is opened); otherwise a folder
    // comes back where it was when we last left it (scrollMemory).
    property real restoreY: -1
    property real tabRestoreY: -1
    function tryRestoreScroll(force) {
        if (restoreY < 0 || !view) return
        const f = view.flick
        const room = Math.max(0, f.contentHeight - f.height)
        // not before the list is long enough: its items arrive after the folder itself
        if (room < restoreY && !force) return
        f.contentY = f.originY + Math.min(restoreY, room)
        restoreY = -1
    }
    // a folder that got shorter since never grows that long: stop waiting and go as far as it reaches
    Timer { id: restoreGiveUp; interval: 1500; onTriggered: win.tryRestoreScroll(true) }
    Connections {
        target: win.view ? win.view.flick : null
        function onContentHeightChanged() { win.tryRestoreScroll(false) }
    }
    property real slideFrom: 0
    property bool showLoading: false
    property int lastDepth: 0
    Timer { id: loadDelay; interval: 250; onTriggered: win.showLoading = Dir.loading }
    property real keepY: 0
    property bool keepYValid: false


    // ------------------------------------------------------------------ tabs
    // Each tab remembers where it is and its back/forward lists; the one model shows whichever tab is current.
    // `tabs` holds the data of each tab; `tabList` (ids only) is what the tab strip shows. The strip must not be fed the
    // array itself: every change of it would rebuild all the tab buttons (they would all grow in again at each switch).
    property var tabs: [{ id: 0, state: null, title: "" }]
    property int nextTabId: 1
    property int tab: 0
    // which way a tab switch went (1 = to a tab on the right), for the slide of the list
    property int switchDir: 0
    property real fadeFrom: 0
    ListModel { id: tabList; ListElement { tid: 0 } }
    readonly property int tabBarH: chooser ? 0 : 38
    function tabTitle(i) { return i === tab ? (pcPage ? qsTr("Your PC") : Dir.title) : (tabs[i]?.title || "") }
    // a tab that hasn't been shown yet is named from its address
    function urlTitle(url) {
        const u = url.toString()
        if (u.startsWith("trash:")) return qsTr("Recycle bin")
        if (u === Dir.fromUserInput("~").toString()) return qsTr("Home")
        const last = u.replace(/\/+$/, "").split("/").pop()
        try { return decodeURIComponent(last) || "/" } catch (e) { return last }
    }
    function saveTab() {
        const t = tabs.slice()
        t[tab] = { id: t[tab].id, state: Dir.saveState(), title: pcPage ? qsTr("Your PC") : Dir.title, pc: pcPage,
                   y: view ? view.flick.contentY - view.flick.originY : 0 }
        tabs = t
    }
    // puts a tab at `index` and, when `show`, goes to it
    function insertTab(index, state, title, pc, show) {
        glide()
        saveTab()
        const t = tabs.slice()
        const id = nextTabId++
        t.splice(index, 0, { id: id, state: state, title: title, pc: pc, y: 0 })   // a new tab starts at the top
        tabs = t
        tabList.insert(index, { tid: id })
        if (index <= tab && !show) tab++
        if (show) {
            switchDir = index > tab ? 1 : -1
            tab = index
            tabRestoreY = -1
            Dir.restoreState(state)
            pcPage = pc
            switchDir = 0
        }
        keys.forceActiveFocus()
    }
    // background: the new tab opens beside this one and stays out of the way (what "Open in new tab" and a middle click do);
    // otherwise (Ctrl+T, the + button) the new tab is shown at once
    function newTab(url, background) {
        if (chooser) return
        insertTab(tab + 1, { url: url ? url : Dir.url, back: [], forward: [] }, url ? urlTitle(url) : "", false, !background)
    }
    // Ctrl+Shift+T: the tab closed last comes back where it was, with its back/forward lists
    property var closedTabs: []
    function reopenTab() {
        if (chooser || closedTabs.length === 0) return
        const c = closedTabs.slice()
        const last = c.pop()
        closedTabs = c
        insertTab(Math.min(last.index, tabs.length), last.state, last.title, last.pc, true)
    }
    // The open tabs are written down whenever they change (not only when the window closes: a killed app keeps them too).
    function saveSession() {
        if (chooser || !sessionReady) return
        // the open tab's own entry is only brought up to date when it is left, so that one is read from the folder shown
        cfg.session = JSON.stringify({ tab: tab, tabs: tabs.map((t, i) => i === tab ? { url: Dir.url.toString(), pc: pcPage }
                                                                                    : { url: t.state.url.toString(), pc: !!t.pc }) })
    }
    property bool sessionReady: false
    Timer { id: sessionTimer; interval: 400; onTriggered: win.saveSession() }
    onTabsChanged: sessionTimer.restart()
    onTabChanged: { sessionTimer.restart(); asked++ }
    onPcPageChanged: { sessionTimer.restart(); asked++ }
    // the tabs of last time; false when there is nothing to bring back
    function restoreSession() {
        let saved = null
        try { saved = JSON.parse(cfg.session) } catch (e) { return false }
        if (!saved || !Array.isArray(saved.tabs)) return false
        // a folder that is gone (a drive not plugged in) is left out
        const list = saved.tabs.filter(t => t && typeof t.url === "string" && t.url !== "")
            .map(t => ({ url: Dir.fromUserInput(t.url), pc: !!t.pc, want: t === saved.tabs[saved.tab] }))
            .filter(t => !t.url.toString().startsWith("file:") || Opener.onShare(t.url) || Opener.urlExists(t.url)) // a share isn't waited for
        if (list.length === 0) return false
        Dir.open(list[0].url)
        pcPage = list[0].pc
        for (let i = 1; i < list.length; i++)
            insertTab(i, { url: list[i].url, back: [], forward: [] }, list[i].pc ? qsTr("Your PC") : urlTitle(list[i].url), list[i].pc, false)
        const want = list.findIndex(t => t.want)
        if (want > 0) switchTab(want)
        return true
    }
    function switchTab(i) {
        if (i === tab || i < 0 || i >= tabs.length) return
        glide()
        saveTab()
        switchDir = i > tab ? 1 : -1
        tab = i
        tabRestoreY = tabs[i].y ?? -1
        Dir.restoreState(tabs[i].state)
        pcPage = !!tabs[i].pc
        switchDir = 0
        keys.forceActiveFocus()
    }
    function closeTab(i) {
        if (tabs.length === 1) { closeRequested(); return }
        glide()
        saveTab()
        spawnGhost(i)
        closedTabs = closedTabs.concat([{ index: i, state: tabs[i].state, title: tabs[i].title, pc: !!tabs[i].pc }]).slice(-20)
        const t = tabs.slice()
        t.splice(i, 1)
        tabs = t
        tabList.remove(i)
        const next = Math.min(i < tab ? tab - 1 : tab, t.length - 1)
        const wasCurrent = i === tab
        // the neighbour that takes over comes in from the side it was on (the one on the right, unless it was the last)
        switchDir = i < t.length ? 1 : -1
        tab = next
        if (wasCurrent) { tabRestoreY = tabs[next].y ?? -1; Dir.restoreState(tabs[next].state); pcPage = !!tabs[next].pc }
        switchDir = 0
        keys.forceActiveFocus()
    }
    // a closed tab does not just vanish: a copy of it shrinks away where it was while the others glide over
    function spawnGhost(i) {
        if (Theme.animOn) ghostC.createObject(strip, { x: i * strip.step, width: strip.fullW, label: tabTitle(i) })
    }
    Component {
        id: ghostC
        Rectangle {
            id: g
            property string label
            z: -2
            height: parent.height
            radius: 9
            color: Theme.hover
            clip: true
            Text { x: 36; width: 150; anchors.verticalCenter: parent.verticalCenter; text: g.label; elide: Text.ElideRight; color: Theme.textDim; font.family: Theme.font; font.pixelSize: 13 }
            ParallelAnimation {
                running: true
                NumberAnimation { target: g; property: "width"; to: 0; duration: Theme.ms(220); easing.type: Easing.OutCubic }
                NumberAnimation { target: g; property: "opacity"; to: 0; duration: Theme.ms(220) }
                onFinished: g.destroy()
            }
        }
    }
    // puts a tab in another place (drag in the strip, Ctrl+Shift+PageUp/PageDown); the open tab stays the open tab
    function moveTab(from, to) {
        if (from === to || from < 0 || to < 0 || from >= tabs.length || to >= tabs.length) return
        glide()
        saveTab()
        const t = tabs.slice()
        t.splice(to, 0, t.splice(from, 1)[0])
        tabs = t
        tabList.move(from, to, 1)
        if (tab === from) tab = to
        else if (from < tab && to >= tab) tab--
        else if (from > tab && to <= tab) tab++
    }
    // the selection's total length: 4:05, 1:02:03, or 26 h 5 min past a day
    function lengthText(secs) {
        const s = Math.round(secs)
        const h = Math.floor(s / 3600), m = Math.floor(s % 3600 / 60), r = s % 60
        if (h >= 24) return qsTr("%1 h %2 min").arg(h).arg(m)
        const two = n => (n < 10 ? "0" : "") + n
        return h > 0 ? h + ":" + two(m) + ":" + two(r) : m + ":" + two(r)
    }
    function nextTab(step) { switchTab((tab + step + tabs.length) % tabs.length) }

    // ------------------------------------------------------------------ opening things
    // Looks at a place and calls then({exists, isFile, folderExists}): at once for this computer's disks, later for a
    // network share. An answer nobody waits for any more is dropped: something else was asked, or the window went on
    // to another folder, tab or page.
    property int asked: 0
    function look(url, then) {
        const mine = ++asked
        Opener.look(url, win, found => { if (mine === win.asked) then(found) })
    }
    Connections { target: Dir; function onUrlChanged() { win.asked++ } }
    function goTo(text) {
        if (text.trim().toLowerCase() === "this pc") { showPc(); return }
        pcPage = false
        const url = Dir.fromUserInput(text)
        look(url, found => {
            if (!found.isFile) Dir.open(url)
            else if (chooser && mode === "open") chosen([url], currentFilterName())
            else if (chooser && mode === "save") saveName.text = decodeURIComponent(url.toString().split("/").pop())
            else Opener.open([url])
        })
    }
    function currentFilterName() { return filters.length > 0 ? filters[Math.min(filterIndex, filters.length - 1)].name : "" }
    // Open and Save dialogs: one folder is selected, so the button (and Enter in the list) goes into it first,
    // like every file dialog; the button says "Open" while that is what it will do.
    readonly property bool opensFolder: {
        Dir.selectedCount   // re-read whenever the selection changes
        if (!chooser || mode === "dir") return false
        const rows = Dir.selectedRows()
        return rows.length === 1 && Dir.isDirAt(rows[0])
    }
    // the answer to another app's file dialog; `byName`: Enter was pressed in the name box, so the typed name counts,
    // not what happens to be selected in the list
    function acceptChoice(byName) {
        if (!chooser) return
        if (opensFolder && !byName) { Dir.open(Dir.urlAt(Dir.selectedRows()[0])); return }
        if (mode === "dir") {
            const sel = Dir.selectedUrls()
            const rows = Dir.selectedRows()
            chosen(sel.length > 0 && rows.every(r => Dir.isDirAt(r)) ? sel : [Dir.url], currentFilterName())
        } else if (mode === "open") {
            const rows = Dir.selectedRows()
            const files = rows.filter(r => !Dir.isDirAt(r)).map(r => Dir.urlAt(r))
            if (files.length > 0) chosen(files, currentFilterName())
        } else if (mode === "save") {
            // a plain name (no path typed) is stored the way this drive can hold it (":" on a Windows-format drive)
            const name = saveName.text.indexOf("/") >= 0 ? saveName.text.trim() : Ops.nameForDrive(Dir.url, saveName.text.trim())
            if (name === "") return
            const target = name.indexOf("/") >= 0 ? Dir.fromUserInput(name) : Dir.fromUserInput(Dir.path + "/" + name)
            const typed = saveName.text
            look(target, found => {
                if (saveName.text !== typed) return // changed while a share was being asked: Save is pressed again
                // a folder was typed ("Documents", "..", "~/Games", a full path): go there and keep the file name
                if (found.exists && !found.isFile) {
                    Dir.open(target)
                    saveName.text = suggestedName
                    saveName.selectAll()
                    return
                }
                // (local places only: look knows nothing about network ones)
                if (target.toString().startsWith("file:") && !found.folderExists) { errorBar.text = qsTr("That folder doesn't exist."); return }
                // (a URL made by C++ has no isLocalFile or toLocalFile in QML, so neither is used here)
                if (found.exists) {
                    dialogs.askConfirm(qsTr("Replace “%1”?").arg(name), qsTr("A file with this name already exists here. Saving will overwrite it."), qsTr("Replace"), true, function () { win.chosen([target], win.currentFilterName()) })
                } else {
                    chosen([target], currentFilterName())
                }
            })
        }
    }
    // Another app asks for a folder ("Show in folder" in a browser). The tab that is open keeps its folder: the asked
    // one comes up in a tab of its own, or in the tab that already shows it (so asking again does not pile tabs up).
    function openFromOutside(folder, select) {
        // on a share nobody has looked yet whether it is there, and a folder at all
        if (folder && Opener.onShare(folder)) {
            look(folder, found => found.isFile && !(select && select.toString() !== "") ? showFromOutside(Dir.parentUrl(folder), folder, true)
                                                                                        : showFromOutside(folder, select, found.exists))
            return
        }
        showFromOutside(folder, select, !folder || Opener.urlExists(folder))
    }
    function showFromOutside(folder, select, exists) {
        const bare = u => u.toString().replace(/\/+$/, "")
        const want = folder ? bare(folder) : ""
        if (want === "") {
            pcPage = false
        } else if (pcPage || bare(Dir.url) !== want) {
            const at = tabs.findIndex((t, i) => i !== tab && !t.pc && t.state && bare(t.state.url) === want)
            if (at >= 0) switchTab(at)
            else if (!want.startsWith("file:") || exists) newTab(folder, false)
            else { pcPage = false; Dir.open(folder) }   // a folder that is gone: says so, opens no empty tab
        }
        // after the switch: selecting goes to the model, which now shows that tab
        if (select && select.toString() !== "")
            Dir.selectWhenAppears(select)
    }
    function showPropertiesFor(url) {
        dialogs.showProperties(url)
    }
    function activateRow(row) {
        if (row < 0) return
        if (Dir.isDirAt(row))
            Dir.open(Dir.urlAt(row))
        else if (chooser) {
            Dir.selectOnly(row)
            // only a double click on an existing file takes its name (and then asks before replacing it); merely selecting it leaves the name alone
            if (mode === "save") saveName.text = decodeURIComponent(Dir.urlAt(row).toString().split("/").pop())
            acceptChoice()
        }
        else if (!Dir.isTrash) {
            // an archive: a window of our own that shows what is in it
            if (Opener.extractsOnOpen(Dir.urlAt(row))) openArchive(Dir.urlAt(row))
            // left and right in Nakazora View then go through this folder as it is shown here
            else if (!Opener.opensInStarView(Dir.mimeAt(row)) || !toStarView(row, true)) Opener.open([Dir.urlAt(row)])
        }
    }
    Component {
        id: archiveWindowC
        ArchiveWindow {
            onExtractAll: path => {
                // the extract dialog lives in this window: bring it to the front with it
                const w = win.Window.window
                if (w) { w.raise(); w.requestActivate() }
                dialogs.showExtract(Dir.fromUserInput(path))
            }
        }
    }
    property var archiveWindow: null   // the one opened last (the headless tests reach it through this)
    function openArchive(url) { archiveWindow = archiveWindowC.createObject(win, { archive: Opener.pathOf(url) }) }
    // Opening many files at once starts an app (often a window) for each: a stray Return after Ctrl+A would open
    // hundreds of them. Past this many, ask first.
    readonly property int openAskAbove: 10
    function openMany(count, run) {
        if (count <= openAskAbove) { run(); return }
        dialogs.askConfirm(qsTr("Open %1 files?").arg(count.toLocaleString(Qt.locale(), "f", 0)),
                           qsTr("They all open at once, and each one may get its own window."), qsTr("Open all"), false, run)
    }
    function openSelected() {
        if (chooser) { acceptChoice(); return }
        const rows = Dir.selectedRows()
        if (rows.length === 1) { activateRow(rows[0]); return }
        if (Dir.isTrash) return
        // several: folders open one by one is confusing, so only files open. The pictures, videos and songs among them go to
        // Nakazora View as one list in the order shown, the others each to their own app.
        const ours = {}   // by type, asked once each
        const seen = [], songs = [], files = []
        for (const r of rows) {
            if (Dir.isDirAt(r)) continue
            const url = Dir.urlAt(r), mime = Dir.mimeAt(r)
            if (ours[mime] === undefined) ours[mime] = /^(image|video|audio)\//.test(mime) && Opener.opensInStarView(mime)
            if (!ours[mime] || !url.toString().startsWith("file:")) files.push(url)
            else if (curView === "photos" && mime.startsWith("audio/")) songs.push(r) // shown after the pictures there
            else seen.push(r)
        }
        const together = seen.concat(songs), most = 2000   // as many as fit in one start of a program
        const paths = together.slice(0, most).map(r => Opener.pathOf(Dir.urlAt(r)))
        openMany(files.length, () => {
            if (files.length > 0) Opener.open(files)
            if (paths.length > 0) showInStarView(together[0], paths, 0, paths.length)
            if (together.length > most) toast.show(qsTr("Nakazora View shows the first %1 of them").arg(most.toLocaleString(Qt.locale(), "f", 0)))
        })
    }

    // ------------------------------------------------------------------ actions
    function selUrls() { return Dir.selectedUrls() }
    function copyPath() {
        const urls = selUrls()
        Opener.copyPaths(urls.length > 0 ? urls : [Dir.url])
        toast.show(qsTr("Path copied"))
    }
    function doCut() { Ops.cutToClipboard(selUrls()) }
    function doCopy() { Ops.copyToClipboard(selUrls()) }
    function doPaste() { if (!Dir.isTrash) Ops.paste(Dir.url) }
    // With several selected the name is typed on the focused one, and all of them get it with a number (like Explorer).
    function doRename() {
        const rows = Dir.selectedRows()
        if (rows.length === 0 || Dir.isTrash) return
        renameRow = view && rows.indexOf(view.currentRow) >= 0 ? view.currentRow : rows[0]
        if (view) view.scrollTo(renameRow)
    }
    function commitRename(row, text) {
        renameRow = -1
        if (row >= 0 && row < Dir.count) {
            if (Dir.selectedCount > 1 && Dir.isSelected(row)) Ops.renameMany(selUrls(), Dir.urlAt(row), text)
            else Ops.rename(Dir.urlAt(row), text)
        }
        keys.forceActiveFocus()
    }
    function doDuplicate() { if (!Dir.isTrash) Ops.duplicate(selUrls()) }
    function doShortcut() { if (!Dir.isTrash) Ops.makeShortcuts(selUrls(), Dir.url) }
    function doPasteShortcut() { if (!Dir.isTrash) Ops.pasteShortcuts(Dir.url) }
    function doNewWindow() { if (!chooser) Opener.newWindow(Dir.url) }
    // Space looks at the item under the pointer, without it having to be clicked first; else at the selected one.
    // The pointer only counts while it was the last thing to choose an item: after the arrow keys moved the
    // selection, a mouse left lying on some other item must not win.
    property bool hoverChose: false
    Connections {
        target: win.view
        ignoreUnknownSignals: true
        // (a list scrolled by the keys slides other items under a still pointer: that is not the pointer choosing)
        function onHoverRowChanged() { if (Date.now() - win.movedAt > 400) win.hoverChose = win.view.hoverRow >= 0 }
    }
    property double movedAt: 0
    function doQuickLook() {
        if (!view || Dir.isTrash) return
        const rows = Dir.selectedRows()
        const hover = hoverChose && view.hoverRow >= 0 && view.hoverRow < Dir.count ? view.hoverRow : -1
        if (hover < 0 && rows.length === 0) return
        // two text files chosen: side by side with their differences
        if (hover < 0 && rows.length === 2 && rows.every(r => !Dir.isDirAt(r) && quick.isText(Dir.mimeAt(r)) && Dir.urlAt(r).toString().startsWith("file:"))) {
            quick.compare(rows[0], rows[1])
            return
        }
        const row = hover >= 0 ? hover : rows.indexOf(view.currentRow) >= 0 ? view.currentRow : rows[0]
        moveTo(row, false)
        if (!toStarView(row, false)) quick.show(row)
    }
    // pictures, videos and songs open in Nakazora View, which steps through those of this folder in this order (false: it isn't
    // one). An opened picture or video steps past the songs, an opened song past the pictures; Photos shows the songs apart.
    function toStarView(row, opened) {
        const song = Dir.mimeAt(row).startsWith("audio/")
        const look = curView === "photos" ? Dir.lookList(row, 2000, song ? ["audio"] : ["image", "video"])
                   : opened ? Dir.lookList(row, 2000, song ? ["video", "audio"] : ["image", "video"]) : Dir.lookList(row, 2000)
        if (!look.paths || look.paths.length === 0) return false
        showInStarView(row, look.paths, look.index, opened ? 1 : 0)
        return true
    }
    function showInStarView(row, paths, index, opened) {
        lookRow = row
        lookTicket = Date.now() + "-" + Math.random() // every window hears Opener's answer: only this one's counts
        Opener.lookWith(paths, index, lookTicket, opened)
    }
    property int lookRow: -1
    property string lookTicket: ""
    Connections {
        target: Opener
        // Nakazora View could not start: the built-in quick look shows it after all
        function onLookFailed(ticket) { if (ticket === win.lookTicket && win.lookRow < Dir.count) quick.show(win.lookRow) }
    }
    function doDelete(permanent) {
        const urls = selUrls()
        if (urls.length === 0) return
        if (permanent || Dir.isTrash) {
            const what = urls.length === 1 ? qsTr("“%1”").arg(urls[0].toString().split("/").pop()) : qsTr("%1 items").arg(urls.length)
            dialogs.askConfirm(qsTr("Delete forever?"), qsTr("%1 will be deleted for good. This can't be undone.").arg(what), qsTr("Delete"), true, function () { Ops.remove(urls) })
        } else {
            Ops.trash(urls)
        }
    }
    function selFolders() { return Dir.selectedRows().filter(r => Dir.isDirAt(r)).map(r => Dir.urlAt(r)) }
    function doMoveOut(folders) {
        const what = folders.length === 1 ? qsTr("the folder “%1”").arg(folders[0].toString().split("/").pop()) : qsTr("the %1 selected folders").arg(folders.length)
        dialogs.askConfirm(qsTr("Move everything out?"),
            qsTr("Everything inside %1 moves up into “%2”. A folder left empty goes to the recycle bin.").arg(what).arg(Dir.title),
            qsTr("Move out"), false, function () { Ops.moveOutOfFolders(folders, Dir.url) })
    }
    function doRestore() { Ops.restore(selUrls()) }
    function doEmptyBin() {
        dialogs.askConfirm(qsTr("Empty the recycle bin?"), qsTr("Everything in it will be deleted for good. This can't be undone."), qsTr("Empty"), true, function () { Ops.emptyTrash() })
    }
    function doNewFolder() { if (!Dir.isTrash) { renameNext = true; Ops.newFolder(Dir.url, qsTr("New folder")) } }
    function doNewFile() { if (!Dir.isTrash) { renameNext = true; Ops.newFile(Dir.url, qsTr("New text document.txt")) } }
    function doProperties() {
        const urls = selUrls()
        dialogs.showProperties(urls.length > 0 ? urls : Dir.url)
    }
    function setView(mode) { curView = mode; viewEdited() }
    function setSort(key) { Dir.sortKey = key }
    function setGroupByDate() { Dir.groupByDate = !Dir.groupByDate }
    function toggleHidden() { Dir.showHidden = !Dir.showHidden; cfg.showHidden = Dir.showHidden }
    function zoomBy(step) { curIcon = Math.max(56, Math.min(224, curIcon + step * 16)); viewEdited() }

    // ------------------------------------------------------------------ menus
    function popupFrom(btn, items) {
        const p = btn.mapToItem(null, 0, btn.height + 4)
        menu.popup(items, p.x, p.y)
    }
    function newMenu(btn) {
        popupFrom(btn, [
            { text: qsTr("Folder"), icon: "folder-new", action: doNewFolder },
            { text: qsTr("Text document"), icon: "text-plain", action: doNewFile }
        ])
    }
    function sortMenu(btn) {
        const k = Dir.sortKey
        popupFrom(btn, [
            { text: qsTr("Name"), checked: k === 0, action: () => setSort(0) },
            { text: qsTr("Date modified"), checked: k === 1, action: () => setSort(1) },
            { text: qsTr("Size"), checked: k === 2, action: () => setSort(2) },
            { text: qsTr("Type"), checked: k === 3, action: () => setSort(3) },
            { text: qsTr("Length (videos, songs)"), checked: k === 4, action: () => setSort(4) },
            { separator: true },
            { text: qsTr("Ascending"), checked: !Dir.sortDescending, action: () => { Dir.sortDescending = false } },
            { text: qsTr("Descending"), checked: Dir.sortDescending, action: () => { Dir.sortDescending = true } },
            { separator: true },
            { text: qsTr("Group by date"), checked: Dir.groupByDate, action: setGroupByDate }
        ])
    }
    function viewMenu(btn) {
        popupFrom(btn, [
            { text: qsTr("Icons"), icon: "view-list-icons", checked: curView === "grid", action: () => setView("grid") },
            { text: qsTr("Details"), icon: "view-list-details", checked: curView === "list", action: () => setView("list") },
            { text: qsTr("Photos"), icon: "view-preview", checked: curView === "photos", action: () => setView("photos") },
            { separator: true },
            { text: qsTr("Bigger icons"), enabled: curView !== "list", action: () => zoomBy(1) },
            { text: qsTr("Smaller icons"), enabled: curView !== "list", action: () => zoomBy(-1) },
            { separator: true },
            { text: qsTr("Show only tagged"), enabled: Dir.isLocal, children: Dir.isLocal ? tagFilterItems() : [] },
            { separator: true },
            { text: qsTr("Remember view for each folder"), checked: cfg.perFolderView, action: () => { cfg.perFolderView = !cfg.perFolderView; win.applyFolderView() } },
            { text: qsTr("Use this view for all folders"), action: useViewEverywhere },
            { separator: true },
            { text: qsTr("Count folder sizes"), checked: cfg.folderSizes, action: () => { cfg.folderSizes = !cfg.folderSizes } },
            { text: qsTr("Show length column"), checked: cfg.showLength, enabled: curView === "list", action: () => { cfg.showLength = !cfg.showLength } },
            { text: qsTr("Scrolling speed"), children: [
                { text: qsTr("Normal"), checked: cfg.wheelStep < 2.4, action: () => { cfg.wheelStep = 2.0 } },
                { text: qsTr("Fast"), checked: cfg.wheelStep >= 2.4 && cfg.wheelStep < 3.4, action: () => { cfg.wheelStep = 2.8 } },
                { text: qsTr("Faster"), checked: cfg.wheelStep >= 3.4, action: () => { cfg.wheelStep = 4.0 } } ] },
            { text: qsTr("Animations (off = no motion at all)"), checked: cfg.animations, action: () => { cfg.animations = !cfg.animations } }
        ])
    }
    function moreMenu(btn) {
        popupFrom(btn, [
            { text: qsTr("Select all"), action: () => Dir.selectAll() },
            { text: qsTr("Invert selection"), action: () => Dir.invertSelection() },
            { separator: true },
            { text: qsTr("Show hidden files"), checked: Dir.showHidden, action: toggleHidden },
            { text: qsTr("Open terminal here"), icon: "utilities-terminal", enabled: Dir.isLocal, action: () => Opener.openTerminal(Dir.url) },
            { separator: true },
            { text: Ops.canUndo ? qsTr("Undo") + " " + Ops.undoText : qsTr("Undo"), icon: "edit-undo", enabled: Ops.canUndo, action: () => Ops.undo() },
            { text: qsTr("Redo"), icon: "edit-redo", enabled: Ops.canRedo, action: () => Ops.redo() },
            { separator: true },
            { text: qsTr("New window"), icon: "window-new", enabled: !chooser, action: doNewWindow },
            { text: qsTr("Reopen closed tab"), icon: "tab-new", enabled: closedTabs.length > 0, action: reopenTab },
            { text: qsTr("Remember open tabs"), checked: cfg.rememberTabs, enabled: !chooser, action: () => { cfg.rememberTabs = !cfg.rememberTabs } },
            { separator: true },
            { text: qsTr("Properties"), icon: "document-properties", action: doProperties }
        ])
    }
    function fileMenu(row, x, y) {
        const n = Dir.selectedCount
        const urls = selUrls()
        if (Dir.isTrash) {
            menu.popup([
                { text: qsTr("Restore"), icon: "edit-undo", action: doRestore },
                { text: qsTr("Delete forever"), icon: "edit-delete", danger: true, action: () => doDelete(true) },
                { separator: true },
                { text: qsTr("Properties"), icon: "document-properties", action: doProperties }
            ], x, y)
            return
        }
        const items = []
        const isDir = Dir.isDirAt(row)
        items.push({ text: qsTr("Open"), icon: isDir ? "folder-open" : "document-open", action: openSelected })
        if (isDir && !chooser) items.push({ text: qsTr("Open in new tab"), icon: "tab-new", action: () => newTab(Dir.urlAt(row), true) })
        if (!isDir) {
            const mime = Dir.mimeAt(row)
            const other = { text: qsTr("Choose another app…"), icon: "system-run", action: () => openMany(urls.length, () => dialogs.showApps(mime, urls)) }
            const apps = Opener.appsFor(mime).slice(0, 12).map(a => ({ text: a.name, icon: a.icon, action: () => openMany(urls.length, () => Opener.openWith(a.id, urls)) }))
            items.push(apps.length > 0 ? { text: qsTr("Open with"), icon: "system-run", children: apps.concat([{ separator: true }, other]) }
                                       : Object.assign(other, { text: qsTr("Open with…") }))
        } else if (n === 1) {
            items.push({ text: qsTr("Open terminal here"), icon: "utilities-terminal", action: () => Opener.openTerminal(Dir.urlAt(row)) })
        }
        // extract / compress (our own) and the entries other apps add
        const extras = Opener.extraActions(urls, Dir.mimeAt(row))
        if (extras.length > 0) {
            items.push({ separator: true })
            const arch = extras.filter(a => a.id.startsWith("xa:"))
            const more = extras.filter(a => !a.id.startsWith("xa:"))
            for (const a of arch)
                items.push({ text: a.text, icon: a.icon, action: () => a.id === "xa:extract-to" ? dialogs.showExtract(urls[0]) : a.id === "xa:compress" ? dialogs.showCompress(urls) : Opener.runExtraAction(a.id, urls) })
            if (more.length > 0 && more.length <= 3)
                for (const a of more)
                    items.push({ text: a.text, icon: a.icon, action: () => Opener.runExtraAction(a.id, urls) })
            else if (more.length > 3)
                items.push({ text: qsTr("More actions"), icon: "view-more-horizontal", children: more.map(a => ({ text: a.text, icon: a.icon, action: () => Opener.runExtraAction(a.id, urls) })) })
        }
        items.push({ separator: true })
        items.push({ text: qsTr("Cut"), icon: "edit-cut", action: doCut })
        items.push({ text: qsTr("Copy"), icon: "edit-copy", action: doCopy })
        items.push({ text: qsTr("Copy as path"), icon: "edit-copy", action: copyPath })
        if (!chooser) {
            items.push({ text: qsTr("Copy to…"), icon: "edit-copy", action: () => pickAndTransfer(false) })
            items.push({ text: qsTr("Move to…"), icon: "go-jump", action: () => pickAndTransfer(true) })
        }
        if (Dir.isLocal) {
            const allPinned = urls.every(u => PlacesModel.isPinned(u))
            items.push(allPinned ? { text: qsTr("Unpin from sidebar"), icon: "window-unpin", action: () => PlacesModel.unpin(urls) }
                                 : { text: qsTr("Pin to sidebar"), icon: "window-pin", action: () => PlacesModel.pin(urls) })
            const folders = selFolders()
            if (folders.length > 0 && !chooser)
                items.push({ text: folders.length === 1 ? qsTr("Move contents out of folder") : qsTr("Move contents out of folders"), icon: "go-up", action: () => doMoveOut(folders) })
        }
        if (Dir.isLocal && !chooser) {
            // Convert ▸ when every chosen file is a picture, or every one a video, or every one a song
            const kinds = Dir.selectedRows().map(r => Dir.isDirAt(r) ? "" : Dir.mimeAt(r).split("/")[0])
            const kind = kinds.length > 0 && kinds.every(k => k === kinds[0]) && ["image", "video", "audio"].indexOf(kinds[0]) >= 0 ? kinds[0] : ""
            const formats = kind !== "" ? Opener.convertFormats(kind) : []
            if (formats.length > 0)
                items.push({ text: qsTr("Convert to"), icon: "document-export", children: formats.map(f => ({ text: f.text, action: () => Opener.convert(urls, f.id) })) })
            const canTag = Tags.canTag(Dir.url)
            items.push({ text: qsTr("Tag"), icon: "tag", enabled: canTag, children: canTag ? tagItems(urls) : [] })
            items.push({ text: qsTr("Duplicate"), icon: "edit-duplicate", action: doDuplicate })
            items.push({ text: n === 1 ? qsTr("Create shortcut") : qsTr("Create shortcuts"), icon: "insert-link", action: doShortcut })
        }
        items.push({ text: qsTr("Rename"), icon: "edit-rename", action: doRename })
        items.push({ text: qsTr("Delete"), icon: "edit-delete", action: () => doDelete(false) })
        items.push({ separator: true })
        items.push({ text: qsTr("Properties"), icon: "document-properties", action: doProperties })
        menu.popup(items, x, y)
    }
    // colour tags: the names stay English on disk (other apps read them), the menu shows them translated
    readonly property var tagTitles: ({ Red: qsTr("Red"), Orange: qsTr("Orange"), Yellow: qsTr("Yellow"), Green: qsTr("Green"),
                                        Blue: qsTr("Blue"), Purple: qsTr("Purple"), Grey: qsTr("Grey") })
    readonly property var tagColours: ({ Red: "#e5534b", Orange: "#ec8e2c", Yellow: "#e6c53f", Green: "#57b05f", Blue: "#539bf5", Purple: "#b083f0", Grey: "#8b949e" })
    readonly property var tagOrder: ["Red", "Orange", "Yellow", "Green", "Blue", "Purple", "Grey"]
    function tagItems(urls) {
        const items = tagOrder.map(t => {
            const has = Tags.allHave(urls, t)
            return { text: tagTitles[t], dot: tagColours[t], checked: has, action: () => Tags.setTag(urls, t, !has) }
        })
        items.push({ separator: true })
        items.push({ text: qsTr("Remove colour tags"), action: () => Tags.clearColours(urls) })
        return items
    }
    function tagFilterItems() {
        const items = [{ text: qsTr("Everything"), checked: Dir.tagFilter === "", action: () => { Dir.tagFilter = "" } }]
        for (const t of tagOrder)
            items.push({ text: tagTitles[t], dot: tagColours[t], checked: Dir.tagFilter === t, action: () => { Dir.tagFilter = t } })
        return items
    }
    Connections {
        target: Tags
        function onFailed(text) { if (win.front) errorBar.text = qsTr("Couldn't change the tag: %1").arg(text) }
    }
    function backgroundMenu(x, y) {
        if (Dir.isTrash) {
            menu.popup([
                { text: qsTr("Empty the bin"), icon: "user-trash-full", enabled: Dir.count > 0, action: doEmptyBin },
                { separator: true },
                { text: qsTr("Select all"), action: () => Dir.selectAll() }
            ], x, y)
            return
        }
        menu.popup([
            { text: qsTr("New"), icon: "folder-new", children: [
                { text: qsTr("Folder"), icon: "folder-new", action: doNewFolder },
                { text: qsTr("Text document"), icon: "text-plain", action: doNewFile } ] },
            { text: qsTr("Paste"), icon: "edit-paste", enabled: Ops.clipboardHasFiles || Ops.clipboardHasImage, action: doPaste },
            { text: qsTr("Paste shortcut"), icon: "insert-link", enabled: Ops.clipboardHasFiles && !Ops.clipboardIsCut && Dir.isLocal, action: doPasteShortcut },
            { separator: true },
            { text: qsTr("Sort by"), icon: "view-sort", children: [
                { text: qsTr("Name"), checked: Dir.sortKey === 0, action: () => setSort(0) },
                { text: qsTr("Date modified"), checked: Dir.sortKey === 1, action: () => setSort(1) },
                { text: qsTr("Size"), checked: Dir.sortKey === 2, action: () => setSort(2) },
                { text: qsTr("Type"), checked: Dir.sortKey === 3, action: () => setSort(3) },
                { text: qsTr("Length (videos, songs)"), checked: Dir.sortKey === 4, action: () => setSort(4) },
                { separator: true },
                { text: qsTr("Group by date"), checked: Dir.groupByDate, action: setGroupByDate } ] },
            { text: qsTr("View"), icon: "view-list-icons", children: [
                { text: qsTr("Icons"), checked: curView === "grid", action: () => setView("grid") },
                { text: qsTr("Details"), checked: curView === "list", action: () => setView("list") },
                { text: qsTr("Photos"), checked: curView === "photos", action: () => setView("photos") } ] },
            { text: qsTr("Show hidden files"), checked: Dir.showHidden, action: toggleHidden },
            { separator: true },
            { text: qsTr("Copy folder path"), icon: "edit-copy", action: copyPath },
            { text: PlacesModel.isPinned(Dir.url) ? qsTr("Unpin from sidebar") : qsTr("Pin to sidebar"), icon: "window-pin", enabled: Dir.isLocal,
              action: () => PlacesModel.isPinned(Dir.url) ? PlacesModel.unpin([Dir.url]) : PlacesModel.pin([Dir.url]) },
            { text: qsTr("Open terminal here"), icon: "utilities-terminal", enabled: Dir.isLocal, action: () => Opener.openTerminal(Dir.url) },
            { text: qsTr("Refresh"), icon: "view-refresh", action: () => Dir.reload() },
            { text: qsTr("Disk usage"), icon: "drive-harddisk", enabled: Dir.isLocal && !chooser, action: () => diskUsage.open(Opener.pathOf(Dir.url)) },
            { text: qsTr("Properties"), icon: "document-properties", action: () => dialogs.showProperties(Dir.url) }
        ], x, y)
    }
    function placeMenu(row, x, y) {
        const url = PlacesModel.urlAt(row)
        const trash = url.toString().startsWith("trash:")
        const pinned = PlacesModel.kindAt(row) === "pin"
        const isFile = pinned && !PlacesModel.isDirAt(row)
        const pc = PlacesModel.kindAt(row) === "pc"
        const items = [{ text: qsTr("Open"), icon: isFile ? "document-open" : "folder-open", action: () => PlacesModel.activate(row, win) }]
        if (!chooser && !isFile && !pc) items.push({ text: qsTr("Open in new tab"), icon: "tab-new", action: () => newTab(url, true) })
        if (pinned) items.push({ text: qsTr("Unpin from sidebar"), icon: "window-unpin", action: () => PlacesModel.unpin([url]) })
        if (trash)
            items.push({ text: qsTr("Empty the bin"), icon: "user-trash-full", enabled: PlacesModel.trashFull, action: doEmptyBin })
        else if (url.isLocalFile && !isFile)
            items.push({ text: qsTr("Open terminal here"), icon: "utilities-terminal", action: () => Opener.openTerminal(url) })
        menu.popup(items, x, y)
    }

    // ------------------------------------------------------------------ keyboard
    function moveTo(next, extend) {
        if (next < 0 || !view) return
        hoverChose = false
        movedAt = Date.now()
        if (extend) {
            if (view.rangeRows) Dir.setSelection(view.rangeRows(anchorRow < 0 ? next : anchorRow, next), false)
            else Dir.selectRange(anchorRow < 0 ? next : anchorRow, next, false)
        } else {
            Dir.selectOnly(next)
            anchorRow = next
        }
        view.currentRow = next
        view.scrollTo(next)
    }
    function handleKey(e) {
        if (dialogs.kind !== "" || menu.opened || quick.opened) { e.accepted = true; return }
        const ctrl = (e.modifiers & Qt.ControlModifier) !== 0
        const shift = (e.modifiers & Qt.ShiftModifier) !== 0
        const alt = (e.modifiers & Qt.AltModifier) !== 0
        e.accepted = true
        // on "This PC" the keys must not reach the folder hidden under it (Delete would remove files you can't see)
        if (pcPage) {
            if (e.key === Qt.Key_Escape || e.key === Qt.Key_Backspace || (alt && e.key === Qt.Key_Left)) goBack()
            else if (ctrl && e.key === Qt.Key_T) { if (shift) reopenTab(); else newTab() }
            else if (ctrl && !shift && e.key === Qt.Key_N) doNewWindow()
            else if (ctrl && e.key === Qt.Key_W) closeTab(tab)
            else if (ctrl && (e.key === Qt.Key_Tab || e.key === Qt.Key_PageDown)) nextTab(1)
            else if (ctrl && (e.key === Qt.Key_Backtab || e.key === Qt.Key_PageUp)) nextTab(-1)
            else if ((ctrl && e.key === Qt.Key_L) || e.key === Qt.Key_F4 || (alt && e.key === Qt.Key_D)) addressBar.startEdit()
            else if ((e.key === Qt.Key_Return || e.key === Qt.Key_Enter) && pcView.selected >= 0) pcView.openRow(pcView.selected)
            else if (alt && e.key >= Qt.Key_1 && e.key <= Qt.Key_9) switchTab(e.key - Qt.Key_1)
            else e.accepted = false
            return
        }
        switch (e.key) {
        case Qt.Key_Left: case Qt.Key_Right: case Qt.Key_Up: case Qt.Key_Down:
        case Qt.Key_Home: case Qt.Key_End: case Qt.Key_PageUp: case Qt.Key_PageDown:
            if (ctrl && shift && e.key === Qt.Key_PageDown) { moveTab(tab, Math.min(tab + 1, tabs.length - 1)); return }
            if (ctrl && shift && e.key === Qt.Key_PageUp) { moveTab(tab, Math.max(tab - 1, 0)); return }
            if (ctrl && e.key === Qt.Key_PageDown) { nextTab(1); return }
            if (ctrl && e.key === Qt.Key_PageUp) { nextTab(-1); return }
            if (alt && e.key === Qt.Key_Left) { goBack(); return }
            if (alt && e.key === Qt.Key_Right) { Dir.forward(); return }
            if (alt && e.key === Qt.Key_Up) { goUp(); return }
            if (view) moveTo(view.target(view.currentRow, e.key), shift)
            return
        case Qt.Key_Return: case Qt.Key_Enter:
            if (alt) doProperties(); else openSelected()
            return
        case Qt.Key_F2: doRename(); return
        case Qt.Key_F5: Dir.reload(); return
        case Qt.Key_F4: addressBar.startEdit(); return
        case Qt.Key_F3: search.input.forceActiveFocus(); return
        case Qt.Key_Delete: doDelete(shift); return
        case Qt.Key_Backspace: goBack(); return
        case Qt.Key_Menu: keyMenu(); return
        case Qt.Key_F10: if (shift) { keyMenu(); return } break
        case Qt.Key_Escape:
            if (Dir.filter !== "") { search.text = "" ; Dir.filter = "" }
            else if (Ops.clipboardIsCut) Ops.cancelCut()   // like Explorer: Esc takes back a cut
            else if (Dir.selectedCount > 0) Dir.clearSelection()
            else if (chooser) canceled()
            return
        }
        if (ctrl) {
            switch (e.key) {
            case Qt.Key_A: Dir.selectAll(); return
            case Qt.Key_C: if (shift) copyPath(); else doCopy(); return
            case Qt.Key_X: doCut(); return
            case Qt.Key_V: doPaste(); return
            case Qt.Key_Z: Ops.undo(); return
            case Qt.Key_Y: Ops.redo(); return
            case Qt.Key_L: addressBar.startEdit(); return
            case Qt.Key_T: if (shift) reopenTab(); else newTab(); return
            case Qt.Key_D: doDuplicate(); return
            case Qt.Key_W: closeTab(tab); return
            case Qt.Key_Tab: nextTab(1); return
            case Qt.Key_Backtab: nextTab(-1); return
            case Qt.Key_PageDown: nextTab(1); return
            case Qt.Key_PageUp: nextTab(-1); return
            case Qt.Key_F: case Qt.Key_E: search.input.forceActiveFocus(); return
            case Qt.Key_H: toggleHidden(); return
            case Qt.Key_N: if (shift) doNewFolder(); else doNewWindow(); return
            case Qt.Key_1: setView("grid"); return
            case Qt.Key_2: setView("list"); return
            case Qt.Key_3: setView("photos"); return
            case Qt.Key_Plus: case Qt.Key_Equal: zoomBy(1); return
            case Qt.Key_Minus: zoomBy(-1); return
            }
        }
        if (alt && e.key === Qt.Key_D) { addressBar.startEdit(); return }
        if (alt && e.key >= Qt.Key_1 && e.key <= Qt.Key_9) { switchTab(e.key - Qt.Key_1); return }
        // Space on its own: a quick look at the selected item (in the middle of a typed name it is just a space)
        if (!ctrl && !alt && e.key === Qt.Key_Space && typeBuffer === "") { doQuickLook(); return }
        // type a few letters to jump to a name
        if (!ctrl && !alt && e.text.length === 1 && e.text >= " ") {
            typeBuffer += e.text
            typeTimer.restart()
            // the same letter again and again goes through the names that start with it, one per press
            const cycling = typeBuffer.length > 1 && typeBuffer.toLowerCase().split("").every(c => c === typeBuffer[0].toLowerCase())
            const word = cycling ? typeBuffer[0] : typeBuffer
            const from = word.length === 1 ? (view ? view.currentRow + 1 : 0) : (view ? view.currentRow : 0)
            const row = Dir.findPrefix(word, from)
            if (row >= 0) moveTo(row, false)
            return
        }
        e.accepted = false
    }
    Timer { id: typeTimer; interval: 900; onTriggered: win.typeBuffer = "" }
    // the Menu key (or Shift+F10): the right-click menu of the selected item, or of the folder
    function keyMenu() {
        const row = view && Dir.selectedCount > 0 ? Math.max(view.currentRow, Dir.selectedRows()[0]) : -1
        if (row >= 0) {
            view.scrollTo(row)
            const p = view.rowCenter(row)
            fileMenu(row, p.x, p.y)
        } else {
            const p = area.mapToItem(null, 40, 40)
            backgroundMenu(p.x, p.y)
        }
    }

    // ------------------------------------------------------------------ model and service events
    Connections {
        target: Dir
        // remember where the folder we leave is scrolled to (asked before its list is emptied, which scrolls to the top)
        function onAboutToLeave() {
            if (win.view && Dir.url.toString() !== "")
                win.scrollMemory[Dir.url.toString()] = win.view.flick.contentY - win.view.flick.originY
        }
        function onUrlChanged() {
            sessionTimer.restart()
            win.pcPage = false
            win.applyFolderView()
            win.freeText = ""
            Opener.requestFreeSpace(Dir.url)
            win.restoreY = win.tabRestoreY >= 0 ? win.tabRestoreY : (win.scrollMemory[Dir.url.toString()] ?? -1)
            win.tabRestoreY = -1
            restoreGiveUp.stop()
            // deeper = in (slide from the right), shallower = out (from the left), the same depth (a tab switch): no slide
            const depth = Dir.path.split("/").filter(p => p !== "").length
            win.slideFrom = win.switchDir !== 0 ? win.switchDir * 40 : (depth > win.lastDepth ? 26 : (depth < win.lastDepth ? -26 : 0))
            win.fadeFrom = win.switchDir !== 0 ? 0.3 : 0
            win.lastDepth = depth
            enterAnim.restart()
            win.showLoading = false
            loadDelay.restart()
            win.renameRow = -1
            win.anchorRow = -1
            win.pcSearch = false   // before the text goes: an emptied box must not bring "This PC" back now
            Dir.everywhere = false
            search.text = ""
            Dir.filter = ""
            errorBar.text = ""
            if (win.view) { win.view.currentRow = -1; win.view.flick.contentY = win.view.flick.originY }
        }
        function onLoadingChanged() {
            if (!Dir.loading) { win.showLoading = false; loadDelay.stop() }
            // once per visit: a later refresh of the folder must not throw the view back to where it was when we arrived
            if (!Dir.loading && win.restoreY >= 0) {
                win.tryRestoreScroll(false)
                restoreGiveUp.restart()
            }
        }
        function onListAboutToReplace() {
            if (win.view) { win.keepY = win.view.flick.contentY - win.view.flick.originY; win.keepYValid = true }
        }
        function onListReplaced() {
            if (win.keepYValid && win.view) {
                win.keepYValid = false
                const v = win.view
                Qt.callLater(() => { v.flick.contentY = v.flick.originY + win.keepY })
            }
        }
        // a date group was folded or opened: the row numbers the keyboard remembers mean other items now
        function onGroupToggled() {
            win.anchorRow = -1
            if (win.view) win.view.currentRow = -1
        }
        function onScrollRequested(row) {
            if (win.view) { win.view.currentRow = row; win.view.scrollTo(row) }
            win.anchorRow = row
            if (win.renameNext) {
                win.renameNext = false
                win.renameRow = row
            }
        }
        function onError(message) { errorBar.text = message }
    }
    Connections {
        target: Ops
        function onCreated(url) { Dir.selectWhenAppears(url) }
        function onConflict(info) { if (win.front) dialogs.showConflict(info) }
        function onFailed(title, text) { win.renameNext = false; if (win.front) dialogs.showError(title, text) }
        function onToast(text) { if (win.front) toast.show(text) }
        function onAllJobsFinished() { Opener.requestFreeSpace(Dir.url) }
    }
    Connections {
        target: Opener
        function onToast(text) { if (win.front) toast.show(text) }
        function onFailed(text) { if (win.front) dialogs.showError(qsTr("Can't open that"), text) }
        function onConvertFailed(text) { if (win.front) dialogs.showError(qsTr("Couldn't convert"), text) }
        function onFreeSpaceReady(url, text) { if (url.toString() === Dir.url.toString()) win.freeText = text }
        function onFolderPicked(path) {
            const a = win.pickAction
            win.pickAction = null
            if (!a || path === "" || dialogs.kind !== "") return
            if (a.move) Ops.moveTo(a.urls, Dir.fromUserInput(path))
            else Ops.copyTo(a.urls, Dir.fromUserInput(path))
        }
        function onPasswordNeeded(archive, dest, openAfter, wrong) { if (win.front) dialogs.showPassword(archive, dest, openAfter, wrong) }
        function onFilesLeftOut(names) {
            if (!win.front) return
            const shown = names.slice(0, 20).join("\n") + (names.length > 20 ? "\n" + qsTr("…and %1 more").arg(names.length - 20) : "")
            dialogs.showError(qsTr("Left out: the part they begin in is missing"), shown)
        }
        function onCompressFinished(ok, archive, error) {
            if (!win.front) return
            if (ok) {
                toast.show(qsTr("Made %1").arg(archive.substring(archive.lastIndexOf("/") + 1)))
                Dir.selectWhenAppears(Dir.fromUserInput(archive))
            } else {
                dialogs.showError(qsTr("Couldn't compress"), error !== "" ? error : qsTr("The archive couldn't be made."))
            }
        }
        function onExtractFinished(ok, dest, openAfter, error) {
            if (!win.front) return
            if (ok) {
                // on success `error` carries a note about what was left out, if anything
                toast.show(error !== "" ? qsTr("Extracted. %1").arg(error) : qsTr("Extracted to %1").arg(dest))
                if (openAfter) Dir.open(Dir.fromUserInput(dest))
            } else {
                dialogs.showError(qsTr("Couldn't extract"), error !== "" ? error : qsTr("The archive couldn't be unpacked."))
            }
        }
    }
    Connections {
        target: PlacesModel
        // The places model is shared by every window and file dialog: only the one that was clicked in follows.
        function onOpenRequested(url, asker) {
            if (asker !== win) return
            if (url.toString().startsWith("thispc:")) { win.showPc(); return }
            const fromPc = win.pcOpening
            win.pcOpening = false
            win.pcPage = false
            Dir.open(url)
            win.pcOpened = fromPc ? Dir.url.toString() : ""
        }
        function onOpenFileRequested(url, asker) {
            if (asker !== win) return
            // in a file dialog a pinned file is an answer (or a name to save over), not something to start an app with
            if (!chooser) Opener.open([url])
            else if (mode === "open") chosen([url], currentFilterName())
            else {
                Dir.open(Dir.parentUrl(url))
                if (mode === "save") saveName.text = decodeURIComponent(url.toString().split("/").pop())
            }
        }
        function onFailed(text, asker) { if (asker === win) dialogs.showError(qsTr("Drive"), text) }
    }

    property url startUrl
    function applyFilter() {
        const f = filters.length > 0 ? filters[Math.min(filterIndex, filters.length - 1)] : null
        Dir.setTypeFilter(f ? f.globs : [], f ? f.mimes : [])
    }
    onFiltersChanged: applyFilter()
    onFilterIndexChanged: applyFilter()
    Connections {
        target: Dir
        function onSelectionChanged() {
            if (win.chooser && !win.multiple && Dir.selectedCount > 1 && win.view)
                Dir.selectOnly(Math.max(0, win.view.currentRow))
        }
    }
    Component.onCompleted: {
        Dir.showHidden = cfg.showHidden
        applyingView = true
        Dir.sortKey = cfg.sortKey
        Dir.sortDescending = cfg.sortDesc
        Dir.groupByDate = cfg.groupByDate
        applyingView = false
        Dir.foldersOnly = mode === "dir"
        applyFilter()
        if (startUrl.toString() !== "") {
            Dir.open(startUrl)
            return
        }
        let start = chooser ? "" : StartPath
        if (start === "") {
            // Only a window started plainly brings the tabs of last time back and writes them down again. One opened for
            // a certain folder ("show in folder", Ctrl+N) shows just that and leaves the remembered tabs alone.
            sessionReady = !chooser
            if (chooser || !cfg.rememberTabs || !restoreSession())
                Dir.open(Dir.fromUserInput("~"))
            return
        }
        const url = Dir.fromUserInput(start)
        // (a URL made by C++ has no isLocalFile or toLocalFile in QML, so look asks C++ whether it is a file)
        look(url, found => {
            if (found.isFile) {
                Dir.open(Dir.parentUrl(url))
                Dir.selectWhenAppears(url)
            } else {
                Dir.open(url)
            }
        })
    }

    // ------------------------------------------------------------------ layout
    Item {
        id: keys
        anchors.fill: parent
        focus: true
        Keys.onPressed: e => win.handleKey(e)

        Column {
            anchors.fill: parent

            // tabs
            Rectangle {
                visible: !win.chooser
                width: parent.width
                height: win.tabBarH
                color: Theme.bg
                Item {
                    id: strip
                    readonly property real fullW: Math.max(90, Math.min(220, (win.width - 80) / tabList.count))
                    readonly property real step: fullW + 2
                    property real dragX: -1 // where the tab being dragged is, -1 when none
                    // the open tab's background is one piece that slides from tab to tab (and follows a dragged tab)
                    Rectangle {
                        id: pill
                        z: -1
                        height: parent.height
                        radius: 9
                        color: Theme.chrome
                        width: strip.fullW
                        x: strip.dragX >= 0 ? strip.dragX : win.tab * strip.step
                        Behavior on x { enabled: win.tabGlide && strip.dragX < 0; NumberAnimation { duration: Theme.ms(240); easing.type: Easing.OutCubic } }
                        Behavior on width { enabled: win.tabGlide; NumberAnimation { duration: Theme.ms(240); easing.type: Easing.OutCubic } }
                        Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 9; color: Theme.chrome }
                    }
                    x: 8
                    anchors.bottom: parent.bottom
                    height: parent.height - 4
                    width: parent.width - 16
                    Repeater {
                        model: tabList
                        delegate: Rectangle {
                            id: tb
                            required property int index
                            readonly property bool current: index === win.tab
                            property bool born: false
                            property bool dragging: false
                            property real dragX: 0
                            readonly property real fullW: strip.fullW
                            readonly property real step: strip.step
                            onDraggingChanged: if (!dragging) strip.dragX = -1
                            // each tab sits in its slot; a drag lifts it out and the others glide aside
                            x: dragging ? dragX : index * step
                            z: dragging ? 5 : 0
                            Behavior on x { enabled: win.tabGlide && !tb.dragging; NumberAnimation { duration: Theme.ms(240); easing.type: Easing.OutCubic } }
                            width: born ? fullW : 0
                            opacity: born ? (dragging ? 0.85 : 1) : 0
                            Behavior on width { enabled: win.tabGlide; NumberAnimation { duration: Theme.ms(240); easing.type: Easing.OutCubic } }
                            Behavior on opacity { NumberAnimation { duration: Theme.ms(200) } }
                            Behavior on color { ColorAnimation { duration: Theme.ms(100) } }
                            Component.onCompleted: born = true
                            height: parent.height
                            clip: true
                            radius: 9
                            color: !current && (tabHover.hovered || tabDrop.containsDrag) ? Theme.hover : "transparent"
                            Icon { x: 12; anchors.verticalCenter: parent.verticalCenter; name: "folder"; px: 16 }
                            Text {
                                x: 36
                                width: parent.width - 36 - 30
                                anchors.verticalCenter: parent.verticalCenter
                                text: win.tabTitle(tb.index)
                                elide: Text.ElideRight
                                color: tb.current ? Theme.text : Theme.textDim
                                font.family: Theme.font; font.pixelSize: 13
                            }
                            Rectangle {
                                visible: tb.current || tabHover.hovered
                                anchors.right: parent.right; anchors.rightMargin: 6
                                anchors.verticalCenter: parent.verticalCenter
                                width: 20; height: 20; radius: 10
                                color: closeArea.containsMouse ? Theme.press : "transparent"
                                Text { anchors.centerIn: parent; text: "✕"; color: Theme.textDim; font.pixelSize: 10 }
                                MouseArea { id: closeArea; anchors.fill: parent; hoverEnabled: true; onClicked: win.closeTab(tb.index) }
                            }
                            HoverHandler { id: tabHover }
                            MouseArea {
                                id: tabArea
                                anchors.fill: parent
                                z: -1
                                acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                                property real grabX: 0
                                property bool moved: false
                                // a tab opens when pressed (so it can be dragged at once); a drag past a few pixels moves it
                                onPressed: m => {
                                    grabX = m.x
                                    moved = false
                                    if (m.button === Qt.LeftButton) win.switchTab(tb.index)
                                }
                                onPositionChanged: m => {
                                    if (!(pressedButtons & Qt.LeftButton) || tabList.count < 2) return
                                    if (!moved && Math.abs(m.x - grabX) < 6) return
                                    if (!moved) tb.dragX = tb.x
                                    moved = true
                                    tb.dragging = true
                                    const px = mapToItem(strip, m.x, 0).x
                                    tb.dragX = Math.max(0, Math.min((tabList.count - 1) * tb.step, px - grabX))
                                    strip.dragX = tb.dragX
                                    const target = Math.max(0, Math.min(tabList.count - 1, Math.round(tb.dragX / tb.step)))
                                    if (target !== tb.index) win.moveTab(tb.index, target)
                                }
                                onReleased: { win.glide(); tb.dragging = false } // it glides home into its slot
                                onCanceled: { win.glide(); tb.dragging = false }
                                onClicked: m => { if (m.button === Qt.MiddleButton) win.closeTab(tb.index) }
                            }
                            // drop files on a tab to put them in that tab's folder
                            DropArea {
                                id: tabDrop
                                anchors.fill: parent
                                keys: ["text/uri-list"]
                                // holding a drag over another tab opens it, so the drag can carry on into its folder
                                onContainsDragChanged: if (containsDrag && !tb.current) tabSpring.restart(); else tabSpring.stop()
                                Timer {
                                    id: tabSpring
                                    interval: 600
                                    onTriggered: if (tabDrop.containsDrag && !tb.current) win.switchTab(tb.index)
                                }
                                onDropped: d => {
                                    tabSpring.stop()
                                    const st = tb.current ? Dir.saveState() : win.tabs[tb.index].state
                                    if (d.hasUrls && st && st.url) {
                                        Ops.drop(d.urls, st.url, Theme.dropModifiers(d))
                                        d.accept(Qt.CopyAction)
                                    }
                                }
                            }
                        }
                    }
                    Btn {
                        icon: "list-add"; implicitWidth: 30; implicitHeight: 28; y: 4
                        x: tabList.count * (Math.max(90, Math.min(220, (win.width - 80) / tabList.count)) + 2)
                        Behavior on x { enabled: win.tabGlide; NumberAnimation { duration: Theme.ms(200); easing.type: Easing.OutCubic } }
                        onClicked: win.newTab()
                    }
                }
            }

            // address row (above what follows it: the list of suggestions hangs down over the folder)
            Rectangle {
                z: 5
                width: parent.width
                height: 48
                color: Theme.chrome
                Row {
                    id: navRow
                    x: 10
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 2
                    Btn { icon: "go-previous"; enabled: Dir.canBack || win.pcPage || Dir.filter !== ""; implicitWidth: 32; onClicked: win.goBack() }
                    Btn { icon: "go-next"; enabled: Dir.canForward && !win.pcPage; implicitWidth: 32; onClicked: Dir.forward() }
                    Btn { icon: "go-up"; enabled: !win.pcPage; implicitWidth: 32; onClicked: win.goUp() }
                }
                AddressBar {
                    id: addressBar
                    anchors.left: navRow.right
                    anchors.leftMargin: 8
                    anchors.right: search.left
                    anchors.rightMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    focusReturn: keys
                    onNavigate: text => win.goTo(text)
                    onRefreshRequested: Dir.reload()
                }
                // on "This PC" the address bar says so (click it to type a path)
                Rectangle {
                    visible: win.pcPage && !addressBar.editing
                    anchors.fill: addressBar
                    radius: 8
                    color: Theme.field
                    Icon { x: 10; anchors.verticalCenter: parent.verticalCenter; name: "computer"; px: 16 }
                    Text { x: 34; anchors.verticalCenter: parent.verticalCenter; text: qsTr("Your PC"); color: Theme.text; font.family: Theme.font; font.pixelSize: 13 }
                    MouseArea { anchors.fill: parent; onClicked: addressBar.startEdit() }
                }
                Rectangle {
                    id: search
                    property alias input: searchInput
                    property alias text: searchInput.text
                    anchors.right: parent.right
                    anchors.rightMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    width: searchInput.activeFocus || searchInput.text !== "" ? 270 : 190
                    Behavior on width { NumberAnimation { duration: Theme.ms(180); easing.type: Easing.OutCubic } }
                    height: 32
                    radius: 8
                    color: Theme.field
                    border.width: 1
                    border.color: searchInput.activeFocus ? Theme.accent : "transparent"
                    Behavior on border.color { ColorAnimation { duration: Theme.ms(140) } }
                    Icon { x: 10; anchors.verticalCenter: parent.verticalCenter; name: "edit-find"; px: 15; opacity: 0.7 }
                    TextInput {
                        SoftType {}
                        id: searchInput
                        anchors.fill: parent
                        anchors.leftMargin: 32
                        anchors.rightMargin: 10
                        verticalAlignment: TextInput.AlignVCenter
                        color: Theme.text
                        selectionColor: Theme.selectionLine
                        font.family: Theme.font; font.pixelSize: 13
                        selectByMouse: true
                        clip: true
                        onTextChanged: {
                            if (win.pcPage && text !== "") {
                                win.pcSearch = true
                                Dir.everywhere = true
                                win.pcPage = false
                            } else if (win.pcSearch && text === "") {
                                win.pcSearch = false
                                Dir.filter = ""
                                Dir.everywhere = false
                                win.pcPage = true
                                return
                            }
                            if (Dir.filter === "" && text !== "" && win.view)
                                win.preSearchY = win.view.flick.contentY - win.view.flick.originY
                            Dir.filter = text
                        }
                        Keys.onEscapePressed: { text = ""; keys.forceActiveFocus() }
                        Keys.onReturnPressed: keys.forceActiveFocus()
                        Text {
                            visible: !searchInput.text && !searchInput.activeFocus
                            anchors.verticalCenter: parent.verticalCenter
                            text: win.pcPage || win.pcSearch ? qsTr("Search everywhere") : qsTr("Search %1").arg(Dir.title)
                            color: Theme.textFaint
                            font.family: Theme.font; font.pixelSize: 13
                            elide: Text.ElideRight
                            width: parent.width
                        }
                    }
                }
            }

            CommandBar { width: parent.width; main: win; enabled: !win.pcPage; opacity: win.pcPage ? 0.4 : 1 }

            Item {
                width: parent.width
                height: parent.height - win.tabBarH - 48 - 40 - 30 - (win.chooser ? 58 : 0)

                Sidebar {
                    id: sidebar
                    width: cfg.sidebarW
                    height: parent.height
                    pcShown: win.pcPage
                    asker: win
                    onContextRequested: (row, x, y) => win.placeMenu(row, x, y)
                    onMiddleClicked: row => { if (!win.chooser && PlacesModel.kindAt(row) !== "pc") win.newTab(PlacesModel.urlAt(row), true) }
                }

                // drag the edge of the sidebar to resize it
                MouseArea {
                    x: sidebar.width - 4
                    width: 8
                    height: parent.height
                    z: 20
                    cursorShape: Qt.SplitHCursor
                    hoverEnabled: true
                    property real startX
                    property int startW
                    onPressed: m => { startX = mapToItem(null, m.x, 0).x; startW = cfg.sidebarW }
                    onPositionChanged: m => {
                        if (pressed)
                            cfg.sidebarW = Math.max(150, Math.min(420, startW + mapToItem(null, m.x, 0).x - startX))
                    }
                    Rectangle { anchors.horizontalCenter: parent.horizontalCenter; width: 2; height: parent.height; color: Theme.accent; opacity: parent.pressed || parent.containsMouse ? 0.6 : 0 ; Behavior on opacity { NumberAnimation { duration: Theme.ms(120) } } }
                }

                Item {
                    id: area
                    anchors.left: sidebar.right
                    anchors.right: parent.right
                    height: parent.height
                    clip: true

                    Loader {
                        id: viewLoader
                        anchors.fill: parent
                        sourceComponent: curView === "grid" ? gridC : (curView === "photos" ? photosC : listC)
                    }
                    // going into a folder slides the new list in from the right, going back from the left; switching tabs slides it the way the tab lies
                    ParallelAnimation {
                        id: enterAnim
                        NumberAnimation { target: viewLoader; property: "opacity"; from: win.fadeFrom; to: 1; duration: Theme.ms(200); easing.type: Easing.OutCubic }
                        NumberAnimation { target: viewLoader; property: "x"; from: win.slideFrom; to: 0; duration: Theme.ms(240); easing.type: Easing.OutCubic }
                    }
                    // a thin bar runs along the top while a folder is slow to list (not shown for quick ones)
                    Rectangle {
                        id: loadBar
                        visible: opacity > 0
                        opacity: win.showLoading ? 1 : 0
                        Behavior on opacity { NumberAnimation { duration: Theme.ms(150) } }
                        anchors.top: parent.top
                        width: parent.width; height: 2
                        color: "transparent"
                        z: 30
                        Rectangle {
                            id: runner
                            width: parent.width * 0.3; height: parent.height; radius: 1
                            color: Theme.accent
                            SequentialAnimation on x {
                                running: loadBar.visible && Theme.animOn
                                loops: Animation.Infinite
                                NumberAnimation { from: -runner.width; to: loadBar.width; duration: 1100; easing.type: Easing.InOutSine }
                            }
                        }
                    }
                    Component {
                        id: gridC
                        FileGrid {
                            cutSet: win.cutSet
                            iconSize: win.curIcon
                            wheelFactor: cfg.wheelStep
                            renameRow: win.renameRow
                            focusTarget: keys
                            onActivated: row => win.activateRow(row)
                            onContextRequested: (row, x, y) => row >= 0 ? win.fileMenu(row, x, y) : win.backgroundMenu(x, y)
                            onMiddleClicked: row => { if (Dir.isDirAt(row) && !win.chooser) win.newTab(Dir.urlAt(row), true) }
                            onRenameCommitted: (row, text) => win.commitRename(row, text)
                            onRenameCanceled: { win.renameRow = -1; keys.forceActiveFocus() }
                            onZoom: d => win.zoomBy(d)
                        }
                    }
                    Component {
                        id: photosC
                        FilePhotos {
                            cutSet: win.cutSet
                            iconSize: win.curIcon
                            wheelFactor: cfg.wheelStep
                            renameRow: win.renameRow
                            focusTarget: keys
                            onActivated: row => win.activateRow(row)
                            onContextRequested: (row, x, y) => row >= 0 ? win.fileMenu(row, x, y) : win.backgroundMenu(x, y)
                            onMiddleClicked: row => { if (Dir.isDirAt(row) && !win.chooser) win.newTab(Dir.urlAt(row), true) }
                            onRenameCommitted: (row, text) => win.commitRename(row, text)
                            onRenameCanceled: { win.renameRow = -1; keys.forceActiveFocus() }
                            onZoom: d => win.zoomBy(d)
                        }
                    }
                    Component {
                        id: listC
                        FileList {
                            savedWidths: cfg.colWidths
                            onWidthsEdited: json => cfg.colWidths = json
                            cutSet: win.cutSet
                            renameRow: win.renameRow
                            wheelFactor: cfg.wheelStep
                            focusTarget: keys
                            onActivated: row => win.activateRow(row)
                            onContextRequested: (row, x, y) => row >= 0 ? win.fileMenu(row, x, y) : win.backgroundMenu(x, y)
                            onMiddleClicked: row => { if (Dir.isDirAt(row) && !win.chooser) win.newTab(Dir.urlAt(row), true) }
                            onRenameCommitted: (row, text) => win.commitRename(row, text)
                            onRenameCanceled: { win.renameRow = -1; keys.forceActiveFocus() }
                        }
                    }

                    Text {
                        visible: Dir.count === 0 && !win.pcPage
                        anchors.centerIn: parent
                        text: Dir.loading ? qsTr("Loading…") : (Dir.filter !== "" ? qsTr("Nothing matches “%1”").arg(Dir.filter) : (Dir.isTrash ? qsTr("The recycle bin is empty") : qsTr("This folder is empty")))
                        color: Theme.textFaint
                        font.family: Theme.font; font.pixelSize: 14
                    }
                    ThisPC {
                        id: pcView
                        anchors.fill: parent
                        visible: win.pcPage
                        z: 25
                        onOpenRow: row => { win.pcOpening = true; PlacesModel.activate(row, win) }
                        onContextRequested: (row, x, y) => win.placeMenu(row, x, y)
                    }
                    Rectangle {
                        id: errorBar
                        property string text
                        visible: text !== ""
                        anchors.top: parent.top
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.topMargin: 10
                        width: Math.min(parent.width - 40, errT.implicitWidth + 40)
                        height: 34
                        radius: 8
                        color: "#4a2528"
                        border.color: "#7a3a3e"
                        Text { id: errT; anchors.centerIn: parent; text: errorBar.text; color: "#ffd5d6"; font.family: Theme.font; font.pixelSize: 13; elide: Text.ElideRight; width: parent.width - 24 }
                        MouseArea { anchors.fill: parent; onClicked: errorBar.text = "" }
                    }
                }
            }

            // status bar
            Rectangle {
                width: parent.width
                height: 30
                color: Theme.chrome
                Rectangle { width: parent.width; height: 1; color: Theme.line }
                Text {
                    x: 14
                    anchors.verticalCenter: parent.verticalCenter
                    text: {
                        if (win.pcPage) return qsTr("Your PC")
                        let t = qsTr("%1 items").arg(Dir.count)
                        if (Dir.count === 1) t = qsTr("1 item")
                        if (Dir.searching) t += "   ·   " + (Dir.everywhere ? qsTr("searching everywhere…") : qsTr("searching subfolders…"))
                        else if (Dir.searchCapped) t += "   ·   " + qsTr("more were found than are shown: type more to narrow it down")
                        else if (Dir.everywhere) t += "   ·   " + qsTr("from the name index of every drive")
                        if (Dir.tagFilter !== "") t += "   ·   " + qsTr("only tagged %1").arg(win.tagTitles[Dir.tagFilter] ?? Dir.tagFilter)
                        if (Dir.selectedCount > 0) {
                            t += "   ·   " + qsTr("%1 selected").arg(Dir.selectedCount)
                            if (Dir.selectedSize > 0) t += "  " + Opener.formatSize(Dir.selectedSize)
                            if (Dir.selectedLength >= 0) t += "   ·   " + win.lengthText(Dir.selectedLength) + (Dir.selectedLengthPending ? "…" : "") + " " + qsTr("total")
                        }
                        return t
                    }
                    color: Theme.textDim
                    font.family: Theme.font; font.pixelSize: 12
                }
                Row {
                    anchors.right: parent.right
                    anchors.rightMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 10
                    Text {
                        visible: win.freeText !== "" && !win.pcPage
                        anchors.verticalCenter: parent.verticalCenter
                        text: win.freeText
                        color: Theme.textDim
                        font.family: Theme.font; font.pixelSize: 12
                    }
                    // icon size
                    Item {
                        visible: curView !== "list"
                        width: 110; height: 20
                        anchors.verticalCenter: parent.verticalCenter
                        Rectangle { anchors.verticalCenter: parent.verticalCenter; width: parent.width; height: 3; radius: 2; color: Theme.line }
                        Rectangle {
                            id: knob
                            width: 12; height: 12; radius: 6
                            anchors.verticalCenter: parent.verticalCenter
                            x: (parent.width - width) * (win.curIcon - 56) / 168
                            color: Theme.text
                        }
                        MouseArea {
                            anchors.fill: parent
                            function setFrom(mx) { win.curIcon = Math.round((56 + 168 * Math.max(0, Math.min(1, (mx - 6) / (width - 12)))) / 8) * 8; win.viewEdited() }
                            onPressed: m => setFrom(m.x)
                            onPositionChanged: m => { if (pressed) setFrom(m.x) }
                        }
                    }
                    Btn { icon: "view-list-details"; implicitWidth: 28; implicitHeight: 24; active: curView === "list"; onClicked: win.setView("list") }
                    Btn { icon: "view-list-icons"; implicitWidth: 28; implicitHeight: 24; active: curView === "grid"; onClicked: win.setView("grid") }
                    Btn { icon: "view-preview"; implicitWidth: 28; implicitHeight: 24; active: curView === "photos"; onClicked: win.setView("photos") }
                }
            }

            // the bottom row of a file dialog: what to open/save, the file type, and the buttons
            Rectangle {
                visible: win.chooser
                width: parent.width
                height: win.chooser ? 58 : 0
                color: Theme.chrome
                Rectangle { width: parent.width; height: 1; color: Theme.line }
                Row {
                    anchors.left: parent.left
                    anchors.leftMargin: 14
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 10
                    Text {
                        visible: win.mode === "save"
                        anchors.verticalCenter: parent.verticalCenter
                        text: qsTr("Name")
                        color: Theme.textDim
                        font.family: Theme.font; font.pixelSize: 13
                    }
                    Rectangle {
                        visible: win.mode === "save"
                        anchors.verticalCenter: parent.verticalCenter
                        width: 340; height: 32; radius: 8
                        color: Theme.field
                        border.width: saveName.activeFocus ? 1 : 0
                        border.color: Theme.accent
                        TextInput {
                            SoftType {}
                            id: saveName
                            anchors.fill: parent
                            anchors.leftMargin: 10; anchors.rightMargin: 10
                            verticalAlignment: TextInput.AlignVCenter
                            color: Theme.text
                            selectionColor: Theme.selectionLine
                            font.family: Theme.font; font.pixelSize: 13
                            selectByMouse: true
                            clip: true
                            text: win.suggestedName
                            Keys.onReturnPressed: win.acceptChoice(true)
                            Keys.onEnterPressed: win.acceptChoice(true)
                            Keys.onEscapePressed: win.canceled()
                            // typing a name means saving here: the folder selected in the list no longer claims the button
                            onTextEdited: if (win.opensFolder) Dir.clearSelection()
                            Component.onCompleted: {
                                if (win.mode === "save") {
                                    forceActiveFocus()
                                    const dot = text.lastIndexOf(".")
                                    select(0, dot > 0 ? dot : text.length)
                                }
                            }
                        }
                    }
                    Text {
                        visible: win.mode !== "save"
                        anchors.verticalCenter: parent.verticalCenter
                        width: 380
                        elide: Text.ElideMiddle
                        color: Theme.textDim
                        font.family: Theme.font; font.pixelSize: 13
                        text: {
                            const n = Dir.selectedCount
                            if (n === 0) return win.mode === "dir" ? qsTr("The folder being shown will be chosen") : qsTr("Pick a file")
                            if (n === 1) return Dir.urlAt(Dir.selectedRows()[0]).toString().split("/").pop().replace(/%20/g, " ")
                            return qsTr("%1 selected").arg(n)
                        }
                    }
                }
                Row {
                    anchors.right: parent.right
                    anchors.rightMargin: 14
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 10
                    Btn {
                        id: filterBtn
                        visible: win.filters.length > 0 && win.mode !== "dir"
                        label: win.currentFilterName()
                        dropdown: true
                        anchors.verticalCenter: parent.verticalCenter
                        onClicked: win.popupFrom(filterBtn, win.filters.map((f, i) => ({ text: f.name, checked: i === win.filterIndex, action: () => { win.filterIndex = i } })))
                    }
                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 92; height: 34; radius: 8
                        color: cancelArea.containsMouse ? Theme.press : Theme.hover
                        Text { anchors.centerIn: parent; text: qsTr("Cancel"); color: Theme.text; font.family: Theme.font; font.pixelSize: 13 }
                        MouseArea { id: cancelArea; anchors.fill: parent; hoverEnabled: true; onClicked: win.canceled() }
                    }
                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 108; height: 34; radius: 8
                        color: okArea.containsMouse ? Theme.accentHover : Theme.accent
                        Text {
                            anchors.centerIn: parent
                            text: win.opensFolder ? qsTr("Open") : win.acceptLabel !== "" ? win.acceptLabel : (win.mode === "save" ? qsTr("Save") : (win.mode === "dir" ? qsTr("Select") : qsTr("Open")))
                            color: Theme.accentText; font.family: Theme.font; font.pixelSize: 13; font.weight: Font.Medium
                        }
                        MouseArea { id: okArea; anchors.fill: parent; hoverEnabled: true; onClicked: win.acceptChoice(false) }
                    }
                }
            }
        }

        JobsPanel {
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.margins: 14
            anchors.bottomMargin: 44
            z: 50
        }

        Rectangle {
            id: toast
            property string msg
            function show(t) { msg = t; opacity = 1; toastTimer.restart() }
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 50
            width: toastT.implicitWidth + 36
            height: 34
            radius: 17
            color: Theme.menuBg
            border.color: Theme.line
            opacity: 0
            visible: opacity > 0
            z: 60
            Behavior on opacity { NumberAnimation { duration: Theme.ms(180) } }
            Text { id: toastT; anchors.centerIn: parent; text: toast.msg; color: Theme.text; font.family: Theme.font; font.pixelSize: 13 }
            Timer { id: toastTimer; interval: 2500; onTriggered: toast.opacity = 0 }
        }

        QuickLook {
            id: quick
            focusReturn: keys
            onStep: d => {
                const next = Math.max(0, Math.min(Dir.count - 1, quick.row + d))
                if (next !== quick.row) { win.moveTo(next, false); quick.show(next) }
            }
            onOpenRequested: win.activateRow(quick.row)
        }
        DiskUsage {
            id: diskUsage
            focusReturn: keys
            onTrashRequested: urls => Ops.trash(urls)
        }
        ContextMenu { id: menu; focusReturn: keys }
        Dialogs { id: dialogs; focusReturn: keys }
    }
}
