pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import qs

// The wallpaper at rest. scripts/wallpaper/wallpaper (a small C program, under 1 MB) shows a ready-made picture on every
// screen, so the shell keeps no full-screen windows for it; modules/Wallpaper.qml only opens one for the fade
// while the wallpaper changes, or for good when the program can't do it (`broken`).
// It also reports clicks on the bare desktop while a panel is open, which close the panel, and clicks beside
// something that is open (components/ClickAway.qml).
Singleton {
    id: root

    readonly property string src: Config.ready ? Config.s.wallpaper : ""
    property var shown: ({})          // { screen name: the wallpaper this screen shows now }
    property bool broken: false       // the program or the picture conversion failed: the shell draws it itself
    property bool stopped: false      // the program can't run at all
    function ready(screen: string): bool {
        return src !== "" && shown[screen] === src;
    }

    // screen name → "2560x1440", in real pixels
    readonly property var sizes: {
        const out = {};
        for (const s of Quickshell.screens)
            out[s.name] = Math.round(s.width * s.devicePixelRatio) + "x" + Math.round(s.height * s.devicePixelRatio);
        return out;
    }
    property var _sent: ({})          // { screen: { key: what was asked for, src, file } }
    property int _fails: 0
    onSrcChanged: settle.restart()
    onSizesChanged: settle.restart()

    Timer {
        id: settle      // screens come and go in several steps
        interval: 30
        onTriggered: root._make()
    }
    function _make(): void {
        if (src === "" || !prog.running)
            return;
        if (raw.running) {
            raw.again = true;
            return;
        }
        raw.src = src;
        raw.sizes = sizes;
        raw.again = false;
        raw.command = [Quickshell.shellPath("scripts/wallpaper/raw.sh"), src, Quickshell.cachePath("wallpaper"), ...new Set(Object.values(sizes))];
        raw.running = true;
    }
    Process {
        id: raw
        property string src: ""
        property var sizes: ({})
        property bool again: false
        stdout: StdioCollector { id: rawOut }
        stderr: StdioCollector { id: rawErr }
        onExited: code => {
            if (again || src !== root.src) {     // changed meanwhile: only the newest one counts
                root._make();
                return;
            }
            const files = {};
            for (const l of rawOut.text.split("\n")) {
                const [size, file] = l.split("\t");
                if (file)
                    files[size] = file;
            }
            if (code !== 0) {
                console.warn("Desktop: the wallpaper couldn't be prepared:", rawErr.text.trim());
                root.broken = true;
                return;
            }
            root.broken = false;
            const made = {};
            for (const name in sizes)
                made[name] = { src: src, size: sizes[name], file: files[sizes[name]] };
            root._made = made;
            for (const name in made)
                root._present(name);
        }
    }
    // A screen that already shows a wallpaper gets the new one only after the shell's window has faded it in on
    // top (modules/Wallpaper.qml): swapped earlier, it would show through the fade at once.
    property var _made: ({})          // { screen: { src, size, file } }, ready to be shown
    property var _faded: ({})
    function setFaded(screen: string, on: bool): void {
        _faded[screen] = on;
        _present(screen);
    }
    function _present(name: string): void {
        const m = _made[name];
        if (m && m.src === src && (_faded[name] || !shown[name] || shown[name] === src))
            _show(name, m.size, m.file);
    }
    function _forget(name: string): void {
        delete _sent[name];
        delete _made[name];
        delete _faded[name];
    }
    function _show(name: string, size: string, file: string): void {
        const key = size + " " + file;
        if (!file || _sent[name]?.key === key && shown[name] === src)
            return;
        _sent[name] = { key: key, src: src, file: file };
        prog.write(["show", name, ...size.split("x"), file].join("\t") + "\n");
    }

    // ── clicks beside something ──
    signal caught(id: string)
    property var _watched: ({})       // { id: the line that asks for it }
    function watch(id: string, screen: string, layer: int, free: var): void {
        const areas = free.map(r => [r.x, r.y, r.width, r.height].map(Math.round).join(",")).join(";");
        const line = ["catch", id, screen, layer, areas].join("\t") + "\n";
        if (_watched[id] === line)
            return;
        _watched[id] = line;
        if (prog.running)
            prog.write(line);
    }
    function unwatch(id: string): void {
        delete _watched[id];
        if (prog.running)
            prog.write("catch\t" + id + "\n");
    }

    // a panel is open: clicks on the desktop close it
    readonly property bool clicks: Panels.open !== ""
    onClicksChanged: if (prog.running) prog.write("clicks\t" + (clicks ? 1 : 0) + "\n")

    Process {
        id: prog
        running: true
        stdinEnabled: true
        command: [Quickshell.shellPath("scripts/wallpaper/wallpaper")]
        onStarted: {
            root._make();
            if (root.clicks)
                write("clicks\t1\n");
            for (const id in root._watched)
                write(root._watched[id]);
        }
        stdout: SplitParser {
            onRead: line => {
                const [what, name, file] = line.split("\t");
                if (what === "click") {
                    Panels.close();
                } else if (what === "caught") {
                    root.caught(name);
                } else if (what === "shown" && root._sent[name]?.file === file) {
                    root._fails = 0;
                    root.shown = Object.assign({}, root.shown, { [name]: root._sent[name].src });
                } else if (what === "failed" && root._sent[name]?.file === file) {   // (an older file may be gone: a newer one is on its way)
                    console.warn("Desktop: the wallpaper program couldn't show the picture on", name);
                    root.broken = true;
                }
            }
        }
        stderr: SplitParser { onRead: line => console.warn("Desktop:", line) }
        // it only ends on its own when something is wrong (also: it couldn't start at all)
        onRunningChanged: {
            if (running)
                return;
            root.shown = {};
            root._sent = {};
            root._fails++;
            if (root._fails > 3) {
                console.warn("Desktop: the wallpaper program keeps stopping; the shell draws the wallpaper itself");
                root.broken = true;
                root.stopped = true;
            } else {
                restart.restart();
            }
        }
    }
    Timer {
        id: restart
        interval: 1000
        onTriggered: prog.running = true
    }
    Connections {
        target: Quickshell
        // a screen that went away shows nothing when it comes back, until the program says so
        function onScreensChanged(): void {
            const names = Quickshell.screens.map(s => s.name);
            const keep = {};
            for (const n in root.shown)
                if (names.includes(n))
                    keep[n] = root.shown[n];
                else
                    root._forget(n);
            root.shown = keep;
        }
    }
}
