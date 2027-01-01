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
import "monitors"
import "monitors/model.js" as Model
import "monitors/labels.js" as Labels

// Settings > Monitors. Adapted from HyprMod (GPL-3.0).
// - Live data: `hyprctl -j monitors all`. Saved data: HyprConf.d.monitors, one HL.MonitorSpec table per
//   entry (field names from /usr/share/hypr/stubs/hl.meta.lua), written as hl.monitor({...}).
// - Edits are staged in `drafts` (one per connected output) and written together by Apply, which saves,
//   regenerates the Lua file and reloads Hyprland. A 15 s "Keep these display settings?" countdown then
//   puts the previous monitor list back unless you keep it.
// - Saved entries for outputs that are not connected (and the catch-all output "") are kept untouched.
// - Brightness (DDC/CI) goes through the Displays service; it is not part of Apply.
// - Main monitor (wiki FAQ "Fullscreen applications/Steam Games open with secondary monitor's resolution"):
//   Hyprland has no primary flag. X11/XWayland apps use xrandr's primary output, set at startup with
//   `xrandr --output NAME --primary` (an autostart entry), plus a workspace rule that opens workspace 1
//   on that monitor. Saved at once.
// The parts are in monitors/: model.js and labels.js (data and texts) and the card, canvas, brightness,
// note and dialog files.
ColumnLayout {
    id: page
    spacing: 12

    // ── live + saved data ───────────────────────────────
    property var live: []                  // hyprctl -j monitors all, sorted by name
    property bool liveLoaded: false
    property bool refreshAgain: false
    readonly property var savedMons: Array.isArray(HyprConf.d.monitors) ? HyprConf.d.monitors : []

    // ── staged edits ────────────────────────────────────
    // draft: { name, enabled, mode, x, y, posKeyword, scale, transform, mirror, bitdepth, cm, vrr, hdr{}, byDesc, removed }
    property var drafts: []
    property var base: []                  // the drafts as built from saved + live (what "changed" compares to)
    property int nCards: 0                 // delegate count; only changes when the number of monitors changes
    property var notes: ({})               // name -> short note (e.g. a scale that was snapped)
    property int dragIdx: -1
    property var frozen: null              // canvas fit held still while dragging
    signal discarded(int i)                // the drafts of card i (-1: of every card) went back to the saved values

    // ── confirm flow ────────────────────────────────────
    property bool pending: false
    property var prev: null                // monitors array before Apply
    property int countdown: 0
    property string changeText: ""

    // ── derived ─────────────────────────────────────────
    readonly property bool dirty: Model.canon(drafts) !== Model.canon(base)
    readonly property var built: Model.buildMonitors(drafts, base, savedMons, live)
    readonly property bool builtDiffers: Model.canon(built) !== Model.canon(savedMons)
    readonly property int enabledCount: drafts.filter(d => d && d.enabled).length
    readonly property var activeIdx: drafts.map((d, i) => i).filter(i => page.drafts[i].enabled && !page.drafts[i].mirror)
    readonly property bool canDrag: activeIdx.length >= 2
    readonly property var overlaps: Model.overlapPairs(activeIdx, drafts, live)
    readonly property bool hasGap: Model.hasGap(activeIdx, drafts, live)
    readonly property bool canApply: builtDiffers && overlaps.length === 0 && enabledCount > 0
    readonly property string blockReason: overlaps.length ? "Overlapping monitors can't be applied."
                                        : (drafts.length > 0 && enabledCount === 0 ? "Turn on at least one monitor." : "")
    readonly property string statusText: {
        if (!liveLoaded)
            return "Reading monitors…";
        const n = live.length === 1 ? "1 monitor" : live.length + " monitors";
        return n + (dirty ? " · unsaved changes" : "") + (dirty && blockReason ? " · " + blockReason : "");
    }
    readonly property var orphans: savedMons.filter(e => !page.live.some(m => Model.entryMatches(e, m)))
    readonly property string mainName: {
        for (const a of (HyprConf.d.autostart ?? [])) {
            const m = String(a?.cmd ?? "").match(/^xrandr --output (\S+) --primary$/);
            if (m)
                return m[1];
        }
        return "";
    }
    readonly property var mainOptions: {
        const o = [{ value: "", label: "Not set" }];
        for (const m of live)
            if (!m.disabled) {
                const t = Model.titleOf(m);
                o.push({ value: m.name, label: m.name + (t !== m.name ? " · " + t : "") });
            }
        if (mainName && !o.some(x => x.value === page.mainName))
            o.push({ value: mainName, label: mainName + " (not connected)" });
        return o;
    }

    // canvas geometry (layout pixels -> canvas pixels)
    readonly property var boxes: drafts.map(d => {
        const l = Model.logical(d, page.live);
        return { x: d.x, y: d.y, w: l.w, h: l.h, show: l.w > 0 && l.h > 0 && !(d.enabled && d.mirror) };
    })
    readonly property var fit: Model.fitView(boxes, canvas.width, canvas.height)
    readonly property var view: frozen ?? fit

    // ── loading ─────────────────────────────────────────
    Component.onCompleted: {
        page.refresh();
        Displays.refresh();
    }
    // Apply already wrote the new monitors; leaving the page while the question is open puts the old ones back
    Component.onDestruction: {
        if (page.pending && page.prev) {
            const p = page.prev;
            page.pending = false;
            HyprConf.update(n => { n.monitors = p; });
        }
    }

    function refresh(): void {
        if (monProc.running)
            page.refreshAgain = true;
        else
            monProc.running = true;
    }
    Process {
        id: monProc
        command: ["hyprctl", "-j", "monitors", "all"]
        stdout: StdioCollector {
            id: monOut
            onStreamFinished: {
                try {
                    const a = JSON.parse(monOut.text);
                    page.live = (Array.isArray(a) ? a : []).filter(m => m && m.name).sort((p, q) => String(p.name).localeCompare(String(q.name)));
                } catch (e) {
                    console.warn("MonitorsPage: could not read monitors", e);
                }
                page.liveLoaded = true;
                page.rebuildIfClean();
            }
        }
        onExited: {
            if (page.refreshAgain) {
                page.refreshAgain = false;
                refreshSoon.restart();
            }
        }
    }
    Timer { id: refreshSoon; interval: 200; onTriggered: page.refresh() }
    Timer { id: refreshLater; interval: 1500; onTriggered: page.refresh() }
    Timer {
        id: cdTimer
        interval: 1000
        repeat: true
        onTriggered: {
            page.countdown--;
            if (page.countdown <= 0) {
                page.revert();
                confirmDlg.close();
            }
        }
    }
    Connections {
        target: Hyprland
        function onRawEvent(e) {
            if (e.name === "monitoradded" || e.name === "monitorremoved" || e.name === "configreloaded")
                refreshSoon.restart();
        }
    }
    Connections {
        target: HyprConf
        function onDChanged() { page.rebuildIfClean(); }
    }

    // ── drafts ──────────────────────────────────────────
    function rebuild(): void {
        const ds = page.live.map(m => Model.makeDraft(m, page.savedMons, page.live));
        const n = ds.length;
        if (n !== page.nCards)
            page.nCards = 0;
        page.base = Model.clone(ds);
        page.drafts = ds;
        page.notes = ({});
        page.nCards = n;
    }
    // new live/saved data replaces the drafts only when nothing is staged (or the set of monitors changed)
    function rebuildIfClean(): void {
        if (page.dragIdx >= 0) return;
        const namesChanged = page.live.map(m => m.name).join("\n") !== page.drafts.map(d => d.name).join("\n");
        if (!page.dirty || namesChanged)
            rebuild();
    }
    function patch(fn: var): void {
        const ds = Model.clone(page.drafts);
        fn(ds);
        page.drafts = ds;
    }
    function setNote(name: string, text: string): void {
        const n = Object.assign({}, page.notes);
        if (text) n[name] = text;
        else delete n[name];
        page.notes = n;
    }
    function fieldChanged(i: int, keys: var): bool {
        const d = page.drafts[i], b = page.base[i];
        if (!d || !b) return false;
        return keys.some(k => Model.canon(d[k]) !== Model.canon(b[k]));
    }
    function resetFields(i: int, keys: var): void {
        const b = page.base[i];
        if (!b) return;
        patch(ds => { for (const k of keys) ds[i][k] = Model.clone(b[k]); });
        if (keys.includes("scale") || keys.includes("mode"))
            setNote(b.name, "");
    }
    function setField(i: int, k: string, v: var): void {
        patch(ds => { if (ds[i]) ds[i][k] = v; });
    }
    function discardCard(i: int): void {
        const b = page.base[i];
        if (!b) return;
        patch(ds => { ds[i] = Model.clone(b); });
        setNote(b.name, "");
        page.discarded(i);
    }
    function discardAll(): void {
        page.drafts = Model.clone(page.base);
        page.notes = ({});
        page.discarded(-1);
    }
    function setMode(i: int, v: var): void {
        const d0 = page.drafts[i];
        if (!d0) return;
        const oldScale = d0.scale;
        patch(ds => {
            const d = ds[i];
            const old = Model.logical(d, page.live);
            d.mode = String(v);
            Model.snapScale(d, page.live);
            Model.adjustNeighbors(ds, i, old.w, old.h, page.live);
        });
        const nd = page.drafts[i];
        setNote(d0.name, nd.scale !== oldScale ? "Scale " + Labels.fmtScale(oldScale) + " does not fit this mode; using " + Labels.fmtScale(nd.scale) : "");
    }
    function setScale(i: int, v: var): void {
        const d0 = page.drafts[i];
        if (!d0) return;
        let val = v;
        let note = "";
        if (v !== "auto") {
            const z = Model.modeSize(d0, page.live);
            const valid = Model.scalesFor(z.w, z.h);
            if (valid.length) {
                val = Model.nearestScale(valid, Number(v));
                if (Math.abs(val - Number(v)) > 1e-6)
                    note = Model.fmtNum(v) + " does not divide " + z.w + "×" + z.h + " into whole pixels; using " + Model.fmtNum(val);
            }
        }
        patch(ds => {
            const d = ds[i];
            const old = Model.logical(d, page.live);
            d.scale = val;
            Model.adjustNeighbors(ds, i, old.w, old.h, page.live);
        });
        setNote(d0.name, note);
    }
    function setTransform(i: int, v: var): void {
        patch(ds => {
            const d = ds[i];
            const old = Model.logical(d, page.live);
            d.transform = Number(v) || 0;
            Model.adjustNeighbors(ds, i, old.w, old.h, page.live);
        });
    }
    function setPos(i: int, axis: string, t: string): void {
        if (!/^\s*-?\d+\s*$/.test(t)) return;
        const n = parseInt(t);
        patch(ds => {
            ds[i][axis] = n;
            ds[i].posKeyword = "";
        });
    }
    // shift the arrangement so this monitor sits at 0,0 (keyword-positioned and mirrored monitors stay)
    function makeOrigin(i: int): void {
        patch(ds => {
            const d = ds[i];
            if (!d || d.posKeyword) return;
            const dx = d.x, dy = d.y;
            for (const o of ds) {
                if (!o.enabled || o.mirror || o.posKeyword) continue;
                o.x -= dx;
                o.y -= dy;
            }
        });
    }
    function setMirror(i: int, v: var): void {
        patch(ds => { ds[i].mirror = String(v ?? ""); });
    }
    function setBitdepth(i: int, v: int): void {
        // 8 is Hyprland's default: written only when the saved entry already had a bit depth
        const savedHad = (page.base[i]?.bitdepth ?? null) !== null;
        setField(i, "bitdepth", v === 8 && !savedHad ? null : v);
    }
    function setHdr(i: int, k: string, v: var): void {
        patch(ds => {
            if (v === undefined || v === null) delete ds[i].hdr[k];
            else ds[i].hdr[k] = v;
        });
    }
    function resetHdr(i: int, k: string): void {
        setHdr(i, k, Model.hdrVal(page.base[i], k));
    }
    function clearHdr(i: int): void {
        patch(ds => { ds[i].hdr = {}; });
    }
    function toggleEnabled(i: int): void {
        patch(ds => {
            const d = ds[i];
            if (!d) return;
            if (d.enabled) {
                if (ds.filter(o => o.enabled).length <= 1) return;   // never turn off the last monitor
                d.enabled = false;
                for (const o of ds)
                    if (o.mirror === d.name) o.mirror = "";
            } else {
                d.enabled = true;
                const lv = Model.liveOf(page.live, d.name);
                if (!lv || !(lv.width > 0)) {
                    d.mode = "preferred";
                    if (!Model.touchesEnabled(ds, i, page.live)) d.posKeyword = "auto";
                }
            }
        });
    }
    function toggleRemoved(i: int): void {
        patch(ds => { ds[i].removed = !ds[i].removed; });
    }

    // ── dragging on the canvas ──────────────────────────
    function startDrag(i: int): void {
        page.frozen = page.fit;
        page.dragIdx = i;
    }
    function endDrag(): void {
        page.dragIdx = -1;
        page.frozen = null;
        rebuildIfClean();
    }
    function dragTo(i: int, sx: int, sy: int, rx: real, ry: real): void {
        const cur = page.drafts[i];
        if (!cur) return;
        const me = Model.logical(cur, page.live);
        const w = me.w, h = me.h;
        let x = Math.round(rx / 10) * 10;
        let y = Math.round(ry / 10) * 10;
        const others = [];
        page.drafts.forEach((o, j) => {
            if (j !== i && o.enabled && !o.mirror) {
                const l = Model.logical(o, page.live);
                others.push({ x: o.x, y: o.y, w: l.w, h: l.h });
            }
        });
        // snap to the other monitors' edges (12 screen px)
        const thr = 12 / Math.max(0.0001, page.view.s);
        let best = thr, snap = null;
        for (const o of others)
            for (const c of [o.x - w, o.x + o.w, o.x, o.x + o.w - w]) {
                const dd = Math.abs(c - x);
                if (dd <= best) { best = dd; snap = c; }
            }
        if (snap !== null) x = snap;
        best = thr;
        snap = null;
        for (const o of others)
            for (const c of [o.y - h, o.y + o.h, o.y, o.y + o.h - h]) {
                const dd = Math.abs(c - y);
                if (dd <= best) { best = dd; snap = c; }
            }
        if (snap !== null) y = snap;
        const r = Model.resolveCollisions(others, w, h, x, y, sx, sy);
        const c = Model.clampExtent(others, w, h, r.x, r.y);
        const nx = Math.round(c.x), ny = Math.round(c.y);
        if (cur.x === nx && cur.y === ny && cur.posKeyword === "") return;
        patch(ds => {
            ds[i].x = nx;
            ds[i].y = ny;
            ds[i].posKeyword = "";
        });
    }

    // ── apply / keep / revert ───────────────────────────
    function applyNow(): void {
        if (!page.canApply) return;
        const out = Model.buildMonitors(page.drafts, page.base, page.savedMons, page.live);
        if (!page.pending)
            page.prev = Model.clone(page.savedMons);
        page.changeText = Labels.describeChanges(page.drafts, page.base, page.live);
        HyprConf.update(n => { n.monitors = out; });
        page.pending = true;
        page.countdown = 15;
        cdTimer.restart();
        rebuild();
        refreshLater.restart();
        confirmDlg.open();
    }
    function keep(): void {
        page.pending = false;
        page.prev = null;
        cdTimer.stop();
    }
    function revert(): void {
        if (!page.pending) return;
        const p = page.prev ?? [];
        page.pending = false;
        page.prev = null;
        cdTimer.stop();
        HyprConf.update(n => { n.monitors = p; });
        rebuild();
        page.discarded(-1);
        refreshLater.restart();
    }

    // ── main monitor (wiki FAQ: xrandr --output NAME --primary at startup) ──
    function setMain(name: string): void {
        const old = page.mainName;
        if (name === old) return;
        const re = /^xrandr --output \S+ --primary$/;
        HyprConf.update(n => {
            if (!Array.isArray(n.autostart)) n.autostart = [];
            if (!Array.isArray(n.workspaceRules)) n.workspaceRules = [];
            const first = n.autostart.findIndex(a => re.test(String(a?.cmd ?? "")));
            const kept = n.autostart.filter(a => !re.test(String(a?.cmd ?? "")));
            if (name) {
                kept.splice(first >= 0 ? first : kept.length, 0, { cmd: "xrandr --output " + name + " --primary", enabled: true });
                const wi = n.workspaceRules.findIndex(r => r && String(r.workspace) === "1" && r["default"] === true);
                const rule = Object.assign({}, wi >= 0 ? n.workspaceRules[wi] : {}, { workspace: "1", monitor: name });
                rule["default"] = true;
                delete rule.enabled;
                if (wi >= 0) n.workspaceRules[wi] = rule;
                else n.workspaceRules.push(rule);
            } else if (old) {
                // "Not set": drop the workspace rule this row made (only if it holds nothing else)
                const wi = n.workspaceRules.findIndex(r => r && String(r.workspace) === "1" && r["default"] === true && r.monitor === old
                                                         && Object.keys(r).every(k => ["workspace", "monitor", "default", "enabled"].includes(k)));
                if (wi >= 0) n.workspaceRules.splice(wi, 1);
            }
            n.autostart = kept;
        });
        if (name)
            Quickshell.execDetached(["xrandr", "--output", name, "--primary"]);
    }

    // ── top bar ─────────────────────────────────────────
    ApplyBar { withRefresh: true }

    // ── brightness (DDC/CI, applied directly; not part of Apply) ──
    BrightnessGroup { live: page.live }

    // ── layout canvas ───────────────────────────────────
    SGroup {
        visible: page.drafts.length > 0
        title: "Layout"
        LayoutCanvas { id: canvas; page: page }
        Txt {
            Layout.fillWidth: true
            Layout.leftMargin: 14
            Layout.rightMargin: 14
            Layout.topMargin: 8
            Layout.bottomMargin: page.overlaps.length || page.hasGap ? 2 : 12
            text: page.canDrag ? "Drag to rearrange; edges snap together. Changes are staged until you press Apply."
                               : (page.drafts.length < 2 ? "One monitor is connected." : "Turn on at least two monitors (not mirroring) to rearrange them.")
            font.pixelSize: 11
            color: Theme.subtext
            wrapMode: Text.WordWrap
            elide: Text.ElideNone
        }
        Note {
            visible: page.overlaps.length > 0
            bad: true
            text: "Overlapping: " + page.overlaps.join("; ") + ". Hyprland does not register overlapping monitors, so Apply is blocked."
        }
        Note {
            visible: page.hasGap && page.overlaps.length === 0
            text: "The monitors have gaps between them. The cursor can't move across a gap."
        }
    }

    // ── main monitor ────────────────────────────────────
    SGroup {
        visible: page.live.length > 0 || page.mainName !== ""
        title: "Main monitor"
        SRow {
            label: "Main monitor"
            sub: "Games and other X11 apps open here; workspace 1 starts here."
            changed: page.mainName !== ""
            onResetRequested: page.setMain("")
            Dropdown {
                width: 240
                options: page.mainOptions
                current: page.mainName
                placeholder: "Not set"
                onPicked: v => page.setMain(String(v))
            }
        }
    }

    // ── one card per monitor ────────────────────────────
    Repeater {
        model: page.nCards
        MonitorCard { page: page }
    }

    Txt {
        visible: page.liveLoaded && page.orphans.length > 0
        Layout.fillWidth: true
        Layout.leftMargin: 4
        Layout.rightMargin: 4
        text: "Saved settings for outputs that are not connected are kept as they are: "
              + page.orphans.map(e => String(e.output ?? "") === "" ? "fallback rule (output \"\")" : String(e.output)).join(", ")
        font.pixelSize: 12
        color: Theme.subtext
        wrapMode: Text.WordWrap
        elide: Text.ElideNone
    }

    // ── empty state ─────────────────────────────────────
    SGroup {
        visible: page.liveLoaded && page.live.length === 0
        ColumnLayout {
            Layout.fillWidth: true
            Layout.topMargin: 22
            Layout.bottomMargin: 22
            spacing: 8
            Icon { Layout.alignment: Qt.AlignHCenter; text: "desktop_access_disabled"; size: 34; color: Theme.subtext }
            Txt { Layout.alignment: Qt.AlignHCenter; text: "No monitors detected"; font.pixelSize: 15; font.weight: Font.DemiBold }
            Txt {
                Layout.fillWidth: true
                Layout.leftMargin: 24
                Layout.rightMargin: 24
                horizontalAlignment: Text.AlignHCenter
                text: "hyprctl monitors all returned no outputs. Connect a monitor, then refresh."
                color: Theme.subtext
                wrapMode: Text.WordWrap
                elide: Text.ElideNone
            }
            SButton { Layout.alignment: Qt.AlignHCenter; Layout.topMargin: 4; icon: "refresh"; text: "Refresh"; onClicked: page.refresh() }
        }
    }

    // ── bottom bar (only while something is staged) ─────
    ApplyBar { visible: page.dirty }

    // ── keep / revert ───────────────────────────────────
    KeepDialog {
        id: confirmDlg
        countdown: page.countdown
        changeText: page.changeText
        onAccepted: page.keep()
        onRejected: page.revert()
    }

    // ── components ──────────────────────────────────────
    component ApplyBar: RowLayout {
        id: bar
        property bool withRefresh: false
        Layout.fillWidth: true
        spacing: 8
        Txt {
            Layout.fillWidth: true
            text: page.statusText
            color: page.dirty && page.blockReason ? Theme.error : Theme.subtext
        }
        IconButton {
            visible: bar.withRefresh
            icon: "refresh"; size: 32; iconSize: 18
            onClicked: {
                page.refresh();
                Displays.refresh();
            }
        }
        SButton { visible: page.dirty; icon: "undo"; text: "Discard"; onClicked: page.discardAll() }
        SButton { icon: "check"; text: "Apply"; primary: true; enabled: page.canApply; onClicked: page.applyNow() }
    }
}
