pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Window
import StarView

// Nakazora View's window: a picture fitted (wheel zooms, drag moves, double-click 100 %), a video with its controls, or a
// song's card (cover, title, artist, album, timed lyrics from a .lrc beside it). The bars hide 1.5 s after the mouse
// stops (not on a song's card). Left/Right step through the folder, Esc closes, Space closes a picture and pauses a video.
// E edits the picture or video (EditBar, CropBox); while it does, no other file is opened over it.
Window {
    id: win
    width: 1100
    height: 740
    minimumWidth: editing ? Math.min(920, Screen.width * 0.9) : 420
    minimumHeight: editing ? Math.min(680, Screen.height * 0.9) : 300
    color: "#141518"
    title: Viewer.name !== "" && !Viewer.foreign ? Viewer.name + " — Nakazora View" : "Nakazora View"
    readonly property string kind: Viewer.kind
    readonly property bool isPicture: kind === "image"
    readonly property bool isSong: kind === "audio" && !media.hasVideo
    readonly property bool media_: kind === "video" || kind === "audio"
    property bool barsShown: true
    property bool sized: false // the window was sized for its first file
    property string lastPath: ""
    readonly property bool editing: Editor.active

    readonly property color text: "#e6e7ea"
    readonly property color textDim: "#9a9ca3"
    readonly property color accent: "#ffffff"
    readonly property color accentHover: "#d6d7db"
    readonly property color accentText: "#0b0b0d"
    readonly property string font: "Adwaita Sans"

    // ------------------------------------------------------------------ editing
    property bool mutedBefore: false
    function startEdit() {
        if (editing || (kind !== "image" && kind !== "video") || (isPicture && picture.status !== "ready")) return
        win.barsShown = true
        editBar.cropping = isPicture
        mutedBefore = media.muted
        media.playing = false
        Editor.open(Viewer.current, kind === "video", Viewer.saveTo)
        picture.fit()
    }
    // `sure`: what was picked is thrown away without asking
    function leaveEdit(sure) {
        if (Editor.saving) return
        if (Editor.edited && !sure) { ask.visible = true; return }
        ask.visible = false
        editBar.closePanels()
        media.muted = mutedBefore
        Editor.close()
        stage.forceActiveFocus()
        win.poke()
    }
    function savedNote(path) {
        const at = path.split("/"), name = at.pop()
        return Viewer.saveTo !== "" ? qsTr("Saved in %1 as “%2”").arg(at.pop()).arg(name) : qsTr("Saved as “%1”").arg(name)
    }
    function note(text) { toast.text = text; toastTimer.restart() }
    function editKey(e) {
        if (Editor.saving) return
        if (ask.visible) {
            if (e.key === Qt.Key_Escape) ask.visible = false
            else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) win.leaveEdit(true)
            return
        }
        if (editBar.panelOpen && e.key === Qt.Key_Escape) { editBar.closePanels(); return }
        const ctrl = e.modifiers & Qt.ControlModifier, shift = e.modifiers & Qt.ShiftModifier, video = Editor.isVideo
        if (ctrl) {
            if (e.key === Qt.Key_Z) shift ? Editor.redo() : Editor.undo()
            else if (e.key === Qt.Key_Y) Editor.redo()
            else if (e.key === Qt.Key_S && !e.isAutoRepeat) Editor.save(false)
            return
        }
        switch (e.key) {
        case Qt.Key_Escape: case Qt.Key_E: win.leaveEdit(false); break
        case Qt.Key_F: case Qt.Key_F11: Viewer.setFullScreen(win, win.visibility !== Window.FullScreen); break
        case Qt.Key_C: editBar.cropping = !editBar.cropping; break
        case Qt.Key_R: Editor.rotate(shift ? -1 : 1); break
        case Qt.Key_H: Editor.flip(false); break
        case Qt.Key_V: Editor.flip(true); break
        default:
            if (!video) return
            switch (e.key) {
            case Qt.Key_Space: case Qt.Key_K: if (!e.isAutoRepeat) editBar.togglePlay(); break
            case Qt.Key_Left: shift ? editBar.show(Editor.frameOnStrip(Editor.toStrip(media.position) - 1)) : editBar.stepFrames(-1); break
            case Qt.Key_Right: shift ? editBar.show(Editor.frameOnStrip(Editor.toStrip(media.position) + 1)) : editBar.stepFrames(1); break
            case Qt.Key_Home: editBar.show(Editor.firstKept()); break
            case Qt.Key_End: editBar.show(Editor.frameStep(Editor.length, 0)); break
            case Qt.Key_I: Editor.startHere(media.position); break
            case Qt.Key_O: Editor.endHere(media.position); break
            case Qt.Key_S: Editor.split(media.position); break
            case Qt.Key_Delete: case Qt.Key_Backspace: if (!e.isAutoRepeat) editBar.removePart(); break // held down it would go on with the next part
            }
        }
    }
    Binding { target: Viewer; property: "locked"; value: Editor.active && (Editor.edited || Editor.saving) }
    Connections {
        target: Editor
        function onChanged() {
            if (Editor.active && !Editor.ready && Editor.error !== "") { // it can't be edited
                win.note(Editor.error)
                win.leaveEdit(true)
                return
            }
            if (Editor.active) media.muted = Editor.mute || win.mutedBefore
        }
        function onSaved(path, replaced) {
            const why = Editor.error
            win.leaveEdit(true)
            media.source = ""
            picture.source = ""
            Viewer.showSaved(path, replaced)
            win.note((why !== "" ? why + " " : "") + (replaced ? qsTr("Replaced. The original is in the recycle bin.") : win.savedNote(path)))
        }
    }
    Connections { target: Viewer; function onCopied(path, error) { win.note(error !== "" ? qsTr("The copy couldn't be saved: %1").arg(error) : win.savedNote(path)) } }
    Connections { target: Viewer; function onOpenRefused() { win.note(qsTr("Save or discard this edit first.")) } }

    function close_() {
        if (editing) { leaveEdit(false); return }
        media.source = ""
        picture.source = ""
        if (win.visibility === Window.FullScreen) Viewer.setFullScreen(win, false)
        win.hide()
        Viewer.closed()
    }
    function poke() { barsShown = true; hideBars.restart() }
    function fmt(sec) {
        const t = Math.max(0, Math.round(sec))
        const h = Math.floor(t / 3600), m = Math.floor((t % 3600) / 60), s = t % 60
        const two = n => (n < 10 ? "0" : "") + n
        return h > 0 ? h + ":" + two(m) + ":" + two(s) : m + ":" + two(s)
    }
    // the first file decides the window's size: its own size, at most 85 % of the screen
    function sizeFor(w, h) {
        if (sized || w <= 0 || h <= 0) return
        sized = true
        if (win.visibility === Window.FullScreen || editing) return // it came late, and the window is in use as it is
        const maxW = Screen.desktopAvailableWidth * 0.85, maxH = Screen.desktopAvailableHeight * 0.85
        const s = Math.min(1, maxW / w, maxH / h)
        // Once a window is on screen Hyprland keeps its size, whatever the program asks for: the picture would be cut off,
        // or see-through beside it. So a window that had to open before its size was known is opened again.
        const late = win.visible
        if (late) win.hide()
        win.width = Math.max(minimumWidth, Math.round(w * s))
        win.height = Math.max(minimumHeight, Math.round(h * s))
        if (pendingShow || late) reveal()
    }
    // the window opens once it has its size (or after a moment, for a file that never gives one): the window manager
    // centres a window when it appears, and one resized after that would sit off-centre
    property bool pendingShow: false
    function reveal() {
        pendingShow = false
        showTimer.stop()
        if (!win.visible) win.show() // not on an open window: see Viewer.setFullScreen
        win.raise()
        win.requestActivate()
        win.poke()
    }
    Timer { id: showTimer; interval: 700; onTriggered: if (win.pendingShow) win.reveal() }

    Connections {
        target: Viewer
        function onRaiseRequested() {
            // a song's card and a picture decoded ahead have their size already
            if (win.visible || win.sized) { win.reveal(); return }
            win.pendingShow = true
            showTimer.restart()
        }
        function onStopRequested() { media.source = "" }
        function onCurrentChanged() {
            const path = Viewer.current
            const start = Viewer.takeStart()
            // each opening of the window takes the size of its first file. One that follows in the open window is fitted into
            // it, also after a file that never told a size. (The same file comes twice, when its folder has been listed.)
            if (!win.visible && !win.pendingShow) win.sized = false
            else if (win.visible && path !== win.lastPath) win.sized = true
            win.lastPath = path
            if (win.editing && (path !== Editor.path || Editor.saveTo !== Viewer.saveTo)) win.leaveEdit(true)
            if (win.isPicture) {
                media.source = ""
                picture.source = path
            } else {
                picture.source = ""
                if (start > 0 && media.source === path) {
                    media.seek(start, true)
                    media.playing = true
                }
                media.unnamed = Viewer.foreign
                media.startAt = start
                media.source = path
                media.startAt = 0
            }
            if (win.kind === "audio") win.sizeFor(760, 440)
            win.poke()
        }
    }

    Timer { id: hideBars; interval: 1500; onTriggered: if (!win.isSong && !win.editing && !bottomArea.containsMouse && !topArea.containsMouse) win.barsShown = false }

    Item {
        id: stage
        anchors.fill: parent
        focus: true
        Keys.onPressed: e => {
            e.accepted = true
            if (win.editing) { win.editKey(e); return }
            switch (e.key) {
            case Qt.Key_Escape:
                if (win.visibility === Window.FullScreen) Viewer.setFullScreen(win, false); else win.close_()
                break
            case Qt.Key_Space:
                if (win.isPicture) win.close_(); else media.playing = !media.playing
                break
            case Qt.Key_K: media.playing = !media.playing; break
            case Qt.Key_Left: case Qt.Key_PageUp: Viewer.step(-1); win.aheadDir = -1; break
            case Qt.Key_Right: case Qt.Key_PageDown: Viewer.step(1); win.aheadDir = 1; break
            case Qt.Key_Home: Viewer.step(-Viewer.files.length); break
            case Qt.Key_End: Viewer.step(Viewer.files.length); break
            case Qt.Key_F: case Qt.Key_F11:
                Viewer.setFullScreen(win, win.visibility !== Window.FullScreen)
                break
            case Qt.Key_Up: if (win.media_) media.volume += 5; else picture.zoomAt(1, stage.width / 2, stage.height / 2); break
            case Qt.Key_Down: if (win.media_) media.volume -= 5; else picture.zoomAt(-1, stage.width / 2, stage.height / 2); break
            case Qt.Key_0: picture.fit(); break
            case Qt.Key_1: picture.toggleActual(stage.width / 2, stage.height / 2); break
            case Qt.Key_E: win.startEdit(); break
            case Qt.Key_M: media.muted = !media.muted; break
            case Qt.Key_J: media.seek(media.position - 10, false); break
            case Qt.Key_L: media.seek(media.position + 10, false); break
            default: e.accepted = false
            }
        }

        // all of the window, or what the edit bar leaves of it; turned and mirrored as the edit wants it
        Item {
            id: view
            // even sizes: turned by a quarter, the picture still lies on whole pixels
            readonly property int roomW: win.editing ? Math.floor((parent.width - 56) / 2) * 2 : parent.width
            readonly property int roomH: win.editing ? Math.floor((parent.height - editBar.height - topBar.height - 36) / 2) * 2 : parent.height
            x: win.editing ? 28 : 0
            y: win.editing ? topBar.height + 14 : 0
            width: roomW; height: roomH
        }
        Item {
            id: turned
            readonly property bool side: win.editing && Editor.turn % 2 === 1
            // a video is given just the room its picture fills, or the player would paint black bars beside it
            readonly property int w: win.editing && Editor.ready && Editor.isVideo ? Math.round(cropBox.width / 2) * 2 : view.width
            readonly property int h: win.editing && Editor.ready && Editor.isVideo ? Math.round(cropBox.height / 2) * 2 : view.height
            width: side ? h : w
            height: side ? w : h
            x: view.x + (view.width - width) / 2
            y: view.y + (view.height - height) / 2
            z: 1
            rotation: win.editing ? 90 * Editor.turn : 0
            transform: Scale { origin.x: turned.width / 2; xScale: win.editing && Editor.mirror ? -1 : 1 }
            PictureView {
                id: picture
                anchors.fill: parent
                visible: win.isPicture
                onImageSizeChanged: if (imageSize.width > 0) win.sizeFor(imageSize.width, imageSize.height)
                onStatusChanged: if (status === "ready") aheadTimer.restart()
            }
            // decode the next picture in the direction of travel once this one is on screen
            Timer {
                id: aheadTimer
                interval: 150
                onTriggered: {
                    const next = Viewer.neighbour(win.aheadDir)
                    if (next !== "" && Viewer.files.length > 1) picture.prefetch(next)
                }
            }

            MediaView {
                id: media
                // a song's cover is drawn by the player inside the card's cover box
                visible: win.media_ && (!win.isSong || hasCover)
                // a cover that is not square keeps its shape inside the box, so no black bars
                readonly property real coverScale: videoSize.width > 0 && videoSize.height > 0
                    ? Math.min(coverBox.width / videoSize.width, coverBox.height / videoSize.height) : 1
                readonly property real coverW: videoSize.width > 0 ? videoSize.width * coverScale : coverBox.width
                readonly property real coverH: videoSize.height > 0 ? videoSize.height * coverScale : coverBox.height
                x: win.isSong ? coverBox.x + (coverBox.width - coverW) / 2 : 0
                y: win.isSong ? coverBox.y + (coverBox.height - coverH) / 2 : 0
                width: win.isSong ? coverW : turned.width
                height: win.isSong ? coverH : turned.height
                volume: Viewer.volume
                onVolumeChanged: Viewer.volume = volume
                onVideoSizeChanged: if (hasVideo && videoSize.width > 0) win.sizeFor(videoSize.width, videoSize.height)
            }
        }

        CropBox {
            id: cropBox
            visible: win.editing && Editor.ready && editBar.cropping
            z: 3
            accent: "#b0b2ba"
            font: win.font
            // exactly over the picture: it is fitted into the view, a small picture isn't blown up
            readonly property real w: Editor.pictureSize.width * Editor.shape
            readonly property real h: Editor.pictureSize.height
            readonly property real k: w > 0 && h > 0 ? (Editor.isVideo ? Math.min(view.width / w, view.height / h) : picture.zoom) : 0
            width: Math.round(w * k / 2) * 2; height: Math.round(h * k / 2) * 2
            x: view.x + Math.round((view.width - width) / 2)
            y: view.y + Math.round((view.height - height) / 2)
        }

        // a song: its cover (drawn by the player), tags and lyrics
        Item {
            id: songCard
            anchors.fill: parent
            visible: win.isSong
            readonly property int coverSide: Math.min(height - 140, width * 0.42)
            Rectangle {
                id: coverBox
                x: 40; y: 40
                width: songCard.coverSide; height: width
                radius: 12
                color: "#202126"
                clip: true
                // the player draws the cover here when the song has one
                Text {
                    anchors.centerIn: parent
                    visible: !media.hasCover
                    text: "♪"
                    color: win.textDim
                    font.pixelSize: parent.width * 0.4
                }
            }
            Column {
                id: tagCol
                anchors.left: coverBox.right; anchors.leftMargin: 28
                anchors.right: parent.right; anchors.rightMargin: 32
                y: 44
                spacing: 6
                Text { width: parent.width; elide: Text.ElideRight; text: media.tags.title ?? Viewer.name; color: win.text; font.family: win.font; font.pixelSize: 22; font.weight: Font.DemiBold }
                Text { width: parent.width; elide: Text.ElideRight; visible: text !== ""; text: media.tags.artist ?? media.tags.album_artist ?? ""; color: win.textDim; font.family: win.font; font.pixelSize: 15 }
                Text { width: parent.width; elide: Text.ElideRight; visible: text !== ""; text: media.tags.album ?? ""; color: win.textDim; font.family: win.font; font.pixelSize: 13 }
            }
            ListView {
                id: lyricList
                anchors.left: tagCol.left; anchors.right: tagCol.right
                anchors.top: tagCol.bottom; anchors.topMargin: 18
                anchors.bottom: parent.bottom; anchors.bottomMargin: 110
                clip: true
                interactive: false
                model: Viewer.lyrics
                readonly property int now: {
                    const t = media.position, l = Viewer.lyrics
                    let i = -1
                    for (let k = 0; k < l.length && l[k].t <= t; ++k) i = k
                    return i
                }
                onNowChanged: if (now >= 0) positionViewAtIndex(now, ListView.Center)
                highlightMoveDuration: 250
                delegate: Text {
                    required property var modelData
                    required property int index
                    width: lyricList.width
                    wrapMode: Text.Wrap
                    text: modelData.text === "" ? "♪" : modelData.text
                    color: index === lyricList.now ? win.text : "#5d5f66"
                    font.family: win.font
                    font.pixelSize: index === lyricList.now ? 17 : 15
                    topPadding: 3; bottomPadding: 3
                }
                Text {
                    visible: Viewer.lyrics.length === 0
                    text: qsTr("No timed lyrics (.lrc) beside this song")
                    color: "#5d5f66"; font.family: win.font; font.pixelSize: 13
                }
            }
        }


        MouseArea {
            id: pointer
            anchors.fill: parent
            z: 2
            visible: !win.editing
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton
            property point last
            property bool dragged: false
            cursorShape: win.isPicture && !picture.fitted && pressed ? Qt.ClosedHandCursor : (win.barsShown ? Qt.ArrowCursor : Qt.BlankCursor)
            onPositionChanged: m => {
                win.poke()
                if (pressed && win.isPicture) {
                    picture.panBy(m.x - last.x, m.y - last.y)
                    if (Math.abs(m.x - last.x) + Math.abs(m.y - last.y) > 0) dragged = true
                }
                last = Qt.point(m.x, m.y)
            }
            onPressed: m => { last = Qt.point(m.x, m.y); dragged = false }
            onClicked: m => { if (!dragged && win.kind === "video") clickTimer.restart() }
            onDoubleClicked: m => {
                clickTimer.stop()
                if (win.isPicture) picture.toggleActual(m.x, m.y)
                else Viewer.setFullScreen(win, win.visibility !== Window.FullScreen)
            }
            onWheel: w => {
                const steps = w.angleDelta.y > 0 ? 1 : (w.angleDelta.y < 0 ? -1 : 0)
                if (win.isPicture) picture.zoomAt(steps, w.x, w.y)
                else if (win.media_) { media.volume += steps * 5; win.poke() }
            }
            // one click pauses, unless a second makes it a double-click (fullscreen)
            Timer { id: clickTimer; interval: 250; onTriggered: media.playing = !media.playing }
        }
    }

    // ------------------------------------------------------------------ top bar: name, place in the list, buttons
    component BarButton: Rectangle {
        id: bb
        property string label
        property bool usable: true
        property bool strong: false
        signal clicked
        width: Math.max(32, t.implicitWidth + 20); height: 30; radius: 7
        opacity: usable ? 1 : 0.4
        color: strong && usable ? (ma.containsMouse ? win.accentHover : win.accent) : ma.containsMouse && usable ? Qt.rgba(1, 1, 1, 0.14) : Qt.rgba(1, 1, 1, 0.06)
        Text { id: t; anchors.centerIn: parent; text: bb.label; color: bb.strong && bb.usable ? win.accentText : win.text; font.family: win.font; font.pixelSize: 13 }
        MouseArea { id: ma; anchors.fill: parent; hoverEnabled: true; onClicked: if (bb.usable) bb.clicked() }
    }
    Rectangle {
        id: topBar
        width: parent.width
        height: 46
        opacity: win.barsShown || win.isSong ? 1 : 0
        visible: opacity > 0
        Behavior on opacity { NumberAnimation { duration: 180 } }
        gradient: Gradient {
            GradientStop { position: 0; color: Qt.rgba(0.05, 0.05, 0.06, 0.85) }
            GradientStop { position: 1; color: Qt.rgba(0.05, 0.05, 0.06, 0) }
        }
        MouseArea { id: topArea; anchors.fill: parent; hoverEnabled: true; onPositionChanged: win.poke() }
        Text {
            x: 16; anchors.verticalCenter: parent.verticalCenter
            width: parent.width - buttons.width - 48
            elide: Text.ElideMiddle
            text: win.editing ? qsTr("Editing %1").arg(Viewer.name) + "    " + (Editor.ready ? Editor.newSize.width + " × " + Editor.newSize.height : "")
                : Viewer.name + (Viewer.files.length > 1 ? "    " + (Viewer.index + 1) + " / " + Viewer.files.length : "")
                  + (win.isPicture && picture.imageSize.width > 0 ? "    " + picture.imageSize.width + " × " + picture.imageSize.height + "    " + Math.round(picture.zoom * 100) + " %" : "")
            color: win.text; font.family: win.font; font.pixelSize: 13
        }
        Row {
            id: buttons
            anchors.right: parent.right; anchors.rightMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            spacing: 6
            BarButton { visible: win.editing; usable: Editor.edited && !Editor.saving; strong: true; label: qsTr("Save as new file"); onClicked: Editor.save(false) }
            BarButton { visible: win.editing && Editor.saveTo === ""; usable: Editor.edited && !Editor.saving; label: qsTr("Replace original"); onClicked: Editor.save(true) }
            BarButton { visible: win.editing; usable: !Editor.saving; label: qsTr("Cancel"); onClicked: win.leaveEdit(false) }
            BarButton { visible: !win.editing && (win.kind === "video" || win.kind === "image"); label: qsTr("Edit"); onClicked: win.startEdit() }
            BarButton { visible: !win.editing; label: Viewer.foreign ? qsTr("Save a copy") : qsTr("Show in folder"); onClicked: Viewer.foreign ? Viewer.saveCopy() : Viewer.showInFolder() }
            BarButton { visible: !win.editing; label: "✕"; onClicked: win.close_() }
        }
    }
    Text {
        anchors.centerIn: parent
        visible: (win.isPicture && picture.status === "error") || (win.media_ && media.errorText !== "")
        text: qsTr("Can't show this file") + "\n" + (win.isPicture ? picture.errorText : media.errorText)
        horizontalAlignment: Text.AlignHCenter
        color: win.textDim; font.family: win.font; font.pixelSize: 14
    }
    // side arrows for the mouse (as Windows' Photos): visible while the bars are
    component SideArrow: Rectangle {
        id: sa
        property int dir
        width: 44; height: 64; radius: 10
        anchors.verticalCenter: parent.verticalCenter
        visible: win.barsShown && !win.editing && Viewer.files.length > 1 && (dir < 0 ? Viewer.index > 0 : Viewer.index < Viewer.files.length - 1)
        color: am.containsMouse ? Qt.rgba(0, 0, 0, 0.6) : Qt.rgba(0, 0, 0, 0.35)
        Text { anchors.centerIn: parent; text: sa.dir < 0 ? "‹" : "›"; color: win.text; font.pixelSize: 34 }
        MouseArea { id: am; anchors.fill: parent; hoverEnabled: true; onClicked: { win.aheadDir = sa.dir; Viewer.step(sa.dir) } onPositionChanged: win.poke() }
    }
    property int aheadDir: 1
    SideArrow { dir: -1; x: 10 }
    SideArrow { dir: 1; x: parent.width - width - 10 }

    // ------------------------------------------------------------------ bottom bar: play, time, seek, volume
    Rectangle {
        id: bottomBar
        anchors.bottom: parent.bottom
        width: parent.width
        height: 64
        visible: win.media_ && !win.editing && opacity > 0
        opacity: win.barsShown || win.isSong ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: 180 } }
        gradient: Gradient {
            GradientStop { position: 0; color: Qt.rgba(0.05, 0.05, 0.06, 0) }
            GradientStop { position: 1; color: Qt.rgba(0.05, 0.05, 0.06, 0.88) }
        }
        MouseArea { id: bottomArea; anchors.fill: parent; hoverEnabled: true; onPositionChanged: win.poke() }
        BarButton {
            id: playBtn
            x: 14; y: 24
            label: media.playing ? "❚❚" : "▶"
            onClicked: media.playing = !media.playing
        }
        Text {
            id: timeText
            anchors.left: playBtn.right; anchors.leftMargin: 12
            anchors.verticalCenter: playBtn.verticalCenter
            text: win.fmt(seekArea.pressed ? seekArea.target : media.position) + " / " + win.fmt(media.duration)
            color: win.text; font.family: win.font; font.pixelSize: 12
        }
        // the seek bar: the bar follows the pointer at once, the player is sent a position at most every 80 ms
        Item {
            id: seekBar
            anchors.left: timeText.right; anchors.leftMargin: 14
            anchors.right: volBox.left; anchors.rightMargin: 16
            anchors.verticalCenter: playBtn.verticalCenter
            height: 22
            Rectangle { anchors.verticalCenter: parent.verticalCenter; width: parent.width; height: 4; radius: 2; color: Qt.rgba(1, 1, 1, 0.18) }
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: media.duration > 0 ? parent.width * Math.min(1, (seekArea.pressed ? seekArea.target : media.position) / media.duration) : 0
                height: 4; radius: 2; color: win.accent
            }
            MouseArea {
                id: seekArea
                anchors.fill: parent
                hoverEnabled: true
                property real target: 0
                function at(x) { return media.duration * Math.max(0, Math.min(1, x / width)) }
                onPressed: m => { target = at(m.x); media.seek(target, false); scrub.restart() }
                onPositionChanged: m => { win.poke(); if (pressed) { target = at(m.x); if (!scrub.running) scrub.restart() } }
                onReleased: m => { media.seek(at(m.x), true) }
                Timer { id: scrub; interval: 80; onTriggered: if (seekArea.pressed) media.seek(seekArea.target, false) }
            }
        }
        Row {
            id: volBox
            anchors.right: parent.right; anchors.rightMargin: 16
            anchors.verticalCenter: playBtn.verticalCenter
            spacing: 8
            Text { anchors.verticalCenter: parent.verticalCenter; text: media.muted ? "🔇" : "🔊"; color: win.text; font.pixelSize: 14
                   MouseArea { anchors.fill: parent; onClicked: media.muted = !media.muted } }
            Item {
                width: 90; height: 22
                Rectangle { anchors.verticalCenter: parent.verticalCenter; width: parent.width; height: 4; radius: 2; color: Qt.rgba(1, 1, 1, 0.18) }
                Rectangle { anchors.verticalCenter: parent.verticalCenter; width: parent.width * Math.min(1, media.volume / 100); height: 4; radius: 2; color: win.text }
                MouseArea {
                    anchors.fill: parent
                    function setFrom(x) { media.volume = Math.round(100 * Math.max(0, Math.min(1, x / width))) }
                    onPressed: m => setFrom(m.x)
                    onPositionChanged: m => { if (pressed) setFrom(m.x) }
                }
            }
        }
    }

    // ------------------------------------------------------------------ the edit bar, and what lies over everything
    EditBar {
        id: editBar
        visible: win.editing
        width: parent.width
        anchors.bottom: parent.bottom
        media: media
        overlay: over
        accent: win.accent; accentHover: win.accentHover; text: win.text; textDim: win.textDim; font: win.font
        onPanelsClosed: stage.forceActiveFocus()
    }
    Item { id: over; anchors.fill: parent; z: 40 }
    component Card: Item { // a small panel in the middle; nothing behind it can be reached
        id: card
        default property alias content: cardCol.data
        anchors.fill: parent
        z: 60
        Rectangle { anchors.fill: parent; color: Qt.rgba(0.04, 0.04, 0.05, 0.55) }
        MouseArea { anchors.fill: parent; hoverEnabled: true; onWheel: w => w.accepted = true }
        Rectangle {
            anchors.centerIn: parent
            width: 380; height: cardCol.implicitHeight + 40
            radius: 12
            color: "#26272d"
            border.width: 1; border.color: Qt.rgba(1, 1, 1, 0.1)
            Column { id: cardCol; x: 20; y: 20; width: parent.width - 40; spacing: 14 }
        }
    }
    Card {
        id: ask
        visible: false
        Text { width: parent.width; wrapMode: Text.Wrap; text: qsTr("Discard this edit? The file itself hasn't been changed."); color: win.text; font.family: win.font; font.pixelSize: 14 }
        Row {
            anchors.right: parent.right
            spacing: 8
            BarButton { label: qsTr("Keep editing"); onClicked: ask.visible = false }
            BarButton { label: qsTr("Discard"); strong: true; onClicked: win.leaveEdit(true) }
        }
    }
    Card {
        visible: Editor.saving
        Text { text: Editor.progress > 0 ? qsTr("Saving… %1 %").arg(Math.floor(Editor.progress * 100)) : qsTr("Saving…"); color: win.text; font.family: win.font; font.pixelSize: 14 }
        Rectangle {
            visible: Editor.isVideo
            width: parent.width; height: 6; radius: 3; color: Qt.rgba(1, 1, 1, 0.12)
            Rectangle { width: parent.width * Editor.progress; height: parent.height; radius: 3; color: win.accent }
        }
        BarButton { anchors.right: parent.right; label: qsTr("Stop"); onClicked: Editor.cancelSave() }
    }
    Rectangle {
        id: toast
        property alias text: toastText.text
        visible: opacity > 0
        opacity: toastTimer.running ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: 180 } }
        z: 70
        anchors.horizontalCenter: parent.horizontalCenter
        y: topBar.height + 10
        width: Math.min(parent.width - 40, toastText.implicitWidth + 28); height: toastText.implicitHeight + 18
        radius: 9
        color: "#2b2c33"
        border.width: 1; border.color: Qt.rgba(1, 1, 1, 0.1)
        Text { id: toastText; anchors.centerIn: parent; width: Math.min(implicitWidth, win.width - 68); wrapMode: Text.Wrap; color: win.text; font.family: win.font; font.pixelSize: 13 }
        Timer { id: toastTimer; interval: 5000 }
    }
    onClosing: close => { close.accepted = false; win.close_() }
}
