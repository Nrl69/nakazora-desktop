pragma Singleton
import QtQuick
import qs
import Quickshell
import Quickshell.Io

// What the launcher remembers and looks up: pinned apps (Config.s.launcherPinned), how often each app
// was started (launcher-usage.json), and the folder search (a grep over the list that
// scripts/folder-index.sh writes; the list itself is never loaded into the shell).
Singleton {
    id: root

    // ---- pinned apps -------------------------------------------------------------------------
    function isPinned(id: string): bool {
        return (Config.s.launcherPinned ?? []).includes(id);
    }
    function pin(id: string): void {
        if (!isPinned(id))
            Config.s.launcherPinned = [...(Config.s.launcherPinned ?? []), id];
    }
    function unpin(id: string): void {
        Config.s.launcherPinned = (Config.s.launcherPinned ?? []).filter(x => x !== id);
    }
    function movePin(from: int, to: int): void {
        const a = [...(Config.s.launcherPinned ?? [])];
        if (from < 0 || from >= a.length)
            return;
        to = Math.max(0, Math.min(a.length - 1, to));
        if (to === from)
            return;
        a.splice(to, 0, a.splice(from, 1)[0]);
        Config.s.launcherPinned = a;
    }

    // ---- how often each app was started ------------------------------------------------------
    property var usage: ({})          // { "desktop id": count }
    property double indexedAt: 0      // when the folder list was last built (ms)
    property string indexedFor: ""    // the places and skipped folders it was built with (`indexKey` then)
    function count(id: string): int {
        return usage[id] ?? 0;
    }
    function bump(id: string): void {
        const u = Object.assign({}, usage);
        u[id] = (u[id] ?? 0) + 1;
        usage = u;
        save();
    }
    // Starts an app and counts it. uwsm gives every app a place of its own in the session; it takes the app's desktop id
    // only if that has no unusual characters (Steam's shortcuts have spaces), any other app is started by its command.
    property var startedAt: ({})      // { "desktop id": ms }, since the shell started
    function start(e: var): void {
        startedAt = Object.assign({}, startedAt, { [e.id]: Date.now() });
        bump(e.id);
        if (Config.testMode)
            e.execute();
        else if (e.id === "kitty")
            Quickshell.execDetached(["uwsm", "app", "--", Quickshell.shellPath("../bin/nakazora-terminal")]);
        else if (/^\w[\w.-]*$/.test(e.id))
            Quickshell.execDetached(["uwsm", "app", "--", e.id + ".desktop"]);
        else
            Quickshell.execDetached({ command: ["uwsm", "app", ...(e.runInTerminal ? ["-T"] : []), "--", ...e.command], workingDirectory: e.workingDirectory });
    }
    function save(): void {
        usageFile.setText(JSON.stringify({ usage: root.usage, indexedAt: root.indexedAt, indexedFor: root.indexedFor }));
    }
    FileView {
        id: usageFile
        path: Quickshell.statePath("launcher-usage.json")
        printErrors: false      // a missing file is normal before the first app start; other errors are logged below
        onLoaded: {
            try {
                const d = JSON.parse(text());
                root.usage = d.usage ?? {};
                root.indexedAt = d.indexedAt ?? 0;
                root.indexedFor = d.indexedFor ?? "";
            } catch (e) {
                console.warn("Launcher: launcher-usage.json is unreadable, starting empty:", e);
                root.usage = {};
            }
            root._loaded();
        }
        onLoadFailed: err => {
            if (err !== FileViewError.FileNotFound)
                console.warn("Launcher: could not read launcher-usage.json:", FileViewError.toString(err));
            root._loaded();
        }
    }

    // ---- folder search -----------------------------------------------------------------------
    readonly property string indexPath: Quickshell.statePath("launcher-folders.idx")
    readonly property string home: Quickshell.env("HOME")
    property var folders: []          // [{ path, name, shown }] for `foldersFor`
    property string foldersFor: ""    // the query `folders` answers
    property string _wanted: ""
    property string _running: ""

    function prettyPath(p: string): string {
        return p.startsWith(home + "/") ? "~" + p.slice(home.length) : p;
    }

    // Looks up folders whose NAME contains `q` (at least 2 letters). Result arrives in `folders`.
    function searchFolders(q: string): void {
        q = q.trim().toLowerCase();
        _wanted = q;
        if (q.length < 2 || !Config.s.launcherFolders) {
            folders = [];
            foldersFor = q;
            return;
        }
        debounce.restart();
    }
    Timer {
        id: debounce
        interval: 70
        onTriggered: root._start()
    }
    function _start(): void {
        if (finder.running)
            return;     // one at a time; onExited starts the newest query
        const q = _wanted;
        if (q.length < 2)
            return;
        _running = q;
        // grep sees the query as plain text: every regex character is escaped
        const esc = q.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
        finder.command = ["grep", "-i", "-E", "-m", "400", "--", esc + "[^/]*/$", root.indexPath];
        finder.running = true;
    }
    Process {
        id: finder
        stdout: StdioCollector {
            onStreamFinished: {
                const q = root._running;
                const out = [];
                for (const line of text.split("\n")) {
                    if (!line)
                        continue;
                    const p = line.endsWith("/") ? line.slice(0, -1) : line;
                    const name = p.slice(p.lastIndexOf("/") + 1);
                    const n = name.toLowerCase();
                    let s = n === q ? 4 : n.startsWith(q) ? 3 : n.split(/[\s._-]/).some(w => w.startsWith(q)) ? 2 : 1;
                    // album and archive folders are many and rarely what a folder search is after: they come
                    // after other folders that match equally well. Then the ones closer to the top of the
                    // drive, then shorter names.
                    const bulk = /\/(Music|Music Videos|Archives)\//.test(p) ? 1 : 0;
                    out.push({ path: p, name: name, shown: root.prettyPath(p), s: s, bulk: bulk, depth: p.split("/").length });
                }
                out.sort((a, b) => b.s - a.s || a.bulk - b.bulk || a.depth - b.depth || a.name.length - b.name.length || a.path.localeCompare(b.path));
                root.folders = out.slice(0, 8);
                root.foldersFor = q;
            }
        }
        // grep: 0 = found, 1 = nothing found, 2 = the list is missing or unreadable
        onExited: code => {
            if (code > 1) {
                root.folders = [];
                root.foldersFor = root._running;
                root.refreshIndex(true);
            }
            if (root._wanted !== root._running)
                root._start();
        }
    }

    // The folder list is rebuilt at low priority when it is missing, older than a day, or built with other
    // places or skipped folders than the settings have now. Called when the launcher opens, so nothing
    // scans the drives unless the launcher is actually used, and a moment after those settings change.
    property bool indexing: false
    readonly property var places: (Config.s.launcherPlaces ?? []).map(p => p === "~" || p.startsWith("~/") ? home + p.slice(1) : p)
    readonly property string indexKey: JSON.stringify([places, Config.s.launcherSkip ?? []])
    property string _buildingFor: ""
    Connections {
        target: Config.s
        function onLauncherPlacesChanged() { settle.restart(); }
        function onLauncherSkipChanged() { settle.restart(); }
        function onLauncherFoldersChanged() { settle.restart(); }
    }
    Timer {
        id: settle      // several edits in Settings in a row are one rebuild
        interval: 2000
        onTriggered: if (Config.ready) root.refreshIndex(false)
    }
    // `indexedAt` comes from launcher-usage.json: until that file is read, "is the list stale?" can't be
    // answered (asking too early would rebuild the list on every shell start)
    property bool _ready: false
    property bool _askedEarly: false
    function _loaded(): void {
        _ready = true;
        if (_askedEarly) {
            _askedEarly = false;
            refreshIndex(false);
        }
    }
    function refreshIndex(force: bool): void {
        if (!_ready) {
            _askedEarly = true;
            return;
        }
        if (indexing || !Config.s.launcherFolders)
            return;
        if (!force && indexedFor === indexKey && Date.now() - indexedAt < 24 * 3600 * 1000)
            return;
        indexing = true;
        _buildingFor = indexKey;
        indexer.command = [Quickshell.shellPath("scripts/folder-index.sh"), indexPath, ...places];
        indexer.environment = { FOLDER_SKIP: (Config.s.launcherSkip ?? []).join("\n") };
        indexer.running = true;
    }
    Process {
        id: indexer
        stderr: StdioCollector { id: indexerErr }
        onExited: code => {
            root.indexing = false;
            if (code === 0) {
                root.indexedAt = Date.now();
                root.indexedFor = root._buildingFor;
                root.save();
                // the settings changed while this one ran: build again with the new ones
                root.refreshIndex(false);
            } else {
                // retried on the next launcher open (indexedAt stays old)
                console.warn("Launcher: folder index failed (exit " + code + "):", indexerErr.text.trim());
            }
        }
    }

    function openFolder(path: string): void {
        Quickshell.execDetached(Config.testMode ? ["xdg-open", path] : ["uwsm", "app", "--", "xdg-open", path]);
    }
}
