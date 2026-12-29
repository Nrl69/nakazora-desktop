pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import QtQuick.Shapes
import Quickshell
import Quickshell.Wayland
import qs
import qs.components

// One screen of the snipping tool (Snip.qml): the frozen screen, dimmed except the area being picked,
// the toolbars, and the snip you draw on.
PanelWindow {
    id: win
    required property ShellScreen modelData
    required property var snip

    readonly property string name: modelData?.name ?? ""
    readonly property bool isKey: snip.keyScreen === name
    readonly property bool isSel: snip.phase === "markup" && snip.selScreen === name
    // the still is in device pixels, the window in logical pixels (the same unless the screen is scaled)
    readonly property real ratio: shot.implicitWidth > 0 && width > 0 ? shot.implicitWidth / width : 1

    screen: modelData
    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    // above everything, fullscreen windows too; "island-*" layers get no open/close animation (services/Hypr.qml)
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "island-snip"
    WlrLayershell.keyboardFocus: isKey ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    onIsSelChanged: if (isSel) snip.page = page
    // a rectangle snip can be resized and moved (a free-form outline stays as drawn)
    readonly property bool rectSel: isSel && snip.freePath.length === 0

    // resize / move the snip from where a drag started: `from` = the snip then, (dx, dy) = how far the mouse
    // went, (hx, hy) = which edges follow it (-1 left/top, 1 right/bottom, 0 none; both 0 = move it whole)
    function dragSel(from: rect, dx: real, dy: real, hx: int, hy: int): void {
        let x1 = from.x, y1 = from.y, x2 = from.x + from.width, y2 = from.y + from.height;
        const min = snip.minSize;
        if (hx === 0 && hy === 0) {
            x1 = Math.max(0, Math.min(width - from.width, x1 + dx));
            y1 = Math.max(0, Math.min(height - from.height, y1 + dy));
            x2 = x1 + from.width;
            y2 = y1 + from.height;
        }
        if (hx < 0)
            x1 = Math.max(0, Math.min(x2 - min, x1 + dx));
        else if (hx > 0)
            x2 = Math.max(x1 + min, Math.min(width, x2 + dx));
        if (hy < 0)
            y1 = Math.max(0, Math.min(y2 - min, y1 + dy));
        else if (hy > 0)
            y2 = Math.max(y1 + min, Math.min(height, y2 + dy));
        snip.setSel(x1, y1, x2 - x1, y2 - y1);
    }
    // the text box is done: its text becomes a drawing
    function commitText(): void {
        if (!snip.editing || !isSel)
            return;
        editor.text = editor.text.replace(/\s+$/, "");
        snip.textCommit(editor.text, Math.ceil(editor.contentWidth), Math.ceil(editor.contentHeight));
    }
    Connections {
        target: win.snip
        function onFlushText() { win.commitText(); }
        function onEditStarted() {
            if (!win.isSel)
                return;
            editor.text = win.snip.editing.text;
            editor.cursorPosition = editor.length;
            editor.forceActiveFocus();
        }
        function onEditingChanged() {
            if (!win.snip.editing)
                body.forceActiveFocus();
        }
    }
    // the free-form outline as points, closed
    readonly property var freePoints: {
        const p = snip.freePath, out = [];
        for (let i = 0; i < p.length; i += 2)
            out.push(Qt.point(p[i], p[i + 1]));
        if (out.length)
            out.push(out[0]);
        return out;
    }

    // toolbar: a dark pill; the hovered button's name shows under it
    component Pill: Rectangle {
        id: pill
        default property alias content: row.data
        property string tip: ""
        property string note: ""
        width: row.implicitWidth + 12
        height: 46
        radius: height / 2
        color: Qt.alpha(Theme.island, 0.97)
        border.width: 1
        border.color: Qt.alpha(Theme.text, 0.1)
        // keeps clicks and hover off the screen underneath
        MouseArea {
            anchors.fill: parent
            hoverEnabled: true
            acceptedButtons: Qt.AllButtons
        }
        Row {
            id: row
            anchors.centerIn: parent
            spacing: 2
        }
        Rectangle {
            visible: tipText.text !== ""
            anchors.top: parent.bottom
            anchors.topMargin: 8
            anchors.horizontalCenter: parent.horizontalCenter
            width: tipText.implicitWidth + 20
            height: 26
            radius: 13
            color: pill.color
            Txt {
                id: tipText
                anchors.centerIn: parent
                text: pill.note || pill.tip
                font.pixelSize: 12
            }
        }
    }
    component Sep: Item {
        width: 9
        height: 34
        Rectangle {
            anchors.centerIn: parent
            width: 1
            height: 20
            color: Qt.alpha(Theme.text, 0.15)
        }
    }

    Item {
        id: body
        anchors.fill: parent
        focus: true
        Component.onCompleted: forceActiveFocus()
        Keys.onPressed: e => win.snip.key(e)

        // shown once the still has loaded (until then the window is see-through)
        Item {
            id: stage
            anchors.fill: parent
            visible: shot.status === Image.Ready

            Image {
                id: shot
                anchors.fill: parent
                source: win.name ? "file://" + win.snip.shotPath(win.name) + "?" + win.snip.stamp : ""
                asynchronous: true
                cache: false
                onStatusChanged: if (status === Image.Error) win.snip.fail()
            }

            // the dim, with a hole over the area being picked
            Item {
                id: dim
                anchors.fill: parent
                readonly property color c: Qt.rgba(0, 0, 0, 0.45)
                readonly property rect cut: win.snip.phase !== "select" ? Qt.rect(0, 0, 0, 0)
                    : picker.dragging && win.snip.mode === "rect" ? picker.box
                    : !picker.dragging && (win.snip.mode === "window" || win.snip.mode === "screen") ? picker.hover
                    : Qt.rect(0, 0, 0, 0)
                Rectangle { color: dim.c; x: 0; y: 0; width: dim.width; height: dim.cut.y }
                Rectangle { color: dim.c; x: 0; y: dim.cut.y + dim.cut.height; width: dim.width; height: dim.height - y }
                Rectangle { color: dim.c; x: 0; y: dim.cut.y; width: dim.cut.x; height: dim.cut.height }
                Rectangle { color: dim.c; x: dim.cut.x + dim.cut.width; y: dim.cut.y; width: dim.width - x; height: dim.cut.height }
                Rectangle {
                    visible: dim.cut.width > 0 && dim.cut.height > 0
                    x: dim.cut.x - 1
                    y: dim.cut.y - 1
                    width: dim.cut.width + 2
                    height: dim.cut.height + 2
                    color: "transparent"
                    border.width: 1
                    border.color: Qt.rgba(1, 1, 1, 0.85)
                }
                // size while dragging, in real pixels
                Rectangle {
                    visible: picker.dragging && win.snip.mode === "rect" && dim.cut.width > 0
                    x: Math.min(dim.cut.x + dim.cut.width - width, dim.width - width - 6)
                    y: dim.cut.y + dim.cut.height + 8 + height <= dim.height ? dim.cut.y + dim.cut.height + 8 : dim.cut.y + dim.cut.height - height - 8
                    width: sizeText.implicitWidth + 16
                    height: 22
                    radius: 11
                    color: Qt.rgba(0, 0, 0, 0.7)
                    Txt {
                        id: sizeText
                        anchors.centerIn: parent
                        text: Math.round(dim.cut.width * win.ratio) + " × " + Math.round(dim.cut.height * win.ratio)
                        font.pixelSize: 11
                        color: "white"
                    }
                }
            }

            // free-form outline while drawing it
            Shape {
                anchors.fill: parent
                visible: picker.dragging && win.snip.mode === "free"
                preferredRendererType: Shape.CurveRenderer
                ShapePath {
                    strokeColor: "white"
                    strokeWidth: 2
                    fillColor: Qt.rgba(1, 1, 1, 0.08)
                    joinStyle: ShapePath.RoundJoin
                    capStyle: ShapePath.RoundCap
                    PathSvg { path: picker.freeSvg }
                }
            }

            // picking an area
            MouseArea {
                id: picker
                anchors.fill: parent
                enabled: win.snip.phase === "select"
                hoverEnabled: true
                // the shell draws its own crosshair (see `cross`); normal arrow while drawing on a snip
                cursorShape: enabled ? Qt.BlankCursor : Qt.ArrowCursor
                property bool dragging: false
                property real ax: 0
                property real ay: 0
                property rect box: Qt.rect(0, 0, 0, 0)
                property rect hover: Qt.rect(0, 0, 0, 0)
                property var pts: []
                property string freeSvg: ""

                function track(x: real, y: real): void {
                    if (win.snip.mode === "window")
                        hover = win.snip.windowRect(win.name, x, y);
                    else if (win.snip.mode === "screen")
                        hover = Qt.rect(0, 0, width, height);
                    else
                        hover = Qt.rect(0, 0, 0, 0);
                }
                onEntered: {
                    win.snip.pointerScreen = win.name;
                    track(mouseX, mouseY);
                }
                onExited: hover = Qt.rect(0, 0, 0, 0)
                onPositionChanged: m => {
                    win.snip.pointerScreen = win.name;
                    if (!dragging) {
                        track(m.x, m.y);
                        return;
                    }
                    const x = Math.max(0, Math.min(width, m.x)), y = Math.max(0, Math.min(height, m.y));
                    if (win.snip.mode === "rect") {
                        box = Qt.rect(Math.min(ax, x), Math.min(ay, y), Math.abs(x - ax), Math.abs(y - ay));
                    } else if (win.snip.mode === "free") {
                        const n = pts.length;
                        if (Math.hypot(x - pts[n - 2], y - pts[n - 1]) < 2)
                            return;
                        pts = pts.concat([x, y]);
                        freeSvg += " L " + x + " " + y;
                    }
                }
                onPressed: m => {
                    if (win.snip.mode !== "rect" && win.snip.mode !== "free")
                        return;
                    dragging = true;
                    ax = m.x;
                    ay = m.y;
                    box = Qt.rect(m.x, m.y, 0, 0);
                    pts = [m.x, m.y];
                    freeSvg = "M " + m.x + " " + m.y;
                }
                onReleased: {
                    const was = dragging;
                    dragging = false;
                    const s = win.snip;
                    if (s.mode === "rect" && was)
                        s.pick(win.name, box, []);
                    else if (s.mode === "free" && was)
                        s.pickFree(win.name, pts);
                    else if ((s.mode === "window" || s.mode === "screen") && hover.width > 0)
                        s.pick(win.name, hover, []);
                }
                Connections {
                    target: win.snip
                    function onModeChanged() { picker.track(picker.mouseX, picker.mouseY); }
                }
            }

            // ── the snip being drawn on: exactly this item is copied ──
            Item {
                id: page
                visible: win.isSel
                x: win.snip.sel.x
                y: win.snip.sel.y
                width: win.snip.sel.width
                height: win.snip.sel.height
                clip: true
                readonly property real ratio: win.ratio

                ShaderEffectSource {
                    anchors.fill: parent
                    visible: win.snip.freePath.length === 0
                    sourceItem: shot
                    sourceRect: Qt.rect(win.snip.sel.x, win.snip.sel.y, win.snip.sel.width, win.snip.sel.height)
                    textureSize: Qt.size(Math.round(win.snip.sel.width * win.ratio), Math.round(win.snip.sel.height * win.ratio))
                }
                // free-form: the frozen screen through a mask of the outline (outside it is see-through). Both are
                // screen-sized, placed so the snip's corner is at (0, 0) here, and exist only for a free-form snip
                // (created together: a mask made into a layer after the effect has started shows nothing)
                Loader {
                    active: win.isSel && win.snip.freePath.length > 0
                    x: -win.snip.sel.x
                    y: -win.snip.sel.y
                    width: win.width
                    height: win.height
                    sourceComponent: Item {
                        Item {
                            id: freeMask
                            anchors.fill: parent
                            visible: false
                            layer.enabled: true
                            Shape {
                                anchors.fill: parent
                                preferredRendererType: Shape.CurveRenderer
                                ShapePath {
                                    fillColor: "white"
                                    strokeColor: "transparent"
                                    PathPolyline { path: win.freePoints }
                                }
                            }
                        }
                        MultiEffect {
                            anchors.fill: parent
                            source: shot
                            maskEnabled: true
                            maskSource: freeMask
                        }
                    }
                }
                // the drawings are in screen pixels: they stay on what they mark while the snip moves or resizes
                Item {
                    x: -page.x
                    y: -page.y
                    width: win.width
                    height: win.height
                    Repeater {
                        model: win.isSel ? win.snip.strokes : []
                        Stroke {
                            required property var modelData
                            required property int index
                            s: modelData
                            textFont: win.snip.textFont
                            visible: win.snip.editing?.index !== index   // the text being edited shows in the box
                        }
                    }
                    Stroke {
                        s: win.isSel ? win.snip.live : null
                    }
                }
                MouseArea {
                    id: inkArea
                    anchors.fill: parent
                    hoverEnabled: true            // for the crosshair; drawing only while pressed
                    // drawing tools: the shell's own crosshair (see `cross`)
                    cursorShape: win.snip.tool === "select" ? (win.rectSel ? Qt.SizeAllCursor : Qt.ArrowCursor) : win.snip.tool === "text" ? Qt.IBeamCursor : Qt.BlankCursor
                    preventStealing: true
                    property string drag: ""      // what this press drags: "ink", "stroke", "sel"
                    property rect from: Qt.rect(0, 0, 0, 0)
                    property point at: Qt.point(0, 0)   // on the screen: the snip itself moves under the mouse
                    onPressed: m => {
                        const s = win.snip, x = m.x + page.x, y = m.y + page.y;
                        at = Qt.point(x, y);
                        drag = "";
                        if (s.editing) {
                            // a click outside the text box: done typing (with the text tool on another text: edit that)
                            win.commitText();
                            const t = s.tool === "text" ? s.strokeAt(x, y, true) : -1;
                            if (t >= 0)
                                s.textEdit(t);
                        } else if (s.tool === "text") {
                            const t = s.strokeAt(x, y, true);
                            if (t >= 0)
                                s.textEdit(t);
                            else
                                s.textStart(x, y);
                        } else if (s.tool === "select") {
                            const i = s.strokeAt(x, y, false);
                            if (i >= 0) {
                                s.moveStart(i);
                                drag = "stroke";
                            } else if (win.rectSel) {
                                from = s.sel;
                                s.adjusting = true;
                                drag = "sel";
                            }
                        } else {
                            s.inkPress(x, y);
                            drag = "ink";
                        }
                    }
                    onPositionChanged: m => {
                        if (!pressed)
                            return;
                        const s = win.snip, x = m.x + page.x, y = m.y + page.y;
                        if (drag === "ink") {
                            s.inkMove(x, y, m.modifiers & Qt.ShiftModifier);
                        } else if (drag === "stroke") {
                            s.moveBy(x - at.x, y - at.y);
                            at = Qt.point(x, y);
                        } else if (drag === "sel") {
                            win.dragSel(from, x - at.x, y - at.y, 0, 0);
                        }
                    }
                    onReleased: {
                        const s = win.snip;
                        if (drag === "ink")
                            s.inkRelease();
                        else if (drag === "stroke")
                            s.moveEnd();
                        else if (drag === "sel")
                            s.adjusting = false;
                        drag = "";
                    }
                    // pointer tool: double-click a text to edit it
                    onDoubleClicked: m => {
                        const s = win.snip;
                        if (s.tool !== "select")
                            return;
                        const t = s.strokeAt(m.x + page.x, m.y + page.y, true);
                        if (t >= 0)
                            s.textEdit(t);
                    }
                }
                // the box you type in. It becomes a normal drawing (Stroke) when done: Esc, a click outside,
                // or copying / saving. Enter starts a new line.
                TextEdit {
                    SoftType {}
                    id: editor
                    readonly property var e: win.snip.editing
                    visible: win.isSel && !!e
                    x: (e?.x ?? 0) - page.x
                    y: (e?.y ?? 0) - page.y
                    color: e?.colour ?? "white"
                    font.family: win.snip.textFont
                    font.pixelSize: e?.width ?? 16
                    font.weight: 600
                    renderType: Text.QtRendering
                    selectByMouse: true
                    selectionColor: Qt.rgba(0.2, 0.5, 1, 0.5)
                    cursorVisible: visible
                    Rectangle {
                        x: -5
                        y: -3
                        width: Math.max(24, editor.contentWidth) + 10
                        height: Math.max(editor.font.pixelSize, editor.contentHeight) + 6
                        z: -1
                        radius: 3
                        color: Qt.rgba(0, 0, 0, 0.18)
                        border.width: 1
                        border.color: Qt.rgba(1, 1, 1, 0.85)
                    }
                }
            }
            // frame around the snip (not part of the copy), with its resize handles: edges and corners
            Item {
                id: frame
                visible: win.rectSel
                x: page.x
                y: page.y
                width: page.width
                height: page.height
                Rectangle {
                    x: -1
                    y: -1
                    width: parent.width + 2
                    height: parent.height + 2
                    color: "transparent"
                    border.width: 1
                    border.color: Qt.rgba(1, 1, 1, 0.85)
                }
                // an edge (a band just outside the snip, so it never eats drawing clicks) or a corner
                component Grip: MouseArea {
                    id: grip
                    required property int hx
                    required property int hy
                    readonly property bool corner: hx !== 0 && hy !== 0
                    property rect from: Qt.rect(0, 0, 0, 0)
                    property point at: Qt.point(0, 0)
                    x: corner ? (hx < 0 ? -9 : frame.width - 7) : hx === 0 ? 7 : hx < 0 ? -9 : frame.width
                    y: corner ? (hy < 0 ? -9 : frame.height - 7) : hy === 0 ? 7 : hy < 0 ? -9 : frame.height
                    width: corner ? 16 : hx === 0 ? Math.max(0, frame.width - 14) : 9
                    height: corner ? 16 : hy === 0 ? Math.max(0, frame.height - 14) : 9
                    z: corner ? 2 : 1
                    preventStealing: true
                    cursorShape: corner ? (hx === hy ? Qt.SizeFDiagCursor : Qt.SizeBDiagCursor) : hx === 0 ? Qt.SizeVerCursor : Qt.SizeHorCursor
                    onPressed: m => {
                        win.commitText();
                        from = win.snip.sel;
                        at = mapToItem(stage, m.x, m.y);   // on the screen: the handle itself moves with the snip
                        win.snip.adjusting = true;
                    }
                    onPositionChanged: m => {
                        if (!pressed)
                            return;
                        const p = mapToItem(stage, m.x, m.y);
                        win.dragSel(from, p.x - at.x, p.y - at.y, hx, hy);
                    }
                    onReleased: win.snip.adjusting = false
                    onCanceled: win.snip.adjusting = false
                    // the handle you see: a small white square on the frame
                    Rectangle {
                        x: grip.hx === 0 ? Math.round((grip.width - width) / 2) : grip.hx < 0 ? 5 : grip.corner ? 3 : -4
                        y: grip.hy === 0 ? Math.round((grip.height - height) / 2) : grip.hy < 0 ? 5 : grip.corner ? 3 : -4
                        width: 8
                        height: 8
                        radius: 2
                        color: "white"
                        border.width: 1
                        border.color: Qt.rgba(0, 0, 0, 0.6)
                    }
                }
                Grip { hx: 0; hy: -1 }
                Grip { hx: 0; hy: 1 }
                Grip { hx: -1; hy: 0 }
                Grip { hx: 1; hy: 0 }
                Grip { hx: -1; hy: -1 }
                Grip { hx: 1; hy: -1 }
                Grip { hx: -1; hy: 1 }
                Grip { hx: 1; hy: 1 }
                // size while resizing, in real pixels
                Rectangle {
                    visible: win.snip.adjusting
                    anchors.centerIn: parent
                    width: adjText.implicitWidth + 16
                    height: 22
                    radius: 11
                    color: Qt.rgba(0, 0, 0, 0.7)
                    Txt {
                        id: adjText
                        anchors.centerIn: parent
                        text: Math.round(page.width * win.ratio) + " × " + Math.round(page.height * win.ratio)
                        font.pixelSize: 11
                        color: "white"
                    }
                }
            }
            Shape {
                anchors.fill: parent
                visible: win.isSel && win.snip.freePath.length > 0
                preferredRendererType: Shape.CurveRenderer
                ShapePath {
                    strokeColor: Qt.rgba(1, 1, 1, 0.85)
                    strokeWidth: 1.5
                    fillColor: "transparent"
                    joinStyle: ShapePath.RoundJoin
                    PathPolyline { path: win.freePoints }
                }
            }

            // the pointer while picking and drawing: a white crosshair with a dark edge, visible on any
            // background (the cursor theme's crosshair is plain black and vanishes on the dimmed screen)
            Item {
                id: cross
                readonly property bool onPicker: picker.enabled && picker.containsMouse
                readonly property bool onInk: win.isSel && inkArea.containsMouse && win.snip.tool !== "select" && win.snip.tool !== "text"
                readonly property int arm: 14
                readonly property int gap: 4
                readonly property color edge: Qt.rgba(0, 0, 0, 0.8)
                visible: onPicker || onInk
                x: Math.round(onInk ? page.x + inkArea.mouseX : picker.mouseX)
                y: Math.round(onInk ? page.y + inkArea.mouseY : picker.mouseY)
                z: 10
                // dark edges first, white lines on top: left, right, up, down
                Rectangle { color: cross.edge; x: -cross.gap - cross.arm - 1; y: -2; width: cross.arm + 2; height: 4 }
                Rectangle { color: cross.edge; x: cross.gap - 1; y: -2; width: cross.arm + 2; height: 4 }
                Rectangle { color: cross.edge; x: -2; y: -cross.gap - cross.arm - 1; width: 4; height: cross.arm + 2 }
                Rectangle { color: cross.edge; x: -2; y: cross.gap - 1; width: 4; height: cross.arm + 2 }
                Rectangle { color: "white"; x: -cross.gap - cross.arm; y: -1; width: cross.arm; height: 2 }
                Rectangle { color: "white"; x: cross.gap; y: -1; width: cross.arm; height: 2 }
                Rectangle { color: "white"; x: -1; y: -cross.gap - cross.arm; width: 2; height: cross.arm }
                Rectangle { color: "white"; x: -1; y: cross.gap; width: 2; height: cross.arm }
            }

            // ── area toolbar (top centre of the screen with the pointer) ──
            Pill {
                id: modeBar
                visible: win.snip.phase === "select" && win.snip.pointerScreen === win.name
                x: Math.round((win.width - width) / 2)
                y: 60   // under the Island bar
                Repeater {
                    model: [
                        { m: "rect", icon: "screenshot_region", tip: "Rectangle" },
                        { m: "window", icon: "select_window", tip: "Window" },
                        { m: "screen", icon: "desktop_windows", tip: "Full screen" },
                        { m: "free", icon: "lasso_select", tip: "Free-form" }
                    ]
                    SnipButton {
                        required property var modelData
                        icon: modelData.icon
                        tip: modelData.tip
                        bar: modeBar
                        active: win.snip.mode === modelData.m
                        onClicked: win.snip.mode = modelData.m
                    }
                }
                Sep {}
                SnipButton {
                    icon: "close"
                    tip: "Cancel (Esc)"
                    bar: modeBar
                    onClicked: win.snip.close()
                }
            }

            // ── drawing toolbar (under the snip, or above it, or inside it when there's no room) ──
            Pill {
                id: inkBar
                visible: win.isSel
                // out of the way while the snip is being resized or moved
                opacity: win.snip.adjusting ? 0 : 1
                Behavior on opacity { Anim { ms: 90; spring: false } }
                readonly property real below: page.y + page.height + 14
                readonly property real above: page.y - 14 - height
                x: Math.round(Math.max(10, Math.min(win.width - width - 10, page.x + (page.width - width) / 2)))
                y: below + height + 40 <= win.height ? below : above >= 10 ? above : page.y + page.height - height - 14
                note: win.snip.saved ? "Saved as " + win.snip.outPath.replace(Quickshell.env("HOME"), "~") : ""

                Repeater {
                    model: [
                        { t: "select", icon: "arrow_selector_tool", tip: "Move (V) · drag the snip, a drawing or a text" },
                        { t: "pen", icon: "edit", tip: "Pen (P)" },
                        { t: "highlighter", icon: "highlight", tip: "Highlighter (H)" },
                        { t: "text", icon: "title", tip: "Text (T) · click to type, click a text to edit" },
                        { t: "line", icon: "horizontal_rule", tip: "Line (L) · Shift: straight" },
                        { t: "arrow", icon: "north_east", tip: "Arrow (A) · Shift: straight" },
                        { t: "rect", icon: "rectangle", tip: "Rectangle (R) · Shift: square" },
                        { t: "ellipse", icon: "circle", tip: "Ellipse (O) · Shift: circle" },
                        { t: "eraser", icon: "ink_eraser", tip: "Eraser (E)" }
                    ]
                    SnipButton {
                        required property var modelData
                        icon: modelData.icon
                        tip: modelData.tip
                        bar: inkBar
                        active: win.snip.tool === modelData.t
                        onClicked: win.snip.tool = modelData.t
                    }
                }
                Sep {}
                Repeater {
                    model: win.snip.palette
                    Item {
                        id: dot
                        required property string modelData
                        readonly property bool chosen: win.snip.colour === modelData
                        width: 24
                        height: 34
                        opacity: win.snip.kind ? 1 : 0.35
                        Rectangle {
                            anchors.centerIn: parent
                            width: dot.chosen ? 20 : 16
                            height: width
                            radius: width / 2
                            color: dot.modelData
                            border.width: dot.chosen ? 2 : 1
                            border.color: dot.chosen ? Theme.text : Qt.alpha(Theme.text, 0.3)
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: win.snip.setColour(dot.modelData)
                        }
                    }
                }
                Sep {}
                Repeater {
                    model: [4, 7, 11]
                    Item {
                        id: sz
                        required property int modelData
                        required property int index
                        readonly property bool chosen: win.snip.size === index
                        width: 28
                        height: 34
                        opacity: win.snip.kind ? 1 : 0.35
                        Rectangle {
                            anchors.centerIn: parent
                            width: 26
                            height: 26
                            radius: 13
                            color: sz.chosen ? Theme.containerHigh : "transparent"
                        }
                        Rectangle {
                            anchors.centerIn: parent
                            width: sz.modelData
                            height: width
                            radius: width / 2
                            color: Theme.text
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: win.snip.setSize(sz.index)
                        }
                    }
                }
                Sep {}
                SnipButton {
                    icon: "undo"
                    tip: "Undo (Ctrl+Z)"
                    bar: inkBar
                    enabled: win.snip.undoStack.length > 0
                    onClicked: win.snip.undo()
                }
                SnipButton {
                    icon: "redo"
                    tip: "Redo (Ctrl+Y)"
                    bar: inkBar
                    enabled: win.snip.redoStack.length > 0
                    onClicked: win.snip.redo()
                }
                Sep {}
                SnipButton {
                    icon: "add"
                    tip: "New snip (Ctrl+N)"
                    bar: inkBar
                    onClicked: win.snip.newSnip()
                }
                SnipButton {
                    icon: "save"
                    tip: "Save (Ctrl+S)"
                    bar: inkBar
                    onClicked: win.snip.exportImage("save")
                }
                SnipButton {
                    icon: "content_copy"
                    tip: "Copy and close (Enter)"
                    bar: inkBar
                    onClicked: win.snip.exportImage("close")
                }
                Sep {}
                SnipButton {
                    icon: "close"
                    tip: "Cancel (Esc)"
                    bar: inkBar
                    onClicked: win.snip.close()
                }
            }
        }
    }
}
