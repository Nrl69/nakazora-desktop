pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import qs
import qs.components
import qs.components.settings
import qs.services
import "keybinds"
import "keybinds/combo.js" as Combo
import "keybinds/binds.js" as Binds

// Keybinds.
// Adapted from HyprMod (GPL-3.0).
// - "Your shortcuts" = HyprConf.d.binds: { keys: "SUPER + Q", dispatcher: { name, args }, flags: {...}, enabled?, replaces? }.
//   HyprConf.generate() writes each enabled one as hl.bind(keys, hl.dsp.<name>(args...), flags).
// - "Existing shortcuts" = what Hyprland has live (hyprctl -j binds) minus your own, enriched with the real action
//   by scripts/hypr-binds.lua (it reads hyprland.lua with a mocked hl table; in Lua mode hyprctl only says "__lua").
//   Switching one off adds its keys to HyprConf.d.unbinds (written as pcall(hl.unbind, keys) before every hl.bind);
//   Edit turns it off and adds your own version (`replaces` remembers which one, so deleting yours brings it back).
// Names (dispatchers, bind flags) come from /usr/share/hypr/stubs/hl.meta.lua (Hyprland 0.56.2) through
// data/dispatchers.json. Every change goes through HyprConf.update(): saved, regenerated and reloaded at once.
// Parts are in keybinds/.
ColumnLayout {
    id: page
    spacing: 12

    // ── state ───────────────────────────────────────────
    property string query: ""

    // editor
    property var draft: ({ keys: "", entryId: "", vals: {}, custom: null, flags: {}, turnOff: false })
    property int editIndex: -1                  // index in HyprConf.d.binds, -1 = new
    property string overrideOf: ""              // keys of the existing shortcut this one replaces
    property string editorNote: ""
    property string pickGroup: "apps"
    property bool argsMore: false
    property bool flagsMore: false
    property int lastCode: 0                    // nativeScanCode (xkb keycode) of the last recorded key

    readonly property alias queries: hyprQueries
    // HyprConf.dsp as a value, for the functions in binds.js
    readonly property var toDsp: (name, args) => HyprConf.dsp(name, args)

    // ── settings that change how keys are recorded ──────
    readonly property bool grabOff: HyprConf.isSet("binds:disable_keybind_grabbing") ? Binds.truthy(HyprConf.d.options["binds:disable_keybind_grabbing"]) : queries.grabOffLive
    readonly property bool bySym: HyprConf.isSet("input:resolve_binds_by_sym") ? Binds.truthy(HyprConf.d.options["input:resolve_binds_by_sym"]) : queries.bySymLive
    readonly property bool useUsTable: {
        const first = String(HyprConf.value("input:kb_layout") ?? "").split(",")[0].trim();
        return (first === "" || first === "us") && !bySym;
    }

    // ── catalog ─────────────────────────────────────────
    readonly property var entries: {
        const out = [];
        for (const g of (queries.catalog.groups ?? []))
            for (const e of (g.dispatchers ?? []))
                out.push(Object.assign({ group: g.id, groupLabel: g.label }, e));
        return out;
    }
    readonly property var entryById: {
        const m = {};
        for (const e of entries)
            m[e.id] = e;
        return m;
    }
    readonly property var groupOptions: (queries.catalog.groups ?? []).map(g => ({ value: g.id, label: g.label }))
    readonly property var actionOptions: entries.filter(e => e.group === pickGroup).map(e => ({ value: e.id, label: e.label }))

    function hit(hay) {
        const q = query.trim().toLowerCase();
        return q === "" || hay.includes(q);
    }

    // ── your shortcuts ──────────────────────────────────
    readonly property var ownBinds: HyprConf.d.binds ?? []
    function ownMatch(b) {
        const d = b?.dispatcher ?? {};
        return d.name ? Binds.matchDispatcher(entries, d.name, d.args) : null;
    }
    function ownAction(b) {
        const m = ownMatch(b);
        return Binds.actionText(m, b?.dispatcher?.name, b?.dispatcher?.args, toDsp);
    }
    readonly property var ownRows: Binds.buildOwnRows(ownBinds, entries, toDsp)
    readonly property var ownShown: ownRows.filter(r => page.hit(r.hay))

    function openNew() {
        openDraft("", null, {}, -1, "", "");
    }
    function openEdit(i) {
        const b = ownBinds[i];
        if (!b)
            return;
        const f = Binds.isObj(b.flags) ? Binds.clone(b.flags) : {};
        if (b.description && f.description === undefined)
            f.description = String(b.description);
        openDraft(String(b.keys ?? ""), b.dispatcher, f, i, "", "");
    }
    // writing before hypr.json has loaded would save an empty set of settings
    function change(fn) {
        if (HyprConf.loaded)
            HyprConf.update(fn);
    }
    function removeOwn(i) {
        page.change(n => {
            const o = n.binds.splice(i, 1)[0];
            // deleting your version of an existing shortcut brings the original back
            const rep = o ? String(o.replaces ?? "") : "";
            if (rep !== "" && !Binds.replacedBy(n.binds, rep))
                n.unbinds = Binds.without(n.unbinds, rep);
        });
    }
    function setOwnEnabled(i, on) {
        page.change(n => {
            if (!n.binds[i])
                return;
            if (on)
                delete n.binds[i].enabled;
            else
                n.binds[i].enabled = false;
        });
    }

    // ── existing shortcuts (hyprctl + reader) ───────────
    readonly property var existingRows: Binds.buildExisting(ownBinds, HyprConf.d.unbinds ?? [], queries.live, queries.reader, entries, toDsp)
    readonly property var existingCards: {
        const shown = existingRows.filter(r => page.hit(r.hay));
        const lite = r => ({ uid: r.uid, title: r.title, sub: r.sub, on: r.active, editable: r.submap === "", toggle: r.submap === "" });
        const cards = [];
        for (const g of (queries.catalog.groups ?? [])) {
            const rows = shown.filter(r => r.submap === "" && r.group === g.id);
            if (rows.length)
                cards.push({ title: g.label + " · " + rows.length, rows: rows.map(lite) });
        }
        const other = shown.filter(r => r.submap === "" && r.group === "unknown");
        if (other.length)
            cards.push({ title: "Lua functions / unknown · " + other.length, rows: other.map(lite) });
        const submaps = [];
        for (const r of shown)
            if (r.submap !== "" && !submaps.includes(r.submap))
                submaps.push(r.submap);
        for (const s of submaps) {
            const rows = shown.filter(r => r.submap === s);
            cards.push({ title: "Submap: " + s + " · " + rows.length, rows: rows.map(lite) });
        }
        return cards;
    }
    readonly property bool anyStillActive: existingRows.some(r => r.stillActive)

    function toggleExisting(uid) {
        const r = existingRows[uid];
        if (!r || r.submap !== "")
            return;
        if (r.active) {
            page.change(n => {
                if (!n.unbinds.includes(r.keys))
                    n.unbinds.push(r.keys);
            });
        } else {
            // switch it back on: drop every unbind for that combination
            page.change(n => {
                n.unbinds = n.unbinds.filter(k => k !== r.keys && (r.combo === "" || Combo.comboOf(k, "") !== r.combo));
            });
        }
    }
    function editExisting(uid) {
        const r = existingRows[uid];
        if (!r || r.submap !== "")
            return;
        // already replaced by one of yours: edit that one
        const mine = ownBinds.findIndex(b => b.replaces && r.combo !== "" && Combo.comboOf(b.replaces, "") === r.combo);
        if (mine >= 0) {
            openEdit(mine);
            return;
        }
        openDraft(r.keys, r.dsp, r.prefFlags, -1, r.keys, r.note);
    }

    // ── editor ──────────────────────────────────────────
    readonly property string draftEntryId: draft.entryId ?? ""
    readonly property var draftEntry: entryById[draftEntryId] ?? null
    readonly property var draftParsed: Combo.parseKeys(draft.keys)
    readonly property bool keysOk: draftParsed.ok
    readonly property bool hasAdvancedArgs: !!draftEntry && (draftEntry.args ?? []).some(a => a.advanced && a.const === undefined)
    // arg rows depend on a plain string so typing never rebuilds them
    readonly property string argKey: draftEntryId + "|" + (argsMore ? "1" : "0")
    readonly property var argNames: namesFor(argKey)
    function namesFor(k) {
        const parts = k.split("|");
        const e = entryById[parts[0]];
        if (!e)
            return [];
        return (e.args ?? []).filter(a => a.const === undefined && (!a.advanced || parts[1] === "1")).map(a => a.name);
    }
    function argDef(name) {
        return (draftEntry?.args ?? []).find(a => a.name === name) ?? null;
    }
    readonly property bool argsOk: draftEntry ? (draftEntry.args ?? []).every(a => Binds.argOk(a, page.draft.vals[a.name])) : !!draft.custom
    readonly property bool canSave: HyprConf.loaded && keysOk && (!!draftEntry || !!draft.custom) && argsOk
    readonly property bool mouseHint: !!draftEntry?.mouse && keysOk && !/^mouse:/i.test(draftParsed.key)

    readonly property string draftCombo: keysOk ? Combo.comboId(draftParsed.mask, draftParsed.key, "") : ""
    readonly property var ownConflicts: draftCombo === "" ? [] : ownBinds.filter((b, i) => i !== page.editIndex && b.enabled !== false && Combo.comboOf(b.keys, "") === page.draftCombo)
    readonly property var exConflicts: draftCombo === "" ? [] : existingRows.filter(r => r.active && r.submap === "" && r.combo === page.draftCombo
                                                                                     && !(page.overrideOf && Combo.comboOf(page.overrideOf, "") === r.combo))
    readonly property var conflictLines: ownConflicts.map(b => Combo.fmtKeys(b.keys) + " → " + ownAction(b) + " (your shortcut)")
                                         .concat(exConflicts.map(r => r.title + " → " + r.action + " (the config)"))
    readonly property var turnOffKeys: draft.turnOff ? exConflicts.map(r => r.keys) : []

    readonly property var devList: {
        const d = draft.flags?.device;
        return Binds.isObj(d) && Array.isArray(d.list) ? d.list.map(String) : [];
    }
    readonly property bool devInclusive: !(Binds.isObj(draft.flags?.device) && draft.flags.device.inclusive === false)
    readonly property var keptFlags: Object.keys(Binds.isObj(draft.flags) ? draft.flags : {}).filter(k => !Binds.knownFlags.includes(k))
    readonly property bool advancedFlagsSet: ["long_press", "click", "drag", "transparent", "ignore_mods", "dont_inhibit", "submap_universal", "allow_input_capture"].some(k => page.draft.flags?.[k] === true) || devList.length > 0

    readonly property string draftLua: {
        const name = draftEntry ? draftEntry.name : (draft.custom?.name ?? "");
        if (!name)
            return "-- choose an action";
        const args = draftEntry ? Binds.buildArgs(draftEntry, draft.vals) : (draft.custom.args ?? []);
        const f = Binds.cleanFlags(draft.flags);
        const lines = [];
        const off = (overrideOf ? [overrideOf] : []).concat(turnOffKeys);
        for (const k of off)
            lines.push("pcall(hl.unbind, " + HyprConf.lua(k) + ")");
        const keys = keysOk ? Combo.normKeys(draft.keys) : String(draft.keys ?? "");
        lines.push("hl.bind(" + HyprConf.lua(keys) + ", " + HyprConf.dsp(name, args) + (Object.keys(f).length ? ", " + HyprConf.lua(f) : "") + ")");
        return lines.join("\n");
    }

    function openDraft(keys, dsp, flags, idx, orig, note) {
        editor.recorder.stopRec();
        const m = dsp?.name ? Binds.matchDispatcher(entries, dsp.name, dsp.args) : null;
        draft = {
            keys: String(keys ?? ""),
            entryId: m ? m.entry.id : "",
            vals: m ? m.vals : {},
            custom: !m && dsp?.name ? { name: String(dsp.name), args: Binds.clone(Array.isArray(dsp.args) ? dsp.args : []) } : null,
            flags: Binds.isObj(flags) ? Binds.clone(flags) : {},
            turnOff: false
        };
        if (m)
            pickGroup = m.entry.group;
        else if (!(queries.catalog.groups ?? []).some(g => g.id === pickGroup))
            pickGroup = queries.catalog.groups?.[0]?.id ?? "";
        editIndex = idx;
        overrideOf = orig ?? "";
        editorNote = note ?? "";
        // open "More options" when something in there is already set
        argsMore = !!m && (m.entry.args ?? []).some(a => a.advanced && a.const === undefined && !Binds.isEmptyVal(a, m.vals[a.name])
                                                         && !(a.default !== undefined && Binds.typed(a, m.vals[a.name]) === a.default));
        flagsMore = advancedFlagsSet;
        lastCode = 0;
        queries.refreshPickers();
        editor.open();
    }
    function setDraft(k, v) {
        const n = Object.assign({}, draft);
        n[k] = v;
        draft = n;
    }
    function setVal(name, v) {
        const vals = Object.assign({}, draft.vals);
        vals[name] = v;
        setDraft("vals", vals);
    }
    function setFlag(k, v) {
        const f = Object.assign({}, draft.flags);
        if (v === undefined)
            delete f[k];
        else
            f[k] = v;
        setDraft("flags", f);
    }
    function chooseEntry(id) {
        const e = entryById[id];
        if (!e)
            return;
        // keep values of same-named fields when switching between forms of an action
        const fresh = Binds.readVals(e, [], true);
        const old = draftEntry;
        if (old) {
            for (const a of (e.args ?? [])) {
                const oa = (old.args ?? []).find(x => x.name === a.name && x.type === a.type);
                if (oa && draft.vals[a.name] !== undefined && (a.type !== "choice" || (a.choices ?? []).some(c => c.value === draft.vals[a.name])))
                    fresh[a.name] = draft.vals[a.name];
            }
        }
        const n = Object.assign({}, draft);
        n.entryId = id;
        n.vals = fresh;
        n.custom = null;
        draft = n;
        pickGroup = e.group;
        argsMore = false;
    }
    function clearCustom() {
        const n = Object.assign({}, draft);
        n.custom = null;
        n.entryId = "";
        n.vals = {};
        draft = n;
    }
    function pairsOf(name) {
        const v = draft.vals[name];
        return Array.isArray(v) ? v : [];
    }
    function pairAt(name, i) {
        return pairsOf(name)[i] ?? { k: "", v: "" };
    }
    function setPair(name, i, field, t) {
        const l = pairsOf(name).map(p => Object.assign({}, p));
        if (!l[i])
            return;
        l[i][field] = t;
        setVal(name, l);
    }
    function addPair(name) {
        setVal(name, pairsOf(name).concat([{ k: "", v: "" }]));
    }
    function removePair(name, i) {
        setVal(name, pairsOf(name).filter((p, j) => j !== i));
    }
    function setDevices(list, inclusive) {
        if (!list.length) {
            setFlag("device", undefined);
            return;
        }
        const o = { list: list };
        if (inclusive === false)
            o.inclusive = false;
        setFlag("device", o);
    }

    // keys editing
    function setKeysText(t) {
        lastCode = 0;
        setDraft("keys", t);
    }
    function toggleMod(bit) {
        const p = Combo.parseKeys(draft.keys);
        setDraft("keys", Combo.modNames(p.mask ^ bit).concat(p.rest).join(" + "));
    }
    function setKeyPart(k) {
        const p = Combo.parseKeys(draft.keys);
        lastCode = 0;
        setDraft("keys", Combo.joinKeys(p.mask, k));
    }
    function useKeyCode() {
        if (lastCode > 0)
            setDraft("keys", Combo.joinKeys(draftParsed.mask, "code:" + lastCode));
    }

    // pick lists for argument fields
    readonly property var appOptions: {
        const list = DesktopEntries.applications.values.filter(a => !a.noDisplay && a.command && a.command.length > 0);
        list.sort((a, b) => a.name.localeCompare(b.name));
        return list.map(a => ({ value: Array.from(a.command).map(x => Binds.shq(String(x))).join(" "), label: a.name, icon: a.icon }));
    }
    function pickOptions(a) {
        if (!a)
            return [];
        let out = [];
        if (a.picker === "app")
            out = appOptions;
        else if (a.picker === "monitor")
            out = queries.monitorNames.map(n => ({ value: n, label: n }));
        else if (a.picker === "window")
            out = queries.clientClasses.map(c => ({ value: "class:^(" + Binds.regexEsc(c) + ")$", label: c }));
        return out.concat((a.suggestions ?? []).map(s => ({ value: String(s.value), label: s.label })));
    }

    function commit() {
        if (!canSave)
            return;
        const keys = Combo.normKeys(draft.keys);
        const dispatcher = draftEntry ? { name: draftEntry.name, args: Binds.buildArgs(draftEntry, draft.vals) }
                                      : { name: draft.custom.name, args: Binds.clone(draft.custom.args ?? []) };
        const flags = Binds.cleanFlags(draft.flags);
        const also = turnOffKeys.slice();
        const i = editIndex;
        const orig = overrideOf;
        page.change(n => {
            if (!Array.isArray(n.binds))
                n.binds = [];
            if (!Array.isArray(n.unbinds))
                n.unbinds = [];
            const addUnbind = k => {
                if (k && !n.unbinds.includes(k))
                    n.unbinds.push(k);
            };
            if (i >= 0 && i < n.binds.length) {
                // edit in place: keeps enabled, replaces and anything else stored on it
                const o = n.binds[i];
                o.keys = keys;
                o.dispatcher = dispatcher;
                o.flags = flags;
                delete o.description;          // kept in flags.description
                if (also.length && !o.replaces)
                    o.replaces = also[0];
            } else {
                const b = { keys: keys, dispatcher: dispatcher, flags: flags };
                if (orig)
                    b.replaces = orig;
                else if (also.length)
                    b.replaces = also[0];
                n.binds.push(b);
            }
            addUnbind(orig);
            for (const k of also)
                addUnbind(k);
        });
    }

    // the key recorder (keybinds/KeyRecorder.qml) has a new combination
    function applyRecorded(keys, releaseFlag, code) {
        const n = Object.assign({}, draft);
        n.keys = keys;
        if (releaseFlag) {
            n.flags = Object.assign({}, draft.flags);
            n.flags.release = true;
        }
        draft = n;
        lastCode = code;
    }

    HyprQueries {
        id: hyprQueries
    }
    // stops Hyprland's own shortcuts from firing while a combination is being recorded
    ShortcutInhibitor {
        window: page.QsWindow.window
        enabled: editor.recorder.recording
        onCancelled: editor.recorder.stopRec()
    }

    // ── header ──────────────────────────────────────────
    RowLayout {
        Layout.fillWidth: true
        spacing: 8
        LiveField {
            Layout.fillWidth: true
            glyph: "search"
            placeholder: "Search shortcuts…"
            text: page.query
            onEdited: t => page.query = t
        }
        IconButton {
            icon: "refresh"
            size: 34
            iconSize: 18
            onClicked: page.queries.refreshAll()
        }
        SButton {
            primary: true
            icon: "add"
            text: "Add shortcut"
            onClicked: page.openNew()
        }
    }

    Note {
        visible: !HyprConf.loaded
        text: "Your Hyprland settings haven't loaded yet, so changes are switched off for now."
    }

    // ── your shortcuts ──────────────────────────────────
    SGroup {
        title: "Your shortcuts" + (page.ownBinds.length ? " · " + page.ownBinds.length : "")
        Repeater {
            model: page.ownShown
            OwnRow {
                id: own
                onEditRequested: page.openEdit(own.modelData.i)
                onDeleteRequested: page.removeOwn(own.modelData.i)
                onToggleRequested: page.setOwnEnabled(own.modelData.i, !own.modelData.on)
            }
        }
        Hint {
            visible: page.ownShown.length === 0
            text: page.ownBinds.length === 0 ? "No shortcuts of your own yet. Add one, or edit an existing shortcut below to make your own version."
                                             : "None of your shortcuts match “" + page.query.trim() + "”."
        }
    }

    // ── existing shortcuts ──────────────────────────────
    Txt {
        Layout.fillWidth: true
        Layout.leftMargin: 6
        Layout.rightMargin: 6
        Layout.topMargin: 6
        text: "These come with Nakazora or from your user.lua. Switch one off to disable it, or edit it to replace it with your own version."
        font.pixelSize: 12
        color: Theme.subtext
        wrapMode: Text.WordWrap
        elide: Text.ElideNone
    }
    Note {
        visible: page.queries.readerProblem !== ""
        text: page.queries.readerProblem
    }
    Note {
        visible: page.queries.readerPartial !== ""
        text: page.queries.readerPartial
    }
    Note {
        visible: page.queries.liveError !== ""
        text: page.queries.liveError
    }
    Note {
        visible: page.anyStillActive
        text: "Still active: it is set in user.lua, which is loaded after these settings. Remove it there."
    }
    Note {
        visible: page.query.trim() !== "" && page.ownShown.length === 0 && page.existingCards.length === 0
        text: "No shortcuts match “" + page.query.trim() + "”."
        color: Theme.subtext
    }
    Repeater {
        model: page.existingCards
        SGroup {
            id: card
            required property var modelData
            title: card.modelData.title
            Repeater {
                model: card.modelData.rows
                ExistingRow {
                    id: existing
                    onEditRequested: page.editExisting(existing.modelData.uid)
                    onToggleRequested: page.toggleExisting(existing.modelData.uid)
                }
            }
        }
    }

    // ── editor dialog ───────────────────────────────────
    BindEditor {
        id: editor
        page: page
    }
}
