pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell.Io
import qs
import qs.components
import qs.components.settings
import qs.services
import "animations"
import "animations/curves.js" as Curves
import "animations/tree.js" as Tree

// Hyprland animations and curves. Its rows, dialogs and drawings are in animations/.
// Adapted from HyprMod (GPL-3.0).
// Data: HyprConf.d.curves  = [{ name, spec: { type: "bezier", points: [[x1, y1], [x2, y2]] } }]
//       HyprConf.d.animations = [{ leaf, enabled, speed, bezier | spring, style? }]
// generate() writes them as hl.curve(...) and hl.animation(...) (curves first).
// hl.animation takes the fields leaf/enabled/speed/bezier|spring/style (Hyprland 0.56.2).
ColumnLayout {
    id: page
    spacing: 12

    // ── state ──
    property string openLeaf: ""
    readonly property string wrapKey: "animations:workspace_wraparound"
    readonly property bool animOn: {
        const v = HyprConf.value("animations:enabled");
        return v === undefined || page.truthy(v);
    }
    property bool liveWrap: false
    readonly property bool wrapOn: HyprConf.isSet(wrapKey) ? truthy(HyprConf.d.options[wrapKey]) : liveWrap
    // live data from `hyprctl -j animations` (read-only): overridden leaves and the curves Hyprland knows
    property var live: ({ leaves: ({}), curves: [] })
    property string liveRaw: ""
    // a copy of HyprConf.d.curves that only changes when the curves change (not on every animation edit)
    readonly property string curvesJson: JSON.stringify(HyprConf.d.curves ?? [])
    readonly property var curveList: JSON.parse(curvesJson)
    readonly property var externalCurves: live.curves.filter(c => !curveList.some(u => u.name === c.name))
    readonly property var curveOptions: {
        const o = [{ value: "default", label: "default · built-in" }, { value: "linear", label: "linear · built-in" }];
        const seen = ["default", "linear"];
        for (const c of curveList) {
            if (seen.includes(c.name)) continue;
            seen.push(c.name);
            o.push({ value: c.name, label: c.name + (c.spec?.type === "spring" ? " · spring" : "") });
        }
        for (const c of live.curves) {
            if (seen.includes(c.name)) continue;
            seen.push(c.name);
            o.push({ value: c.name, label: c.name + " · from the config" });
        }
        for (const p of Curves.presets)
            if (!seen.includes(p.key))
                o.push({ value: "preset:" + p.key, label: p.label + " · preset" });
        return o;
    }

    // ── helpers ──
    function truthy(v) {
        return v === true || v === 1 || v === "1" || v === "true";
    }
    function isSpring(name) {
        return curveList.find(c => c.name === name)?.spec?.type === "spring";
    }
    function curveKnown(name) {
        return name === "default" || name === "linear" || curveList.some(c => c.name === name) || live.curves.some(c => c.name === name);
    }
    function usage(name) {
        return (HyprConf.d.animations ?? []).filter(a => a.bezier === name || a.spring === name).length;
    }
    function usedText(name) {
        const n = usage(name);
        return " · used by " + n;
    }
    // leaves set outside these settings (live data, no entry here) that use a curve
    function externalUses(name) {
        if (!name) return 0;
        return Object.keys(live.leaves).filter(k => live.leaves[k].bezier === name && !entryOf(k)).length;
    }

    // last entry wins, as in Hyprland
    function entryOf(leaf) {
        const a = HyprConf.d.animations ?? [];
        for (let i = a.length - 1; i >= 0; i--)
            if (a[i]?.leaf === leaf) return a[i];
        return null;
    }
    // effective values: nearest entry up the tree (ours first, then what Hyprland reports as set);
    // missing speed/curve are filled from further up. src: "island" (here), "config" (live), "default".
    function effective(leaf) {
        const r = { enabled: true, speed: 0, curve: "", spring: false, style: "", from: "", src: "" };
        for (let x = leaf; x; x = Tree.info[x]?.up ?? "") {
            const e = entryOf(x);
            const l = e ? null : live.leaves[x];
            if (!e && !l) continue;
            const s = e ? { enabled: e.enabled !== false && e.enabled !== 0, speed: Number(e.speed) || 0, curve: String(e.bezier ?? e.spring ?? ""), spring: !e.bezier && !!e.spring, style: String(e.style ?? ""), src: "island" }
                        : { enabled: l.enabled, speed: l.speed, curve: l.bezier, spring: isSpring(l.bezier), style: l.style, src: "config" };
            if (!r.from) {
                r.from = x;
                r.src = s.src;
                r.enabled = s.enabled;
                r.style = s.style;
            }
            if (!(r.speed > 0) && s.speed > 0) r.speed = s.speed;
            if (!r.curve && s.curve) {
                r.curve = s.curve;
                r.spring = s.spring;
            }
            if (r.speed > 0 && r.curve) break;
        }
        if (!r.from) r.src = "default";
        if (!(r.speed > 0)) r.speed = 8;          // root fallback speed (the stubs don't state one)
        if (!r.curve) r.curve = "default";
        return r;
    }

    // ── edits (all through HyprConf.update: saved, regenerated, reloaded) ──
    // Changing an inherited leaf first copies its effective values into a new entry.
    function setLeaf(leaf, patch, extraCurve) {
        if (!Tree.info[leaf]) return;
        const p = Object.assign({}, patch);
        if (p.speed !== undefined) {
            const s = Number(Number(p.speed).toFixed(1));
            if (!(s > 0)) return;
            p.speed = s;
        }
        if (p.enabled !== undefined) p.enabled = p.enabled === true;
        if (p.style && !Tree.stylesOf(leaf).includes(String(p.style).split(" ")[0])) return;
        if (p.bezier !== undefined && extraCurve?.name !== p.bezier && (!curveKnown(p.bezier) || isSpring(p.bezier))) return;
        if (p.spring !== undefined && !isSpring(p.spring)) return;
        const f = effective(leaf);
        const sts = Tree.stylesOf(leaf);
        HyprConf.update(n => {
            if (extraCurve && !n.curves.some(c => c.name === extraCurve.name))
                n.curves.push(extraCurve);
            let first = -1, last = null;
            for (let i = 0; i < n.animations.length; i++) {
                if (n.animations[i].leaf !== leaf) continue;
                if (first < 0) first = i;
                last = n.animations[i];
            }
            const e = last ? Object.assign({}, last) : { leaf: leaf, enabled: f.enabled };
            if (!last && f.style && sts.includes(f.style.split(" ")[0])) e.style = f.style;
            // 0.56.2 needs speed > 0 and a bezier or spring on every line, even disabled ones
            if (!(Number(e.speed) > 0)) e.speed = f.speed > 0 ? f.speed : 8;
            if (!e.bezier && !e.spring) {
                if (f.spring) e.spring = f.curve;
                else e.bezier = f.curve || "default";
            }
            Object.assign(e, p);
            if (p.bezier !== undefined) delete e.spring;
            if (p.spring !== undefined) delete e.bezier;
            if (e.bezier && e.spring) delete e.spring;
            if (!e.style) delete e.style;
            e.enabled = e.enabled !== false && e.enabled !== 0;
            n.animations = n.animations.filter(a => a.leaf !== leaf);
            n.animations.splice(first >= 0 ? first : n.animations.length, 0, e);
        });
    }
    function resetLeaf(leaf) {
        HyprConf.update(n => {
            n.animations = n.animations.filter(a => a.leaf !== leaf);
        });
    }
    function pickCurve(leaf, v) {
        const s = String(v);
        if (s.startsWith("preset:")) {
            const pr = Curves.presets.find(x => x.key === s.slice(7));
            if (!pr) return;
            setLeaf(leaf, { bezier: pr.key }, { name: pr.key, spec: { type: "bezier", points: [[pr.p[0], pr.p[1]], [pr.p[2], pr.p[3]]] } });
            return;
        }
        if (entryOf(leaf) && effective(leaf).curve === s) return;
        setLeaf(leaf, isSpring(s) ? { spring: s } : { bezier: s });
    }

    // ── curves ──
    function curveNameProblem(name, own) {
        if (!name) return "Give the curve a name.";
        if (!/^[A-Za-z_][A-Za-z0-9_.-]*$/.test(name)) return "Use letters, digits, _ . or -, starting with a letter or _.";
        if (name === "default" || name === "linear") return "“" + name + "” is built into Hyprland.";
        if (name === own) return "";
        if (curveList.some(c => c.name === name)) return "A curve named “" + name + "” already exists.";
        if (live.curves.some(c => c.name === name)) return "Your config already defines “" + name + "”.";
        return "";
    }
    function nextCustomName() {
        for (let i = 1; i < 10000; i++)
            if (curveNameProblem("custom" + i, "") === "") return "custom" + i;
        return "custom";
    }
    function openNew(p) {
        editor.begin("new", "", nextCustomName(), p);
    }
    function openEdit(c) {
        editor.begin("edit", c.name, c.name, Curves.ptsOf(c));
    }
    function saveCurve(mode, orig, name, pts) {
        if (curveNameProblem(name, mode === "edit" ? orig : "") !== "") return;
        const q = pts.map(v => Curves.r3(v));
        if (q.some(v => isNaN(v))) return;
        q[0] = Curves.clamp(q[0], 0, 1);
        q[2] = Curves.clamp(q[2], 0, 1);
        const spec = { type: "bezier", points: [[q[0], q[1]], [q[2], q[3]]] };
        HyprConf.update(n => {
            const i = mode === "edit" ? n.curves.findIndex(c => c.name === orig) : -1;
            if (i >= 0) {
                n.curves[i] = { name: name, spec: spec };
                if (name !== orig)
                    for (const a of n.animations)
                        if (a.bezier === orig) a.bezier = name;
            } else {
                n.curves.push({ name: name, spec: spec });
            }
        });
    }
    // animations that used it fall back to "default"
    function deleteCurve(name) {
        HyprConf.update(n => {
            n.curves = n.curves.filter(c => c.name !== name);
            for (const a of n.animations) {
                if (a.bezier === name) a.bezier = "default";
                if (a.spring === name) {
                    delete a.spring;
                    a.bezier = "default";
                }
            }
        });
    }

    // ── live data (read-only queries) ──
    function queryLive() {
        liveProc.running = true;
        wrapProc.running = true;
    }
    function parseLive(txt) {
        if (txt === liveRaw) return;
        let j;
        try {
            j = JSON.parse(txt);
        } catch (e) {
            return;
        }
        if (!Array.isArray(j)) return;
        liveRaw = txt;
        const leaves = {};
        for (const l of (Array.isArray(j[0]) ? j[0] : [])) {
            const n = String(l?.name ?? "");
            if (!n || n.startsWith("__") || !l.overridden) continue;
            leaves[n] = { enabled: l.enabled !== false, speed: Number(l.speed) || 0, bezier: String(l.bezier ?? ""), style: String(l.style ?? "") };
        }
        const curves = [];
        for (const c of (Array.isArray(j[1]) ? j[1] : [])) {
            const n = String(c?.name ?? "");
            if (!n || n.startsWith("__") || n === "default" || n === "linear") continue;
            const p = [c.X0, c.Y0, c.X1, c.Y1];
            if (p.some(v => typeof v !== "number")) continue;
            curves.push({ name: n, p: p.map(v => Curves.r3(v)) });
        }
        live = { leaves: leaves, curves: curves };
    }
    Process {
        id: liveProc
        command: ["hyprctl", "-j", "animations"]
        stdout: StdioCollector {
            id: liveOut
            onStreamFinished: page.parseLive(liveOut.text)
        }
    }
    Process {
        id: wrapProc
        command: ["hyprctl", "-j", "getoption", "animations:workspace_wraparound"]
        stdout: StdioCollector {
            id: wrapOut
            onStreamFinished: {
                try {
                    const o = JSON.parse(wrapOut.text);
                    page.liveWrap = o.bool === true || o.int === 1;
                } catch (e) {}
            }
        }
    }
    // the reload after a change is asynchronous: ask again a moment later
    Timer {
        id: liveTimer
        interval: 1000
        onTriggered: page.queryLive()
    }
    Connections {
        target: HyprConf
        function onDChanged() {
            liveTimer.restart();
        }
    }
    Component.onCompleted: {
        HyprConf.refreshCurrent();
        queryLive();
    }

    // ── 1. master switch ──
    SGroup {
        SRow {
            label: "Animations"
            sub: "Master switch for all window and workspace animations"
            changed: HyprConf.isSet("animations:enabled")
            onResetRequested: HyprConf.reset("animations:enabled")
            SSwitch {
                id: masterSw
                on: page.animOn
                onToggled: HyprConf.set("animations:enabled", !masterSw.on)
            }
        }
        SRow {
            label: "Wrap-around slide"
            sub: "Changes the direction of slide animations between the first and last workspaces"
            changed: HyprConf.isSet(page.wrapKey)
            // not in the option schema, so drop it with a reload instead of HyprConf.reset()
            onResetRequested: HyprConf.update(n => {
                delete n.options[page.wrapKey];
            })
            SSwitch {
                id: wrapSw
                on: page.wrapOn
                onToggled: HyprConf.set(page.wrapKey, !wrapSw.on)
            }
        }
    }

    // ── 2. curves ──
    SGroup {
        title: "Curves"
        Item {
            Layout.fillWidth: true
            implicitHeight: Math.max(46, curveHint.implicitHeight + 14)
            Txt {
                id: curveHint
                x: 14
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - newBtn.width - 42
                text: "Curves shape how an animation speeds up and slows down."
                color: Theme.subtext
                font.pixelSize: 12
                wrapMode: Text.WordWrap
                elide: Text.ElideNone
            }
            SButton {
                id: newBtn
                anchors.right: parent.right
                anchors.rightMargin: 14
                anchors.verticalCenter: parent.verticalCenter
                text: "New curve"
                icon: "add"
                onClicked: page.openNew(Curves.presets[0].p)
            }
        }
        Repeater {
            model: Curves.builtins
            CurveRow {
                id: bc
                required property var modelData
                name: bc.modelData.name
                pts: bc.modelData.p
                sub: "built-in · " + Curves.fmtPts(bc.modelData.p) + page.usedText(bc.modelData.name)
                onCopyClicked: page.openNew(bc.modelData.p)
            }
        }
        Repeater {
            model: page.curveList
            CurveRow {
                id: uc
                required property var modelData
                readonly property var spec: uc.modelData.spec ?? ({})
                readonly property bool springy: spec.type === "spring"
                name: uc.modelData.name
                pts: springy ? null : Curves.ptsOf(uc.modelData)
                sub: (springy ? "spring · mass " + (spec.mass ?? "?") + " · stiffness " + (spec.stiffness ?? "?") + " · dampening " + (spec.dampening ?? "?")
                              : Curves.fmtPts(pts)) + page.usedText(uc.modelData.name)
                canEdit: !springy
                canDelete: true
                onEditClicked: page.openEdit(uc.modelData)
                onCopyClicked: page.openNew(uc.pts)
                onDeleteClicked: {
                    confirmDel.target = uc.modelData.name;
                    confirmDel.open();
                }
            }
        }
        Repeater {
            model: page.externalCurves
            CurveRow {
                id: xc
                required property var modelData
                name: xc.modelData.name
                pts: xc.modelData.p
                sub: "from the config · " + Curves.fmtPts(xc.modelData.p) + page.usedText(xc.modelData.name)
                onCopyClicked: page.openNew(xc.modelData.p)
            }
        }
        Txt {
            visible: page.curveList.length === 0
            Layout.fillWidth: true
            Layout.leftMargin: 14
            Layout.rightMargin: 14
            Layout.bottomMargin: 12
            Layout.topMargin: 4
            text: "No custom curves yet. Make one with New curve, or pick a preset from an animation's curve list."
            color: Theme.subtext
            font.pixelSize: 12
            wrapMode: Text.WordWrap
            elide: Text.ElideNone
        }
    }

    // ── 3. animation tree ──
    Txt {
        Layout.fillWidth: true
        Layout.leftMargin: 6
        Layout.rightMargin: 6
        text: page.animOn ? "Each animation inherits from the one above it until you change it. Click a row to set its speed, curve and style."
                          : "Animations are off. These apply when you turn them back on."
        color: Theme.subtext
        font.pixelSize: 12
        wrapMode: Text.WordWrap
        elide: Text.ElideNone
    }
    Repeater {
        model: Tree.cards
        SGroup {
            id: card
            required property var modelData
            title: card.modelData.title
            opacity: page.animOn ? 1 : 0.5
            Behavior on opacity { Anim { spring: false } }
            Repeater {
                model: Tree.leafTable.filter(l => l.card === card.modelData.id)
                LeafRow {
                    page: page
                }
            }
        }
    }

    // ── curve editor ──
    CurveEditor {
        id: editor
        page: page
    }

    // ── delete confirmation ──
    DeleteCurveDialog {
        id: confirmDel
        page: page
    }
}
