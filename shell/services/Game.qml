pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Services.UPower
import qs

// Game mode: while a game window is open, switch off what costs GPU/CPU and put it back afterwards.
//  - shell: animations / blur / transparency off (Config's effective values; your settings are untouched)
//  - Hyprland: animations, blur and shadows off (runtime only; the values from before are restored)
//  - power profile -> Performance (put back only if you didn't change it yourself meanwhile)
// A game = a window with Hyprland's "game" tag (set by window rules), content type "game", a class
// from Settings → Game mode, a built-in class (Waydroid, Minecraft, Roblox) or a process started as a
// game (Steam / umu / Minecraft java).
// What was changed is kept in game.json (state dir), so a shell restart mid-game still restores it.
Singleton {
    id: root

    property bool forced: false     // IPC "game force true": test it without a game
    readonly property var games: Clients.list.filter(c => root.isGame(c))
    readonly property bool running: forced || games.length > 0
    readonly property bool active: Config.s.gameMode && running && Clients.loaded
    readonly property string what: forced ? "forced" : games.map(c => c.class).join(", ")

    // built in, so they work without adding them in Settings: Waydroid (full UI "Waydroid" and per-app
    // "waydroid.<package>" windows) Minecraft (26.x sets its SDL app id to
    // com.mojang.minecraft) and Roblox's macOS player (its own app id, not the launcher's)
    readonly property var builtinClasses: /^(Waydroid|waydroid\..+|com\.mojang\.minecraft|com\.roblox\.RobloxPlayer|[Mm]inecraft.*)$/
    // window pids whose process is a game (scripts/gamepids.py: started by Steam or umu, or Minecraft's java)
    property var gamePids: []

    function isGame(c: var): bool {
        if ((c.tags ?? []).some(t => String(t).replace(/\*$/, "") === "game"))
            return true;
        if (c.contentType === "game")
            return true;
        if (builtinClasses.test(c.class ?? "") || gamePids.includes(c.pid))
            return true;
        for (const re of Config.s.gameClasses ?? []) {
            try {
                if (new RegExp("^(?:" + re + ")$").test(c.class))
                    return true;
            } catch (e) {}
        }
        return false;
    }

    // Hyprland options game mode may switch off, and which setting switches each one
    readonly property var hyprOpts: [
        { key: "animations:enabled", lua: "animations = { enabled = %v }", by: "gameAnimations" },
        { key: "decoration:blur:enabled", lua: "decoration = { blur = { enabled = %v } }", by: "gameBlur" },
        { key: "decoration:shadow:enabled", lua: "decoration = { shadow = { enabled = %v } }", by: "gameBlur" }
    ]
    // what game mode changed: { orig: { option: bool }, power: profile before, powerSet: profile set }
    property var saved: null

    onActiveChanged: active ? enter() : leave()
    Connections {
        target: Config.s
        function onGameAnimationsChanged() { if (root.active) root.applyHypr(); }
        function onGameBlurChanged() { if (root.active) root.applyHypr(); }
        function onGamePowerChanged() { if (root.active) root.applyPower(); }
    }
    // power-profiles-daemon may report its profiles a moment after the shell starts
    Connections {
        target: PowerProfiles
        function onHasPerformanceProfileChanged() { if (root.active) root.applyPower(); }
    }
    // a config reload sets Hyprland's options back to the config: switch them off again, keeping the
    // values saved when the game started (re-reading them here could catch game mode's own "off"
    // values if two reloads come close together, and those would then be "restored" after the game)
    Connections {
        target: Hyprland
        function onRawEvent(e) {
            if (e.name === "configreloaded" && root.active)
                root.applyHypr();
            // Clients reads the window list 60 ms after a window opens; Wine/Proton/SDL windows often set
            // their final class (and so get their tags) a moment later, and there is no event for that,
            // so read it again shortly after
            if (e.name === "openwindow") {
                lateRefresh1.restart();
                lateRefresh2.restart();
            }
        }
    }
    Timer { id: lateRefresh1; interval: 2000; onTriggered: Clients.refresh() }
    Timer { id: lateRefresh2; interval: 8000; onTriggered: Clients.refresh() }

    function enter(): void {
        Config.gameActive = true;
        if (saved?.orig)
            applyHypr();          // restarted mid-game: keep the values saved before
        else
            reader.running = true;
        applyPower();
    }
    function leave(): void {
        Config.gameActive = false;
        if (!saved)
            return;
        if (saved.orig)
            setHypr(saved.orig);
        if (saved.power !== undefined && saved.power !== null && PowerProfiles.profile === saved.powerSet)
            PowerProfiles.profile = saved.power;
        saved = null;
        store.setText("{}");
    }

    function applyHypr(): void {
        if (!saved?.orig)
            return;
        const want = {};
        for (const o of hyprOpts)
            want[o.key] = Config.s[o.by] ? false : saved.orig[o.key];
        setHypr(want);
    }
    function setHypr(values: var): void {
        const parts = hyprOpts.filter(o => values[o.key] !== undefined).map(o => o.lua.replace("%v", values[o.key] ? "true" : "false"));
        for (const p of parts)
            Quickshell.execDetached(["hyprctl", "eval", "hl.config({ " + p + " })"]);
    }
    function applyPower(): void {
        const s = Object.assign({}, saved ?? {});
        if (Config.s.gamePower && PowerProfiles.hasPerformanceProfile && PowerProfiles.profile !== PowerProfile.Performance) {
            if (s.power === undefined || s.power === null)
                s.power = PowerProfiles.profile;
            s.powerSet = PowerProfile.Performance;
            PowerProfiles.profile = PowerProfile.Performance;
        } else if (!Config.s.gamePower && s.power !== undefined && s.power !== null) {
            if (PowerProfiles.profile === s.powerSet)
                PowerProfiles.profile = s.power;
            s.power = null;
        }
        saved = s;
        save();
    }
    function save(): void {
        store.setText(JSON.stringify(saved ?? {}));
    }

    // re-check the window processes when the set of window pids changes (not on every list refresh)
    readonly property string pidKey: [...new Set(Clients.list.map(c => c.pid).filter(p => p > 0))].sort((a, b) => a - b).join(" ")
    onPidKeyChanged: pidCheck.restart()
    Timer {
        id: pidCheck
        interval: 300
        onTriggered: {
            if (pidProc.running) {
                restart();
                return;
            }
            pidProc.command = ["python3", "-I", Quickshell.shellPath("scripts/gamepids.py"), ...root.pidKey.split(" ").filter(s => s)];
            pidProc.running = true;
        }
    }
    Process {
        id: pidProc
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    root.gamePids = JSON.parse(text);
                } catch (e) {
                    console.warn("Game: bad gamepids.py output", text);
                }
            }
        }
    }

    // reads the current values of the options before switching them off
    Process {
        id: reader
        command: ["sh", "-c", "for o in animations:enabled decoration:blur:enabled decoration:shadow:enabled; do hyprctl getoption $o -j; echo; done"]
        stdout: StdioCollector {
            onStreamFinished: {
                // only a read started for the current game counts: if the game already closed, or the
                // options were already switched off (a queued second read), these aren't the originals
                if (!root.active || root.saved?.orig)
                    return;
                const orig = {};
                const re = /"option":\s*"([^"]+)",\s*"(?:bool|int)":\s*(true|false|\d+)/g;   // (no matchAll in Qt's JS)
                for (let m = re.exec(text); m; m = re.exec(text))
                    orig[m[1]] = m[2] === "true" || m[2] === "1";
                if (Object.keys(orig).length === 0) {
                    console.warn("Game: could not read Hyprland options", text);
                    return;
                }
                const s = Object.assign({}, root.saved ?? {});
                s.orig = orig;
                root.saved = s;
                root.save();
                if (root.active)
                    root.applyHypr();
            }
        }
    }

    FileView {
        id: store
        path: Quickshell.statePath("game.json")
        atomicWrites: true
        onLoaded: {
            try {
                const d = JSON.parse(text());
                if (d && Object.keys(d).length)
                    root.saved = d;
            } catch (e) {}
            recover.restart();
        }
        onLoadFailed: recover.restart()
    }
    // after a restart: once the window list is known, restore if no game is open any more
    Timer {
        id: recover
        interval: 1500
        onTriggered: {
            if (!Clients.loaded) {
                restart();
                return;
            }
            if (root.saved && !root.active)
                root.leave();
        }
    }

    IpcHandler {
        target: "game"
        function force(on: bool): void { root.forced = on; }
        function state(): string { return JSON.stringify({ active: root.active, what: root.what, saved: root.saved, profile: PowerProfiles.profile, hasPerformance: PowerProfiles.hasPerformanceProfile }); }
    }
}
