pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import qs

// Clipboard history for the Super+V card (modules/clip/Clip.qml), like Windows' Win+V.
// The history itself is cliphist's (the two `wl-paste --watch cliphist store` commands started with
// Hyprland keep filling it); this only reads it while the card is open, so nothing runs in the background.
// Pinned entries are the shell's own: kept in clip-pins.json + clip-pins/ in the state folder, so
// "Clear all" and cliphist's 750-entry limit never remove them.
Singleton {
    id: root

    property bool open: false
    property point at: Qt.point(0, 0)   // where the pointer was when it opened (all screens' coordinates)
    property var items: []              // history, newest first: { id, kind: "text" | "image", text, w, h, mime }
    property var pins: []               // { key, kind, text, w, h, mime }
    property bool loading: false
    signal listed()                     // items were (re)read
    signal decoded(string id)           // a history picture is ready in `dir`

    // test mode has a history of its own
    readonly property string ch: Config.testMode ? "cliphist -db-path '" + Quickshell.statePath("cliphist-test-db") + "'" : "cliphist"
    readonly property string runDir: Quickshell.env("XDG_RUNTIME_DIR") || "/tmp"
    // history pictures unpacked for the card; removed when it closes
    readonly property string dir: runDir + "/island-clip"
    readonly property string pinDir: Quickshell.statePath("clip-pins")
    property var have: ({})             // ids already unpacked
    property var queue: []
    // windows that paste with Ctrl+Shift+V
    readonly property string terminals: "kitty|foot|footclient|Alacritty|org.wezfurlong.wezterm|com.mitchellh.ghostty|org.kde.konsole"
    readonly property var mimes: ({ png: "image/png", jpeg: "image/jpeg", jpg: "image/jpeg", webp: "image/webp", bmp: "image/bmp", gif: "image/gif" })

    function toggle(): void {
        if (open)
            close();
        else
            show();
    }
    function show(): void {
        if (open || Panels.locked)
            return;
        Panels.close();
        loading = true;
        lister.running = true;
    }
    function close(): void {
        if (!open)
            return;
        open = false;
        have = ({});
        queue = [];
        Quickshell.execDetached(["rm", "-rf", dir]);
    }

    // "123\tpreview" lines → entries. A picture's preview is "[[ binary data 146 KiB png 500x300 ]]".
    function parse(text: string): var {
        const out = [];
        for (const line of text.split("\n")) {
            const t = line.indexOf("\t");
            if (t < 1)
                continue;
            const id = line.substring(0, t), body = line.substring(t + 1);
            const m = body.match(/^\[\[ binary data .* (png|jpe?g|webp|bmp|gif) (\d+)x(\d+) \]\]$/);
            if (m)
                out.push({ id: id, kind: "image", text: "", w: parseInt(m[2]), h: parseInt(m[3]), mime: mimes[m[1]] });
            else if (!body.startsWith("[[ binary data "))   // other binary data can't be shown
                out.push({ id: id, kind: "text", text: body, w: 0, h: 0, mime: "" });
        }
        return out;
    }

    // a delegate with a picture came into view: unpack it (a few at a time, in one background process)
    function need(id: string): void {
        if (have[id] || queue.includes(id))
            return;
        queue.push(id);
        pump.restart();
    }
    function pumpNow(): void {
        if (decoder.running || !queue.length || !open)
            return;
        decoder.ids = queue;
        queue = [];
        decoder.command = ["sh", "-c", 'd="$1"; shift; mkdir -p "$d"; for id; do printf "%s\\t" "$id" | ' + ch + ' decode > "$d/$id" && echo "$id"; done', "sh", dir].concat(decoder.ids);
        decoder.running = true;
    }

    // Put an entry on the clipboard; paste: also press Ctrl+V (Ctrl+Shift+V in a terminal) in the window
    // you were in, once the card has given the keyboard back.
    function use(e: var, paste: bool): void {
        const src = e.key ? 'cat "$2"' : 'printf "%s\\t" "$2" | ' + ch + ' decode';
        const arg = e.key ? pinDir + "/" + e.key : e.id;
        const type = e.kind === "image" && e.mime ? e.mime : "";
        let sh = `${src} | if [ -n "$3" ]; then wl-copy --type "$3"; else wl-copy; fi >/dev/null 2>&1`;
        if (paste)
            // Hyprland's send_shortcut, not wtype: wtype's own keymap puts its first key on evdev code 1, which
            // Hyprland matches against the real layout as Escape, so Ctrl+Shift+"v" would fire a
            // CTRL+SHIFT+Escape bind instead of pasting. send_shortcut goes straight to the window.
            sh += '; sleep 0.18; if hyprctl activewindow | grep -qE "^\\s*class: ($1)$"; then m="CTRL SHIFT"; else m="CTRL"; fi; hyprctl dispatch "hl.dsp.send_shortcut({ mods = \\"$m\\", key = \\"V\\" })" >/dev/null';
        Quickshell.execDetached(["sh", "-c", sh, "sh", terminals, arg, type]);
        close();
    }
    function remove(e: var): void {
        if (e.key) {
            pins = pins.filter(p => p.key !== e.key);
            savePins();
            Quickshell.execDetached(["rm", "-f", pinDir + "/" + e.key]);
        } else {
            items = items.filter(i => i.id !== e.id);
            Quickshell.execDetached(["sh", "-c", 'printf "%s\\t" "$1" | ' + ch + ' delete', "sh", e.id]);
        }
    }
    // everything except the pinned entries, like Windows
    function clear(): void {
        items = [];
        Quickshell.execDetached(["sh", "-c", ch + " wipe"]);
        listed();
    }
    // pin: the entry's full content is copied into the state folder
    function pin(e: var): void {
        if (e.key)
            return;
        const key = "p" + Date.now();
        const p = { key: key, kind: e.kind, text: e.text, w: e.w, h: e.h, mime: e.mime };
        pinner.entry = p;
        pinner.command = ["sh", "-c", 'mkdir -p "$1" && printf "%s\\t" "$2" | ' + ch + ' decode > "$1/$3"', "sh", pinDir, e.id, key];
        pinner.running = true;
    }
    function unpin(e: var): void {
        remove(e);
    }
    // is this history entry pinned already (shown once, in the pinned part)?
    function isPinned(e: var): bool {
        return pins.some(p => p.kind === e.kind && (e.kind === "text" ? p.text === e.text : p.w === e.w && p.h === e.h));
    }
    function savePins(): void {
        pinFile.setText(JSON.stringify(pins));
    }

    Process {
        id: lister
        // the pointer's place first, then the history
        command: ["sh", "-c", "hyprctl cursorpos; " + root.ch + " -preview-width 500 list"]
        stdout: StdioCollector {
            onStreamFinished: {
                const nl = text.indexOf("\n");
                const pos = text.substring(0, nl).split(",").map(v => parseInt(v));
                root.at = Qt.point(pos[0] || 0, pos[1] || 0);
                root.items = root.parse(text.substring(nl + 1));
                root.loading = false;
                root.open = true;
                root.listed();
            }
        }
    }
    Timer {
        id: pump
        interval: 30
        onTriggered: root.pumpNow()
    }
    Process {
        id: decoder
        property var ids: []
        stdout: SplitParser {
            onRead: id => {
                root.have[id] = true;
                root.decoded(id);
            }
        }
        onExited: root.pumpNow()
    }
    Process {
        id: pinner
        property var entry: null
        onExited: code => {
            if (code === 0 && entry) {
                root.pins = [entry].concat(root.pins);
                root.savePins();
            }
            entry = null;
        }
    }
    FileView {
        id: pinFile
        path: Quickshell.statePath("clip-pins.json")
        printErrors: false   // no pins yet = no file
        onLoaded: {
            try {
                root.pins = JSON.parse(text());
            } catch (e) {
                root.pins = [];
            }
        }
        onLoadFailed: root.pins = []
    }

    // `nakazora ipc clip …`
    IpcHandler {
        target: "clip"
        function toggle(): void { root.toggle(); }
        function close(): void { root.close(); }
        function state(): string {
            return JSON.stringify({ open: root.open, items: root.items.length, pins: root.pins.length, at: [root.at.x, root.at.y],
                images: root.items.filter(i => i.kind === "image").length, have: Object.keys(root.have).length });
        }
    }
}
