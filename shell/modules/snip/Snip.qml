pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import qs
import qs.services
import "ink.js" as Ink

// Snipping tool (Super+S), like the Windows 11 Snipping Tool: the screens freeze and dim, the toolbar at the
// top picks Rectangle / Window / Full screen / Free-form. The area you pick stays on screen so you can
// change it: drag its edges or corners to resize it, drag it with the pointer
// tool to move it, draw on it (pen, highlighter, line, arrow, rectangle, ellipse, eraser, undo/redo) and
// type on it (text tool: click to type, click a text again to edit it, drag it with the pointer tool).
// Ctrl+C or Enter copies the result to the clipboard and closes; Ctrl+S saves a file in ~/Pictures/Screenshots.
// Esc cancels: nothing is copied and nothing is kept (a file saved with Ctrl+S before stays).
// Its windows exist only while snipping: nothing runs in the background.
Scope {
    id: root

    property bool active: false        // the overlay windows exist
    property bool busy: false          // taking the screen stills
    property string phase: "select"    // "select": pick an area, "markup": draw on the snip
    property string mode: "rect"       // rect, window, screen, free (kept for the next snip, like Windows)
    property int stamp: 0
    property string keyScreen: ""      // the overlay that takes the keyboard (the focused screen)
    property string pointerScreen: ""  // the area toolbar shows on the screen with the pointer
    property string selScreen: ""
    property rect sel: Qt.rect(0, 0, 0, 0)   // the snip on selScreen, in its own (logical) pixels
    property var freePath: []                // free-form outline [x, y, x, y, ...] on selScreen; [] = a rectangle
    property var clients: []                 // hyprctl clients / monitors at the moment of the snip (Window mode)
    property var monitors: []

    // ── drawing ──
    property string tool: "select"         // select (pointer), pen, highlighter, text, line, arrow, rect, ellipse, eraser
    readonly property string kind: Ink.kind(tool)
    readonly property var palette: ["#ff3b30", "#ffd60a", "#34c759", "#0a84ff", "#ffffff", "#111111"]
    // a text's "width" is its font size
    readonly property var widths: ({ pen: [2, 4, 8], highlighter: [12, 20, 32], shape: [2, 4, 8], text: [16, 24, 36] })
    property var colours: ({ pen: "#ff3b30", highlighter: "#ffd60a", shape: "#ff3b30", text: "#ff3b30" })
    property var sizes: ({ pen: 1, highlighter: 1, shape: 1, text: 1 })
    readonly property string textFont: "Adwaita Sans"
    // the text being typed: { index (-1: a new one), x, y, text, colour, width }; the box itself is in SnipSurface
    property var editing: null
    signal editStarted()                   // put the text into the box and focus it
    signal flushText()                     // finish the text being typed now (before copying, undo, a tool change…)
    property bool adjusting: false         // the snip is being resized or moved with the mouse
    property int moving: -1                // the drawing being dragged with the pointer tool
    property bool movedYet: false          // … has moved (one undo step per drag)
    readonly property string colour: kind ? colours[kind] : ""
    readonly property int size: kind ? sizes[kind] : -1
    property var strokes: []
    property var live: null                // the stroke being drawn
    property var undoStack: []
    property var redoStack: []
    property bool erasing: false           // this eraser drag already removed something (one undo step)
    property bool dirty: false             // drawn on since the last copy
    property bool copied: false            // something went to the clipboard this time (for the pop-up)
    property bool saved: false             // "Saved" note under the toolbar after Ctrl+S
    property string outPath: ""            // where Ctrl+S saved it last
    property Item page: null               // the snip + drawings on selScreen: exactly what gets copied
    property int seq: 0                    // numbers the temporary pictures
    property int jobs: 0                   // pictures still being packed / copied in the background
    property bool toastWanted: false       // closed while a copy was still running: pop up when it's done

    readonly property string runDir: Quickshell.env("XDG_RUNTIME_DIR") || "/tmp"
    // test mode (Config.testMode) keeps its test snips apart, not in Screenshots
    readonly property string saveDir: Config.testMode ? Quickshell.statePath("test-snips") : Quickshell.env("HOME") + "/Pictures/Screenshots"

    // the last copied snip, kept for the pop-up (its picture, "Save")
    readonly property string lastPath: runDir + "/island-snip-last.png"

    function shotPath(name: string): string {
        return runDir + "/island-snip-" + name + ".ppm";
    }

    function toggle(): void {
        if (active)
            close();
        else
            start();
    }

    // still of every screen (PPM: no compression, fastest to write and read) + the windows for Window mode
    function start(): void {
        if (active || busy || Panels.locked)
            return;
        busy = true;
        keyScreen = Hyprland.focusedMonitor?.name ?? (Quickshell.screens[0]?.name ?? "");
        pointerScreen = keyScreen;
        const shots = Quickshell.screens.map(s => `grim -t ppm -o '${s.name}' '${shotPath(s.name)}' &`).join(" ");
        capture.command = ["sh", "-c", `${shots} hyprctl -j clients; echo '@@island-snip@@'; hyprctl -j monitors; wait`];
        capture.running = true;
    }
    function ready(): void {
        if (!busy)
            return;
        busy = false;
        stamp++;
        phase = "select";
        selScreen = "";
        sel = Qt.rect(0, 0, 0, 0);
        freePath = [];
        resetInk();
        copied = false;
        saved = false;
        outPath = "";
        Panels.close();
        active = true;
    }
    function fail(): void {
        if (!active)
            return;
        Notifs.push({ appName: "Snipping Tool", appIcon: "", summary: "Couldn't take the snip", body: "The screen picture (grim) didn't load.", image: "", n: null });
        copied = false;
        finish();
    }

    // Window mode: the window under (x, y) on that screen, as a rectangle on the screen ((0,0,0,0) = none).
    // Top first: special workspace, then fullscreen, floating/pinned, tiled; ties by most recently focused.
    function windowRect(screen: string, x: real, y: real): rect {
        const scr = Quickshell.screens.find(s => s.name === screen);
        const mon = monitors.find(m => m.name === screen);
        if (!scr || !mon)
            return Qt.rect(0, 0, 0, 0);
        const gx = x + scr.x, gy = y + scr.y;
        const ws = mon.activeWorkspace?.id, sp = mon.specialWorkspace?.id ?? 0;
        const onTop = c => sp !== 0 && c.workspace?.id === sp;
        const vis = clients.filter(c => c.mapped && !c.hidden && c.monitor === mon.id && (c.workspace?.id === ws || onTop(c) || c.pinned));
        const rank = c => (onTop(c) ? 0 : 3) + (c.fullscreen === 2 ? 0 : c.floating || c.pinned ? 1 : 2);
        vis.sort((a, b) => rank(a) - rank(b) || a.focusHistoryID - b.focusHistoryID);
        const c = vis.find(c => gx >= c.at[0] && gx < c.at[0] + c.size[0] && gy >= c.at[1] && gy < c.at[1] + c.size[1]);
        if (!c)
            return Qt.rect(0, 0, 0, 0);
        const x1 = Math.max(0, c.at[0] - scr.x), y1 = Math.max(0, c.at[1] - scr.y);
        const x2 = Math.min(scr.width, c.at[0] + c.size[0] - scr.x), y2 = Math.min(scr.height, c.at[1] + c.size[1] - scr.y);
        return Qt.rect(x1, y1, Math.max(0, x2 - x1), Math.max(0, y2 - y1));
    }

    // an area was picked: you can resize, move, draw and type on it; it is copied when you say so (Enter)
    function pick(screen: string, r: rect, path: var): void {
        const x = Math.round(r.x), y = Math.round(r.y);
        const w = Math.round(r.x + r.width) - x, h = Math.round(r.y + r.height) - y;
        if (w < 4 || h < 4)
            return;
        selScreen = screen;
        keyScreen = screen;   // typing goes to the screen with the snip
        sel = Qt.rect(x, y, w, h);
        freePath = path ?? [];
        resetInk();
        saved = false;
        phase = "markup";
    }
    // resize / move the snip (a rectangle one; a free-form outline stays as drawn). Drawings stay where they are.
    function setSel(x: real, y: real, w: real, h: real): void {
        const scr = Quickshell.screens.find(s => s.name === selScreen);
        if (phase !== "markup" || freePath.length || !scr)
            return;
        w = Math.round(Math.max(minSize, Math.min(w, scr.width)));
        h = Math.round(Math.max(minSize, Math.min(h, scr.height)));
        x = Math.round(Math.max(0, Math.min(x, scr.width - w)));
        y = Math.round(Math.max(0, Math.min(y, scr.height - h)));
        if (x === sel.x && y === sel.y && w === sel.width && h === sel.height)
            return;
        sel = Qt.rect(x, y, w, h);
        dirty = true;
    }
    readonly property int minSize: 8
    function pickFree(screen: string, pts: var): void {
        if (pts.length < 6)
            return;
        let x1 = Infinity, y1 = Infinity, x2 = -Infinity, y2 = -Infinity;
        for (let i = 0; i < pts.length; i += 2) {
            x1 = Math.min(x1, pts[i]);
            y1 = Math.min(y1, pts[i + 1]);
            x2 = Math.max(x2, pts[i]);
            y2 = Math.max(y2, pts[i + 1]);
        }
        x1 = Math.floor(x1);
        y1 = Math.floor(y1);
        pick(screen, Qt.rect(x1, y1, Math.ceil(x2) - x1, Math.ceil(y2) - y1), pts);
    }
    // back to picking an area on the same frozen screens (the snip that was there is dropped)
    function newSnip(): void {
        if (phase !== "markup")
            return;
        flushText();
        phase = "select";
        selScreen = "";
        page = null;
        resetInk();
    }

    // Copy or save what the snip looks like now. after: "copy", "close" (copy, then close), "save" (save a
    // file, no copy). The picture is written unpacked (instant) and packed into a PNG by a background
    // program: Qt's own PNG writer freezes the shell for ~0.4 s on a full-screen snip.
    function exportImage(after: string): void {
        flushText();
        const p = page;
        if (!p) {
            if (after === "close")
                finish();
            return;
        }
        // a free-form snip is see-through outside its outline, which the unpacked format can't hold
        const free = freePath.length > 0;
        const tmp = runDir + "/island-snip-out-" + (++seq) + (free ? ".png" : ".ppm");
        const r = p.ratio;
        const ok = p.grabToImage(res => {
            if (!res.saveToFile(tmp)) {
                Notifs.push({ appName: "Snipping Tool", appIcon: "", summary: "Couldn't copy the snip", body: tmp, image: "", n: null });
            } else if (after === "save") {
                let t = saveDir + "/" + Qt.formatDateTime(new Date(), "yyyyMMdd_HHmmss");
                if (root.outPath.startsWith(t))   // a second save in the same second
                    t += "_" + Qt.formatDateTime(new Date(), "zzz");
                t += ".png";
                root.outPath = t;
                root.job(["sh", "-c", 'mkdir -p "$3" || exit 1; if [ "$4" = 1 ]; then mv "$1" "$2"; else pnmtopng "$1" > "$2"; s=$?; rm -f "$1"; exit $s; fi', "sh", tmp, t, saveDir, free ? "1" : "0"], code => {
                    if (code !== 0) {
                        Notifs.push({ appName: "Snipping Tool", appIcon: "", summary: "Couldn't save the snip", body: t, image: "", n: null });
                    } else {
                        root.saved = true;
                        savedTimer.restart();
                    }
                });
            } else {
                // wl-copy keeps running in the background to hand the picture out: it mustn't hold our pipes
                root.job(["sh", "-c", 'if [ "$3" = 1 ]; then mv "$1" "$2"; else pnmtopng -compression 1 "$1" > "$2"; s=$?; rm -f "$1"; [ $s = 0 ] || exit $s; fi; wl-copy --type image/png < "$2" >/dev/null 2>&1', "sh", tmp, lastPath, free ? "1" : "0"], code => {
                    if (code !== 0)
                        Notifs.push({ appName: "Snipping Tool", appIcon: "", summary: "Couldn't copy the snip", body: "", image: "", n: null });
                    else if (root.toastWanted && root.jobs === 0)
                        root.toast();
                    if (root.jobs === 0)
                        root.toastWanted = false;
                });
                root.copied = true;
                root.dirty = false;
            }
            if (after === "close")
                root.finish();
        }, Qt.size(Math.max(1, Math.round(p.width * r)), Math.max(1, Math.round(p.height * r))));
        if (!ok) {
            console.warn("snip: couldn't grab the snip");
            if (after === "close")
                finish();
        }
    }
    // run a background command; done(exit code) when it ends
    function job(cmd: var, done: var): void {
        jobs++;
        const p = jobComp.createObject(root, { command: cmd });
        p.exited.connect(code => {
            root.jobs--;
            done(code);
            p.destroy();
        });
        p.running = true;
    }
    Component {
        id: jobComp
        Process {}
    }

    // Esc, the X button: cancel. Nothing is copied.
    function close(): void {
        if (active)
            finish();
    }
    function finish(): void {
        const shown = copied;
        active = false;
        busy = false;
        page = null;
        phase = "select";
        selScreen = "";
        freePath = [];
        resetInk();
        copied = false;
        saved = false;
        Quickshell.execDetached(["rm", "-f"].concat(Quickshell.screens.map(s => shotPath(s.name))));
        gcTimer.restart();
        if (shown && jobs === 0)
            toast();
        else if (shown)
            toastWanted = true;   // the copy is still being packed: pop up when its picture exists
    }
    // like the Windows pop-up: click it to open the picture, "Save" keeps it in Pictures/Screenshots
    function toast(): void {
        if (!Config.s.snipNotify)
            return;
        const target = saveDir + "/" + Qt.formatDateTime(new Date(), "yyyyMMdd_HHmmss") + ".png";
        Notifs.push({
            appName: "Snipping Tool", appIcon: "", summary: "Snip copied to clipboard",
            body: "Paste it with Ctrl+V", image: "file://" + lastPath + "?" + seq,
            actions: [{ id: "save", text: "Save" }], n: null,
            run: id => {
                if (id === "save")
                    Quickshell.execDetached(["sh", "-c", 'mkdir -p "$3" && cp "$1" "$2"', "sh", lastPath, target, saveDir]);
                else
                    Quickshell.execDetached(["xdg-open", lastPath]);
            }
        });
    }

    // ── drawing ──
    function resetInk(): void {
        editing = null;
        adjusting = false;
        moving = -1;
        strokes = [];
        live = null;
        undoStack = [];
        redoStack = [];
        erasing = false;
        dirty = false;
    }
    function setColour(c: string): void {
        if (!kind)
            return;
        const o = Object.assign({}, colours);
        o[kind] = c;
        colours = o;
        if (kind === "text" && editing)
            editing = Object.assign({}, editing, { colour: c });
    }
    function setSize(i: int): void {
        if (!kind)
            return;
        const o = Object.assign({}, sizes);
        o[kind] = i;
        sizes = o;
        if (kind === "text" && editing)
            editing = Object.assign({}, editing, { width: widths.text[i] });
    }
    function commit(next: var): void {
        undoStack = undoStack.concat([strokes]);
        redoStack = [];
        strokes = next;
        dirty = true;
    }
    function undo(): void {
        flushText();
        if (!undoStack.length)
            return;
        redoStack = redoStack.concat([strokes]);
        strokes = undoStack[undoStack.length - 1];
        undoStack = undoStack.slice(0, -1);
        dirty = true;
    }
    function redo(): void {
        flushText();
        if (!redoStack.length)
            return;
        undoStack = undoStack.concat([strokes]);
        strokes = redoStack[redoStack.length - 1];
        redoStack = redoStack.slice(0, -1);
        dirty = true;
    }
    // Shift: square / circle, or lines at 45° steps
    function constrain(t: string, ax: real, ay: real, bx: real, by: real): var {
        const dx = bx - ax, dy = by - ay;
        if (t === "rect" || t === "ellipse") {
            const m = Math.max(Math.abs(dx), Math.abs(dy));
            return [ax + (dx < 0 ? -m : m), ay + (dy < 0 ? -m : m)];
        }
        const a = Math.round(Math.atan2(dy, dx) / (Math.PI / 4)) * (Math.PI / 4), len = Math.hypot(dx, dy);
        return [ax + Math.cos(a) * len, ay + Math.sin(a) * len];
    }
    function inkPress(x: real, y: real): void {
        if (tool === "eraser") {
            erasing = false;
            eraseAt(x, y);
            return;
        }
        live = { tool: tool, colour: colour, width: widths[kind][size], pts: [x, y] };
    }
    function inkMove(x: real, y: real, shift: bool): void {
        if (tool === "eraser") {
            eraseAt(x, y);
            return;
        }
        if (!live)
            return;
        const p = live.pts;
        if (Ink.kind(live.tool) === "shape") {
            const b = shift ? constrain(live.tool, p[0], p[1], x, y) : [x, y];
            live = { tool: live.tool, colour: live.colour, width: live.width, pts: [p[0], p[1], b[0], b[1]] };
        } else if (Math.hypot(x - p[p.length - 2], y - p[p.length - 1]) >= 1.5) {
            live = { tool: live.tool, colour: live.colour, width: live.width, pts: p.concat([x, y]) };
        }
    }
    function inkRelease(): void {
        const s = live;
        live = null;
        if (!s)
            return;
        // a shape needs a drag; a click with the pen or highlighter leaves a dot
        if (Ink.kind(s.tool) === "shape" && (s.pts.length < 4 || Math.hypot(s.pts[2] - s.pts[0], s.pts[3] - s.pts[1]) < 3))
            return;
        commit(strokes.concat([s]));
    }
    // the eraser removes whole strokes it touches (like Windows); one drag = one undo step
    function eraseAt(x: real, y: real): void {
        const keep = strokes.filter(s => !Ink.hits(s, x, y, 6));
        if (keep.length === strokes.length)
            return;
        if (!erasing) {
            commit(keep);
            erasing = true;
        } else {
            strokes = keep;
            dirty = true;
        }
    }

    // ── pointer tool: drag a drawing or a text ──
    // the topmost drawing at (x, y), or -1; textOnly: only texts
    function strokeAt(x: real, y: real, textOnly: bool): int {
        for (let i = strokes.length - 1; i >= 0; i--) {
            if ((!textOnly || strokes[i].tool === "text") && Ink.hits(strokes[i], x, y, 6))
                return i;
        }
        return -1;
    }
    function moveStart(i: int): void {
        moving = i;
        movedYet = false;
    }
    function moveBy(dx: real, dy: real): void {
        if (moving < 0 || moving >= strokes.length || (dx === 0 && dy === 0))
            return;
        const next = strokes.slice();
        next[moving] = Ink.moved(strokes[moving], dx, dy);
        if (!movedYet) {
            commit(next);
            movedYet = true;
        } else {
            strokes = next;
            dirty = true;
        }
    }
    function moveEnd(): void {
        moving = -1;
    }

    // ── text ──
    function textStart(x: real, y: real): void {
        flushText();
        editing = { index: -1, x: x, y: y, text: "", colour: colours.text, width: widths.text[sizes.text] };
        editStarted();
    }
    function textEdit(i: int): void {
        flushText();
        const s = strokes[i];
        if (!s || s.tool !== "text")
            return;
        editing = { index: i, x: s.pts[0], y: s.pts[1], text: s.text, colour: s.colour, width: s.width };
        editStarted();
    }
    // the box is done: w, h = the size of the typed text. An emptied text is removed.
    function textCommit(text: string, w: real, h: real): void {
        const e = editing;
        editing = null;
        if (!e)
            return;
        const s = { tool: "text", colour: e.colour, width: e.width, pts: [e.x, e.y], text: text, w: w, h: h };
        if (e.index < 0) {
            if (text)
                commit(strokes.concat([s]));
            return;
        }
        const old = strokes[e.index];
        if (old && old.text === text && old.colour === e.colour && old.width === e.width)
            return;
        const next = strokes.slice();
        if (text)
            next[e.index] = s;
        else
            next.splice(e.index, 1);
        commit(next);
    }
    onToolChanged: flushText()

    function key(e: var): void {
        const ctrl = e.modifiers & Qt.ControlModifier, shift = e.modifiers & Qt.ShiftModifier;
        e.accepted = true;
        if (e.key === Qt.Key_Escape) {
            if (editing)
                flushText();   // Esc while typing: done typing
            else
                close();
        } else if (phase !== "markup")
            e.accepted = false;
        else if ((ctrl && e.key === Qt.Key_C) || e.key === Qt.Key_Return || e.key === Qt.Key_Enter)
            exportImage("close");
        else if (ctrl && e.key === Qt.Key_S)
            exportImage("save");
        else if (ctrl && (e.key === Qt.Key_Y || (shift && e.key === Qt.Key_Z)))
            redo();
        else if (ctrl && e.key === Qt.Key_Z)
            undo();
        else if (ctrl && e.key === Qt.Key_N)
            newSnip();
        else if (!ctrl && !shift && toolKeys[e.key] !== undefined)
            tool = toolKeys[e.key];
        else if (!ctrl && tool === "select" && arrows[e.key] !== undefined) {
            // arrows nudge the snip by a pixel (Shift: 10)
            const d = arrows[e.key], n = shift ? 10 : 1;
            setSel(sel.x + d[0] * n, sel.y + d[1] * n, sel.width, sel.height);
        } else
            e.accepted = false;
    }
    readonly property var arrows: ({ [Qt.Key_Left]: [-1, 0], [Qt.Key_Right]: [1, 0], [Qt.Key_Up]: [0, -1], [Qt.Key_Down]: [0, 1] })
    readonly property var toolKeys: ({ [Qt.Key_V]: "select", [Qt.Key_T]: "text", [Qt.Key_P]: "pen", [Qt.Key_H]: "highlighter", [Qt.Key_L]: "line", [Qt.Key_A]: "arrow", [Qt.Key_R]: "rect", [Qt.Key_O]: "ellipse", [Qt.Key_E]: "eraser" })

    Connections {
        target: Panels
        function onSnipRequested() { root.toggle(); }
    }
    Process {
        id: capture
        stdout: StdioCollector {
            onStreamFinished: {
                const parts = text.split("@@island-snip@@");
                try {
                    root.clients = JSON.parse(parts[0]);
                    root.monitors = JSON.parse(parts[1]);
                } catch (err) {
                    root.clients = [];
                    root.monitors = [];
                }
                root.ready();
            }
        }
        onExited: root.ready()
    }
    Timer {
        id: savedTimer
        interval: 1800
        onTriggered: root.saved = false
    }
    // after closing: free the screen pictures' memory
    Timer {
        id: gcTimer
        interval: 1500
        onTriggered: gc()
    }

    Variants {
        model: root.active ? Quickshell.screens : []
        SnipSurface {
            snip: root
        }
    }

    // `nakazora ipc snip …`
    IpcHandler {
        target: "snip"
        function toggle(): void { root.toggle(); }
        function close(): void { root.close(); }
        function state(): string {
            return JSON.stringify({ active: root.active, busy: root.busy, phase: root.phase, mode: root.mode, keyScreen: root.keyScreen, selScreen: root.selScreen,
                sel: [root.sel.x, root.sel.y, root.sel.width, root.sel.height], free: root.freePath.length / 2, tool: root.tool, strokes: root.strokes.length,
                texts: root.strokes.filter(s => s.tool === "text").map(s => [s.text, s.pts[0], s.pts[1], s.w, s.h]), editing: !!root.editing, jobs: root.jobs,
                undo: root.undoStack.length, redo: root.redoStack.length, dirty: root.dirty, copied: root.copied, outPath: root.outPath, clients: root.clients.length });
        }
        function setMode(m: string): void { if (["rect", "window", "screen", "free"].includes(m)) root.mode = m; }
        function select(screen: string, x: int, y: int, w: int, h: int): void { if (root.active) root.pick(screen, Qt.rect(x, y, w, h), []); }
        function selectWindow(screen: string, x: int, y: int): void { if (root.active) root.pick(screen, root.windowRect(screen, x, y), []); }
        // "x,y x,y ..." on the screen
        function selectFree(screen: string, points: string): void {
            if (root.active) root.pickFree(screen, [].concat(...points.trim().split(/\s+/).map(p => p.split(",").map(Number))));
        }
        function setTool(t: string): void { root.tool = t; }
        function setColour(c: string): void { root.setColour(c); }
        // "x,y x,y ..." on the snip, drawn with the current tool
        function draw(points: string): void {
            const p = points.trim().split(/\s+/).map(q => q.split(",").map(Number));
            if (root.phase !== "markup" || !p.length) return;
            const ox = root.sel.x, oy = root.sel.y;
            root.inkPress(p[0][0] + ox, p[0][1] + oy);
            for (const q of p.slice(1)) root.inkMove(q[0] + ox, q[1] + oy, false);
            root.inkRelease();
        }
        function resize(x: int, y: int, w: int, h: int): void { root.setSel(x, y, w, h); }
        // type a text at (x, y) on the snip; the box stays open until done()
        function text(x: int, y: int): void { if (root.phase === "markup") root.textStart(x + root.sel.x, y + root.sel.y); }
        function done(): void { root.flushText(); }
        function undo(): void { root.undo(); }
        function redo(): void { root.redo(); }
        function copy(): void { root.exportImage("close"); }
        function save(): void { root.exportImage("save"); }
        function newSnip(): void { root.newSnip(); }
    }
}
