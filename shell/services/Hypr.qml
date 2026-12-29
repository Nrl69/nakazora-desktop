pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import qs

// Applies shell-managed Hyprland settings at runtime through `hyprctl eval` (never writes the config):
//  - per-app window opacity rules (Settings → Appearance)
//  (window look & input settings are on the Hyprland pages: services/HyprConf.qml)
// Rules are kept in a Lua table (_G.island) inside Hyprland so a change replaces the old rule
// instead of stacking a new one (Lua state persists between evals).
Singleton {
    id: root

    function luaStr(s: string): string {
        return '"' + s.replace(/\\/g, "\\\\").replace(/"/g, '\\"') + '"';
    }
    function run(lua: string): void {
        const p = runner.createObject(root, { command: ["hyprctl", "eval", lua] });
    }
    Component {
        id: runner
        Process {
            running: true
            onExited: destroy()
        }
    }

    // The shell animates its own windows, so Hyprland must not animate them too: without this, new
    // shell windows (dock, launcher) get Hyprland's fade-in (with an easeInBack fade curve they stay
    // invisible for ~0.4 s, then fade) instead of their own pop-in. Hyprland matches the whole
    // namespace, so the pattern has to cover "island", "island-dock", "island-center", ...
    function applyShellRules(): void {
        run('hl.layer_rule({ name = "island-shell-noanim", match = { namespace = "island.*" }, no_anim = true })');
    }

    function applyOpacity(): void {
        const map = Config.s.appOpacity ?? {};
        let lua = "_G.island = _G.island or {}; _G.island.op = _G.island.op or {};"
            + " for _, r in pairs(_G.island.op) do r:set_enabled(false) end; _G.island.op = {};";
        for (const cls of Object.keys(map)) {
            const o = Math.max(0.2, Math.min(1, map[cls])).toFixed(2);
            const re = "^" + cls.replace(/[^A-Za-z0-9_.-]/g, ".") + "$";   // class names are plain; "." also matches itself
            lua += ` _G.island.op[${luaStr(cls)}] = hl.window_rule({ match = { class = ${luaStr(re)} }, opacity = "${o} override ${o} override" });`;
        }
        run(lua);
    }

    Timer { id: opTimer; interval: 150; onTriggered: root.applyOpacity() }
    Connections {
        target: Config.s
        function onAppOpacityChanged() { opTimer.restart(); }
    }
    // re-apply after a config reload (a reload drops runtime rules) and at start
    Connections {
        target: Hyprland
        function onRawEvent(e) {
            if (e.name === "configreloaded") { opTimer.restart(); root.applyShellRules(); }
        }
    }
    Component.onCompleted: { opTimer.restart(); applyShellRules(); }

    // classes of open windows (for the per-app list)
    readonly property var openClasses: [...new Set(Hyprland.toplevels.values.map(t => t.lastIpcObject?.class ?? t.wayland?.appId ?? "").filter(c => c && c !== "org.quickshell"))]
}
