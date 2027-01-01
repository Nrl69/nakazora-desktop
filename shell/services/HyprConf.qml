pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import qs

// Reads and writes Hyprland's settings for the Settings window.
// - The data is kept in hypr.json (state folder) and written as one Lua file, `target`, which
//   hypr/hyprland.lua loads. The keys picked for shortcuts of hypr/hyprland/keybinds.lua go into a second
//   one, `shortcutsFile`, which is loaded before those shortcuts are made.
// - An option is applied at once with `hyprctl eval` and saved. Binds, rules, curves, animations, monitors,
//   variables and autostart are saved and applied with `hyprctl reload`.
// - Without a readable hypr.json (first start) the data is read from `target`.
//
// API for pages:
//   HyprConf.schema                      option groups (data/hypr-options.json)
//   HyprConf.value(key)                  saved value, else the live value from Hyprland
//   HyprConf.isSet(key) / set(key, v) / reset(key)
//   HyprConf.d                           whole data object (read)
//   HyprConf.update(fn)                  fn(dataCopy) mutates; then saved + regenerated + reloaded
//   HyprConf.dsp(name, args)             Lua text of a dispatcher, e.g. dsp("exec_cmd", ["kitty"])
//   HyprConf.lua(value)                  Lua literal of a JS value
//   HyprConf.current                     live values {key: value} (refresh with refreshCurrent())
Singleton {
    id: root

    readonly property string target: Config.configDir + "/hyprland-gui.lua"
    readonly property string shortcutsFile: Config.configDir + "/shortcuts.lua"

    property var schema: ({ groups: [] })
    property var d: empty()
    property var current: ({})
    property bool loaded: false
    readonly property var optionsByKey: {
        const m = {};
        for (const g of schema.groups)
            for (const s of g.sections)
                for (const o of s.options)
                    m[o.key] = o;
        return m;
    }

    function empty(): var {
        return { version: 1, options: {}, env: [], curves: [], animations: [], monitors: [], shortcuts: {}, binds: [], unbinds: [],
                 windowRules: [], layerRules: [], workspaceRules: [], autostart: [], profiles: {} };
    }

    // ── options ─────────────────────────────────────────
    function isSet(key: string): bool {
        return d.options[key] !== undefined;
    }
    function value(key: string): var {
        if (isSet(key))
            return d.options[key];
        const c = current[key];
        return c !== undefined ? c : optionsByKey[key]?.default;
    }
    function set(key: string, v: var): void {
        const n = copy();
        n.options[key] = JSON.parse(JSON.stringify(v ?? null));
        d = n;
        applyOption(key, v);
        saveSoon();
    }
    function reset(key: string): void {
        const n = copy();
        delete n.options[key];
        d = n;
        const def = optionsByKey[key]?.default;
        if (def !== undefined)
            applyOption(key, def);
        saveSoon();
    }
    function applyOption(key: string, v: var): void {
        const line = optLine(key, v);
        if (line)
            run(["hyprctl", "eval", `hl.config({ ${line} })`]);
        else
            saveSoon(true);
        const c = Object.assign({}, current);
        c[key] = v;
        current = c;
    }
    // `[name] = value` for hl.config(), or "" for the choice "Default": Hyprland only takes that by leaving the option out
    function optLine(key: string, v: var): string {
        if (optionsByKey[key]?.type === "choice" && v === "")
            return "";
        // names have no dash in Lua: input.touchpad.tap_to_click
        return `[${lua(key.replace(/:/g, ".").replace(/-/g, "_"))}] = ${optLua(key, v)}`;
    }
    // option value as Lua, using the schema type
    function optLua(key: string, v: var): string {
        const o = optionsByKey[key];
        const t = o?.type;
        if (t === "vec2") {
            const p = Array.isArray(v) ? v : String(v).trim().split(/[\s,]+/).map(Number);
            return `{ ${+p[0] || 0}, ${+p[1] || 0} }`;
        }
        // "rgba(rrggbbaa) rgba(rrggbbaa) 45deg": Hyprland takes one colour as text, more of them or an angle as a table
        if (t === "gradient" && typeof v === "string") {
            const colors = v.match(/rgba?\([0-9a-fA-F]{6,8}\)|0x[0-9a-fA-F]{8}/g) ?? [];
            const angle = parseInt(v.match(/(-?\d+)deg/)?.[1]) || 0;
            return lua(colors.length > 1 || angle ? { colors, angle } : colors[0]);
        }
        if ((t === "int" || t === "choice" && typeof o.default === "number") && typeof v === "string")
            return String(parseInt(v) || 0);
        // earlier versions could save a shadow size of 0, which Hyprland refuses
        if (key === "decoration:shadow:scale" && !v)
            return String(Math.fround(o.min));
        // Hyprland keeps its limits in single precision, where 0.1 is a bit more: a plain 0.1 would be below the lowest value
        if (t === "float" && (v === o.min || v === o.max))
            return String(Math.fround(v));
        return lua(v);
    }

    // ── structural edits ────────────────────────────────
    function copy(): var {
        return JSON.parse(JSON.stringify(d));
    }
    function update(fn: var): void {
        const n = copy();
        fn(n);
        // round-trip through JSON: values taken from a Repeater's modelData are Qt sequence/map wrappers
        // (Array.isArray() is false for them), which would otherwise be written to Lua as objects
        d = JSON.parse(JSON.stringify(n));
        saveSoon(true);
    }

    // ── Lua generation ──────────────────────────────────
    function lua(v: var): string {
        if (v === null || v === undefined)
            return "nil";
        if (typeof v === "boolean" || typeof v === "number")
            return String(v);
        if (typeof v === "string")
            return '"' + v.replace(/\\/g, "\\\\").replace(/"/g, '\\"').replace(/\n/g, "\\n") + '"';
        if (Array.isArray(v) || (typeof v === "object" && typeof v.length === "number"))
            return "{ " + Array.from(v).map(x => lua(x)).join(", ") + " }";
        const parts = Object.keys(v).sort().map(k => (/^[A-Za-z_][A-Za-z0-9_]*$/.test(k) ? k : "[" + lua(k) + "]") + " = " + lua(v[k]));
        return "{ " + parts.join(", ") + " }";
    }
    function dsp(name: string, args: var): string {
        return "hl.dsp." + name + "(" + (args ?? []).map(a => lua(a)).join(", ") + ")";
    }
    function generate(): string {
        const L = ["-- Written by Nakazora's Settings. Change it there: this file is overwritten. Your own lines go into user.lua.", ""];
        if (d.env.length) {
            L.push("-- Environment");
            for (const e of d.env)
                if (e.name) L.push(`hl.env(${lua(e.name)}, ${lua(String(e.value ?? ""))})`);
            L.push("");
        }
        const options = Object.keys(d.options).sort().map(k => optLine(k, d.options[k])).filter(line => line);
        if (options.length)
            L.push("-- Settings", "hl.config({", ...options.map(line => `    ${line},`), "})", "");
        if (d.curves.length) {
            L.push("-- Curves");
            for (const c of d.curves)
                L.push(`hl.curve(${lua(c.name)}, ${lua(c.spec)})`);
            L.push("");
        }
        if (d.animations.length) {
            L.push("-- Animations");
            for (const a of d.animations)
                L.push(`hl.animation(${lua(a)})`);
            L.push("");
        }
        if (d.monitors.length) {
            L.push("-- Monitors");
            for (const m of d.monitors)
                L.push(`hl.monitor(${lua(m)})`);
            L.push("");
        }
        if (d.workspaceRules.length) {
            L.push("-- Workspace rules");
            for (const r of d.workspaceRules)
                if (r.enabled !== false) L.push(`hl.workspace_rule(${lua(strip(r))})`);
            L.push("");
        }
        if (d.windowRules.length) {
            L.push("-- Window rules");
            for (const r of d.windowRules)
                if (r.enabled !== false) L.push(`hl.window_rule(${lua(strip(r))})`);
            L.push("");
        }
        if (d.layerRules.length) {
            L.push("-- Layer rules");
            for (const r of d.layerRules)
                if (r.enabled !== false) L.push(`hl.layer_rule(${lua(strip(r))})`);
            L.push("");
        }
        if (d.unbinds.length || d.binds.length) {
            L.push("-- Keybinds");
            for (const k of d.unbinds)
                L.push(`pcall(hl.unbind, ${lua(k)})`);
            for (const b of d.binds) {
                if (b.enabled === false || !b.keys || !b.dispatcher?.name) continue;
                const flags = b.flags && Object.keys(b.flags).length ? ", " + lua(b.flags) : "";
                L.push(`hl.bind(${lua(b.keys)}, ${dsp(b.dispatcher.name, b.dispatcher.args)}${flags})`);
            }
            L.push("");
        }
        const auto = d.autostart.filter(a => a.enabled !== false && a.cmd);
        if (auto.length) {
            L.push("-- Autostart", 'hl.on("hyprland.start", function()');
            for (const a of auto)
                L.push(`    hl.exec_cmd(${lua(a.cmd)})`);
            L.push("end)", "");
        }
        return L.join("\n");
    }
    function generateShortcuts(): string {
        const L = ["-- Written by Nakazora's Settings → Keybinds: the shortcuts of hypr/hyprland/keybinds.lua that have other keys.",
                   "-- Change them there: this file is overwritten.", "return {"];
        for (const name of Object.keys(d.shortcuts).sort())
            L.push(`    [${lua(name)}] = ${lua(d.shortcuts[name])},`);
        L.push("}", "");
        return L.join("\n");
    }
    // drop UI-only fields before writing a rule
    function strip(r: var): var {
        const o = Object.assign({}, r);
        delete o.enabled;
        delete o.id;
        return o;
    }

    // ── profiles (named snapshots of everything) ────────
    function saveProfile(name: string): void {
        const n = copy();
        const snap = copy();
        delete snap.profiles;
        n.profiles[name] = snap;
        d = n;
        saveSoon();
    }
    function loadProfile(name: string): void {
        const p = d.profiles[name];
        if (!p) return;
        // a profile from an older version has no `shortcuts`
        const n = Object.assign(empty(), JSON.parse(JSON.stringify(p)));
        n.profiles = d.profiles;
        d = n;
        saveSoon(true);
    }
    function deleteProfile(name: string): void {
        update(n => delete n.profiles[name]);
    }

    // ── saving ──────────────────────────────────────────
    property bool reloadPending: false
    function saveSoon(reload: bool): void {
        if (reload)
            reloadPending = true;
        saveTimer.restart();
    }
    Timer {
        id: saveTimer
        interval: 300
        onTriggered: {
            store.setText(JSON.stringify(root.d, null, 2));
            root.write(keys, root.generateShortcuts(), root.writeSettings);
        }
    }
    // First the shortcuts file, then the settings, then the reload. A FileView neither writes nor reports
    // anything when it gets the text it already has, so that case goes straight to the next step.
    function write(file: FileView, text: string, next: var): void {
        if (file.text() === text)
            next();
        else
            file.setText(text);
    }
    // A file from an older version can have values in a form that Hyprland refuses: it is written anew when Settings
    // opens. Only when the data came from hypr.json: a file that couldn't be read stays until the next change.
    property bool stored: false
    readonly property bool canCompare: stored && schema.groups.length > 0 && out.loaded
    onCanCompareChanged: if (canCompare && out.text() !== generate()) saveSoon(true)
    function writeSettings(): void {
        write(out, generate(), reload);
    }
    function reload(): void {
        if (!reloadPending)
            return;
        reloadPending = false;
        run(["hyprctl", "reload"]);
    }
    FileView {
        id: keys
        path: root.shortcutsFile
        atomicWrites: true
        printErrors: false           // it doesn't exist before the first change
        onSaved: root.writeSettings()
        onSaveFailed: err => {
            console.warn("HyprConf: could not write", root.shortcutsFile, FileViewError.toString(err));
            root.writeSettings();
        }
    }
    FileView {
        id: out
        path: root.target
        atomicWrites: true
        onSaved: root.reload()
        onSaveFailed: err => console.warn("HyprConf: could not write", root.target, FileViewError.toString(err))
    }
    FileView {
        id: store
        path: Quickshell.statePath("hypr.json")
        atomicWrites: true
        onLoaded: {
            try {
                root.d = Object.assign(root.empty(), JSON.parse(text()));
                root.loaded = true;
                root.stored = true;
            } catch (e) {
                console.warn("HyprConf: hypr.json is damaged, reading", root.target, "instead:", e);
                importer.running = true;
            }
        }
        onLoadFailed: err => {
            if (err === FileViewError.FileNotFound)
                importer.running = true;
        }
    }

    // first start, or hypr.json is damaged: takes over what `target` already says
    Process {
        id: importer
        command: ["lua5.4", Quickshell.shellPath("scripts/hypr-import.lua"), root.target, root.shortcutsFile]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const imp = JSON.parse(text);
                    const n = root.empty();
                    for (const k of ["options", "env", "curves", "animations", "monitors", "shortcuts", "binds", "unbinds", "windowRules", "layerRules", "workspaceRules", "autostart"])
                        if (imp[k]) n[k] = imp[k];
                    // an empty table of Lua arrives as a list
                    for (const k of ["options", "shortcuts"])
                        if (Array.isArray(n[k])) n[k] = {};
                    root.d = n;
                    root.loaded = true;
                    root.importNote = imp.unsupported?.length ? "Not imported: " + imp.unsupported.join(", ") : "";
                    root.saveSoon(true);
                } catch (e) {
                    // the next change overwrites the file, so what is in it is kept next to it
                    console.warn("HyprConf: could not read", root.target, "- a copy stays in", root.target + ".damaged:", e);
                    root.run(["cp", root.target, root.target + ".damaged"]);
                    root.loaded = true;
                }
            }
        }
    }
    property string importNote: ""

    // live values from Hyprland
    function refreshCurrent(): void {
        cur.running = true;
    }
    Process {
        id: cur
        command: [Quickshell.shellPath("scripts/hypr-current.py")]
        stdout: StdioCollector {
            onStreamFinished: {
                try { root.current = JSON.parse(text); } catch (e) {}
            }
        }
    }

    FileView {
        path: Quickshell.shellPath("data/hypr-options.json")
        onLoaded: root.schema = JSON.parse(text())
    }

    function run(cmd: var): void {
        runner.createObject(root, { command: cmd });
    }
    Component {
        id: runner
        Process {
            running: true
            onExited: destroy()
        }
    }

    Component.onCompleted: refreshCurrent()
}
