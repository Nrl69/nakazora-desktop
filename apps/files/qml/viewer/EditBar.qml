pragma ComponentBehavior: Bound
import QtQuick
import StarView

// The bar under the picture while it is edited. For a video: play, the moment shown, splitting and deleting parts, and
// the strip with its parts, which closes up where one was deleted; below, for both kinds: crop, turning, size, and for a
// video its frame rate and sound.
Item {
    id: bar
    required property var media      // the player
    required property Item overlay   // where the small panels open: over the whole window
    required property color accent
    required property color accentHover
    required property color text
    required property color textDim
    required property string font
    property bool cropping: false
    readonly property bool video: Editor.isVideo
    readonly property int part: { // the one shown now
        const i = Editor.ready ? Editor.partAt(media.position) : -1
        return Editor.parts[i]?.kept ? i : -1
    }
    readonly property int keptParts: Editor.parts.filter(p => p.kept).length
    property Item hinted: null // the thing under the mouse, its `what` says what it does
    height: col.implicitHeight + 20

    function time(sec) {
        const c = Math.max(0, Math.round(sec * 100))
        const h = Math.floor(c / 360000), m = Math.floor(c / 6000) % 60, s = Math.floor(c / 100) % 60, r = c % 100
        const two = n => (n < 10 ? "0" : "") + n
        return (h > 0 ? h + ":" + two(m) : m) + ":" + two(s) + "." + two(r)
    }
    function show(t) { media.playing = false; media.seek(t, true) }
    function togglePlay() {
        if (media.playing) { media.playing = false; return }
        const to = Editor.playFrom(media.position)
        if (to === -2) media.seek(Editor.firstKept(), true)
        else if (to >= 0) media.seek(to, true)
        media.playing = true
    }
    function stepFrames(n) { show(Editor.frameStep(media.position, n)) }
    function removePart() { if (part >= 0) Editor.togglePart(part) }
    // the moment shown is never a deleted one
    Connections {
        target: Editor
        enabled: Editor.active && Editor.ready && bar.video
        function onChanged() { if (!bar.media.playing && !Editor.onStrip(bar.media.position)) bar.media.seek(Editor.frameStep(bar.media.position, 0), true) }
    }
    // jumps over what was deleted while it plays
    Connections {
        target: bar.media
        enabled: Editor.active && Editor.ready && bar.video
        function onPositionChanged() {
            if (!bar.media.playing) return
            const to = Editor.playFrom(bar.media.position)
            if (to === -1 || (skip.running && bar.media.position < skip.to - 0.001)) return
            if (to === -2) {
                bar.media.playing = false
                if (!Editor.onStrip(bar.media.position)) bar.media.seek(Editor.frameStep(bar.media.position, 0), true)
                return
            }
            skip.to = to
            skip.restart()
            bar.media.seek(to, true)
        }
    }
    Timer { id: skip; interval: 120; property real to: 0 } // the player still tells of the old place until the jump is done

    component Btn: Rectangle {
        id: b
        property string label
        property bool on: false
        property bool usable: true
        signal clicked
        width: t.implicitWidth + 22; height: 30; radius: 7
        opacity: usable ? 1 : 0.38
        color: on ? Qt.rgba(bar.accent.r, bar.accent.g, bar.accent.b, 0.28) : ma.containsMouse && usable ? Qt.rgba(1, 1, 1, 0.14) : Qt.rgba(1, 1, 1, 0.06)
        Text { id: t; anchors.centerIn: parent; text: b.label; color: bar.text; font.family: bar.font; font.pixelSize: 13 }
        MouseArea { id: ma; anchors.fill: parent; hoverEnabled: true; onClicked: if (b.usable) b.clicked() }
    }
    component Gap: Item { width: 10; height: 30 }
    // a dark edge on both sides of a white line, which would vanish on a bright picture
    component Rim: Rectangle { z: -1; anchors.fill: parent; anchors.leftMargin: -1; anchors.rightMargin: -1; color: Qt.rgba(0, 0, 0, 0.6) }

    Rectangle { anchors.fill: parent; color: "#1b1c20" }
    MouseArea { anchors.fill: parent; hoverEnabled: true } // nothing behind the bar is reached

    Column {
        id: col
        x: 16; y: 10
        width: parent.width - 32
        spacing: 10
        enabled: Editor.ready && !Editor.saving

        // ---------------------------------------------------------- the video's parts
        Item {
            visible: bar.video
            width: parent.width; height: 30
            Row {
                spacing: 6
                Btn { label: bar.media.playing ? "❚❚" : "▶"; width: 40; onClicked: bar.togglePlay() }
                Btn { label: "‹"; width: 30; onClicked: bar.stepFrames(-1) }
                Btn { label: "›"; width: 30; onClicked: bar.stepFrames(1) }
                Item {
                    width: clock.implicitWidth + 16; height: 30
                    Text {
                        id: clock
                        x: 8; anchors.verticalCenter: parent.verticalCenter
                        text: bar.time(Editor.newTime(bar.media.position)) + " / " + bar.time(Editor.newLength)
                        color: bar.text; font.family: bar.font; font.pixelSize: 12; font.features: { "tnum": 1 }
                    }
                }
            }
            Row {
                anchors.right: parent.right
                spacing: 6
                Btn { label: qsTr("Undo"); usable: Editor.canUndo; onClicked: Editor.undo() }
                Btn { label: qsTr("Redo"); usable: Editor.canRedo; onClicked: Editor.redo() }
                Gap {}
                Btn { label: qsTr("Start here"); onClicked: Editor.startHere(bar.media.position) }
                Btn { label: qsTr("End here"); onClicked: Editor.endHere(bar.media.position) }
                Gap {}
                Btn { label: qsTr("Split"); onClicked: Editor.split(bar.media.position) }
                Btn { label: qsTr("Delete part"); usable: bar.part >= 0; onClicked: bar.removePart() }
            }
        }
        Item {
            id: strip
            visible: bar.video
            width: parent.width; height: 56
            readonly property real from: grip // the strip leaves room for the handles at both ends
            readonly property real grip: 10
            readonly property real len: Math.max(1, width - 2 * grip)
            function xOf(t) { return grip + (Editor.stripLength > 0 ? len * Editor.toStrip(t) / Editor.stripLength : 0) }
            function secondsAt(x) { return Editor.stripLength * Math.max(0, Math.min(1, (x - grip) / len)) }

            StripView {
                x: strip.grip; width: strip.len; height: parent.height
                source: bar.video && Editor.active ? Editor.path : ""
                turn: Editor.turn
                mirror: Editor.mirror
                length: Editor.length
                spans: Editor.strip
            }
            // what is trimmed: before the start and after the end
            component Trimmed: Rectangle {
                height: strip.height
                color: Qt.rgba(0.07, 0.07, 0.08, 0.82)
            }
            Trimmed { x: strip.grip; width: Math.max(0, strip.xOf(Editor.parts[0]?.from ?? 0) - x) }
            Trimmed { x: strip.xOf(Editor.parts[Editor.parts.length - 1]?.to ?? Editor.length); width: strip.grip + strip.len - x }
            Repeater {
                model: Editor.parts
                Rectangle {
                    id: p
                    required property var modelData
                    required property int index
                    readonly property bool current: bar.keptParts > 1 && index === bar.part
                    visible: modelData.kept
                    x: strip.xOf(modelData.from)
                    width: strip.xOf(modelData.to) - x
                    height: strip.height
                    color: "transparent"
                    border.width: current ? 2 : 1
                    border.color: current ? bar.accent : Qt.rgba(1, 1, 1, 0.28)
                    Rectangle { visible: p.current; anchors.fill: parent; anchors.margins: 2; color: "transparent"; border.width: 1; border.color: Qt.rgba(0, 0, 0, 0.6) }
                }
            }
            // a click or a drag on the strip shows that moment
            MouseArea {
                id: scrub
                anchors.fill: parent
                hoverEnabled: true
                property real target: 0
                onPressed: m => { bar.media.playing = false; target = Editor.frameOnStrip(strip.secondsAt(m.x)); bar.media.seek(target, true) }
                onPositionChanged: m => { if (pressed) { target = Editor.frameOnStrip(strip.secondsAt(m.x)); if (!pace.running) pace.restart() } }
                onReleased: { pace.stop(); show() }
                function show() { bar.media.seek(Editor.frameStep(target, 0), true) } // it can have been deleted meanwhile
            }
            Timer { id: pace; interval: 60; onTriggered: if (scrub.pressed) scrub.show() }

            // the playhead
            Rectangle {
                x: Math.round(strip.xOf(bar.media.position)) - 1
                y: -4; width: 2; height: strip.height + 8
                color: "white"
                Rim {}
                Rectangle { x: -4; y: -2; width: 10; height: 6; radius: 2; color: "white" }
            }

            // one of the two ends, or the line between two parts
            component Edge: Item {
                id: edge
                required property int index
                readonly property bool first: index === 0
                readonly property bool last: index === Editor.parts.length
                readonly property real at: last ? (Editor.parts[index - 1]?.to ?? 0) : (Editor.parts[index]?.from ?? 0)
                readonly property bool lit: em.containsMouse || em.pressed
                x: strip.xOf(at) - (first ? strip.grip : last ? 0 : 7)
                width: first || last ? strip.grip : 14
                height: strip.height
                Rectangle {
                    visible: edge.first || edge.last
                    anchors.fill: parent
                    radius: 4
                    color: edge.lit ? bar.accentHover : bar.accent
                    Rectangle { anchors.centerIn: parent; width: 2; height: 18; radius: 1; color: Qt.rgba(0, 0, 0, 0.55) }
                    Rectangle { x: edge.first ? parent.width : -1; width: 1; height: parent.height; color: Qt.rgba(0, 0, 0, 0.6) }
                }
                Rectangle {
                    visible: !edge.first && !edge.last
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: edge.lit ? 4 : 2; height: parent.height
                    color: bar.accent
                    Rim {}
                }
                MouseArea {
                    id: em
                    anchors.fill: parent
                    anchors.leftMargin: edge.first ? -4 : 0
                    anchors.rightMargin: edge.last ? -4 : 0
                    hoverEnabled: true
                    cursorShape: Qt.SizeHorCursor
                    property real grab: 0
                    property real target: 0
                    onPressed: m => { bar.media.playing = false; grab = strip.xOf(edge.at) - mapToItem(strip, m.x, 0).x; target = Editor.frameStep(edge.at, 0); Editor.begin() }
                    onPositionChanged: m => {
                        if (!pressed) return
                        const t = Editor.moveEdge(edge.index, Editor.fromStrip(strip.secondsAt(mapToItem(strip, m.x, 0).x + grab)))
                        // at the end the last frame that stays is shown, else the first one after the line
                        target = edge.last ? Editor.frameStep(t - 0.0005, t >= Editor.length ? 0 : -1) : Editor.frameStep(t, 0)
                        if (!follow.running) follow.restart()
                    }
                    onReleased: { Editor.end(); follow.stop(); bar.media.seek(target, true) }
                    onCanceled: Editor.end()
                    Timer { id: follow; interval: 60; onTriggered: bar.media.seek(em.target, true) }
                }
            }
            Repeater {
                model: Math.max(0, Editor.parts.length - 1)
                Item { // where a part was deleted there is a mark instead of a line
                    id: line
                    required property int index
                    Edge { index: line.index + 1; visible: (Editor.parts[line.index]?.kept ?? false) && (Editor.parts[line.index + 1]?.kept ?? false) }
                }
            }
            // not in the list above: that one is made anew when the number of parts changes, which moving an end can do
            Edge { visible: Editor.parts.length > 0; index: 0 }
            Edge { visible: Editor.parts.length > 0; index: Editor.parts.length }

            // where a part was deleted: a click brings it back
            Repeater {
                model: Editor.joints
                Item {
                    id: joint
                    required property var modelData
                    required property int index
                    readonly property real at: strip.xOf(modelData.at)
                    readonly property bool inside: at > strip.grip + 1 && at < strip.grip + strip.len - 1
                    x: Math.max(strip.grip + 9, Math.min(strip.grip + strip.len - 9, at))
                    Rectangle { visible: joint.inside; x: joint.at - joint.x - 1; width: 2; height: strip.height; color: jm.containsMouse ? bar.accentHover : bar.accent; Rim {} }
                    Rectangle {
                        x: -8; y: strip.height - 8; width: 16; height: 16; radius: 8
                        color: jm.containsMouse ? bar.accentHover : bar.accent
                        Rectangle { anchors.centerIn: parent; width: 8; height: 2; color: "#1b1c20" }
                        Rectangle { anchors.centerIn: parent; width: 2; height: 8; color: "#1b1c20" }
                        MouseArea {
                            id: jm
                            readonly property string what: qsTr("Bring the deleted part back (%1)").arg(bar.time(joint.modelData.length))
                            anchors.fill: parent; anchors.margins: -2
                            hoverEnabled: true
                            onContainsMouseChanged: if (containsMouse) bar.hinted = jm; else if (bar.hinted === jm) bar.hinted = null
                            onClicked: Editor.bringBack(joint.index)
                        }
                    }
                }
            }
        }

        // ---------------------------------------------------------- the picture
        Flow {
            width: parent.width
            spacing: 6
            Btn {
                label: qsTr("Crop")
                on: bar.cropping
                onClicked: { if (bar.cropping && Editor.cropped) Editor.clearCrop(); bar.cropping = !bar.cropping }
            }
            Btn { visible: bar.cropping; label: shapes.nameNow; on: shapes.open; onClicked: shapes.toggle(this) }
            Gap {}
            Btn { label: qsTr("Turn left"); onClicked: Editor.rotate(-1) }
            Btn { label: qsTr("Turn right"); onClicked: Editor.rotate(1) }
            Btn { label: qsTr("Mirror"); on: Editor.mirror; onClicked: Editor.flip(false) }
            Btn { label: qsTr("Flip"); onClicked: Editor.flip(true) }
            Gap {}
            Btn {
                label: qsTr("Size: %1").arg(Editor.resized ? Editor.newSize.width + " × " + Editor.newSize.height : Editor.cropped ? qsTr("as cropped") : qsTr("original"))
                on: sizes.open || Editor.resized
                onClicked: sizes.toggle(this)
            }
            Btn {
                visible: bar.video
                label: qsTr("Frame rate: %1").arg(Editor.newRate > 0 ? bar.rateText(Editor.newRate) : qsTr("original"))
                on: rates.open || Editor.newRate > 0
                onClicked: rates.toggle(this)
            }
            Btn { visible: bar.video && Editor.hasSound; label: Editor.mute ? qsTr("Sound: off") : qsTr("Sound: on"); on: Editor.mute; onClicked: Editor.mute = !Editor.mute }
            Btn { visible: Editor.canSnap; label: qsTr("Cut at key frames"); on: Editor.snap; onClicked: Editor.snap = !Editor.snap }
            Gap { visible: !bar.video }
            Btn { visible: !bar.video; label: qsTr("Undo"); usable: Editor.canUndo; onClicked: Editor.undo() }
            Btn { visible: !bar.video; label: qsTr("Redo"); usable: Editor.canRedo; onClicked: Editor.redo() }
        }
        Text {
            width: parent.width
            elide: Text.ElideRight
            text: Editor.error !== "" ? Editor.error
                : bar.hinted ? bar.hinted.what
                : !Editor.ready ? qsTr("Reading the file…")
                : Editor.edited ? (bar.video && Math.abs(Editor.newLength - Editor.length) > 0.001 ? qsTr("New length %1. ").arg(bar.time(Editor.newLength)) : "") + Editor.summary
                : bar.video ? qsTr("Drag the ends to trim. To cut out a part, split on both sides of it and delete it.") : qsTr("Drag the box to crop.")
            color: Editor.error !== "" ? "#e8a56c" : bar.textDim
            font.family: bar.font; font.pixelSize: 12
        }
    }
    function rateText(r) { return String(Math.round(r * 1000) / 1000) }

    // -------------------------------------------------------------- small panels over the bar
    component Panel: Item {
        id: panel
        property bool open: false
        property Item from: null
        default property alias content: inner.data
        function toggle(button) { from = button; open = !open }
        parent: bar.overlay
        anchors.fill: parent
        visible: open
        z: 50
        MouseArea { anchors.fill: parent; hoverEnabled: true; onPressed: panel.open = false; onWheel: w => w.accepted = true }
        Rectangle {
            readonly property point at: panel.open && panel.from ? panel.from.mapToItem(panel, 0, 0) : Qt.point(0, 0)
            x: Math.max(8, Math.min(panel.width - width - 8, at.x))
            y: Math.max(8, at.y - height - 8)
            width: inner.implicitWidth + 24; height: inner.implicitHeight + 24
            radius: 10
            color: "#26272d"
            border.width: 1; border.color: Qt.rgba(1, 1, 1, 0.1)
            MouseArea { anchors.fill: parent }
            Column { id: inner; x: 12; y: 12; spacing: 8 }
        }
    }
    component Field: Rectangle {
        id: field
        property string value
        property bool dots: false
        signal entered(string v)
        width: 74; height: 30; radius: 7
        color: Qt.rgba(0, 0, 0, 0.3)
        border.width: 1; border.color: input.activeFocus ? bar.accent : Qt.rgba(1, 1, 1, 0.12)
        TextInput {
            id: input
            anchors.fill: parent; anchors.leftMargin: 8; anchors.rightMargin: 8
            verticalAlignment: TextInput.AlignVCenter
            color: bar.text; selectionColor: "#66676e"; selectByMouse: true; clip: true
            font.family: bar.font; font.pixelSize: 13
            validator: RegularExpressionValidator { regularExpression: field.dots ? /\d{0,3}([.,]\d{0,3})?/ : /\d{0,5}/ }
            onAccepted: field.entered(text.replace(",", "."))
            onActiveFocusChanged: if (activeFocus) selectAll()
            Keys.onEscapePressed: { focus = false; sizes.open = rates.open = false }
            Binding on text { value: field.value; when: !input.activeFocus }
        }
        Connections { target: Editor; function onChanged() { if (input.activeFocus) { input.text = field.value; input.selectAll() } } }
    }
    component Label: Text { color: bar.textDim; font.family: bar.font; font.pixelSize: 12 }

    Panel {
        id: shapes
        readonly property var list: [[qsTr("Free"), 0], [qsTr("Original"), Editor.pictureSize.width * Editor.shape / Math.max(1, Editor.pictureSize.height)], ["1 : 1", 1], ["16 : 9", 16 / 9], ["9 : 16", 9 / 16], ["4 : 3", 4 / 3], ["3 : 4", 3 / 4], ["4 : 5", 4 / 5], ["21 : 9", 21 / 9]]
        readonly property string nameNow: qsTr("Shape: %1").arg((list.find(l => Math.abs(l[1] - Editor.aspect) < 0.001) ?? list[0])[0].toLowerCase())
        Grid {
            columns: 3; spacing: 6
            Repeater {
                model: shapes.list
                Btn {
                    required property var modelData
                    width: 84
                    label: modelData[0]
                    on: Math.abs(modelData[1] - Editor.aspect) < 0.001
                    onClicked: { Editor.setAspect(modelData[1]); shapes.open = false }
                }
            }
        }
    }
    Panel {
        id: sizes
        readonly property int w: Editor.crop.width
        readonly property int h: Editor.crop.height
        readonly property int side: Math.round(Math.min(w * Editor.shape, h))
        Row {
            spacing: 6
            Btn { label: Editor.cropped ? qsTr("As cropped") : qsTr("Original"); on: !Editor.resized; onClicked: { Editor.setNewSize(0, 0); sizes.open = false } }
            Repeater {
                model: bar.video ? [2160, 1440, 1080, 720, 480, 360].filter(p => p < sizes.side) : [75, 50, 25]
                Btn {
                    required property int modelData
                    label: bar.video ? modelData + "p" : modelData + " %"
                    on: Editor.resized && (bar.video ? Math.min(Editor.newSize.width, Editor.newSize.height) === modelData : Editor.newSize.width === Math.round(sizes.w * modelData / 100))
                    onClicked: {
                        if (!bar.video) Editor.setNewSize(Math.round(sizes.w * modelData / 100), 0)
                        else if (sizes.w * Editor.shape < sizes.h) Editor.setNewSize(modelData, 0)
                        else Editor.setNewSize(0, modelData)
                        sizes.open = false
                    }
                }
            }
        }
        Row {
            spacing: 8
            Field { value: Editor.newSize.width; onEntered: v => Editor.setNewSize(parseInt(v) || 0, 0) }
            Label { anchors.verticalCenter: parent.verticalCenter; text: "×" }
            Field { value: Editor.newSize.height; onEntered: v => Editor.setNewSize(0, parseInt(v) || 0) }
            Label { anchors.verticalCenter: parent.verticalCenter; text: qsTr("Enter sets it; the other side follows") }
        }
    }
    Panel {
        id: rates
        Row {
            spacing: 6
            Btn { label: qsTr("Original (%1)").arg(bar.rateText(Editor.rate)); on: Editor.newRate === 0; onClicked: { Editor.setNewRate(0); rates.open = false } }
            Repeater {
                model: [60, 50, 30, 25, 24, 15].filter(r => r < Editor.rate - 0.5)
                Btn {
                    required property int modelData
                    label: modelData
                    on: Editor.newRate === modelData
                    onClicked: { Editor.setNewRate(modelData); rates.open = false }
                }
            }
        }
        Row {
            spacing: 8
            Field { dots: true; value: bar.rateText(Editor.newRate > 0 ? Editor.newRate : Editor.rate); onEntered: v => Editor.setNewRate(parseFloat(v) || 0) }
            Label { anchors.verticalCenter: parent.verticalCenter; text: qsTr("frames a second; Enter sets it") }
        }
    }
    readonly property bool panelOpen: shapes.open || sizes.open || rates.open
    function closePanels() { shapes.open = sizes.open = rates.open = false }
    onPanelOpenChanged: if (!panelOpen) bar.panelsClosed()
    signal panelsClosed
}
