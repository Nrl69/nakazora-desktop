pragma Singleton
import QtQuick
import qs
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland

// What the dock (modules/Dock.qml) shows: the apps that are kept in it, then every other app that has a window.
// `apps` is the list: { key, entry, name, icon, pinned, windows }, windows with the last used one first.
Singleton {
    id: root

    // Read here so that everything below follows when apps are installed or removed. The list is empty for a moment
    // after the shell has started.
    readonly property var entries: DesktopEntries.applications.values
    readonly property var windows: ToplevelManager.toplevels.values

    readonly property var apps: {
        const out = [], known = {};
        const add = (key, entry, cls, pinned) => {
            known[key] = { key: key, entry: entry, name: entry?.name || cls, icon: entry?.icon || cls.replace("steam_app_", "steam_icon_"), pinned: pinned, windows: [] };
            out.push(known[key]);
        };
        // (an app that isn't installed stays in the setting, but there is nothing to show for it)
        for (const id of Config.s.pinned ?? []) {
            const e = entries.find(x => x.id === id) ?? DesktopEntries.byId(id);     // (`entries` leaves hidden apps out)
            if (e && !known[id])
                add(id, e, "", true);
        }
        for (const w of windows) {
            const cls = w.appId ?? "";
            if (!cls || cls === "org.quickshell")
                continue;
            const e = entryOf(cls), key = e?.id ?? cls;
            if (!known[key])
                add(key, e, cls, false);
            known[key].windows.push(w);
        }
        const age = w => (recent.indexOf(w) + 1) || Infinity;
        for (const a of out)
            a.windows.sort((x, y) => age(x) < age(y) ? -1 : age(x) > age(y) ? 1 : 0);
        return out;
    }
    readonly property var keys: apps.map(a => a.key)
    function byKey(key: string): var {
        return apps.find(a => a.key === key) ?? null;
    }

    // the app a window belongs to, by its class
    function entryOf(cls: string): var {
        const c = cls.toLowerCase();
        const same = entries.find(e => e.id.toLowerCase() === c);
        if (same)
            return same;
        // a Steam game: its shortcut has the number of the game in its command
        const game = c.match(/^steam_app_(\d+)$/)?.[1];
        if (game)
            return entries.find(e => e.execString.endsWith("rungameid/" + game)) ?? null;
        // Several apps can name the same class (a game and its launcher): then it is the one started last.
        const named = entries.filter(e => e.startupClass.toLowerCase() === c);
        if (named.length > 1)
            named.sort((a, b) => (Launcher.startedAt[b.id] ?? 0) - (Launcher.startedAt[a.id] ?? 0));
        return named[0] ?? DesktopEntries.heuristicLookup(cls);
    }

    // the windows in the order they were last used
    property var recent: []
    Connections {
        target: ToplevelManager
        function onActiveToplevelChanged() {
            const w = ToplevelManager.activeToplevel;
            if (w)
                root.recent = [w, ...root.recent.filter(x => x !== w && root.windows.includes(x))];
        }
    }

    // ── clicks ──
    // A click starts the app, or goes to the window of it that was used last; with the app in front already, to the
    // one that wasn't used for the longest time, so that more clicks go round all of them.
    function activate(app: var): void {
        const ws = app.windows;
        if (ws.length)
            focus(ws.some(w => w.activated) ? ws[ws.length - 1] : ws[0]);
        else if (!starting.includes(app.key)) {
            starting = starting.concat([app.key]);
            patience.restart();
            Launcher.start(app.entry);
        }
    }
    // Goes to a window and brings it to the front. Hyprland also puts the pointer into a window it focuses; after a click
    // in the dock the pointer has to stay there.
    function focus(w: var): void {
        const address = Hyprland.toplevels.values.find(t => t.wayland === w)?.address;
        if (address)
            Quickshell.execDetached(["hyprctl", "eval", `local before = hl.get_config("cursor.no_warps")
                hl.config({ cursor = { no_warps = true } })
                hl.dispatch(hl.dsp.focus({ window = "address:0x${address}" }))
                hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top", window = "address:0x${address}" }))
                hl.config({ cursor = { no_warps = before } })`]);
        else
            w.activate();
    }
    function newWindow(app: var): void {
        const action = app.entry.actions.find(a => /^new-?window$/i.test(a.id));
        if (action)
            action.execute();
        else
            Launcher.start(app.entry);
    }
    function closeAll(app: var): void {
        for (const w of app.windows)
            w.close();
    }
    // started and not there yet: another click must not start it twice
    property var starting: []
    onAppsChanged: if (starting.length) starting = starting.filter(k => !byKey(k)?.windows.length)
    Timer { id: patience; interval: 10 * 1000; onTriggered: root.starting = [] }

    // ── what is kept in the dock ──
    function isPinned(id: string): bool {
        return (Config.s.pinned ?? []).includes(id);
    }
    function pin(id: string): void {
        if (!isPinned(id))
            Config.s.pinned = [...(Config.s.pinned ?? []), id];
    }
    function unpin(id: string): void {
        Config.s.pinned = (Config.s.pinned ?? []).filter(x => x !== id);
    }
    // put `id` in the place of `other`
    function movePin(id: string, other: string): void {
        const list = [...Config.s.pinned], from = list.indexOf(id), to = list.indexOf(other);
        if (from < 0 || to < 0)
            return;
        list.splice(to, 0, list.splice(from, 1)[0]);
        Config.s.pinned = list;
    }
}
