pragma Singleton
import QtQuick
import qs
import Quickshell
import Quickshell.Io
import Quickshell.Services.Notifications

// Receives desktop notifications. If another notification daemon already owns the D-Bus name
// the server stays idle until that one exits.
// History: kept in notifs.json (state dir) so it survives a restart (Settings → Notifications).
// Restored entries have no live notification behind them (n: null): their buttons are gone.
Singleton {
    id: root

    // newest first: {uid, appName, appIcon, summary, body, image, time, urgent, actions: [{id, text}], n}
    property var list: []
    property var current: null      // the one shown in the island
    property int uid: 0
    readonly property bool quiet: Config.s.dnd || (Config.gameFx && Config.s.gameDnd)

    // muted apps (swipe a notification right → Mute app): no pop-up, still kept in the list
    function isMuted(app: string): bool {
        return !!app && (Config.s.notifMutedApps ?? []).includes(app);
    }
    function toggleMute(app: string): void {
        if (!app)
            return;
        const l = (Config.s.notifMutedApps ?? []).filter(a => a !== app);
        if (!isMuted(app))
            l.push(app);
        Config.s.notifMutedApps = l;
    }
    // while a pop-up is being swiped (or its options are open) it doesn't time out
    function holdPopup(on: bool): void {
        if (on)
            popTimer.stop();
        else if (current && !current.urgent)
            popTimer.restart();
    }

    function push(entry: var): void {
        entry.uid = ++uid;
        entry.time = new Date();
        const all = [entry, ...list];
        // the ones that fall off the list of 50 can't be shown any more: let go of the app's notification
        // (and its image) instead of keeping it in memory until the app closes it
        for (const old of all.slice(50))
            if (old.n)
                old.n.tracked = false;
        list = all.slice(0, 50);
        if (!quiet && !isMuted(entry.appName)) {
            current = entry;
            // critical ones (e.g. low battery, failed backup) stay until clicked
            if (entry.urgent)
                popTimer.stop();
            else
                popTimer.restart();
        }
    }
    function dismiss(entry: var): void {
        list = list.filter(e => e !== entry);
        if (entry?.n)
            entry.n.dismiss();
        if (current === entry)
            current = null;
    }
    function clear(): void {
        for (const e of list)
            e.n?.dismiss();
        list = [];
        current = null;
    }
    function hidePopup(): void {
        current = null;
    }
    // runs a button of a notification (the app reacts, e.g. "Reply", "Open"); the app then closes it
    // unless it asked to stay ("resident")
    function invoke(entry: var, id: string): void {
        const a = root.arr(entry?.n?.actions).find(x => x.identifier === id);
        if (a)
            a.invoke();
        // the shell's own pop-ups can carry what to do (e.g. the snipping tool's opens the picture)
        if (typeof entry?.run === "function")
            entry.run(id);
        if (current === entry)
            current = null;
    }

    // Qt list properties are array-like, not always real arrays
    function arr(x: var): var {
        const r = [];
        for (let i = 0; i < (x?.length ?? 0); i++)
            r.push(x[i]);
        return r;
    }

    Timer {
        id: popTimer
        interval: Config.s.notifTimeout
        onTriggered: root.current = null
    }

    NotificationServer {
        keepOnReload: false
        actionsSupported: true
        imageSupported: true
        bodyMarkupSupported: false
        persistenceSupported: true
        onNotification: n => {
            n.tracked = true;
            const entry = {
                appName: n.appName, appIcon: n.appIcon, summary: n.summary, body: n.body, image: n.image,
                urgent: n.urgency === NotificationUrgency.Critical,
                actions: root.arr(n.actions).filter(a => a.identifier !== "default" && a.text).map(a => ({ id: a.identifier, text: a.text })),
                n: n
            };
            n.closed.connect(() => {
                root.list = root.list.filter(e => e !== entry);
                root.waiting = root.waiting.filter(w => w.entry !== entry);
                if (root.current === entry)
                    root.current = null;
            });
            // "now playing" notifications from a music player (Cider sends one per song): the island shows
            // the song itself (the music card), so they are dropped — not shown, not kept
            const player = Config.s.hideNowPlayingNotifs ? Media.nowPlayingPlayer(entry.appName) : null;
            if (player) {
                if (Media.isNowPlaying(entry, player)) {
                    n.tracked = false;
                    return;
                }
                // the player's song can change a moment after its notification: wait up to 1.5 s
                root.waiting = [...root.waiting, { entry: entry, player: player, until: Date.now() + 1500 }];
                waitTimer.start();
                return;
            }
            root.push(entry);
        }
    }
    property var waiting: []
    Timer {
        id: waitTimer
        interval: 150
        repeat: true
        onTriggered: {
            const keep = [];
            for (const w of root.waiting) {
                if (Media.isNowPlaying(w.entry, w.player))
                    w.entry.n.tracked = false;
                else if (Date.now() >= w.until)
                    root.push(w.entry);
                else
                    keep.push(w);
            }
            root.waiting = keep;
            if (!keep.length)
                stop();
        }
    }

    // ── history on disk ──────────────────────────────
    // only what can be shown again: text, app icon name/path, and images that are files
    function saveable(e: var): var {
        const img = String(e.image ?? "");
        return {
            uid: e.uid, appName: e.appName ?? "", appIcon: e.appIcon ?? "", summary: e.summary ?? "", body: e.body ?? "",
            image: img.startsWith("/") || img.startsWith("file://") ? img : "",
            time: (e.time instanceof Date ? e.time : new Date(e.time)).toISOString()
        };
    }
    onListChanged: {
        if (loaded)
            saveTimer.restart();
    }
    property bool loaded: false
    Timer {
        id: saveTimer
        interval: 1000
        onTriggered: store.setText(JSON.stringify(Config.s.notifHistory ? root.list.map(e => root.saveable(e)) : []))
    }
    Connections {
        target: Config.s
        function onNotifHistoryChanged() { saveTimer.restart(); }
    }
    FileView {
        id: store
        path: Quickshell.statePath("notifs.json")
        atomicWrites: true
        onLoaded: {
            try {
                if (Config.s.notifHistory) {
                    const old = JSON.parse(text()).map(e => Object.assign(e, { time: new Date(e.time), actions: [], n: null }));
                    root.uid = Math.max(root.uid, ...old.map(e => e.uid ?? 0));
                    root.list = [...root.list, ...old].slice(0, 50);
                }
            } catch (e) {
                console.warn("Notifs: bad notifs.json", e);
            }
            root.loaded = true;
        }
        onLoadFailed: root.loaded = true
    }

    IpcHandler {
        target: "notifs"
        // qs ipc call notifs test "App" "Title" "Body"
        function test(app: string, title: string, body: string): void {
            root.push({ appName: app, appIcon: "", summary: title, body: body, image: "", actions: [], n: null });
        }
        function clear(): void { root.clear(); }
        // removes only the notifications of one app 
        function removeApp(app: string): void { for (const e of root.list.filter(e => e.appName === app)) root.dismiss(e); }
        function count(): int { return root.list.length; }
        function invoke(index: int, id: string): void { root.invoke(root.list[index], id); }
        function current(): string { return root.current ? JSON.stringify(root.saveable(root.current)) + " actions=" + JSON.stringify(root.current.actions) : ""; }
    }
}
