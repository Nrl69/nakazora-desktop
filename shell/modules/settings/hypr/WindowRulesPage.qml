pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell.Io
import qs
import qs.components
import qs.components.settings
import qs.services
import "windowrules"
import "windowrules/catalog.js" as Catalog
import "windowrules/rules.js" as Rules

// Window rules.
// Adapted from HyprMod (GPL-3.0).
// Data: HyprConf.d.windowRules = [{ name?, enabled?: false, match: { key: value }, <effect>: value, ... }]
// in evaluation order: rules run top to bottom and the last matching rule wins. Every enabled rule is
// written as hl.window_rule({...}); a disabled rule stays in the list but is left out of the file.
// Every change goes through HyprConf.update(), which saves, regenerates the Lua file and reloads.
// The match keys and effects are in windowrules/catalog.js; the list rows and dialogs are in windowrules/.
ColumnLayout {
    id: page
    spacing: 12

    readonly property var rules: HyprConf.d.windowRules ?? []
    property var removed: []             // [{ rule, index }] deleted while this page was open

    // open windows (hyprctl -j clients) and monitors (hyprctl -j monitors all)
    property var clients: []
    property var monitors: []

    // editor
    property int editIndex: -1           // -1 = new rule
    property var draft: ({ match: { "class": "" }, float: true })
    property var picked: null            // window picked in the editor: new conditions are filled from it
    property var matchKeys: []
    property var staticKeys: []
    property var dynamicKeys: []
    property var customKeys: []
    property bool customMatchOpen: false

    // window picker
    property string pickTarget: "new"    // "new" = start a new rule, "editor" = fill the open editor
    property var pickSel: null
    property string pickQuery: ""

    // ── editor-derived values ───────────────────────────
    readonly property var cleanDraft: Rules.cleaned(draft)
    readonly property bool hasCondition: Object.keys(cleanDraft.match).length > 0
    readonly property bool hasEffect: Rules.effectKeysOf(cleanDraft).length > 0
    readonly property string previewText: "hl.window_rule(" + HyprConf.lua(HyprConf.strip(cleanDraft)) + ")"
    readonly property var matchAddOptions: Catalog.matchKinds.filter(k => !(k.key in (draft.match ?? {})))
                                                    .map(k => ({ value: k.key, label: k.label }))
                                                    .concat([{ value: "__custom__", label: "Custom matcher…" }])
    readonly property var pickList: {
        const q = pickQuery.trim().toLowerCase();
        return clients.filter(c => !q || [c["class"], c.title, c.initialClass, c.initialTitle].some(s => String(s ?? "").toLowerCase().includes(q)));
    }

    // ── rule list ───────────────────────────────────────
    function moveRule(i, d) {
        const j = i + d;
        if (i < 0 || j < 0 || j >= rules.length)
            return;
        HyprConf.update(n => {
            const t = n.windowRules[i];
            n.windowRules[i] = n.windowRules[j];
            n.windowRules[j] = t;
        });
    }
    function setRuleEnabled(i, on) {
        HyprConf.update(n => {
            if (!n.windowRules[i])
                return;
            if (on)
                delete n.windowRules[i].enabled;
            else
                n.windowRules[i].enabled = false;
        });
    }
    function removeRule(i) {
        const r = rules[i];
        if (!r)
            return;
        removed = removed.concat([{ rule: JSON.parse(JSON.stringify(r)), index: i }]);
        HyprConf.update(n => n.windowRules.splice(i, 1));
    }
    function restoreRule(j) {
        const e = removed[j];
        if (!e)
            return;
        HyprConf.update(n => n.windowRules.splice(Math.min(e.index, n.windowRules.length), 0, e.rule));
        removed = removed.filter((_, k) => k !== j);
    }
    function forgetRemoved(j) {
        removed = removed.filter((_, k) => k !== j);
    }

    // ── editor ──────────────────────────────────────────
    function openEditor(i, preset, win) {
        editIndex = i;
        picked = win ?? null;
        customMatchOpen = false;
        const src = (i >= 0 && rules[i]) ? rules[i] : (preset ?? { match: { "class": "" }, float: true });
        const r = JSON.parse(JSON.stringify(src));
        if (!Rules.isObj(r.match) || !Object.keys(r.match).length)
            r.match = { "class": "" };
        draft = r;
        editDlg.open();
    }
    function saveEditor() {
        const r = Rules.cleaned(draft);
        const i = editIndex;
        HyprConf.update(n => {
            if (i >= 0 && i < n.windowRules.length)
                n.windowRules[i] = r;
            else
                n.windowRules.push(r);
        });
    }
    function setDraft(fn) {
        const n = JSON.parse(JSON.stringify(draft));
        if (!Rules.isObj(n.match))
            n.match = {};
        fn(n);
        draft = n;
    }
    // the row lists only change when keys are added or removed, so typing never rebuilds the rows
    function syncKeys() {
        const mk = Object.keys(Rules.isObj(draft.match) ? draft.match : {});
        if (!Rules.sameList(mk, matchKeys))
            matchKeys = mk;
        const ek = Rules.effectKeysOf(draft);
        const st = ek.filter(k => Catalog.effectsByKey[k]?.group === "static");
        const dy = ek.filter(k => Catalog.effectsByKey[k]?.group === "dynamic");
        const cu = ek.filter(k => !Catalog.effectsByKey[k]);
        if (!Rules.sameList(st, staticKeys))
            staticKeys = st;
        if (!Rules.sameList(dy, dynamicKeys))
            dynamicKeys = dy;
        if (!Rules.sameList(cu, customKeys))
            customKeys = cu;
    }
    onDraftChanged: syncKeys()

    function setName(t) {
        setDraft(n => {
            if (t === "")
                delete n.name;
            else
                n.name = t;
        });
    }
    function toggleDraftEnabled() {
        setDraft(n => {
            if (n.enabled === false)
                delete n.enabled;
            else
                n.enabled = false;
        });
    }
    function setMatch(k, v) {
        setDraft(n => {
            n.match[k] = v;
        });
    }
    function removeMatch(k) {
        setDraft(n => {
            delete n.match[k];
            if (!Object.keys(n.match).length)
                n.match = { "class": "" };
        });
    }
    function addMatch(k) {
        setMatch(k, matchDefault(k));
    }
    function setEffect(k, v) {
        setDraft(n => {
            n[k] = v;
        });
    }
    function removeEffect(k) {
        setDraft(n => {
            delete n[k];
        });
    }
    function addEffect(k) {
        setEffect(k, defaultFor(k));
    }
    function addOptions(group) {
        return Catalog.effectCatalog.filter(e => e.group === group && !(e.key in draft)).map(e => ({ value: e.key, label: e.label }));
    }
    function defaultFor(key) {
        const s = Catalog.effectSpec(key);
        if (!s || s.type === "bool")
            return true;
        if (s.type === "mon")
            return monitors.length ? monitors[0].name : "";
        const d = s.def;
        return (d !== null && typeof d === "object") ? JSON.parse(JSON.stringify(d)) : (d ?? "");
    }
    function matchDefault(key) {
        if (picked) {
            const v = Rules.prefill(key, picked);
            if (v !== undefined && v !== "")
                return v;
        }
        const k = Catalog.matchKind(key);
        switch (k?.kind) {
        case "bool":
            return true;
        case "choice":
            return k.choices[0];
        case "fsstate":
            return 0;
        default:
            return "";
        }
    }

    // ── window picker ───────────────────────────────────
    function refreshClients() {
        clientsProc.running = true;
    }
    function openPicker(target) {
        pickTarget = target;
        pickSel = null;
        pickQuery = "";
        refreshClients();
        pickDlg.open();
    }
    function usePicked(c) {
        if (!c)
            return;
        const m = Rules.baseMatch(c);
        if (pickTarget === "editor") {
            picked = c;
            setDraft(n => {
                n.match = m;
            });
        } else {
            openEditor(-1, { match: m, float: true }, c);
        }
    }

    Process {
        id: clientsProc
        command: ["hyprctl", "-j", "clients"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    page.clients = JSON.parse(text).filter(c => c.mapped && (c["class"] || c.title));
                } catch (e) {
                    page.clients = [];
                }
                if (page.pickSel && !page.clients.some(c => c.address === page.pickSel.address))
                    page.pickSel = null;
            }
        }
    }
    Process {
        id: monitorsProc
        command: ["hyprctl", "-j", "monitors", "all"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    page.monitors = JSON.parse(text).map(m => ({ name: m.name, description: m.description ?? "" }));
                } catch (e) {
                    page.monitors = [];
                }
            }
        }
    }

    Component.onCompleted: {
        syncKeys();
        refreshClients();
        monitorsProc.running = true;
    }

    // ── page ────────────────────────────────────────────
    RowLayout {
        Layout.fillWidth: true
        visible: page.rules.length > 0
        spacing: 8
        SButton { icon: "add"; text: "Add rule"; primary: true; onClicked: page.openEditor(-1, null, null) }
        SButton { icon: "select_window"; text: "Pick from open window"; onClicked: page.openPicker("new") }
        Item { Layout.fillWidth: true }
    }

    Txt {
        visible: page.rules.length >= 2
        Layout.fillWidth: true
        Layout.leftMargin: 6
        text: "Rules apply top to bottom; when two rules set the same effect, the lower one wins."
        color: Theme.subtext
        font.pixelSize: 12
        wrapMode: Text.WordWrap
        elide: Text.ElideNone
    }

    // empty state
    SGroup {
        visible: page.rules.length === 0
        ColumnLayout {
            Layout.fillWidth: true
            Layout.margins: 18
            spacing: 10
            Icon { Layout.alignment: Qt.AlignHCenter; text: "select_window"; size: 32; color: Theme.subtext }
            Txt { Layout.alignment: Qt.AlignHCenter; text: "No window rules"; font.pixelSize: 15; font.weight: Font.DemiBold }
            Txt {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                text: "No window rules yet. Make apps float, open on a workspace, change opacity and more."
                color: Theme.subtext
                wrapMode: Text.WordWrap
                elide: Text.ElideNone
            }
            RowLayout {
                Layout.alignment: Qt.AlignHCenter
                Layout.topMargin: 4
                spacing: 8
                SButton { icon: "select_window"; text: "Pick from open window"; onClicked: page.openPicker("new") }
                SButton { icon: "add"; text: "Add rule"; primary: true; onClicked: page.openEditor(-1, null, null) }
            }
        }
    }

    SGroup {
        visible: page.rules.length > 0
        title: "Rules · " + page.rules.length
        Repeater {
            model: page.rules
            RuleRow {
                id: ruleRow
                count: page.rules.length
                onEditRequested: page.openEditor(ruleRow.index, null, null)
                onMoveRequested: delta => page.moveRule(ruleRow.index, delta)
                onEnableRequested: on => page.setRuleEnabled(ruleRow.index, on)
                onRemoveRequested: page.removeRule(ruleRow.index)
            }
        }
    }

    SGroup {
        visible: page.removed.length > 0
        title: "Removed while this page was open"
        Repeater {
            model: page.removed
            SRow {
                id: rm
                required property var modelData
                required property int index
                label: Rules.summary(rm.modelData.rule)
                sub: "Was rule " + (rm.modelData.index + 1) + ". Restore puts it back in that place."
                Row {
                    spacing: 6
                    SButton { anchors.verticalCenter: parent.verticalCenter; icon: "undo"; text: "Restore"; onClicked: page.restoreRule(rm.index) }
                    IconButton { anchors.verticalCenter: parent.verticalCenter; icon: "close"; size: 30; iconSize: 17; onClicked: page.forgetRemoved(rm.index) }
                }
            }
        }
    }

    // ── dialogs ─────────────────────────────────────────
    RuleEditor {
        id: editDlg
        page: page
    }

    WindowPicker {
        id: pickDlg
        matches: page.pickList
        total: page.clients.length
        selected: page.pickSel
        query: page.pickQuery
        onQueryEdited: t => page.pickQuery = t
        onSelectRequested: win => page.pickSel = win
        onRefreshRequested: page.refreshClients()
        onChosen: win => page.usePicked(win)
        onAccepted: page.usePicked(page.pickSel)
    }
}
