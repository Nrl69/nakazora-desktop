import QtQuick

// A mouse wheel that scrolls a Flickable fast and smoothly. Each notch moves the goal by `factor` × 120 px (notches in
// quick succession move it further, up to 2.2 times), and the list eases towards the goal every frame, so a run of notches
// is one continuous motion instead of a restart per notch. Touchpads (pixel deltas) scroll exactly as they ask.
// Ctrl+wheel is left alone (it zooms the icons).
Item {
    id: root
    required property var target
    property real factor: 2.8

    property real goal: 0
    property real boost: 1
    property double lastNotch: 0
    property bool writing: false
    // Software drawing repaints the whole view on every step: the glide moves with every frame up to about 160 steps a
    // second (a 144 Hz screen gets all its frames, a 240 Hz one every frame that is at least 6 ms after the last)
    readonly property bool soft: GraphicsInfo.api === GraphicsInfo.Software
    property real pending: 0
    property real pos: 0     // where the glide is, in fractions of a pixel

    function clamp(y) {
        const f = root.target
        const minY = f.originY
        const maxY = Math.max(minY, minY + f.contentHeight - f.height)
        return Math.max(minY, Math.min(maxY, y))
    }
    WheelHandler {
        acceptedModifiers: Qt.NoModifier
        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
        onWheel: e => {
            const f = root.target
            // The notches (angleDelta, 120 per notch) are used whenever there are any: on Wayland a plain wheel also comes with
            // a pixelDelta of only ~10 px per notch, and following that makes scrolling crawl. Only when there are no
            // notches (a pixel-only device) the pixels are used, scaled up.
            const pixels = e.angleDelta.y === 0 && e.pixelDelta.y !== 0
            const delta = pixels ? e.pixelDelta.y * root.factor * 0.7 : e.angleDelta.y * root.factor
            if (delta === 0)
                return
            const now = Date.now()
            // notches in quick succession speed up (a pixel stream already does)
            root.boost = !pixels && now - root.lastNotch < 110 ? Math.min(2.2, root.boost + 0.2) : 1
            root.lastNotch = now
            // everything adds up even while the last step is still easing
            const base = tick.running ? root.goal : f.contentY
            if (!tick.running) {
                root.pos = f.contentY
                root.pending = 0.007 // the first frame after the notch already moves
            }
            root.goal = root.clamp(base - delta * root.boost)
            if (!Theme.animOn) {
                f.contentY = root.goal
                return
            }
            tick.running = true
        }
    }
    FrameAnimation {
        id: tick
        onTriggered: {
            const f = root.target
            root.pending += frameTime
            if (root.soft && root.pending < 0.006)
                return
            const dt = root.pending
            root.pending = 0
            // the distance left shrinks by the same share each frame, whatever the frame rate
            const k = 1 - Math.exp(-dt / 0.06)
            // The glide is worked out on `pos`, not on the list's own (whole pixel) position: easing from the rounded
            // value gets stuck one or two pixels short of the goal (a step under half a pixel rounds back), so it would
            // never end and the window would keep redrawing on every frame for nothing after each scroll.
            root.pos += (root.goal - root.pos) * k
            if (Math.abs(root.goal - root.pos) < 0.5) {
                root.pos = root.goal
                running = false
            }
            root.writing = true
            f.contentY = Math.round(root.pos) // whole pixels: a half-pixel offset makes thumbnails and text shimmer
            root.writing = false
        }
    }
    // somebody else moved the list (scrollbar, keys, a new folder): stop pulling it towards the old goal
    Connections {
        target: root.target
        function onContentYChanged() { if (!root.writing && tick.running) tick.running = false }
    }
}
