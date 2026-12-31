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
import "keybinds/rows.js" as Rows

// Keybinds: one list of all shortcuts. A click on the keys of one waits for the new ones.
// - The shortcuts of hypr/hyprland/keybinds.lua have a name. The keys picked for them are HyprConf.d.shortcuts,
//   { name: ["SUPER + Q"] }, which hypr/utils/shortcuts.lua uses when it makes the shortcut.
// - The ones made here are HyprConf.d.binds: { keys, dispatcher: { name, args }, flags: {...}, enabled? }.
// - The ones from user.lua are only shown. scripts/hypr-binds.lua lists all of them.
// Every change goes through HyprConf.update(): saved, written and reloaded at once.
// Actions and flags of the full editor come from data/dispatchers.json (Hyprland 0.56.2).
// Parts are in keybinds/, the logic of the list is in keybinds/rows.js.
// The full editor and its parts are adapted from HyprMod (GPL-3.0).
ColumnLayout {
    id: page
    spacing: 12

    // ── state ───────────────────────────────────────────
    property string query: ""
    property string wanted: ""                  // "what do these keys do?": only the shortcuts with this combination
    property var openSets: ({})                 // sets that show each of their shortcuts
    property var recording: null                // { id: row id, slot: number of the combination, -1 = one more }
    property var question: null                 // { id: row id, text, choices: [{ text, run }] }, see keybinds/Question.qml
    property var fresh: null                    // a new shortcut that only needs its keys: { name, dispatcher, flags }

    // editor
    property var draft: ({ keys: "", entryId: "", vals: {}, custom: null, flags: {}, turnOff: false })
    property int editIndex: -1                  // index in HyprConf.d.binds, -1 = new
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

    // ── the list ────────────────────────────────────────
    readonly property var ownBinds: HyprConf.d.binds ?? []
    readonly property var rows: Rows.build(queries.reader, HyprConf.d, entries, toDsp)
    readonly property var freshRow: fresh ? {
        id: "fresh", kind: "own", fresh: true, name: fresh.name, group: "New", combos: [], sub: "", was: null
    } : null
    readonly property var cards: (freshRow ? [{ title: "New", rows: [freshRow] }] : []).concat(Rows.cards(rows, openSets, matches))
    readonly property bool anyChanged: rows.some(r => r.was)
    function matches(row) {
        if (wanted !== "")
            return row.combos.some(k => Combo.comboOf(k, "") === Combo.comboOf(page.wanted, ""));
        return Rows.matches(row, query.trim().toLowerCase().split(/[\s+]+/).filter(w => w !== ""));
    }
    // There are about a hundred rows, so each is only made when it comes near the view, and then stays. Where a row
    // is, is estimated from the lowest height rows can have: too early is fine, too late would show a gap.
    readonly property int rowHeight: 50
    readonly property var tops: {
        let y = 0;
        return cards.map(c => {
            const top = y;
            y += c.rows.length * rowHeight;
            return top;
        });
    }
    readonly property var view: {
        let p = page.parent;
        while (p && p.contentY === undefined)
            p = p.parent;
        return p;
    }
    readonly property real edge: view ? view.contentY + view.height + 400 : 0
    property real reached: 0
    onEdgeChanged: reached = Math.max(reached, edge)
    function toggleSet(name) {
        openSets = Object.assign({}, openSets, { [name]: !openSets[name] });
    }

    // a row as it is now; what a delegate hands over is a converted copy
    function rowOf(row) {
        return rows.find(r => r.id === row.id) ?? row;
    }

    // ── recording ───────────────────────────────────────
    function record(row, slot, shortcut) {
        const id = row.id;
        question = null;
        // the row that is waiting has to stop first: when it goes away it cancels, and would take the new one along
        recording = null;
        fresh = shortcut ?? null;
        recording = { id: id, slot: slot };
    }
    function stopRecording() {
        recording = null;
        fresh = null;
        question = null;
    }
    function recordNew(shortcut) {
        query = "";
        wanted = "";
        record({ id: "fresh" }, -1, shortcut);
    }
    function recorded(row, slot, combo) {
        const set = row.kind === "set";
        const mask = Combo.parseKeys(combo).mask;
        const no = set && mask === 0 ? "Hold Super, Ctrl or Alt with it." : Combo.refusal(combo);
        if (no) {
            // still waiting for keys: recording is a new object, so the row listens again
            recording = { id: row.id, slot: slot };
            question = { id: row.id, text: no, choices: [] };
            return;
        }
        recording = null;
        const change = row.fresh ? Rows.change([combo], [], {}, {}, { keys: combo, dispatcher: page.fresh.dispatcher, flags: page.fresh.flags })
                     : set ? Rows.replaceSet(rows.filter(r => r.set === row.name), mask)
                     : Rows.replace(rowOf(row), slot, combo);
        const warning = page.fresh?.block || row.blocked || set ? "" : Combo.appWarning(combo);
        if (warning)
            question = { id: row.id, text: warning, choices: [{ text: "Use it anyway", run: () => page.propose(row.id, change) }] };
        else
            propose(row.id, change);
    }
    // makes the change, or asks first when something else has these keys
    function propose(id, change) {
        const taken = Rows.conflicts(change, rows);
        if (!taken.length) {
            finish(change, [], "");
            return;
        }
        const names = taken.map(c => c.row.name).filter((n, i, all) => all.indexOf(n) === i);
        const more = names.length > 1 ? " and " + (names.length - 1) + " more" : "";
        const text = Combo.capText(taken[0].combo) + " is already used for “" + names[0] + "”" + more + ".";
        const free = taken.filter(c => c.row.kind !== "other");
        const choices = [];
        if (Rows.canSwap(change, taken, rows))
            choices.push({ text: "Swap them", run: () => page.finish(change, taken, change.lose[0]) });
        choices.push({ text: free.length < taken.length ? "Use it for both" : id === "all" ? "Take them back" : "Use it here only", run: () => page.finish(change, free, "") });
        question = { id: id, text: text, choices: choices };
    }
    function finish(change, taken, give) {
        page.change(n => Rows.apply(n, change, taken, give, page.queries.reader?.shortcuts ?? []));
        question = null;
        fresh = null;
    }
    function removeKeys(row, slot) {
        recording = null;
        finish(Rows.replace(rowOf(row), slot, ""), [], "");
    }
    function toDefault(row) {
        propose(row.id, Rows.toDefault(row.kind === "set" ? rows.filter(r => r.set === row.name) : [rowOf(row)]));
    }
    function turnOn(row) {
        const combo = rowOf(row).combos[0];
        propose(row.id, Rows.change([combo], [], {}, { [row.own]: combo }));
    }
    // a question belongs to the row it is about: gone when the row is
    onQueryChanged: question = null

    // writing before hypr.json has loaded would save an empty set of settings
    function change(fn) {
        if (HyprConf.loaded)
            HyprConf.update(fn);
    }
    function removeOwn(i) {
        question = null;
        page.change(n => n.binds.splice(i, 1));
    }
    function openFile(path) {
        Quickshell.execDetached(["xdg-open", path]);
    }
    function openNew() {
        openDraft("", null, {}, -1);
    }
    function openEdit(i) {
        const b = ownBinds[i];
        if (!b)
            return;
        const f = Binds.isObj(b.flags) ? Binds.clone(b.flags) : {};
        if (b.description && f.description === undefined)
            f.description = String(b.description);
        openDraft(String(b.keys ?? ""), b.dispatcher, f, i);
    }

    // settings of an older version: see Rows.adopt
    function adoptOld() {
        if (!HyprConf.loaded || !queries.reader)
            return;
        const n = HyprConf.copy();
        if (Rows.adopt(n, queries.reader, d => Binds.plainText(entries, d, toDsp)))
            page.change(d => Object.assign(d, { shortcuts: n.shortcuts, binds: n.binds, unbinds: n.unbinds }));
    }
    readonly property bool canAdopt: HyprConf.loaded && !!queries.reader && entries.length > 0
    onCanAdoptChanged: if (canAdopt) adoptOld()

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

    readonly property var draftChange: Rows.change(keysOk ? [Combo.normKeys(draft.keys)] : [], [], {}, editIndex >= 0 ? { [editIndex]: "" } : {})
    readonly property var draftTaken: Rows.conflicts(draftChange, rows)
    readonly property var conflictLines: draftTaken.map(c => Combo.capText(c.combo) + " → " + c.row.name)
    readonly property var draftFree: draftTaken.filter(c => c.row.kind !== "other")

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
        const keys = keysOk ? Combo.normKeys(draft.keys) : String(draft.keys ?? "");
        return "hl.bind(" + HyprConf.lua(keys) + ", " + HyprConf.dsp(name, args) + (Object.keys(f).length ? ", " + HyprConf.lua(f) : "") + ")";
    }

    function openDraft(keys, dsp, flags, idx) {
        stopRecording();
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
        const i = editIndex;
        const taken = draft.turnOff ? draftFree : [];
        page.change(n => {
            if (i >= 0 && i < n.binds.length) {
                // edit in place: keeps enabled and anything else stored on it
                Object.assign(n.binds[i], { keys: keys, dispatcher: dispatcher, flags: flags });
                delete n.binds[i].description;          // kept in flags.description
            } else {
                n.binds.push({ keys: keys, dispatcher: dispatcher, flags: flags });
            }
            Rows.apply(n, Rows.change([], []), taken, "", page.queries.reader?.shortcuts ?? []);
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
        enabled: editor.recorder.recording || finder.recording || page.recording !== null
        onCancelled: {
            editor.recorder.stopRec();
            page.stopRecording();
        }
    }

    // ── header ──────────────────────────────────────────
    RowLayout {
        Layout.fillWidth: true
        spacing: 8
        LiveField {
            Layout.fillWidth: true
            glyph: "search"
            placeholder: "Search by name or keys, like “super w”"
            text: page.query
            onEdited: t => page.query = t
        }
        // finds out what a combination does by pressing it
        SButton {
            id: find
            Layout.preferredHeight: 34
            icon: page.wanted !== "" ? "close" : "keyboard"
            primary: finder.recording || page.wanted !== ""
            text: finder.recording ? (finder.preview ? finder.preview + " + …" : "Press the keys…")
                : page.wanted !== "" ? Combo.capText(page.wanted) : "What do these keys do?"
            onClicked: {
                if (page.wanted !== "") {
                    page.wanted = "";
                } else {
                    page.stopRecording();
                    page.query = "";
                    finder.start();
                }
            }
            KeyCatcher {
                id: finder
                anchors.fill: parent
                visible: recording
                useUsTable: page.useUsTable
                onRecorded: combo => page.wanted = combo
            }
        }
    }
    Flow {
        Layout.fillWidth: true
        spacing: 8
        SButton {
            primary: true
            icon: "add"
            text: "Open an app"
            onClicked: {
                page.stopRecording();
                apps.open();
            }
        }
        SButton {
            text: "Block keys"
            onClicked: page.recordNew({ name: "Apps won't get these keys", block: true, dispatcher: { name: "no_op", args: [] }, flags: {} })
        }
        SButton {
            text: "Other action"
            onClicked: page.openNew()
        }
        SButton {
            visible: page.anyChanged
            icon: "undo"
            text: "All to default"
            onClicked: page.question = {
                id: "all", text: "Give every shortcut its default keys? The ones you added stay.",
                choices: [{ text: "Yes, all of them", run: () => page.propose("all", Rows.toDefault(page.rows.filter(r => r.was))) }]
            }
        }
    }
    Question {
        page: page
        question: page.question?.id === "all" ? page.question : null
    }

    Note {
        visible: !HyprConf.loaded
        text: "Your Hyprland settings haven't loaded yet, so changes are switched off for now."
    }
    Note {
        visible: page.grabOff
        text: "“Disable keybind grabbing” is on, so shortcuts also do their thing while you press them here. Use “Other action” to type keys instead."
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
        visible: page.cards.length === 0 && !!page.queries.reader
        text: page.wanted !== "" ? Combo.capText(page.wanted) + " is free. The desktop doesn't use it, but an app might."
                                 : "No shortcut matches “" + page.query.trim() + "”."
        color: Theme.subtext
    }

    Repeater {
        model: page.cards
        SGroup {
            id: card
            required property var modelData
            readonly property var host: page
            title: card.modelData.title
            required property int index
            Repeater {
                model: card.modelData.rows
                Loader {
                    id: place
                    required property var modelData
                    required property int index
                    Layout.fillWidth: true
                    Layout.preferredHeight: item?.implicitHeight ?? page.rowHeight
                    active: page.reached > page.tops[card.index] + index * page.rowHeight
                    sourceComponent: ShortcutRow {
                        page: card.host
                        modelData: place.modelData
                        first: place.index === 0
                    }
                }
            }
        }
    }

    AppPicker {
        id: apps
        onPicked: app => page.recordNew({
            name: "Open " + app.name,
            dispatcher: { name: "exec_cmd", args: [Binds.appCommand(app)] },
            flags: { description: "Open " + app.name }
        })
    }

    // ── editor dialog ───────────────────────────────────
    BindEditor {
        id: editor
        page: page
    }
}
