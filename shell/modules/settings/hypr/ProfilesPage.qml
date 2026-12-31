pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import qs
import qs.components
import qs.components.settings
import qs.services

// Profiles: named snapshots of everything on the Hyprland settings pages (HyprConf.d without
// "profiles"): options, animations, curves, monitors, keybinds, rules, environment, startup apps.
// Save / load / rename / duplicate / update / delete, plus importing settings from a Hyprland Lua
// file (read by scripts/hypr-import.lua, which never applies anything itself).
// "Current" marks a profile whose snapshot is exactly the current settings, so it is never stale.
// Adapted from HyprMod (GPL-3.0).
ColumnLayout {
    id: page
    spacing: 12

    // ── profiles ────────────────────────────────────────
    readonly property var profiles: HyprConf.d.profiles ?? ({})
    readonly property var profileNames: names()
    readonly property var currentSnap: {
        const s = Object.assign({}, HyprConf.d);
        delete s.profiles;
        return s;
    }
    readonly property string curSig: canon(currentSnap)
    readonly property var sigs: {
        const m = Object.create(null);
        for (const n of profileNames)
            // a profile from an older version has no `shortcuts`
            m[n] = canon(Object.assign({ shortcuts: {} }, profiles[n]));
        return m;
    }
    readonly property string matchName: profileNames.find(n => sigs[n] === curSig) ?? ""
    readonly property bool currentEmpty: total(currentSnap) === 0
    property bool refreshPending: false

    // case-insensitive by name
    function names() {
        return Object.keys(profiles).sort((a, b) => a.toLowerCase().localeCompare(b.toLowerCase()) || a.localeCompare(b));
    }
    function has(n) {
        return Object.prototype.hasOwnProperty.call(profiles, n);
    }
    // JSON with object keys sorted (arrays keep their order): equal text = equal settings
    function canon(v) {
        if (Array.isArray(v))
            return "[" + v.map(x => canon(x)).join(",") + "]";
        if (v !== null && typeof v === "object")
            return "{" + Object.keys(v).sort().map(k => JSON.stringify(k) + ":" + canon(v[k])).join(",") + "}";
        return JSON.stringify(v) ?? "null";
    }
    function counts(s) {
        const len = a => Array.isArray(a) ? a.length : 0;
        const o = s ? s.options : null;
        return {
            options: o && typeof o === "object" ? Object.keys(o).length : 0,
            keybinds: len(s?.binds) + len(s?.unbinds) + Object.keys(s?.shortcuts ?? {}).length,
            rules: len(s?.windowRules) + len(s?.layerRules) + len(s?.workspaceRules),
            monitors: len(s?.monitors),
            animations: len(s?.animations) + len(s?.curves),
            startup: len(s?.autostart) + len(s?.env)
        };
    }
    function total(s) {
        const c = counts(s);
        return c.options + c.keybinds + c.rules + c.monitors + c.animations + c.startup;
    }
    function summary(s) {
        const c = counts(s);
        const parts = [];
        const add = (n, one, many) => {
            if (n > 0)
                parts.push(n + " " + (n === 1 ? one : many));
        };
        add(c.options, "option", "options");
        add(c.keybinds, "keybind", "keybinds");
        add(c.rules, "rule", "rules");
        add(c.monitors, "monitor", "monitors");
        add(c.animations, "animation", "animations");
        add(c.startup, "startup item", "startup items");
        return parts.length ? parts.join(" · ") : "No customizations";
    }
    // "" = fine (an empty name only disables the button)
    function nameError(t, except) {
        const n = t.trim();
        if (n === "")
            return "";
        if (n === "__proto__")
            return "This name can't be used";
        const low = n.toLowerCase();
        if (profileNames.some(x => x !== except && x.toLowerCase() === low))
            return "A profile with this name already exists";
        return "";
    }
    function copyName(n) {
        const taken = profileNames.map(x => x.toLowerCase());
        let c = n + " (copy)";
        for (let i = 2; taken.includes(c.toLowerCase()); i++)
            c = n + " (copy " + i + ")";
        return c;
    }

    // ── actions ─────────────────────────────────────────
    function openSave(fromImport, preset) {
        saveDlg.fromImport = fromImport;
        saveDlg.open();
        saveName.reset(preset);
    }
    function askLoad(n) {
        loadDlg.target = n;
        loadDlg.open();
    }
    function askRename(n) {
        renameDlg.target = n;
        renameDlg.open();
        renameName.reset(n);
    }
    function askUpdate(n) {
        updateDlg.target = n;
        updateDlg.open();
    }
    function askDelete(n) {
        deleteDlg.target = n;
        deleteDlg.open();
    }
    function duplicate(n) {
        if (!HyprConf.loaded || !has(n))
            return;
        const c = copyName(n);
        HyprConf.update(x => {
            x.profiles[c] = JSON.parse(JSON.stringify(x.profiles[n]));
        });
        say("Duplicated as “" + c + "”");
    }

    // short confirmation under the first card
    property bool flash: false
    property string flashText: ""
    function say(t) {
        flashText = t;
        flash = true;
        flashTimer.restart();
    }
    Timer {
        id: flashTimer
        interval: 2500
        onTriggered: page.flash = false
    }

    // a loaded profile may leave options unset: re-read Hyprland's live values after the reload
    Connections {
        target: Hyprland
        function onRawEvent(e) {
            if (e.name === "configreloaded" && page.refreshPending) {
                page.refreshPending = false;
                HyprConf.refreshCurrent();
            }
        }
    }

    // ── import ──────────────────────────────────────────
    property var imp: null              // { data, unsupported, error, file }
    property string impFile: ""
    property string impFailed: ""
    property string impDone: ""
    property int readState: 0           // 0 idle, 1 reading, 2 got output
    property int stoppedTicks: 0
    // what Apply would do, worked out by merging into a copy of the current settings
    readonly property var impReport: imp ? mergeInto(JSON.parse(JSON.stringify(HyprConf.d)), JSON.parse(JSON.stringify(imp.data))) : null
    readonly property var impRows: impReport ? reportRows(impReport) : []
    readonly property int impTotal: impRows.reduce((t, r) => t + r.n, 0)
    readonly property int impChanges: impReport ? Object.keys(impReport).reduce((t, k) => t + impReport[k].n - impReport[k].same, 0) : 0
    readonly property bool canApply: HyprConf.loaded && imp !== null && imp.error === "" && (impChanges > 0 || (impReport?.binds.replaced ?? 0) > 0)

    function expandPath(p) {
        const home = Quickshell.env("HOME") ?? "";
        if (p === "~")
            return home;
        if (p.startsWith("~/"))
            return home + p.slice(1);
        return p;
    }
    function baseName(p) {
        return String(p ?? "").split("/").pop().replace(/\.lua$/i, "");
    }
    function readImport() {
        const raw = pathBox.value.trim();
        if (raw === "" || importProc.running)
            return;
        const p = expandPath(raw);
        imp = null;
        impDone = "";
        impFailed = "";
        if (!p.startsWith("/")) {
            impFailed = "Use a full path, starting with / or ~/.";
            return;
        }
        impFile = p;
        stoppedTicks = 0;
        readState = 1;
        importProc.command = ["lua5.4", Quickshell.shellPath("scripts/hypr-import.lua"), p];
        importProc.running = true;
    }
    function parseImport(text) {
        if (readState !== 1)
            return;
        readState = 2;
        let raw = null;
        try {
            raw = JSON.parse(text);
        } catch (e) {
            raw = null;
        }
        if (!raw || typeof raw !== "object" || Array.isArray(raw)) {
            impFailed = "Could not read the file (is lua5.4 installed?)";
            return;
        }
        impFailed = "";
        const x = normalizeImport(raw);
        x.file = impFile;
        imp = x;
    }
    function clearImport() {
        imp = null;
        impFailed = "";
        impDone = "";
    }
    // The importer flattens tables into "a:b:c" keys; put them back in the shape HyprConf writes.
    function normalizeImport(raw) {
        const isObj = v => v !== null && typeof v === "object" && !Array.isArray(v);
        const arr = v => Array.isArray(v) ? v : [];
        const unsupported = arr(raw.unsupported).map(u => String(u));

        // (a) an empty Lua table comes out as [] (options itself, and empty sub-tables)
        const src = isObj(raw.options) ? raw.options : {};
        const o = {};
        for (const k of Object.keys(src)) {
            if (Array.isArray(src[k]) && src[k].length === 0) {
                unsupported.push("empty table for " + k);
                continue;
            }
            o[k.replace(/\./g, ":")] = src[k];
        }
        // (b) gradients { colors = {...}, angle = n } were split into "<k>:colors" and "<k>:angle"
        for (const k of Object.keys(o)) {
            if (!k.endsWith(":colors") || !Array.isArray(o[k]))
                continue;
            const base = k.slice(0, -7);
            const g = { colors: o[k] };
            if (typeof o[base + ":angle"] === "number") {
                g.angle = o[base + ":angle"];
                delete o[base + ":angle"];
            }
            delete o[k];
            o[base] = g;
        }
        // (c) CSS gaps { top, right, bottom, left } were split into "<k>:top" ...
        for (const base of ["general:gaps_in", "general:gaps_out", "general:float_gaps"]) {
            const g = {};
            for (const side of ["top", "right", "bottom", "left"]) {
                const sk = base + ":" + side;
                if (Object.prototype.hasOwnProperty.call(o, sk)) {
                    g[side] = o[sk];
                    delete o[sk];
                }
            }
            const sides = Object.keys(g);
            if (!sides.length)
                continue;
            // all four sides equal = the plain integer form (an integer means all sides)
            o[base] = sides.length === 4 && sides.every(s => g[s] === g.top) ? g.top : g;
        }
        // (d) vec2 written as { x = .., y = .. }
        for (const k of Object.keys(o)) {
            const v = o[k];
            if (isObj(v) && Object.keys(v).length === 2 && typeof v.x === "number" && typeof v.y === "number")
                o[k] = [v.x, v.y];
        }
        // (e) the schema's spelling of the key ("general:col:active_border" -> "general:col.active_border")
        const bySchema = {};
        for (const s of Object.keys(HyprConf.optionsByKey))
            bySchema[s.replace(/\./g, ":")] = s;
        const options = {};
        for (const k of Object.keys(o))
            options[bySchema[k] ?? k] = o[k];

        const binds = [];
        for (const b of arr(raw.binds)) {
            if (!isObj(b) || typeof b.keys !== "string" || !isObj(b.dispatcher) || typeof b.dispatcher.name !== "string" || b.dispatcher.name === "") {
                unsupported.push("bind " + (isObj(b) && typeof b.keys === "string" ? b.keys : "?") + " has no dispatcher");
                continue;
            }
            binds.push({
                keys: b.keys,
                dispatcher: { name: b.dispatcher.name, args: arr(b.dispatcher.args) },
                flags: isObj(b.flags) ? b.flags : {}
            });
        }
        const data = {
            options: options,
            env: arr(raw.env).filter(e => isObj(e) && e.name).map(e => ({ name: String(e.name), value: String(e.value ?? "") })),
            curves: arr(raw.curves).filter(c => isObj(c) && typeof c.name === "string").map(c => ({ name: c.name, spec: c.spec })),
            animations: arr(raw.animations).filter(a => isObj(a) && typeof a.leaf === "string"),
            monitors: arr(raw.monitors).filter(m => isObj(m)),
            binds: binds,
            unbinds: arr(raw.unbinds).filter(u => typeof u === "string"),
            windowRules: arr(raw.windowRules).filter(r => isObj(r)),
            layerRules: arr(raw.layerRules).filter(r => isObj(r)),
            workspaceRules: arr(raw.workspaceRules).filter(r => isObj(r)),
            autostart: arr(raw.autostart).filter(a => isObj(a) && typeof a.cmd === "string" && a.cmd !== "").map(a => ({ cmd: a.cmd, enabled: true }))
        };
        return { data: data, unsupported: unsupported, error: raw.error ? String(raw.error) : "" };
    }
    // Merge imported settings into n (a copy of HyprConf.d). The imported value wins; nothing is
    // duplicated. Returns per list: n imported, added, replaced (existing entries changed or
    // dropped) and same (already there, nothing changes).
    function mergeInto(n, x) {
        const r = {};
        const cat = k => (r[k] = { n: 0, added: 0, replaced: 0, same: 0 });
        if (n.options === null || typeof n.options !== "object" || Array.isArray(n.options))
            n.options = {};
        for (const k of ["env", "curves", "animations", "monitors", "binds", "unbinds", "windowRules", "layerRules", "workspaceRules", "autostart"])
            if (!Array.isArray(n[k]))
                n[k] = [];
        const own = (o, k) => Object.prototype.hasOwnProperty.call(o, k);
        const live = e => e.enabled !== false;

        let c = cat("options");
        for (const k of Object.keys(x.options)) {
            c.n++;
            if (!own(n.options, k))
                c.added++;
            else if (canon(n.options[k]) === canon(x.options[k]))
                c.same++;
            else
                c.replaced++;
            n.options[k] = x.options[k];
        }
        // same key -> replace, else add
        const upsert = (cc, list, item, same, next) => {
            cc.n++;
            const i = list.findIndex(same);
            if (i < 0) {
                list.push(item);
                cc.added++;
                return;
            }
            const v = next(list[i]);
            if (canon(v) === canon(list[i]))
                cc.same++;
            else
                cc.replaced++;
            list[i] = v;
        };
        c = cat("env");
        for (const e of x.env)
            upsert(c, n.env, e, o => o.name === e.name, o => Object.assign({}, o, { value: e.value }));
        c = cat("curves");
        for (const v of x.curves)
            upsert(c, n.curves, v, o => o.name === v.name, o => Object.assign({}, o, { spec: v.spec }));
        c = cat("animations");
        for (const a of x.animations)
            upsert(c, n.animations, a, o => o.leaf === a.leaf, () => a);
        c = cat("monitors");
        for (const m of x.monitors)
            upsert(c, n.monitors, m, o => o.output === m.output, () => m);

        // keybinds: drop every existing bind on the same keys, then add the imported ones
        c = cat("binds");
        const norm = s => String(s).toUpperCase().replace(/\s+/g, "");
        const core = b => canon({ keys: norm(b.keys), dispatcher: b.dispatcher, flags: b.flags ?? {} });
        const keys = x.binds.map(b => norm(b.keys));
        const old = n.binds.filter(b => keys.includes(norm(b.keys)));
        n.binds = n.binds.filter(b => !keys.includes(norm(b.keys)));
        for (const b of x.binds) {
            c.n++;
            // an identical, enabled bind is kept as it is (keeps its description)
            const i = old.findIndex(o => live(o) && core(o) === core(b));
            if (i >= 0) {
                n.binds.push(old[i]);
                old.splice(i, 1);
                c.same++;
            } else {
                n.binds.push(b);
                c.added++;
            }
        }
        c.replaced = old.length;

        c = cat("unbinds");
        for (const u of x.unbinds) {
            c.n++;
            if (n.unbinds.includes(u)) {
                c.same++;
            } else {
                n.unbinds.push(u);
                c.added++;
            }
        }
        // rules: same name -> replace; an identical rule -> skip; else add
        for (const list of ["windowRules", "layerRules", "workspaceRules"]) {
            c = cat(list);
            for (const rule of x[list]) {
                c.n++;
                const sig = canon(HyprConf.strip(rule));
                const i = rule.name ? n[list].findIndex(e => e.name === rule.name) : -1;
                if (i >= 0) {
                    if (live(n[list][i]) && canon(HyprConf.strip(n[list][i])) === sig) {
                        c.same++;
                    } else {
                        n[list][i] = rule;
                        c.replaced++;
                    }
                } else if (n[list].some(e => canon(HyprConf.strip(e)) === sig)) {
                    c.same++;
                } else {
                    n[list].push(rule);
                    c.added++;
                }
            }
        }
        c = cat("autostart");
        for (const a of x.autostart) {
            c.n++;
            if (n.autostart.some(e => e.cmd === a.cmd)) {
                c.same++;
            } else {
                n.autostart.push({ cmd: a.cmd, enabled: true });
                c.added++;
            }
        }
        return r;
    }
    function reportRows(r) {
        const defs = [["options", "Options"], ["env", "Environment variables"], ["curves", "Curves"], ["animations", "Animations"], ["monitors", "Monitors"], ["binds", "Keybinds"], ["unbinds", "Unbinds"], ["windowRules", "Window rules"], ["layerRules", "Layer rules"], ["workspaceRules", "Workspace rules"], ["autostart", "Startup commands"]];
        const rows = [];
        for (const def of defs) {
            const k = def[0];
            const c = r[k];
            if (!c || c.n === 0)
                continue;
            const parts = [];
            if (c.added)
                parts.push(c.added + " new");
            if (c.replaced)
                parts.push(k === "binds" ? "replaces " + c.replaced + " existing on the same keys"
                         : c.replaced + (k === "options" ? " different from your current value" + (c.replaced === 1 ? "" : "s") : " replace existing"));
            if (c.same)
                parts.push(c.same + (k === "options" ? " unchanged" : " already there"));
            rows.push({ label: def[1], n: c.n, sub: parts.join(" · ") });
        }
        return rows;
    }
    function applyImport() {
        if (!canApply)
            return;
        const data = JSON.parse(JSON.stringify(imp.data));
        const n = impChanges;
        HyprConf.update(x => page.mergeInto(x, data));
        refreshPending = true;
        imp = null;
        impDone = "Imported " + n + (n === 1 ? " setting" : " settings") + ".";
        say("Imported " + n + (n === 1 ? " setting" : " settings"));
    }

    Process {
        id: importProc
        stdout: StdioCollector {
            onStreamFinished: page.parseImport(text)
        }
    }
    // no output at all (e.g. lua5.4 missing): give up once the process has stopped for a moment
    Timer {
        interval: 400
        repeat: true
        running: page.readState === 1
        onTriggered: {
            if (importProc.running) {
                page.stoppedTicks = 0;
            } else if (++page.stoppedTicks >= 2) {
                page.readState = 0;
                page.impFailed = "Could not read the file (is lua5.4 installed?)";
            }
        }
    }

    // ── current settings ────────────────────────────────
    SGroup {
        SRow {
            label: "Current settings"
            sub: !HyprConf.loaded ? "Loading…"
                 : (page.matchName ? "Saved as “" + page.matchName + "”" : "Not saved in a profile yet") + " · " + page.summary(page.currentSnap)
            Row {
                spacing: 14
                Dna {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: HyprConf.loaded
                    sig: page.curSig
                }
                SButton {
                    anchors.verticalCenter: parent.verticalCenter
                    icon: "bookmark_add"
                    text: "Save as profile"
                    primary: true
                    enabled: HyprConf.loaded
                    onClicked: page.openSave(false, "")
                }
            }
        }
    }

    // scope hint; cross-fades with the confirmation of the last action
    Item {
        Layout.fillWidth: true
        Layout.leftMargin: 14
        Layout.rightMargin: 14
        implicitHeight: Math.max(scopeHint.implicitHeight, flashRow.implicitHeight)
        Txt {
            id: scopeHint
            width: parent.width
            text: "Profiles hold everything set on these Settings pages, not your hand-written hyprland.lua."
            font.pixelSize: 11
            color: Theme.subtext
            wrapMode: Text.WordWrap
            elide: Text.ElideNone
            opacity: page.flash ? 0 : 1
            Behavior on opacity { Anim { spring: false } }
        }
        Row {
            id: flashRow
            spacing: 6
            opacity: page.flash ? 1 : 0
            visible: opacity > 0
            Behavior on opacity { Anim { spring: false } }
            Icon { anchors.verticalCenter: parent.verticalCenter; text: "check_circle"; size: 16; fill: 1; color: Theme.primary }
            Txt {
                anchors.verticalCenter: parent.verticalCenter
                width: Math.min(implicitWidth, flashRow.parent.width - 22)
                text: page.flashText
                font.pixelSize: 12
                font.weight: Font.DemiBold
            }
        }
    }

    // ── saved profiles ──────────────────────────────────
    SGroup {
        title: "Saved profiles"
        Repeater {
            model: page.profileNames
            ProfileRow {}
        }
        Item {
            visible: page.profileNames.length === 0
            Layout.fillWidth: true
            implicitHeight: emptyRow.implicitHeight + 24
            RowLayout {
                id: emptyRow
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: 14
                anchors.rightMargin: 14
                spacing: 12
                Icon { text: "bookmarks"; size: 22; color: Theme.subtext }
                Txt {
                    Layout.fillWidth: true
                    text: "No profiles yet. Save your current settings to switch back to them later."
                    color: Theme.subtext
                    wrapMode: Text.WordWrap
                    elide: Text.ElideNone
                }
                SButton { text: "Save current"; icon: "bookmark_add"; enabled: HyprConf.loaded; onClicked: page.openSave(false, "") }
            }
        }
    }

    // ── import ──────────────────────────────────────────
    SGroup {
        title: "Import"
        SRow {
            visible: HyprConf.importNote !== ""
            label: "From the first import"
            sub: HyprConf.importNote
            Icon { text: "info"; size: 20; color: Theme.subtext }
        }
        SRow {
            label: "Import from file"
            sub: "A Hyprland Lua file, for example another Hyprland setup's settings. Nothing is applied until you press Apply, but the file's own Lua code still runs while it is read, so only import files you trust."
        }
        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 14
            Layout.rightMargin: 14
            Layout.bottomMargin: 10
            spacing: 8
            NameBox {
                id: pathBox
                Layout.fillWidth: true
                mono: true
                placeholder: "~/.config/hypr/hyprland.lua"
                onSubmitted: page.readImport()
            }
            SButton {
                text: importProc.running ? "Reading…" : "Read"
                icon: "upload_file"
                enabled: pathBox.value.trim() !== "" && !importProc.running
                onClicked: page.readImport()
            }
        }

        Txt {
            visible: page.imp !== null && page.impTotal > 0
            Layout.fillWidth: true
            Layout.leftMargin: 18
            Layout.rightMargin: 18
            text: "Found in " + (page.imp?.file ?? "")
            font.pixelSize: 12
            font.weight: Font.DemiBold
            color: Theme.subtext
        }
        Repeater {
            model: page.impRows
            SRow {
                id: impRow
                required property var modelData
                label: modelData.label
                sub: modelData.sub
                Txt {
                    text: String(impRow.modelData.n)
                    font.pixelSize: 15
                    font.weight: Font.DemiBold
                    font.features: { "tnum": 1 }
                    color: Theme.primary
                }
            }
        }

        ColumnLayout {
            visible: page.imp !== null || page.impFailed !== "" || page.impDone !== ""
            Layout.fillWidth: true
            Layout.leftMargin: 14
            Layout.rightMargin: 14
            Layout.topMargin: 2
            Layout.bottomMargin: 12
            spacing: 8
            Txt {
                visible: page.impFailed !== ""
                Layout.fillWidth: true
                text: page.impFailed
                font.pixelSize: 12
                color: Theme.error
                wrapMode: Text.WordWrap
                elide: Text.ElideNone
            }
            Row {
                visible: page.impDone !== "" && page.imp === null
                spacing: 6
                Icon { anchors.verticalCenter: parent.verticalCenter; text: "check_circle"; size: 16; fill: 1; color: Theme.primary }
                Txt { anchors.verticalCenter: parent.verticalCenter; text: page.impDone; font.pixelSize: 12 }
            }
            Txt {
                visible: page.imp !== null && page.imp.error !== ""
                Layout.fillWidth: true
                text: "The file stopped with an error: " + (page.imp?.error ?? "")
                      + (page.impTotal > 0 ? " Only what was read before the error is listed above; fix the file to import it." : "")
                font.pixelSize: 12
                color: Theme.error
                wrapMode: Text.WordWrap
                elide: Text.ElideNone
            }
            Txt {
                visible: page.imp !== null && page.imp.unsupported.length > 0
                Layout.fillWidth: true
                text: "Not imported: " + (page.imp?.unsupported ?? []).join(", ")
                font.pixelSize: 12
                color: Theme.subtext
                wrapMode: Text.WordWrap
                elide: Text.ElideNone
            }
            Txt {
                visible: page.imp !== null && page.imp.error === "" && page.impTotal === 0
                Layout.fillWidth: true
                text: "No Hyprland settings found in this file."
                font.pixelSize: 12
                color: Theme.subtext
                wrapMode: Text.WordWrap
                elide: Text.ElideNone
            }
            Txt {
                visible: page.imp !== null && page.imp.error === "" && page.impTotal > 0 && !page.canApply && HyprConf.loaded
                Layout.fillWidth: true
                text: "Everything in this file is already in your settings."
                font.pixelSize: 12
                color: Theme.subtext
                wrapMode: Text.WordWrap
                elide: Text.ElideNone
            }
            Txt {
                visible: page.canApply && page.matchName === "" && !page.currentEmpty
                Layout.fillWidth: true
                text: "Your current settings are not saved in a profile. Save them first if you want to be able to go back."
                font.pixelSize: 12
                color: Theme.subtext
                wrapMode: Text.WordWrap
                elide: Text.ElideNone
            }
            RowLayout {
                visible: page.imp !== null
                spacing: 8
                SButton {
                    text: "Apply"
                    icon: "download_done"
                    primary: true
                    enabled: page.canApply
                    onClicked: page.applyImport()
                }
                SButton {
                    text: "Save as profile"
                    icon: "bookmark_add"
                    enabled: HyprConf.loaded && page.imp !== null && page.imp.error === "" && page.impTotal > 0
                    onClicked: page.openSave(true, page.baseName(page.imp?.file))
                }
                SButton { text: "Clear"; onClicked: page.clearImport() }
                Item { Layout.fillWidth: true }
            }
        }
    }

    // ── dialogs ─────────────────────────────────────────
    SDialog {
        id: saveDlg
        property bool fromImport: false
        readonly property string err: page.nameError(saveName.value, "")
        title: fromImport ? "Save the import as a profile" : "Save current settings"
        acceptText: "Save"
        canAccept: saveName.value.trim() !== "" && err === "" && HyprConf.loaded && (!fromImport || page.imp !== null)
        NameBox {
            id: saveName
            Layout.fillWidth: true
            placeholder: "Profile name"
            onSubmitted: {
                if (saveDlg.canAccept) {
                    saveDlg.accepted();
                    saveDlg.close();
                }
            }
            onCancelled: {
                saveDlg.rejected();
                saveDlg.close();
            }
        }
        Txt { visible: saveDlg.err !== ""; text: saveDlg.err; font.pixelSize: 12; color: Theme.error }
        Txt {
            Layout.fillWidth: true
            text: saveDlg.fromImport
                  ? "Saves the settings read from " + page.baseName(page.imp?.file) + " as a profile, without applying them: " + page.summary(page.imp?.data) + "."
                  : "Saves options, animations, monitors, keybinds, rules, environment and startup apps."
            font.pixelSize: 12
            color: Theme.subtext
            wrapMode: Text.WordWrap
            elide: Text.ElideNone
        }
        onAccepted: {
            const name = saveName.value.trim();
            if (name === "" || page.nameError(name, "") !== "" || !HyprConf.loaded)
                return;
            if (fromImport) {
                if (!page.imp)
                    return;
                const data = JSON.parse(JSON.stringify(page.imp.data));
                HyprConf.update(n => {
                    const s = HyprConf.empty();
                    delete s.profiles;
                    n.profiles = n.profiles ?? {};
                    n.profiles[name] = Object.assign(s, data);
                });
                page.say("Saved the import as “" + name + "”");
            } else {
                HyprConf.saveProfile(name);
                page.say("Saved “" + name + "”");
            }
        }
    }

    SDialog {
        id: renameDlg
        property string target
        readonly property string err: page.nameError(renameName.value, target)
        title: "Rename profile"
        acceptText: "Rename"
        canAccept: renameName.value.trim() !== "" && err === "" && HyprConf.loaded
        NameBox {
            id: renameName
            Layout.fillWidth: true
            placeholder: "Profile name"
            onSubmitted: {
                if (renameDlg.canAccept) {
                    renameDlg.accepted();
                    renameDlg.close();
                }
            }
            onCancelled: {
                renameDlg.rejected();
                renameDlg.close();
            }
        }
        Txt { visible: renameDlg.err !== ""; text: renameDlg.err; font.pixelSize: 12; color: Theme.error }
        onAccepted: {
            const old = target;
            const nn = renameName.value.trim();
            // same name: nothing to do (assign-then-delete would delete the profile)
            if (nn === "" || nn === old || !page.has(old) || page.nameError(nn, old) !== "")
                return;
            HyprConf.update(n => {
                n.profiles[nn] = n.profiles[old];
                delete n.profiles[old];
            });
            page.say("Renamed to “" + nn + "”");
        }
    }

    SDialog {
        id: loadDlg
        property string target
        title: "Load “" + target + "”?"
        acceptText: "Load"
        canAccept: HyprConf.loaded && page.has(target)
        Txt {
            Layout.fillWidth: true
            text: "Your current Hyprland settings (options, animations, monitors, keybinds, rules, environment, startup apps) are replaced by this profile and Hyprland reloads."
            wrapMode: Text.WordWrap
            elide: Text.ElideNone
        }
        Txt {
            Layout.fillWidth: true
            text: "This profile: " + page.summary(page.profiles[loadDlg.target])
            font.pixelSize: 12
            color: Theme.subtext
            wrapMode: Text.WordWrap
            elide: Text.ElideNone
        }
        Txt {
            visible: page.matchName === "" && !page.currentEmpty
            Layout.fillWidth: true
            text: "Your current settings are not saved in any profile. Cancel and save them first if you want to keep them."
            font.pixelSize: 12
            color: Theme.error
            wrapMode: Text.WordWrap
            elide: Text.ElideNone
        }
        onAccepted: {
            if (!page.has(target) || !HyprConf.loaded)
                return;
            page.refreshPending = true;
            HyprConf.loadProfile(target);
            page.say("Loaded “" + target + "”");
        }
    }

    SDialog {
        id: updateDlg
        property string target
        title: "Update “" + target + "”?"
        acceptText: "Update"
        canAccept: HyprConf.loaded && page.has(target)
        Txt {
            Layout.fillWidth: true
            text: "Replace this profile with your current settings."
            wrapMode: Text.WordWrap
            elide: Text.ElideNone
        }
        Txt {
            Layout.fillWidth: true
            text: "In the profile now: " + page.summary(page.profiles[updateDlg.target]) + "\nCurrent settings: " + page.summary(page.currentSnap)
            font.pixelSize: 12
            color: Theme.subtext
            wrapMode: Text.WordWrap
            elide: Text.ElideNone
        }
        onAccepted: {
            if (!page.has(target) || !HyprConf.loaded)
                return;
            HyprConf.saveProfile(target);
            page.say("Updated “" + target + "”");
        }
    }

    SDialog {
        id: deleteDlg
        property string target
        title: "Delete profile?"
        acceptText: "Delete"
        canAccept: HyprConf.loaded && page.has(target)
        Txt {
            Layout.fillWidth: true
            text: "“" + deleteDlg.target + "” will be permanently deleted."
            wrapMode: Text.WordWrap
            elide: Text.ElideNone
        }
        onAccepted: {
            if (!page.has(target) || !HyprConf.loaded)
                return;
            HyprConf.deleteProfile(target);
            page.say("Deleted “" + target + "”");
        }
    }

    // ── components ──────────────────────────────────────
    component ProfileRow: SRow {
        id: pr
        required property string modelData
        readonly property bool isCurrent: (page.sigs[modelData] ?? "") === page.curSig
        // what the hovered button does, shown in place of the summary
        readonly property string hint: bRename.hot ? "Rename"
                                     : bCopy.hot ? "Duplicate as “" + page.copyName(modelData) + "”"
                                     : bUpdate.hot ? "Replace with your current settings"
                                     : bDelete.hot ? "Delete" : ""
        label: modelData
        sub: hint !== "" ? hint : page.summary(page.profiles[modelData])

        Row {
            spacing: 4
            Dna {
                anchors.verticalCenter: parent.verticalCenter
                sig: page.sigs[pr.modelData] ?? ""
            }
            Item { width: 10; height: 1 }
            Rectangle {
                visible: pr.isCurrent
                anchors.verticalCenter: parent.verticalCenter
                width: curLabel.implicitWidth + 18
                height: 24
                radius: 12
                color: Theme.primaryContainer
                Txt {
                    id: curLabel
                    anchors.centerIn: parent
                    text: "Current"
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                    color: Theme.primaryContainerText
                }
            }
            SButton {
                visible: !pr.isCurrent
                anchors.verticalCenter: parent.verticalCenter
                text: "Load"
                enabled: HyprConf.loaded
                onClicked: page.askLoad(pr.modelData)
            }
            RowIcon {
                id: bRename
                anchors.verticalCenter: parent.verticalCenter
                icon: "edit"
                enabled: HyprConf.loaded
                onClicked: page.askRename(pr.modelData)
            }
            RowIcon {
                id: bCopy
                anchors.verticalCenter: parent.verticalCenter
                icon: "content_copy"
                enabled: HyprConf.loaded
                onClicked: page.duplicate(pr.modelData)
            }
            RowIcon {
                id: bUpdate
                anchors.verticalCenter: parent.verticalCenter
                icon: "save"
                enabled: HyprConf.loaded && !pr.isCurrent
                onClicked: page.askUpdate(pr.modelData)
            }
            RowIcon {
                id: bDelete
                anchors.verticalCenter: parent.verticalCenter
                icon: "delete"
                enabled: HyprConf.loaded
                onClicked: page.askDelete(pr.modelData)
            }
        }
    }

    component RowIcon: IconButton {
        readonly property bool hot: hov.hovered
        size: 30
        iconSize: 18
        opacity: enabled ? 1 : 0.35
        HoverHandler { id: hov }
    }

    // fingerprint of a snapshot: 16 bars from the MD5 of its canonical JSON (equal bars = equal settings)
    component Dna: Row {
        id: dna
        property string sig
        readonly property string hash: Qt.md5(sig)
        readonly property real hue: parseInt(hash.slice(0, 2), 16) / 255
        spacing: 2
        Repeater {
            model: 16
            Item {
                id: cell
                required property int index
                width: 3
                height: 20
                Rectangle {
                    anchors.centerIn: parent
                    width: 3
                    radius: 1.5
                    height: Math.max(3, 20 * parseInt(dna.hash.substr(cell.index * 2, 2), 16) / 255)
                    color: Qt.hsla((dna.hue + cell.index / 48) % 1, 0.6, Theme.light ? 0.42 : 0.66, 1)
                    Behavior on height { Anim {} }
                }
            }
        }
    }

    // text box that exposes what is typed right away (SField only commits on Enter / focus loss)
    component NameBox: Rectangle {
        id: nb
        property alias value: ti.text
        property bool mono: false
        property string placeholder
        signal submitted()
        signal cancelled()
        function reset(t) {
            ti.text = t ?? "";
            ti.selectAll();
            ti.forceActiveFocus();
        }
        implicitWidth: 260
        implicitHeight: SLook.control
        radius: SLook.radius
        color: SLook.field
        border.width: ti.activeFocus ? 1 : 0
        border.color: Theme.primary
        TextInput {
            SoftType {}
            id: ti
            anchors.fill: parent
            anchors.leftMargin: 10
            anchors.rightMargin: 10
            verticalAlignment: TextInput.AlignVCenter
            color: Theme.text
            selectionColor: Theme.primary
            selectedTextColor: Theme.primaryText
            font.family: nb.mono ? Config.s.monoFont : Config.s.font
            font.pixelSize: 13
            clip: true
            selectByMouse: true
            Keys.onReturnPressed: nb.submitted()
            Keys.onEnterPressed: nb.submitted()
            Keys.onEscapePressed: nb.cancelled()
            Txt {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width
                visible: !ti.text && !ti.activeFocus
                text: nb.placeholder
                color: Theme.subtext
                font.family: nb.mono ? Config.s.monoFont : Config.s.font
            }
        }
    }
}
