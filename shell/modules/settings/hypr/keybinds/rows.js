// The list of the Keybinds page (../KeybindsPage.qml): its rows, who uses which keys, and what a change does.
// A row: { id, kind, name, sub, group, combos, was, members, caps }.
//   kind "shortcut": one of hypr/hyprland/keybinds.lua; `was` = its default keys when it has others now
//   kind "set":      several of those that share their modifiers, like the ten workspaces (`members`)
//   kind "own":      made on this page (index `own` in HyprConf.d.binds)
//   kind "other":    from user.lua, only shown
.pragma library
.import "combo.js" as Combo
.import "binds.js" as Binds

function same(a, b) {
    const ids = list => list.map(k => Combo.comboOf(k, "")).sort().join(" ");
    return ids(a) === ids(b);
}
function keysOf(shortcut, picked) {
    const p = picked?.[shortcut.name];
    return Array.from(Array.isArray(p) || typeof p?.length === "number" ? p : shortcut.default).map(String);
}
// every word is in the name, or every word is a key of one combination ("super w")
function matches(row, words) {
    const name = Combo.lc([row.name, row.group].concat(row.members ?? []).join("\n"));
    if (words.every(w => name.includes(w)))
        return true;
    return row.combos.some(k => {
        const caps = Combo.caps(k).map(Combo.lc);
        return words.every(w => caps.some(c => c === w || (w.length > 1 && c.startsWith(w))));
    });
}

function shortcutRow(s, picked) {
    const combos = keysOf(s, picked);
    const changed = !same(combos, s.default);
    return {
        id: "s:" + s.name, kind: "shortcut", name: s.name, group: s.group, set: s.set ?? "", combos: combos, device: !!s.device,
        was: changed ? s.default : null, sub: changed ? "Was " + (s.default.map(Combo.capText).join(", ") || "without keys") : ""
    };
}
// one row for a set: its modifiers and "1 … 0", or no caps when its shortcuts have gone different ways
function setRow(name, rows) {
    const parsed = rows.map(r => r.combos.length === 1 ? Combo.parseKeys(r.combos[0]) : null);
    const mask = parsed[0]?.mask;
    const alike = parsed.every(p => p?.ok && p.mask === mask);
    const labels = parsed.map(p => p?.ok ? Combo.keyLabel(p.key) : "");
    const mods = alike ? Combo.modNames(mask).map(m => Combo.modLabels[m] ?? m) : [];
    return {
        id: "set:" + name, kind: "set", name: name, group: rows[0].group, sub: "",
        combos: [].concat(...rows.map(r => r.combos)), members: rows.map(r => r.name), was: rows.some(r => r.was) ? [] : null,
        caps: alike ? mods.concat([labels.length > 4 ? labels[0] + " … " + labels[labels.length - 1] : labels.join(" ")]) : null
    };
}
function ownRow(b, i, entries, toDsp) {
    const d = b.dispatcher ?? {};
    const action = Binds.actionText(d.name ? Binds.matchDispatcher(entries, d.name, d.args) : null, d.name, d.args, toDsp);
    const desc = Binds.descOf(b.flags, b.description);
    const words = Binds.flagWords(b.flags);
    const blocked = d.name === "no_op";
    return {
        id: "own:" + i, kind: "own", own: i, blocked: blocked, off: b.enabled === false,
        name: blocked ? "Apps don't get these keys" : desc || action,
        group: blocked ? "Blocked keys" : "Added by you", combos: b.keys ? [String(b.keys)] : [],
        sub: [b.enabled === false ? "Off" : "", blocked ? Combo.appUse(b.keys) : desc ? action : "", words.join(", ")].filter(x => x).join(" · "), was: null
    };
}
function otherRow(b, i, entries, toDsp) {
    const d = b.dispatcher;
    const action = d ? Binds.actionText(Binds.matchDispatcher(entries, d.name, d.args), d.name, d.args, toDsp) : "A Lua function";
    return {
        id: "other:" + i, kind: "other", name: Binds.descOf(b.flags, "") || action, group: "From your own files", file: b.file ?? "",
        combos: [String(b.keys)], was: null, sub: "In " + b.source.replace(":", ", line ") + (b.submap ? ", submap " + b.submap : ""), submap: b.submap ?? ""
    };
}

// every row that can hold keys, sets left out
function build(reader, d, entries, toDsp) {
    const shortcuts = (reader?.shortcuts ?? []).map(s => shortcutRow(s, d.shortcuts));
    const own = (d.binds ?? []).map((b, i) => ownRow(b, i, entries, toDsp));
    const others = (reader?.binds ?? []).filter(b => !b.named).map((b, i) => otherRow(b, i, entries, toDsp));
    return own.filter(r => !r.blocked).concat(own.filter(r => r.blocked), shortcuts, others);
}
// what is shown: groups of rows, a set as one row unless its name is in `open`
function cards(rows, open, matches) {
    const out = [];
    const put = (group, row) => {
        let card = out.find(c => c.title === group);
        if (!card)
            out.push(card = { title: group, rows: [] });
        card.rows.push(row);
    };
    const done = {};
    for (const r of rows) {
        if (!r.set) {
            if (matches(r))
                put(r.group, r);
            continue;
        }
        if (done[r.set])
            continue;
        done[r.set] = true;
        const members = rows.filter(x => x.set === r.set);
        const head = setRow(r.set, members);
        if (!matches(head))
            continue;
        put(r.group, Object.assign(head, { open: !!open[r.set] }));
        if (open[r.set])
            for (const m of members)
                put(r.group, Object.assign({}, m, { inset: true }));
    }
    return out;
}

// ── changes ─────────────────────────────────────────
// A change: { keys: { shortcut name: [combos] }, own: { index: combo }, add: a new bind or null, gain, lose }
function change(gain, lose, keys, own, add) {
    return { gain: gain, lose: lose, keys: keys ?? {}, own: own ?? {}, add: add ?? null };
}
// `combo` in place of number `i` of a row's keys; i = -1 adds it, combo = "" removes that one
function replace(row, i, combo) {
    const old = i >= 0 ? row.combos[i] ?? "" : "";
    if (row.kind === "own")
        return change(combo ? [combo] : [], old ? [old] : [], {}, { [row.own]: combo });
    const list = row.combos.slice();
    if (i >= 0)
        list.splice(i, 1, ...(combo ? [combo] : []));
    else
        list.push(combo);
    const seen = {};
    const left = list.filter(k => {
        const id = Combo.comboOf(k, "");
        const twice = seen[id];
        seen[id] = true;
        return !twice;
    });
    return change(combo ? [combo] : [], old ? [old] : [], { [row.name]: left });
}
// other modifiers for all shortcuts of a set, which keep their own key; `rows` are its members
function replaceSet(rows, mask) {
    const keys = {};
    for (const r of rows) {
        const base = Combo.parseKeys(r.combos[0] ?? r.was?.[0] ?? "");
        keys[r.name] = [Combo.joinKeys(mask, base.key)];
    }
    return change([].concat(...Object.values(keys)), [], keys);
}
function toDefault(rows) {
    const keys = {};
    for (const r of rows)
        if (r.was)
            keys[r.name] = r.was.slice();
    return change([].concat(...Object.values(keys)), rows.length === 1 ? rows[0].combos.slice() : [], keys);
}
// rows outside the change that already have one of its new keys: [{ row, combo }]
function conflicts(ch, rows) {
    const ids = ch.gain.map(k => Combo.comboOf(k, ""));
    const out = [];
    // shortcuts that are each only for some keyboards or mice can share keys
    const forDevices = rows.some(r => r.device && ch.keys[r.name]);
    for (const r of rows) {
        if (r.off || r.submap || (forDevices && r.device) || (r.kind === "shortcut" && ch.keys[r.name]) || (r.kind === "own" && ch.own[r.own] !== undefined))
            continue;
        for (const k of r.combos)
            if (ids.includes(Combo.comboOf(k, "")))
                out.push({ row: r, combo: k });
    }
    return out;
}
// the two can trade keys: one combination each way, and nothing else has the old one
function canSwap(ch, clash, rows) {
    return clash.length === 1 && clash[0].row.kind !== "other" && ch.gain.length === 1 && ch.lose.length === 1 && !ch.add
        && conflicts(change(ch.lose, [], ch.keys, ch.own), rows).length === 0;
}
// writes a change into a copy of HyprConf.d; `clash` rows lose the keys, or get `give` for them
function apply(n, ch, clash, give, shortcuts) {
    const setKeys = (name, combos) => {
        const s = shortcuts.find(x => x.name === name);
        if (s && same(combos, s.default))
            delete n.shortcuts[name];
        else
            n.shortcuts[name] = combos;
    };
    const setOwn = (i, combo) => {
        const b = n.binds[i];
        b.keys = combo;
        delete b.enabled;
        b.flags = Binds.isObj(b.flags) ? b.flags : {};
        // a modifier on its own only works when it is let go
        if (Combo.isLone(Combo.parseKeys(combo).key))
            b.flags.release = true;
    };
    for (const c of clash) {
        if (c.row.kind === "own")
            setOwn(c.row.own, give);
        else if (c.row.kind === "shortcut")
            setKeys(c.row.name, keysOf(shortcuts.find(s => s.name === c.row.name), n.shortcuts)
                .map(k => Combo.comboOf(k, "") === Combo.comboOf(c.combo, "") ? give : k).filter(k => k));
    }
    for (const name of Object.keys(ch.keys))
        setKeys(name, ch.keys[name]);
    for (const i of Object.keys(ch.own))
        setOwn(i, ch.own[i]);
    if (ch.add) {
        n.binds.push(ch.add);
        setOwn(n.binds.length - 1, ch.add.keys);
    }
    // blocked keys without keys are nothing
    n.binds = n.binds.filter(b => b.keys || b.dispatcher?.name !== "no_op");
}

// Settings of an older version switched a shortcut off with an unbind and put another one in its place. Turns
// those into picked keys; returns false when there was nothing to do. `text` gives an action as comparable text.
function adopt(n, reader, text) {
    const shortcuts = reader.shortcuts ?? [];
    const named = (reader.binds ?? []).filter(b => b.named);
    let found = false;
    for (const k of (n.unbinds ?? []).slice()) {
        const id = Combo.comboOf(k, "");
        const mine = shortcuts.filter(s => keysOf(s, n.shortcuts).some(x => Combo.comboOf(x, "") === id));
        if (!id || !mine.length)
            continue;
        found = true;
        for (const s of mine) {
            const action = named.find(b => b.flags?.description === s.name)?.dispatcher;
            const i = n.binds.findIndex(b => b.replaces && Combo.comboOf(b.replaces, "") === id && b.enabled !== false && action
                                             && text(b.dispatcher) === text(action));
            const moved = i >= 0 ? String(n.binds.splice(i, 1)[0].keys) : "";
            n.shortcuts[s.name] = keysOf(s, n.shortcuts).map(x => Combo.comboOf(x, "") === id ? moved : x).filter(x => x);
        }
        n.unbinds = n.unbinds.filter(x => x !== k);
    }
    for (const b of n.binds)
        if (b.replaces && !n.unbinds.includes(b.replaces)) {
            delete b.replaces;
            found = true;
        }
    return found;
}
