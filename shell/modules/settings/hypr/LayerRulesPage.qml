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

// Layer rules: blur, dim, animate or hide shell surfaces (bars, launchers, notifications, wallpapers)
// by their namespace. One row = one hl.layer_rule(spec); the fields are exactly HL.LayerRuleSpec from
// /usr/share/hypr/stubs/hl.meta.lua (Hyprland 0.56.2). Data: HyprConf.d.layerRules. Every change goes
// through HyprConf.update(), which saves, regenerates the Lua file and reloads Hyprland right away.
ColumnLayout {
    id: page
    spacing: 12

    readonly property var rules: HyprConf.d.layerRules ?? []
    property var draft: ({ match: { namespace: "" }, blur: true })
    property int editIndex: -1              // -1 = new rule
    property var openLayers: []             // [{ ns, monitors, levels, count }] from hyprctl -j layers

    // the effect fields of HL.LayerRuleSpec, in display order
    readonly property var effectKeys: ["blur", "blur_popups", "xray", "ignore_alpha", "dim_around", "no_anim", "animation", "no_screen_share", "order", "above_lock"]
    readonly property var knownKeys: effectKeys.concat(["match", "name", "enabled", "id"])
    readonly property var fxLabels: ({
        blur: "Blur", blur_popups: "Blur popups", xray: "Xray", ignore_alpha: "Ignore alpha", dim_around: "Dim around",
        no_anim: "No animations", animation: "Animation", no_screen_share: "No screen share", order: "Order", above_lock: "Above lock"
    })
    // wlr-layer-shell levels, as hyprctl -j layers numbers them
    readonly property var levelNames: ["background", "bottom", "top", "overlay"]

    readonly property bool alphaOn: draft.ignore_alpha !== undefined && draft.ignore_alpha !== false
    readonly property var styleOptions: {
        const base = [
            { value: "", label: "Default (no override)" },
            { value: "slide", label: "Slide" },
            { value: "slide top", label: "Slide from top" },
            { value: "slide bottom", label: "Slide from bottom" },
            { value: "slide left", label: "Slide from left" },
            { value: "slide right", label: "Slide from right" },
            { value: "popin", label: "Pop in" },
            { value: "fade", label: "Fade" }
        ];
        const a = draft.animation;
        if (typeof a === "string" && a !== "" && !base.some(o => o.value === a))
            base.push({ value: a, label: a + " (custom)" });
        return base;
    }
    readonly property var layerOptions: openLayers.map(l => ({
        value: l.ns,
        label: l.ns + "  —  " + l.monitors.join(", ") + " · " + l.levels.join("/") + (l.count > 1 ? " ×" + l.count : "")
    }))
    readonly property string pickPlaceholder: openLayers.length ? "Pick from open layers" : "No open layers"

    // ── reading rules ───────────────────────────────────
    function isObj(v: var): bool {
        return v !== null && typeof v === "object" && !Array.isArray(v);
    }
    function nsOf(r: var): string {
        return isObj(r?.match) && typeof r.match.namespace === "string" ? r.match.namespace : "";
    }
    function valid(r: var): bool {
        return nsOf(r).trim() !== "" && effectKeys.some(k => r[k] !== undefined);
    }
    function aboveLock(v: var): int {
        return v === true ? 1 : (typeof v === "number" ? v : 0);
    }
    function orderText(r: var): string {
        return r.order === undefined || r.order === null ? "" : String(r.order);
    }
    // row title: friendly effect labels joined with " + "
    function summary(r: var): string {
        const out = [];
        for (const k of effectKeys.filter(x => r[x] !== undefined)) {
            const v = r[k];
            if (k === "ignore_alpha" && typeof v === "number")
                out.push("Ignore alpha ≤ " + v.toFixed(2));
            else if (k === "animation")
                out.push("Animation: " + v);
            else if (k === "order" && typeof v === "number")
                out.push("Order " + v);
            else if (k === "above_lock" && (v === true || v === 1))
                out.push("Above lock");
            else if (k === "above_lock" && v === 2)
                out.push("Above lock (interactive)");
            else if (v === true)
                out.push(fxLabels[k]);
            else
                out.push(fxLabels[k] + ": " + v);
        }
        // keys this page does not model (kept as they are)
        for (const k of Object.keys(r))
            if (!knownKeys.includes(k))
                out.push(k + " = " + HyprConf.lua(r[k]));
        return out.length ? out.join(" + ") : "No effect";
    }
    // row subtitle: what it matches, its name, disabled
    function subline(r: var): string {
        const m = isObj(r.match) ? r.match : {};
        const parts = ["namespace: " + (m.namespace !== undefined ? String(m.namespace) : "not set")];
        for (const k of Object.keys(m).sort())
            if (k !== "namespace")
                parts.push(k + ": " + String(m[k]));
        if (r.name)
            parts.push(String(r.name));
        if (r.enabled === false)
            parts.push("disabled");
        return parts.join(" · ");
    }
    // exactly what HyprConf.generate() writes for this rule
    function preview(r: var): string {
        if (!valid(r))
            return "(rule incomplete)";
        const line = "hl.layer_rule(" + HyprConf.lua(HyprConf.strip(r)) + ")";
        return r.enabled === false ? "-- disabled: not written\n" + line : line;
    }

    // ── editing the draft (always a new object, so bindings update) ──
    function setKey(k: string, v: var): void {
        const n = Object.assign({}, draft);
        if (v === undefined)
            delete n[k];
        else
            n[k] = v;
        draft = n;
    }
    function setNamespace(t: string): void {
        const m = Object.assign({}, isObj(draft.match) ? draft.match : {});
        m.namespace = t.trim();
        setKey("match", m);
    }
    // SField keeps typed text when the stored value does not change; put it back to the bound value
    function resync(f: var, get: var): void {
        f.text = "​";
        f.text = Qt.binding(get);
    }

    function openNew(ns: string): void {
        editIndex = -1;
        draft = { match: { namespace: ns }, blur: true };
        refreshLayers();
        editor.open();
    }
    function openEdit(i: int): void {
        const r = rules[i];
        if (!r)
            return;
        editIndex = i;
        draft = JSON.parse(JSON.stringify(r));
        refreshLayers();
        editor.open();
    }
    function commit(): void {
        if (!valid(draft))
            return;
        const r = JSON.parse(JSON.stringify(draft));
        const i = editIndex;
        HyprConf.update(n => {
            if (i >= 0 && i < n.layerRules.length)
                n.layerRules[i] = r;
            else
                n.layerRules.push(r);
        });
    }

    // ── list actions (saved and reloaded right away) ────
    function moveRule(i: int, dir: int): void {
        const j = i + dir;
        if (i < 0 || j < 0 || i >= rules.length || j >= rules.length)
            return;
        HyprConf.update(n => {
            const [r] = n.layerRules.splice(i, 1);
            n.layerRules.splice(j, 0, r);
        });
    }
    function removeRule(i: int): void {
        HyprConf.update(n => {
            n.layerRules.splice(i, 1);
        });
    }
    function setRuleEnabled(i: int, on: bool): void {
        HyprConf.update(n => {
            if (on)
                delete n.layerRules[i].enabled;
            else
                n.layerRules[i].enabled = false;
        });
    }

    // ── open layer surfaces (hyprctl -j layers) ─────────
    function anchored(ns: string): string {
        return "^(" + ns.replace(/[.*+?^${}()|[\]\\]/g, "\\$&") + ")$";
    }
    function refreshLayers(): void {
        layersProc.running = true;
    }
    function parseLayers(txt: string): void {
        const by = {};
        try {
            const j = JSON.parse(txt);
            for (const mon of Object.keys(j)) {
                const levels = j[mon]?.levels ?? {};
                for (const lv of Object.keys(levels)) {
                    for (const s of (levels[lv] ?? []).filter(x => !!x?.namespace)) {
                        const ns = String(s.namespace);
                        const e = by[ns] ?? (by[ns] = { ns: ns, monitors: [], levels: [], count: 0 });
                        if (!e.monitors.includes(mon))
                            e.monitors.push(mon);
                        const ln = levelNames[Number(lv)] ?? lv;
                        if (!e.levels.includes(ln))
                            e.levels.push(ln);
                        e.count++;
                    }
                }
            }
        } catch (err) {}
        openLayers = Object.values(by).sort((a, b) => a.ns.localeCompare(b.ns));
    }

    Process {
        id: layersProc
        command: ["hyprctl", "-j", "layers"]
        stdout: StdioCollector {
            onStreamFinished: page.parseLayers(text)
        }
    }
    // keep the list current while the page is open
    Timer {
        id: layersTimer
        interval: 400
        onTriggered: page.refreshLayers()
    }
    Connections {
        target: Hyprland
        function onRawEvent(e) {
            if (e.name === "openlayer" || e.name === "closelayer")
                layersTimer.restart();
        }
    }
    Component.onCompleted: refreshLayers()

    // ── header: count, pick, add ────────────────────────
    RowLayout {
        visible: page.rules.length > 0
        Layout.fillWidth: true
        spacing: 8
        Txt {
            Layout.leftMargin: 6
            text: page.rules.length === 1 ? "1 rule" : page.rules.length + " rules"
            font.pixelSize: 12
            color: Theme.subtext
        }
        Item { Layout.fillWidth: true }
        Dropdown {
            Layout.preferredWidth: 250
            options: page.layerOptions
            placeholder: page.pickPlaceholder
            onPicked: v => page.openNew(page.anchored(v))
        }
        SButton {
            primary: true
            icon: "add"
            text: "Add rule"
            onClicked: page.openNew("")
        }
    }

    // ── empty state ─────────────────────────────────────
    Rectangle {
        visible: page.rules.length === 0
        Layout.fillWidth: true
        implicitHeight: emptyCol.implicitHeight + 48
        radius: SLook.cardRadius
        color: SLook.card
        border.width: 1
        border.color: SLook.edge
        Column {
            id: emptyCol
            anchors.centerIn: parent
            width: Math.min(parent.width - 48, 470)
            spacing: 8
            Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                width: 50; height: 50; radius: 25
                color: SLook.field
                Icon { anchors.centerIn: parent; text: "layers"; size: 25; color: Theme.subtext }
            }
            Txt {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "No layer rules"
                font.pixelSize: 15
                font.weight: Font.DemiBold
            }
            Txt {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                elide: Text.ElideNone
                font.pixelSize: 12
                color: Theme.subtext
                text: "Blur, dim, animate or hide shell surfaces (bars, launchers, notifications, wallpapers) by their namespace."
            }
            Item { width: 1; height: 4 }
            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: 8
                Dropdown {
                    width: 250
                    options: page.layerOptions
                    placeholder: page.pickPlaceholder
                    onPicked: v => page.openNew(page.anchored(v))
                }
                SButton {
                    anchors.verticalCenter: parent.verticalCenter
                    icon: "add"
                    text: "Add rule"
                    onClicked: page.openNew("")
                }
            }
        }
    }

    // ── the list ────────────────────────────────────────
    SGroup {
        visible: page.rules.length > 0
        title: "Layer rules"
        Repeater {
            model: page.rules
            Item {
                id: rr
                required property var modelData
                required property int index
                readonly property bool on: modelData.enabled !== false
                Layout.fillWidth: true
                implicitHeight: Math.max(58, info.implicitHeight + 20)

                Rectangle {
                    anchors.fill: parent
                    radius: SLook.radius
                    color: rowHover.hovered ? SLook.field : "transparent"
                    Behavior on color { CAnim {} }
                }
                HoverHandler { id: rowHover }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: page.openEdit(rr.index)
                }

                Icon {
                    id: ri
                    x: 14
                    anchors.verticalCenter: parent.verticalCenter
                    text: "layers"
                    size: 20
                    color: Theme.subtext
                    opacity: rr.on ? 1 : 0.55
                }
                Column {
                    id: info
                    anchors.left: ri.right
                    anchors.leftMargin: 12
                    anchors.right: acts.left
                    anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 1
                    opacity: rr.on ? 1 : 0.55
                    Txt {
                        width: parent.width
                        text: page.summary(rr.modelData)
                        wrapMode: Text.Wrap
                        maximumLineCount: 2
                    }
                    Txt {
                        width: parent.width
                        text: page.subline(rr.modelData)
                        font.pixelSize: 11
                        color: Theme.subtext
                        wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                        maximumLineCount: 2
                    }
                }
                Row {
                    id: acts
                    anchors.right: parent.right
                    anchors.rightMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 2
                    SSwitch {
                        anchors.verticalCenter: parent.verticalCenter
                        on: rr.on
                        onToggled: page.setRuleEnabled(rr.index, !rr.on)
                    }
                    Item { width: 8; height: 1 }
                    RowAction {
                        icon: "arrow_upward"
                        shown: rr.index > 0
                        onClicked: page.moveRule(rr.index, -1)
                    }
                    RowAction {
                        icon: "arrow_downward"
                        shown: rr.index < page.rules.length - 1
                        onClicked: page.moveRule(rr.index, 1)
                    }
                    RowAction {
                        icon: "edit"
                        onClicked: page.openEdit(rr.index)
                    }
                    RowAction {
                        icon: "delete"
                        danger: true
                        onClicked: page.removeRule(rr.index)
                    }
                }
            }
        }
    }
    Txt {
        visible: page.rules.length > 1
        Layout.fillWidth: true
        Layout.leftMargin: 6
        text: "Rules are written to Hyprland in this order."
        font.pixelSize: 11
        color: Theme.subtext
    }
    Txt {
        Layout.fillWidth: true
        Layout.leftMargin: 6
        Layout.rightMargin: 6
        text: "Only rules made here are listed. hl.layer_rule lines in your user.lua still apply, but are not shown."
        font.pixelSize: 11
        color: Theme.subtext
        wrapMode: Text.WordWrap
        elide: Text.ElideNone
    }

    // ── editor ──────────────────────────────────────────
    // one on/off effect row; model entries are { k, label, sub } (k = an HL.LayerRuleSpec boolean field)
    Component {
        id: fxRow
        SRow {
            id: fr
            required property var modelData
            label: fr.modelData.label
            sub: fr.modelData.sub
            SSwitch {
                on: page.draft[fr.modelData.k] === true
                onToggled: page.setKey(fr.modelData.k, page.draft[fr.modelData.k] === true ? undefined : true)
            }
        }
    }

    SDialog {
        id: editor
        title: page.editIndex < 0 ? "New layer rule" : "Edit layer rule"
        acceptText: "Save"
        canAccept: page.valid(page.draft)
        onAccepted: {
            // take focus off the text fields so a value typed without Enter is committed first
            editor.forceActiveFocus();
            page.commit();
        }

        SGroup {
            title: "Match"
            SRow {
                label: "Namespace"
                sub: "RegEx on the layer's namespace (see hyprctl layers), e.g. waybar, ^(rofi|wofi)$, notifications. Press Enter to confirm."
                SField {
                    id: nsField
                    width: 240
                    mono: true
                    placeholder: "^(waybar)$"
                    text: page.nsOf(page.draft)
                    onEdited: t => {
                        page.setNamespace(t);
                        page.resync(nsField, () => page.nsOf(page.draft));
                    }
                }
            }
            SRow {
                label: "Pick from open layers"
                sub: "Fills in an exact match for that namespace."
                Row {
                    spacing: 6
                    Dropdown {
                        width: 230
                        options: page.layerOptions
                        current: page.openLayers.find(l => page.anchored(l.ns) === page.nsOf(page.draft))?.ns
                        placeholder: page.pickPlaceholder
                        onPicked: v => page.setNamespace(page.anchored(v))
                    }
                    IconButton {
                        anchors.verticalCenter: parent.verticalCenter
                        icon: "refresh"
                        size: 34
                        iconSize: 18
                        onClicked: page.refreshLayers()
                    }
                }
            }
        }

        SGroup {
            title: "Blur"
            Repeater {
                model: [
                    { k: "blur", label: "Blur", sub: "Blurs what is behind this layer" },
                    { k: "blur_popups", label: "Blur popups", sub: "Also blurs behind popups of this layer" },
                    { k: "xray", label: "Xray", sub: "Blur xray mode for this layer (global: decoration:blur:xray)" }
                ]
                delegate: fxRow
            }
            SRow {
                label: "Ignore alpha"
                sub: "No blur behind pixels at or below an opacity threshold"
                SSwitch {
                    on: page.alphaOn
                    onToggled: page.setKey("ignore_alpha", page.alphaOn ? undefined : 0.3)
                }
            }
            SRow {
                visible: page.alphaOn
                label: "Threshold"
                sub: typeof page.draft.ignore_alpha === "number" ? "Pixels with opacity ≤ this are not blurred behind"
                                                                 : "Set to " + String(page.draft.ignore_alpha) + " in the config; move the slider to use a number"
                SSlider {
                    from: 0
                    to: 1
                    step: 0.05
                    value: typeof page.draft.ignore_alpha === "number" ? page.draft.ignore_alpha : 0.3
                    onMoved: v => page.setKey("ignore_alpha", Math.round(v * 100) / 100)
                }
            }
        }

        SGroup {
            title: "Animation"
            Repeater {
                model: [
                    { k: "no_anim", label: "No animations", sub: "Disables animations for this layer" }
                ]
                delegate: fxRow
            }
            SRow {
                label: "Animation style"
                sub: "Sets a specific animation style for this layer"
                Dropdown {
                    width: 220
                    options: page.styleOptions
                    current: typeof page.draft.animation === "string" ? page.draft.animation : ""
                    onPicked: v => page.setKey("animation", v === "" ? undefined : v)
                }
            }
        }

        SGroup {
            title: "Visibility & stacking"
            Repeater {
                model: [
                    { k: "dim_around", label: "Dim around", sub: "Dims everything behind the layer (strength: decoration:dim_around)" },
                    { k: "no_screen_share", label: "No screen share", sub: "Hides the layer from screen sharing" }
                ]
                delegate: fxRow
            }
            SRow {
                label: "Above lock screen"
                sub: "Above lock: drawn above the lock screen. Interactive: also usable on the lock screen."
                Segmented {
                    small: true
                    options: [
                        { label: "Off", value: 0 },
                        { label: "Above lock", value: 1 },
                        { label: "Interactive", value: 2 }
                    ]
                    current: page.aboveLock(page.draft.above_lock)
                    onPicked: v => page.setKey("above_lock", v === 0 ? undefined : v)
                }
            }
            SRow {
                label: "Order"
                sub: "Space-reservation priority; higher wins, can be negative. Empty = default."
                SField {
                    id: ordField
                    width: 80
                    mono: true
                    placeholder: "default"
                    text: page.orderText(page.draft)
                    onEdited: t => {
                        const s = t.trim();
                        const n = Number(s);
                        if (s === "")
                            page.setKey("order", undefined);
                        else if (isFinite(n))
                            page.setKey("order", Math.round(n));
                        // show the stored value (drops text that is not a number)
                        page.resync(ordField, () => page.orderText(page.draft));
                    }
                }
            }
        }

        SGroup {
            title: "Rule"
            SRow {
                label: "Name"
                sub: "Optional; written as the rule's name"
                SField {
                    id: nameField
                    width: 220
                    placeholder: "optional"
                    text: typeof page.draft.name === "string" ? page.draft.name : ""
                    onEdited: t => {
                        const s = t.trim();
                        page.setKey("name", s === "" ? undefined : s);
                        page.resync(nameField, () => typeof page.draft.name === "string" ? page.draft.name : "");
                    }
                }
            }
            SRow {
                label: "Enabled"
                sub: "Off: kept in this list but not written to Hyprland"
                SSwitch {
                    on: page.draft.enabled !== false
                    onToggled: page.setKey("enabled", page.draft.enabled === false ? undefined : false)
                }
            }
        }

        SGroup {
            title: "Preview"
            TextEdit {
                SoftType {}
                Layout.fillWidth: true
                Layout.leftMargin: 14
                Layout.rightMargin: 14
                Layout.topMargin: 2
                readOnly: true
                selectByMouse: true
                wrapMode: TextEdit.WrapAtWordBoundaryOrAnywhere
                text: page.preview(page.draft)
                color: page.valid(page.draft) ? Theme.text : Theme.subtext
                selectionColor: Theme.primary
                selectedTextColor: Theme.primaryText
                font.family: Config.s.monoFont
                font.pixelSize: 12
            }
            Txt {
                Layout.fillWidth: true
                Layout.leftMargin: 14
                Layout.rightMargin: 14
                Layout.topMargin: 6
                Layout.bottomMargin: 12
                text: "Save writes it to " + HyprConf.target.replace(Quickshell.env("HOME"), "~") + " and reloads Hyprland."
                font.pixelSize: 11
                color: Theme.subtext
                wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                elide: Text.ElideNone
            }
        }
    }

    // small round action on a rule row: transparent until hovered; `shown: false` keeps its place
    component RowAction: IconButton {
        id: ra
        property bool shown: true
        property bool danger: false
        size: 30
        iconSize: 18
        opacity: shown ? 1 : 0
        enabled: shown
        bg: hh.hovered ? Theme.containerHigh : "transparent"
        fg: ra.danger && hh.hovered ? Theme.error : Theme.subtext
        HoverHandler { id: hh }
    }
}
