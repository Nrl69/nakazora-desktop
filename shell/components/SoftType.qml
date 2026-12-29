import QtQuick
import qs

// Soft typing for the text box it is put in (a TextInput or TextEdit): `SoftType {}` as a child, nothing else.
// - the cursor glides to its next place (a little longer the further it goes) and blinks by fading
// - a typed letter fades in a moment behind the cursor
// - the selection sweeps across the text instead of appearing (one-line boxes)
// - deleted letters fade and lift away where they stood
// With animations off, while a word is being composed (input method), and for right-to-left, joined or combined
// scripts (Arabic, Hebrew, Indic, Thai…) it does nothing at all: the box is then the plain one, which is correct there.
Item {
    id: soft
    readonly property Item input: parent
    // the colour behind the letters, for the letter fade; left alone it is taken from the box around the text
    property color back: "transparent"
    property color ink: Theme.primary

    readonly property bool oneLine: input.wrapMode === 0 && (input.lineCount === undefined || input.lineCount === 1)
    readonly property bool hidden: input.echoMode !== undefined && input.echoMode !== 0
    readonly property bool plain: !/[̀-ͯ֐-ࣿऀ-໿‌-‏יִ-﷿ﹰ-ﻼ]/.test(input.text + (input.preeditText ?? ""))
    readonly property bool on: armed && Config.animations && plain && !input.inputMethodComposing
    readonly property bool sweeping: on && oneLine

    property color wash: Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.45)
    // lengths follow the shell's animation speed setting (380 is its default)
    function ms(base) { return Math.round(base * Config.s.animSpeed / 380) }
    property bool armed: false
    // The cursor is ours for good, and only behaves plainly when the soft typing is off: taking it away again
    // would delete it in the middle of the very text change it is listening to (Qt aborts on that).
    Component.onCompleted: { gone.was = input.text; veil.lastLength = input.text.length; input.cursorDelegate = caretC; armed = true }

    // (the box's own selection is see-through while ours is drawn, and the selected letters keep their ink)
    Binding { target: soft.input; property: "selectionColor"; value: "transparent"; when: soft.sweeping }
    Binding { target: soft.input; property: "selectedTextColor"; value: soft.input.color; when: soft.sweeping }

    function backColor() {
        if (back.a > 0) return back
        for (let p = input.parent; p; p = p.parent) {
            const c = p.color
            if (c !== undefined && c.a > 0.98 && p.width > 0) return c
        }
        return "transparent"
    }

    // The box puts its cursor in place from C++, which no Behavior sees: the delegate only marks the place, and the
    // line that is drawn follows it through properties of its own.
    Component {
        id: caretC
        Item {
            id: caret
            width: 2
            visible: soft.input.cursorVisible
            property real at: x
            property real atY: y
            // (not on its way in from the corner when it is first made)
            property bool ready: false
            Component.onCompleted: Qt.callLater(function () { caret.ready = true })
            Behavior on at {
                id: glide
                enabled: soft.on && soft.input.activeFocus && caret.ready
                NumberAnimation { id: gliding; duration: soft.ms(Math.min(420, Math.max(110, 80 + Math.abs(glide.targetValue - caret.at) * 1.1))); easing.type: Easing.OutCubic }
            }
            Behavior on atY {
                enabled: soft.on && soft.input.activeFocus && caret.ready
                NumberAnimation { duration: soft.ms(140); easing.type: Easing.OutCubic }
            }
            Rectangle {
                // (one pixel back, so the 2 px line sits on the gap between two letters and hides neither)
                x: soft.on ? caret.at - caret.x - 1 : 0
                y: soft.on ? caret.atY - caret.y : 0
                width: soft.on ? 2 : 1; height: parent.height; radius: soft.on ? 1 : 0
                color: soft.on ? soft.ink : soft.input.color
            }
            // (soft typing off: the ordinary on-and-off blink)
            Timer {
                running: caret.visible && !soft.on
                interval: 530; repeat: true
                onTriggered: caret.opacity = caret.opacity > 0.5 ? 0 : 1
                onRunningChanged: caret.opacity = 1
            }
            SequentialAnimation on opacity {
                running: caret.visible && soft.on && !gliding.running && !typing.running
                loops: Animation.Infinite
                alwaysRunToEnd: false
                onStopped: caret.opacity = 1
                PauseAnimation { duration: 500 }
                NumberAnimation { to: 0.15; duration: 420; easing.type: Easing.InOutSine }
                NumberAnimation { to: 1; duration: 420; easing.type: Easing.InOutSine }
            }
            // (a key just pressed: the cursor stays lit for a moment)
            Timer { id: typing; interval: 500 }
            Connections {
                target: soft.input
                function onTextChanged() { typing.restart(); if (!soft.on) caret.opacity = 1 }
                function onCursorPositionChanged() { typing.restart(); if (!soft.on) caret.opacity = 1 }
            }
        }
    }

    // the selection, sweeping: under the letters, growing and shrinking rather than switching
    Rectangle {
        id: sweep
        parent: soft.input
        z: -1
        readonly property bool shown: soft.sweeping && soft.input.selectionStart !== soft.input.selectionEnd
        // (read again when the text scrolls in the box or changes under the selection)
        // (not before the box is complete: asking a TextEdit for a place while it is still being set up leaves it
        // drawing no text at all)
        readonly property rect from: { if (!soft.armed) return Qt.rect(0, 0, 0, 0); void soft.input.cursorRectangle; void soft.input.text; return soft.input.positionToRectangle(soft.input.selectionStart) }
        readonly property rect to: { if (!soft.armed) return Qt.rect(0, 0, 0, 0); void soft.input.cursorRectangle; void soft.input.text; return soft.input.positionToRectangle(soft.input.selectionEnd) }
        x: from.x
        y: from.y
        height: from.height
        width: shown ? Math.max(0, to.x - from.x) : 0
        radius: 3
        color: soft.wash
        visible: width > 0
        Behavior on width { enabled: soft.sweeping; NumberAnimation { duration: soft.ms(150); easing.type: Easing.OutCubic } }
        Behavior on x { enabled: soft.sweeping && sweep.visible; NumberAnimation { duration: soft.ms(100); easing.type: Easing.OutCubic } }
    }

    // what is deleted fades away where it stood, rising a little (one stretch of letters taken out: the last letter,
    // a selection, everything); the letters after it are simply where they now belong
    Text {
        id: gone
        property string was: ""
        textFormat: Text.PlainText
        font: soft.input.font
        color: soft.input.color
        opacity: 0
        visible: opacity > 0
        transform: Translate { id: goneLift }
        ParallelAnimation {
            id: leaving
            NumberAnimation { target: gone; property: "opacity"; from: 0.7; to: 0; duration: soft.ms(180); easing.type: Easing.OutCubic }
            NumberAnimation { target: goneLift; property: "y"; from: 0; to: -5; duration: soft.ms(180); easing.type: Easing.OutCubic }
        }
    }

    // a typed letter fades in: the box's own colour over it melts away (letters added at the end, one at a time)
    Rectangle {
        id: veil
        opacity: 0
        visible: opacity > 0
        property int lastLength: 0
        NumberAnimation on opacity { id: veilFade; running: false; from: 0.85; to: 0; duration: soft.ms(150); easing.type: Easing.OutCubic }
    }

    Connections {
        target: soft.input
        function onTextChanged() {
            const old = gone.was, now = soft.input.text
            gone.was = now
            const n = now.length
            const typedOne = n === veil.lastLength + 1 && soft.input.cursorPosition === n
            veil.lastLength = n
            if (!soft.on || soft.hidden || !soft.oneLine) return
            if (typedOne) {
                const bg = soft.backColor()
                if (bg.a > 0) {
                    const r = soft.input.positionToRectangle(n - 1), e = soft.input.positionToRectangle(n)
                    veil.color = bg
                    veil.x = r.x; veil.y = r.y; veil.width = Math.max(1, e.x - r.x + 1); veil.height = r.height
                    veilFade.restart()
                }
                return
            }
            if (n >= old.length) return
            let p = 0
            while (p < n && old[p] === now[p]) p++
            const cut = old.length - n
            // (only one stretch taken out: what follows it is the old text's end)
            if (old.slice(p + cut) !== now.slice(p)) return
            gone.text = old.slice(p, p + cut)
            const at = soft.input.positionToRectangle(p)
            gone.x = at.x
            gone.y = at.y
            leaving.restart()
        }
    }
}
