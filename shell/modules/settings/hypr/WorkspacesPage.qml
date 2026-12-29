pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell.Io
import qs
import qs.components
import qs.components.settings
import qs.services

// Workspace rules (HyprConf.d.workspaceRules -> hl.workspace_rule({...}) in the generated Lua file).
// Field names are the HL.WorkspaceRuleSpec names from /usr/share/hypr/stubs/hl.meta.lua.
// Every change is saved at once (HyprConf.update saves, regenerates and runs `hyprctl reload`).
ColumnLayout {
    id: page
    spacing: 12

    readonly property var rules: HyprConf.d.workspaceRules ?? []
    readonly property int offCount: rules.filter(r => r && r.enabled === false).length
    property var monitors: []              // hyprctl -j monitors all
    property var liveFloatGaps: null       // general:float_gaps is not in the option schema, so read it live

    Component.onCompleted: {
        monProc.running = true;
        floatProc.running = true;
    }

    Process {
        id: monProc
        command: ["hyprctl", "-j", "monitors", "all"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const m = JSON.parse(text);
                    page.monitors = Array.isArray(m) ? m : [];
                } catch (e) {
                    console.warn("WorkspacesPage: could not read monitors", e);
                }
            }
        }
    }
    Process {
        id: floatProc
        command: ["hyprctl", "-j", "getoption", "general:float_gaps"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const o = JSON.parse(text);
                    page.liveFloatGaps = o.css ?? o.int ?? null;
                } catch (e) {}
            }
        }
    }

    // ── helpers ─────────────────────────────────────────
    function selectorTitle(sel: var): string {
        const s = String(sel ?? "");
        let m;
        if (/^\d+$/.test(s)) return "Workspace " + s;
        if (s.startsWith("name:")) return "Named workspace “" + s.slice(5) + "”";
        if (s.startsWith("special:")) return "Special workspace “" + s.slice(8) + "”";
        if ((m = s.match(/^r\[(\d+)-(\d+)\]$/))) return "Workspaces " + m[1] + "–" + m[2];
        return "Workspace " + s;
    }
    // any gap form (number, "t r b l" text, [t,r,b,l], {top,...}) -> {top,right,bottom,left}
    function sides(v: var): var {
        const css = p => ({ top: p[0] ?? 0, right: p[1] ?? p[0] ?? 0, bottom: p[2] ?? p[0] ?? 0, left: p[3] ?? p[1] ?? p[0] ?? 0 });
        if (v === undefined || v === null) return css([0]);
        if (Array.isArray(v) || (typeof v === "object" && typeof v.length === "number"))
            return css(Array.from(v).map(x => parseInt(x) || 0));
        if (typeof v === "object")      // missing sides count as 0
            return { top: parseInt(v.top) || 0, right: parseInt(v.right) || 0, bottom: parseInt(v.bottom) || 0, left: parseInt(v.left) || 0 };
        const p = String(v).trim().split(/[\s,]+/).filter(x => x !== "").map(x => parseInt(x) || 0);
        return css(p.length ? p : [0]);
    }
    function gapText(v: var): string {
        if (typeof v === "number") return String(v);
        const s = sides(v);
        return [s.top, s.right, s.bottom, s.left].join(" ");
    }
    function gapMode(v: var): string {
        if (v === undefined || v === null) return "d";
        return typeof v === "object" ? "sides" : "same";
    }
    // stored gap -> number or {top,right,bottom,left} (never an array: lua() would write a positional table)
    function normGap(v: var): var {
        if (v === undefined || v === null || typeof v === "number" || typeof v === "boolean") return v;
        if (typeof v === "string") {
            const p = v.trim().split(/[\s,]+/).filter(x => x !== "");
            if (p.length === 1 && /^\d+$/.test(p[0])) return parseInt(p[0]);
        }
        return sides(v);
    }
    function globalGap(key: string): var {
        const v = HyprConf.value(key);
        if (v !== undefined && v !== null) return v;
        return key === "general:float_gaps" ? page.liveFloatGaps : null;
    }
    function globalGapText(key: string): string {
        const v = globalGap(key);
        if (v === undefined || v === null) return "Uses the global value";
        const s = sides(v);
        const same = s.top === s.right && s.top === s.bottom && s.top === s.left;
        return "Global: " + (same ? String(s.top) : [s.top, s.right, s.bottom, s.left].join(" ")) + " px";
    }
    function isObj(v: var): bool {
        return v !== null && typeof v === "object" && !Array.isArray(v);
    }
    function summary(r: var): string {
        if (!r) return "(no overrides)";
        const p = [];
        const flag = (k, yes, no) => { if (r[k] === true) p.push(yes); else if (r[k] === false) p.push(no); };
        if (r.monitor) p.push("on " + r.monitor);
        if (r["default"] === true) p.push("default");
        if (r.persistent === true) p.push("persistent");
        if (r.gaps_in !== undefined) p.push("gaps in " + gapText(r.gaps_in));
        if (r.gaps_out !== undefined) p.push("gaps out " + gapText(r.gaps_out));
        if (r.float_gaps !== undefined) p.push("float gaps " + gapText(r.float_gaps));
        if (r.border_size !== undefined) p.push(typeof r.border_size === "number" ? "border " + r.border_size + "px" : "border size " + String(r.border_size));
        flag("no_border", "no border", "border on");
        flag("no_rounding", "no rounding", "rounding on");
        flag("no_shadow", "no shadow", "shadow on");
        flag("decorate", "decoration on", "no decoration");
        if (r.default_name) p.push("name “" + r.default_name + "”");
        if (r.on_created_empty) p.push("on first map: " + r.on_created_empty);
        if (r.layout) p.push("layout " + r.layout);
        if (isObj(r.layout_opts))
            for (const k of Object.keys(r.layout_opts)) p.push(k + "=" + String(r.layout_opts[k]));
        if (r.animation) p.push("animation " + r.animation);
        return p.length ? p.join(" · ") : "(no overrides)";
    }

    // selector <-> (type, value)
    function selectorOk(t: string, raw: string): bool {
        const v = raw.trim();
        switch (t) {
        case "num": return /^\d+$/.test(v);
        case "name":
        case "special": return /^[^,\s][^,]*$/.test(v);
        case "range": return /^\d+-\d+$/.test(v);
        default: return v !== "";
        }
    }
    function composeSelector(t: string, raw: string): string {
        const v = raw.trim();
        switch (t) {
        case "name": return "name:" + v;
        case "special": return "special:" + v;
        case "range": return "r[" + v + "]";
        default: return v;
        }
    }
    // shapes the editor does not know (or values its type would reject) stay verbatim as "custom"
    function classify(sel: string): var {
        let m;
        if (/^\d+$/.test(sel)) return { type: "num", value: sel };
        if (sel.startsWith("name:") && selectorOk("name", sel.slice(5))) return { type: "name", value: sel.slice(5) };
        if (sel.startsWith("special:") && selectorOk("special", sel.slice(8))) return { type: "special", value: sel.slice(8) };
        if ((m = sel.match(/^r\[(\d+-\d+)\]$/))) return { type: "range", value: m[1] };
        return { type: "custom", value: sel };
    }
    readonly property var typeInfo: ({
        num: { hint: "Workspace number, e.g. 1, 2, 42", placeholder: "1" },
        name: { hint: "Named workspace, e.g. work", placeholder: "work" },
        special: { hint: "Special workspace name, e.g. scratchpad", placeholder: "scratchpad" },
        range: { hint: "Range of IDs, e.g. 1-10 (written as r[1-10])", placeholder: "1-10" },
        custom: { hint: "Any Hyprland workspace selector, written as-is, e.g. w[tv1], f[1], m[DP-1], special", placeholder: "w[tv1]" }
    })

    function monitorOptions(cur: var): var {
        const o = [{ value: "", label: "Any monitor" }];
        const ms = page.monitors.filter(m => m && m.name).sort((a, b) => String(a.name).localeCompare(String(b.name)));
        for (const m of ms) {
            const mm = ((m.make ?? "") + " " + (m.model ?? "")).trim();
            o.push({ value: m.name, label: m.name + (mm ? " — " + mm : "") + (m.disabled ? " (disabled)" : "") });
        }
        if (cur && !o.some(x => x.value === cur))
            o.push({ value: cur, label: String(cur).startsWith("desc:") ? String(cur) : cur + " (not connected)" });
        return o;
    }
    // keep a saved value that is not in the list as an extra choice
    function withExtra(list: var, v: var): var {
        if (v === undefined || v === null || v === "" || list.some(o => o.value === v)) return list;
        return list.concat([{ value: v, label: String(v) }]);
    }
    // key-order independent JSON, to tell whether an edit changed anything
    function canon(v: var): string {
        if (v === null || typeof v !== "object") return JSON.stringify(v) ?? "undefined";
        if (Array.isArray(v)) return "[" + v.map(x => canon(x)).join(",") + "]";
        return "{" + Object.keys(v).filter(k => v[k] !== undefined).sort().map(k => JSON.stringify(k) + ":" + canon(v[k])).join(",") + "}";
    }

    // ── list actions ────────────────────────────────────
    function openEditor(i: int): void {
        monProc.running = true;
        floatProc.running = true;
        const src = i >= 0 ? page.rules[i] : null;
        const r = src ? JSON.parse(JSON.stringify(src)) : { workspace: "1" };
        r.workspace = String(r.workspace ?? "");       // the importer can bring a number; the stub types it as string
        for (const k of ["gaps_in", "gaps_out", "float_gaps"])
            if (r[k] !== undefined) r[k] = page.normGap(r[k]);
        if (Array.isArray(r.layout_opts) && r.layout_opts.length === 0)
            delete r.layout_opts;                       // an empty Lua table comes back from the importer as []
        const t = page.classify(r.workspace);
        dlg.editIndex = i;
        dlg.selType = t.type;
        dlg.selValue = t.value;
        dlg.draft = r;
        dlg.open();
    }
    function moveRule(i: int, d: int): void {
        const j = i + d;
        if (i < 0 || j < 0 || j >= page.rules.length) return;
        HyprConf.update(n => {
            const a = n.workspaceRules;
            const t = a[i];
            a[i] = a[j];
            a[j] = t;
        });
    }
    function removeRule(i: int): void {
        HyprConf.update(n => n.workspaceRules.splice(i, 1));
    }
    function toggleRule(i: int): void {
        HyprConf.update(n => {
            const r = n.workspaceRules[i];
            if (!r) return;
            if (r.enabled === false) delete r.enabled;
            else r.enabled = false;
        });
    }

    // ── top bar ─────────────────────────────────────────
    RowLayout {
        Layout.fillWidth: true
        spacing: 8
        Txt {
            Layout.fillWidth: true
            text: (page.rules.length === 1 ? "1 rule" : page.rules.length + " rules") + (page.offCount ? " · " + page.offCount + " off" : "")
            color: Theme.subtext
        }
        SButton { icon: "add"; text: "Add rule"; primary: true; onClicked: page.openEditor(-1) }
    }

    Txt {
        visible: page.rules.length >= 2
        Layout.fillWidth: true
        Layout.leftMargin: 4
        Layout.rightMargin: 4
        text: "Rules are written in this order. When several rules target the same workspace, the later one wins. Use the arrows to reorder."
        font.pixelSize: 12
        color: Theme.subtext
        wrapMode: Text.WordWrap
        elide: Text.ElideNone
    }

    // ── rules ───────────────────────────────────────────
    SGroup {
        visible: page.rules.length > 0
        title: "Workspace rules"
        Repeater {
            model: page.rules
            Item {
                id: ruleRow
                required property var modelData
                required property int index
                // read the rule from the array itself: modelData turns nested arrays (e.g. gaps) into non-arrays
                readonly property var rule: page.rules[index] ?? modelData
                readonly property bool on: rule?.enabled !== false
                Layout.fillWidth: true
                implicitHeight: sr.implicitHeight

                Rectangle {
                    anchors.fill: parent
                    radius: 18
                    color: rowArea.containsMouse ? Qt.alpha(Theme.containerHigh, 0.5) : "transparent"
                    Behavior on color { CAnim {} }
                }
                // click the row to edit (the buttons on the right sit above this and take their own clicks)
                MouseArea {
                    id: rowArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: page.openEditor(ruleRow.index)
                }
                SRow {
                    id: sr
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    label: page.selectorTitle(ruleRow.rule?.workspace)
                    sub: page.summary(ruleRow.rule)
                    opacity: ruleRow.on ? 1 : 0.5          // dims the text only; the controls below stay clear
                    Item { width: ctl.width; height: ctl.height }   // keeps room for the controls
                }
                // absorbs clicks on a disabled arrow or between the buttons, so they don't open the editor
                MouseArea { anchors.fill: ctl }
                Row {
                    id: ctl
                    anchors.right: parent.right
                    anchors.rightMargin: 14
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 4
                    IconButton {
                        anchors.verticalCenter: parent.verticalCenter
                        icon: "arrow_upward"; size: 30; iconSize: 18
                        enabled: ruleRow.index > 0
                        opacity: enabled ? 1 : 0.3
                        onClicked: page.moveRule(ruleRow.index, -1)
                    }
                    IconButton {
                        anchors.verticalCenter: parent.verticalCenter
                        icon: "arrow_downward"; size: 30; iconSize: 18
                        enabled: ruleRow.index < page.rules.length - 1
                        opacity: enabled ? 1 : 0.3
                        onClicked: page.moveRule(ruleRow.index, 1)
                    }
                    IconButton {
                        anchors.verticalCenter: parent.verticalCenter
                        icon: "edit"; size: 30; iconSize: 18
                        onClicked: page.openEditor(ruleRow.index)
                    }
                    IconButton {
                        anchors.verticalCenter: parent.verticalCenter
                        icon: "delete"; size: 30; iconSize: 18
                        fg: Theme.error
                        onClicked: page.removeRule(ruleRow.index)
                    }
                    Item { width: 4; height: 1 }
                    SSwitch {
                        anchors.verticalCenter: parent.verticalCenter
                        on: ruleRow.on
                        onToggled: page.toggleRule(ruleRow.index)
                    }
                }
            }
        }
    }

    // ── empty state ─────────────────────────────────────
    SGroup {
        visible: page.rules.length === 0
        ColumnLayout {
            Layout.fillWidth: true
            Layout.topMargin: 22
            Layout.bottomMargin: 22
            spacing: 8
            Icon { Layout.alignment: Qt.AlignHCenter; text: "grid_view"; size: 34; color: Theme.subtext }
            Txt { Layout.alignment: Qt.AlignHCenter; text: "No workspace rules"; font.pixelSize: 15; font.weight: Font.DemiBold }
            Txt {
                Layout.fillWidth: true
                Layout.leftMargin: 24
                Layout.rightMargin: 24
                horizontalAlignment: Text.AlignHCenter
                text: "Pin workspaces to a monitor, keep them alive when empty, override gaps and borders, or run a command when a workspace first opens."
                color: Theme.subtext
                wrapMode: Text.WordWrap
                elide: Text.ElideNone
            }
            SButton { Layout.alignment: Qt.AlignHCenter; Layout.topMargin: 4; icon: "add"; text: "Add rule"; onClicked: page.openEditor(-1) }
        }
    }

    // ── editor ──────────────────────────────────────────
    SDialog {
        id: dlg
        property int editIndex: -1
        property var draft: ({ workspace: "1" })
        property string selType: "num"
        property string selValue: "1"
        readonly property bool selectorValid: page.selectorOk(selType, selValue)
        readonly property bool isFilter: selType === "range" || (selType === "custom" && /[a-z]\[/.test(selValue))
        readonly property var opts: page.isObj(draft.layout_opts) ? draft.layout_opts : ({})
        readonly property string effLayout: String(draft.layout || HyprConf.value("general:layout") || "")
        readonly property var otherOpts: Object.keys(opts).filter(k => !(k === "orientation" && effLayout === "master") && !(k === "direction" && effLayout === "scrolling"))

        title: editIndex < 0 ? "New workspace rule" : "Edit workspace rule"
        acceptText: "Save"
        canAccept: selectorValid
        onAccepted: dlg.commit()

        function has(k: string): bool {
            return draft[k] !== undefined && draft[k] !== null;
        }
        // set one field of the draft; undefined, null or "" removes it
        function put(k: string, v: var): void {
            const n = Object.assign({}, draft);
            if (v === undefined || v === null || v === "") delete n[k];
            else n[k] = v;
            draft = n;
        }
        function drop(k: string): void {
            put(k, undefined);
        }
        // tri-state: "d" = key unset (global), "on", "off". inverted keys are no_border / no_rounding / no_shadow
        function triOf(k: string, inverted: bool): string {
            const v = draft[k];
            if (v === undefined || v === null) return "d";
            const b = v === true || v === 1 || v === "true" || v === "1";
            return inverted ? (b ? "off" : "on") : (b ? "on" : "off");
        }
        function setTri(k: string, inverted: bool, t: string): void {
            if (t === "d") drop(k);
            else put(k, inverted ? t === "off" : t === "on");
        }
        function setGapMode(k: string, globalKey: string, mode: string): void {
            const v = draft[k];
            if (mode === "d") drop(k);
            else if (mode === "same") put(k, typeof v === "number" ? v : page.sides(v ?? page.globalGap(globalKey)).top);
            else if (typeof v === "number") put(k, { top: v, right: v, bottom: v, left: v });
            else put(k, page.sides(v ?? page.globalGap(globalKey)));
        }
        function setSide(k: string, side: string, n: int): void {
            const s = page.sides(draft[k]);
            s[side] = n;
            put(k, s);
        }
        function setOpt(k: string, v: var): void {
            const o = Object.assign({}, opts);
            if (v === undefined || v === null || v === "") delete o[k];
            else o[k] = v;
            put("layout_opts", Object.keys(o).length ? o : undefined);
        }
        function dropOther(): void {
            const o = Object.assign({}, opts);
            for (const k of otherOpts) delete o[k];
            put("layout_opts", Object.keys(o).length ? o : undefined);
        }
        // the rule as it will be saved: original keys kept, managed keys set or removed
        function build(): var {
            const r = Object.assign({}, draft);
            r.workspace = page.composeSelector(selType, selValue);
            for (const k of Object.keys(r))
                if (r[k] === undefined || r[k] === null || r[k] === "") delete r[k];
            if (r.layout_opts !== undefined && typeof r.layout_opts === "object" && Object.keys(r.layout_opts).length === 0)
                delete r.layout_opts;
            if (r.enabled !== false) delete r.enabled;  // UI-only; written only as false
            return r;
        }
        function commit(): void {
            if (!selectorValid) return;
            const r = build();
            const i = editIndex;
            if (i >= 0 && i < page.rules.length && page.canon(r) === page.canon(page.rules[i]))
                return;                                 // nothing changed: no save, no reload
            HyprConf.update(n => {
                if (i < 0 || i >= n.workspaceRules.length) n.workspaceRules.push(r);
                else n.workspaceRules[i] = r;
            });
        }

        // 1. selector
        SGroup {
            title: "Workspace"
            SRow {
                label: "Type"
                sub: "Which workspaces this rule applies to"
                Segmented {
                    small: true
                    options: [
                        { label: "Number", value: "num" },
                        { label: "Name", value: "name" },
                        { label: "Special", value: "special" },
                        { label: "Range", value: "range" },
                        { label: "Custom", value: "custom" }
                    ]
                    current: dlg.selType
                    onPicked: v => dlg.selType = v
                }
            }
            SRow {
                label: "Value"
                sub: page.typeInfo[dlg.selType]?.hint ?? ""
                LiveField {
                    width: 220
                    mono: true
                    bad: !dlg.selectorValid
                    text: dlg.selValue
                    placeholder: page.typeInfo[dlg.selType]?.placeholder ?? ""
                    onTyped: t => dlg.selValue = t
                }
            }
            Txt {
                visible: dlg.isFilter && (dlg.has("monitor") || dlg.draft["default"] === true || dlg.draft.persistent === true)
                Layout.fillWidth: true
                Layout.leftMargin: 14
                Layout.rightMargin: 14
                Layout.bottomMargin: 10
                text: "Filters only match workspaces that already exist; persistent cannot create them."
                font.pixelSize: 11
                color: Theme.error
                wrapMode: Text.WordWrap
                elide: Text.ElideNone
            }
        }

        // 2. monitor
        SGroup {
            title: "Monitor"
            SRow {
                label: "Bind to monitor"
                sub: "Disconnected monitors still apply when they return"
                changed: dlg.has("monitor")
                onResetRequested: dlg.drop("monitor")
                Dropdown {
                    width: 240
                    options: page.monitorOptions(dlg.draft.monitor)
                    current: dlg.draft.monitor ?? ""
                    onPicked: v => dlg.put("monitor", v)
                }
            }
            SRow {
                label: "Default for monitor"
                sub: "Open this workspace when the monitor connects"
                enabled: dlg.has("monitor") || dlg.draft["default"] === true
                changed: dlg.has("default")
                onResetRequested: dlg.drop("default")
                SSwitch {
                    on: dlg.draft["default"] === true
                    onToggled: dlg.put("default", dlg.draft["default"] === true ? undefined : true)
                }
            }
        }

        // 3. lifecycle
        SGroup {
            title: "Lifecycle"
            SRow {
                label: "Persistent"
                sub: "Keep the workspace even when empty"
                changed: dlg.has("persistent")
                onResetRequested: dlg.drop("persistent")
                SSwitch {
                    on: dlg.draft.persistent === true
                    onToggled: dlg.put("persistent", dlg.draft.persistent === true ? undefined : true)
                }
            }
            SRow {
                label: "On first open"
                sub: "Command run when the workspace is created empty, e.g. [float] firefox"
                changed: dlg.has("on_created_empty")
                onResetRequested: dlg.drop("on_created_empty")
                LiveField {
                    width: 220
                    mono: true
                    text: String(dlg.draft.on_created_empty ?? "")
                    placeholder: "kitty"
                    onTyped: t => dlg.put("on_created_empty", t)
                }
            }
        }

        // 4. appearance
        SGroup {
            title: "Appearance"
            Repeater {
                model: [
                    { label: "Borders", sub: "Window borders", key: "no_border", inv: true },
                    { label: "Rounding", sub: "Rounded window corners", key: "no_rounding", inv: true },
                    { label: "Shadow", sub: "Window shadows", key: "no_shadow", inv: true },
                    { label: "Decorations", sub: "Window decorations", key: "decorate", inv: false }
                ]
                SRow {
                    id: tri
                    required property var modelData
                    label: modelData.label
                    sub: modelData.sub
                    changed: dlg.has(modelData.key)
                    onResetRequested: dlg.drop(tri.modelData.key)
                    Segmented {
                        small: true
                        options: [{ label: "Default", value: "d" }, { label: "On", value: "on" }, { label: "Off", value: "off" }]
                        current: dlg.triOf(tri.modelData.key, tri.modelData.inv)
                        onPicked: v => dlg.setTri(tri.modelData.key, tri.modelData.inv, v)
                    }
                }
            }
            SRow {
                label: "Border size"
                sub: dlg.has("border_size") ? "Custom size for this workspace"
                                            : (HyprConf.value("general:border_size") !== undefined ? "Global: " + String(HyprConf.value("general:border_size")) + " px" : "Uses the global value")
                changed: dlg.has("border_size")
                onResetRequested: dlg.drop("border_size")
                Segmented {
                    small: true
                    options: [{ label: "Default", value: "d" }, { label: "Custom", value: "c" }]
                    current: dlg.has("border_size") ? "c" : "d"
                    onPicked: v => {
                        if (v === "d") dlg.drop("border_size");
                        else if (!dlg.has("border_size")) dlg.put("border_size", Math.min(50, Math.max(0, parseInt(HyprConf.value("general:border_size")) || 0)));
                    }
                }
            }
            SRow {
                visible: dlg.has("border_size")
                Layout.leftMargin: 16
                label: "Size"
                SSlider {
                    from: 0; to: 50; step: 1; unit: "px"
                    value: Number(dlg.draft.border_size) || 0
                    onMoved: v => dlg.put("border_size", Math.round(v))
                }
            }
        }

        // 5. gaps
        SGroup {
            title: "Gaps"
            Repeater {
                model: [
                    { key: "gaps_in", global: "general:gaps_in", label: "Inner gaps", sub: "Between windows" },
                    { key: "gaps_out", global: "general:gaps_out", label: "Outer gaps", sub: "Between windows and the monitor edges" },
                    { key: "float_gaps", global: "general:float_gaps", label: "Floating gaps", sub: "Around floating windows" }
                ]
                ColumnLayout {
                    id: gb
                    required property var modelData
                    readonly property var v: dlg.draft[modelData.key]
                    readonly property string mode: page.gapMode(v)
                    Layout.fillWidth: true
                    spacing: 0
                    SRow {
                        label: gb.modelData.label
                        sub: gb.mode === "d" ? page.globalGapText(gb.modelData.global) : gb.modelData.sub
                        changed: gb.mode !== "d"
                        onResetRequested: dlg.drop(gb.modelData.key)
                        Segmented {
                            small: true
                            options: [{ label: "Default", value: "d" }, { label: "Same", value: "same" }, { label: "Per side", value: "sides" }]
                            current: gb.mode
                            onPicked: m => dlg.setGapMode(gb.modelData.key, gb.modelData.global, m)
                        }
                    }
                    SRow {
                        visible: gb.mode === "same"
                        Layout.leftMargin: 16
                        label: "All sides"
                        SSlider {
                            from: 0; to: 200; step: 1; unit: "px"
                            value: typeof gb.v === "number" ? gb.v : 0
                            onMoved: x => dlg.put(gb.modelData.key, Math.round(x))
                        }
                    }
                    Repeater {
                        model: gb.mode === "sides" ? ["top", "right", "bottom", "left"] : []
                        SRow {
                            id: side
                            required property string modelData
                            Layout.leftMargin: 16
                            label: modelData.charAt(0).toUpperCase() + modelData.slice(1)
                            SSlider {
                                from: 0; to: 200; step: 1; unit: "px"
                                value: page.sides(gb.v)[side.modelData]
                                onMoved: x => dlg.setSide(gb.modelData.key, side.modelData, Math.round(x))
                            }
                        }
                    }
                }
            }
        }

        // 6. layout
        SGroup {
            title: "Layout"
            SRow {
                label: "Layout"
                sub: "Tiling layout for this workspace"
                changed: dlg.has("layout")
                onResetRequested: dlg.drop("layout")
                Dropdown {
                    width: 240
                    options: page.withExtra([
                        { value: "", label: HyprConf.value("general:layout") ? "Default (" + HyprConf.value("general:layout") + ")" : "Default" },
                        { value: "dwindle", label: "Dwindle" },
                        { value: "master", label: "Master" },
                        { value: "scrolling", label: "Scrolling" },
                        { value: "monocle", label: "Monocle" }
                    ], dlg.draft.layout)
                    current: dlg.draft.layout ?? ""
                    onPicked: v => dlg.put("layout", v)
                }
            }
            SRow {
                visible: dlg.effLayout === "master"
                label: "Orientation"
                sub: "Where the master area goes"
                changed: dlg.opts.orientation !== undefined
                onResetRequested: dlg.setOpt("orientation", undefined)
                Dropdown {
                    width: 240
                    options: page.withExtra([
                        { value: "", label: "Default" },
                        { value: "left", label: "Left" },
                        { value: "right", label: "Right" },
                        { value: "top", label: "Top" },
                        { value: "bottom", label: "Bottom" },
                        { value: "center", label: "Center" }
                    ], dlg.opts.orientation)
                    current: dlg.opts.orientation ?? ""
                    onPicked: v => dlg.setOpt("orientation", v)
                }
            }
            SRow {
                visible: dlg.effLayout === "scrolling"
                label: "Direction"
                sub: "Where new windows appear and the layout scrolls"
                changed: dlg.opts.direction !== undefined
                onResetRequested: dlg.setOpt("direction", undefined)
                Dropdown {
                    width: 240
                    options: page.withExtra([
                        { value: "", label: "Default" },
                        { value: "right", label: "Right" },
                        { value: "left", label: "Left" },
                        { value: "down", label: "Down" },
                        { value: "up", label: "Up" }
                    ], dlg.opts.direction)
                    current: dlg.opts.direction ?? ""
                    onPicked: v => dlg.setOpt("direction", v)
                }
            }
            SRow {
                visible: dlg.otherOpts.length > 0
                label: "Other layout options"
                sub: dlg.otherOpts.map(k => k + "=" + String(dlg.opts[k])).join(" · ") + " (kept as they are)"
                IconButton { icon: "delete"; size: 30; iconSize: 18; fg: Theme.error; onClicked: dlg.dropOther() }
            }
        }

        // 7. animation
        SGroup {
            title: "Animation"
            SRow {
                label: "Animation"
                sub: "Style used when switching to this workspace"
                changed: dlg.has("animation")
                onResetRequested: dlg.drop("animation")
                Dropdown {
                    width: 240
                    options: page.withExtra([
                        { value: "", label: "Default" },
                        { value: "slide", label: "Slide" },
                        { value: "slidevert", label: "Slide vertically" },
                        { value: "fade", label: "Fade" },
                        { value: "slidefade", label: "Slide and fade" },
                        { value: "slidefadevert", label: "Slide and fade vertically" }
                    ], dlg.draft.animation)
                    current: dlg.draft.animation ?? ""
                    onPicked: v => dlg.put("animation", v)
                }
            }
        }

        // 8. name
        SGroup {
            title: "Name"
            SRow {
                label: "Default name"
                sub: "Name shown for this workspace"
                changed: dlg.has("default_name")
                onResetRequested: dlg.drop("default_name")
                LiveField {
                    width: 220
                    text: String(dlg.draft.default_name ?? "")
                    placeholder: "e.g. web"
                    onTyped: t => dlg.put("default_name", t)
                }
            }
        }

        // 9. preview of the exact line that is written
        SGroup {
            title: "Preview"
            Txt {
                Layout.fillWidth: true
                Layout.leftMargin: 14
                Layout.rightMargin: 14
                Layout.bottomMargin: dlg.draft.enabled === false ? 2 : 12
                text: dlg.selectorValid ? "hl.workspace_rule(" + HyprConf.lua(HyprConf.strip(dlg.build())) + ")" : "(selector required)"
                textFormat: Text.PlainText
                font.family: Config.s.monoFont
                font.pixelSize: 12
                color: Theme.subtext
                wrapMode: Text.WrapAnywhere
                elide: Text.ElideNone
            }
            Txt {
                visible: dlg.draft.enabled === false
                Layout.fillWidth: true
                Layout.leftMargin: 14
                Layout.rightMargin: 14
                Layout.bottomMargin: 12
                text: "This rule is switched off in the list, so it is not written until you switch it on."
                font.pixelSize: 11
                color: Theme.subtext
                wrapMode: Text.WordWrap
                elide: Text.ElideNone
            }
        }
    }

    // Text field that looks like SField but reports every keystroke, so validation, the preview and
    // Save always see what is typed (SField only commits on Enter / focus loss).
    component LiveField: Rectangle {
        id: lf
        property string text
        property string placeholder
        property bool mono: false
        property bool bad: false
        signal typed(string text)
        implicitWidth: 260
        implicitHeight: 34
        radius: 12
        color: Theme.containerHigh
        border.width: lf.bad || lfInput.activeFocus ? 1 : 0
        border.color: lf.bad ? Theme.error : Theme.primary
        TextInput {
            SoftType {}
            id: lfInput
            anchors.fill: parent
            anchors.leftMargin: 10
            anchors.rightMargin: 10
            verticalAlignment: TextInput.AlignVCenter
            text: lf.text
            color: Theme.text
            font.family: lf.mono ? Config.s.monoFont : Config.s.font
            font.pixelSize: 13
            clip: true
            selectByMouse: true
            onTextEdited: lf.typed(text)
            Txt {
                anchors.verticalCenter: parent.verticalCenter
                visible: !lfInput.text && !lfInput.activeFocus
                text: lf.placeholder
                color: Theme.subtext
            }
        }
    }
}
