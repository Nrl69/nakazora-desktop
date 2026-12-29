// Actions, flags and list rows for the Keybinds page (../KeybindsPage.qml and its parts).
// `toDsp` is HyprConf.dsp, `entries` the flattened action catalog of data/dispatchers.json.
// Adapted from HyprMod (GPL-3.0).
.pragma library
.import "combo.js" as Combo

// HL.BindOptions booleans (0.56.2 stubs)
// "mouse" is not in the 0.56.2 stubs but Hyprland accepts it (configs use it for drag/resize binds)
var boolFlags = ["repeating", "locked", "release", "mouse", "non_consuming", "transparent", "ignore_mods", "dont_inhibit", "long_press", "submap_universal", "click", "drag", "allow_input_capture"];
var knownFlags = boolFlags.concat(["description", "device"]);
var flagWordMap = ({
    repeating: "Repeat", locked: "Locked", release: "Release", non_consuming: "Pass-through", long_press: "Long press",
    click: "Click", drag: "Drag", transparent: "Transparent", ignore_mods: "Ignore modifiers", dont_inhibit: "Not inhibitable",
    submap_universal: "All submaps", allow_input_capture: "Input capture", mouse: "Mouse"
});

function truthy(v) {
    return v === true || v === 1 || v === "1" || v === "true";
}
function isObj(v) {
    return v !== null && typeof v === "object" && !Array.isArray(v);
}
function clone(v) {
    return v === undefined ? undefined : JSON.parse(JSON.stringify(v));
}

// ── dispatcher <-> catalog ──────────────────────────
function argFits(a, v) {
    switch (a.type) {
    case "string": return typeof v === "string" || typeof v === "number";
    case "int": return typeof v === "number" && Math.round(v) === v;
    case "bool": return typeof v === "boolean";
    case "choice": return (a.choices ?? []).some(c => c.value === v);
    case "table": return isObj(v) || (Array.isArray(v) && v.length === 0);
    }
    return false;
}
function emptyTable(v) {
    return (Array.isArray(v) && v.length === 0) || (isObj(v) && Object.keys(v).length === 0);
}
// { entry, vals } for a dispatcher name + args, or null (shown as a custom action)
function matchDispatcher(entries, name, args) {
    const list = Array.isArray(args) ? args : [];
    let best = null;
    let bestScore = -1;
    for (const e of entries) {
        if (e.name !== name)
            continue;
        const defs = e.args ?? [];
        let score = 0;
        if (e.call === "none") {
            if (!(list.length === 0 || (list.length === 1 && emptyTable(list[0]))))
                continue;
        } else if (e.call === "args") {
            if (list.length > defs.length)
                continue;
            let ok = true;
            for (let i = 0; i < defs.length && ok; i++) {
                const v = list[i];
                if (v === undefined || v === null)
                    ok = !!defs[i].optional || defs[i].default !== undefined;
                else
                    ok = argFits(defs[i], v);
            }
            if (!ok)
                continue;
            score = list.length;
        } else {
            if (list.length > 1)
                continue;
            const t = list.length === 0 ? {} : (isObj(list[0]) ? list[0] : (emptyTable(list[0]) ? {} : null));
            if (t === null)
                continue;
            const names = defs.map(a => a.name);
            let ok = Object.keys(t).every(k => names.includes(k));
            for (const a of defs) {
                if (!ok)
                    break;
                const has = t[a.name] !== undefined && t[a.name] !== null;
                if (a.const !== undefined)
                    ok = has && t[a.name] === a.const;
                else if (has)
                    ok = argFits(a, t[a.name]);
                else
                    ok = a.default !== undefined || !!a.optional;
            }
            if (!ok)
                continue;
            score = Object.keys(t).length;
        }
        if (score > bestScore) {
            best = e;
            bestScore = score;
        }
    }
    return best ? { entry: best, vals: readVals(best, list, false) } : null;
}
// editor values: strings for string/int fields, bool, raw choice value, [{k, v}] for tables
function toEdit(a, v) {
    switch (a.type) {
    case "bool": return v === true;
    case "choice": return v !== undefined && v !== null ? v : (a.choices?.[0]?.value ?? null);
    case "table": return isObj(v) ? Object.keys(v).map(k => ({ k: k, v: String(v[k]) })) : [];
    default: return v === undefined || v === null ? "" : String(v);
    }
}
// fresh = starting values for a new action (initial wins); else a missing field reads as its default
function readVals(e, list, fresh) {
    const vals = {};
    const t = e.call === "table" ? (isObj(list[0]) ? list[0] : {}) : null;
    const defs = e.args ?? [];
    for (let i = 0; i < defs.length; i++) {
        const a = defs[i];
        if (a.const !== undefined)
            continue;
        const raw = t ? t[a.name] : list[i];
        const fallback = fresh ? (a.initial !== undefined ? a.initial : a.default) : (a.default !== undefined ? a.default : a.initial);
        vals[a.name] = toEdit(a, raw !== undefined && raw !== null ? raw : fallback);
    }
    return vals;
}
function tableValue(s) {
    const t = String(s ?? "").trim();
    if (t === "true") return true;
    if (t === "false") return false;
    if (t !== "" && isFinite(Number(t))) return Number(t);
    return t;
}
function typed(a, v) {
    switch (a.type) {
    case "int": return parseInt(String(v ?? "").trim(), 10);
    case "bool": return v === true;
    case "choice": return v;
    case "table": {
        const o = {};
        for (const p of (Array.isArray(v) ? v : [])) {
            const k = String(p.k ?? "").trim();
            if (k !== "")
                o[k] = tableValue(p.v);
        }
        return o;
    }
    default: {
        const s = String(v ?? "").trim();
        return a.numeric && /^-?\d+$/.test(s) ? parseInt(s, 10) : s;
    }
    }
}
function isEmptyVal(a, v) {
    switch (a.type) {
    case "bool": return false;
    case "choice": return v === undefined || v === null;
    case "table": return !(Array.isArray(v) ? v : []).some(p => String(p.k ?? "").trim() !== "");
    default: return String(v ?? "").trim() === "";
    }
}
function argOk(a, v) {
    if (a.const !== undefined)
        return true;
    if (a.type === "table" && !(Array.isArray(v) ? v : []).every(p => String(p.k ?? "").trim() !== "" || String(p.v ?? "").trim() === ""))
        return false;
    if (isEmptyVal(a, v))
        return !!a.optional;
    if (a.type === "int")
        return /^-?\d+$/.test(String(v).trim());
    if (a.type === "choice")
        return (a.choices ?? []).some(c => c.value === v);
    return true;
}
function buildArgs(e, vals) {
    const defs = e.args ?? [];
    if (e.call === "none")
        return [];
    if (e.call === "args") {
        const out = defs.map(a => isEmptyVal(a, vals[a.name]) ? null : typed(a, vals[a.name]));
        while (out.length && out[out.length - 1] === null && defs[out.length - 1].optional)
            out.pop();
        return out;
    }
    const t = {};
    for (const a of defs) {
        if (a.const !== undefined) {
            t[a.name] = a.const;
            continue;
        }
        const v = vals[a.name];
        if (isEmptyVal(a, v))
            continue;
        const tv = typed(a, v);
        if (a.optional && a.default !== undefined && tv === a.default)
            continue;
        t[a.name] = tv;
    }
    return Object.keys(t).length || e.requireTable ? [t] : [];
}
// "Switch workspace: 3" style text for an action
function argSummary(e, vals) {
    const parts = [];
    for (const a of (e.args ?? [])) {
        if (a.const !== undefined || isEmptyVal(a, vals[a.name]))
            continue;
        const tv = typed(a, vals[a.name]);
        if (a.default !== undefined && tv === a.default)
            continue;
        const label = String(a.label ?? a.name).replace(/\s*\(.*\)$/, "");
        if (a.type === "bool")
            parts.push(tv ? label : label + " off");
        else if (a.type === "choice")
            parts.push((a.choices ?? []).find(c => c.value === tv)?.label ?? String(tv));
        else if (a.type === "table")
            parts.push(Object.keys(tv).map(k => k + " = " + tv[k]).join(", "));
        else
            parts.push(String(tv));
    }
    return parts.join(", ");
}
function actionText(m, name, args, toDsp) {
    if (m) {
        const s = argSummary(m.entry, m.vals);
        return m.entry.label + (s ? ": " + s : "");
    }
    return name ? toDsp(name, Array.isArray(args) ? args : []) : "No action";
}

// ── flags ───────────────────────────────────────────
function flagWords(f) {
    if (!isObj(f))
        return [];
    const out = Object.keys(flagWordMap).filter(k => f[k] === true).map(k => flagWordMap[k]);
    if (isObj(f.device) && Array.isArray(f.device.list) && f.device.list.length)
        out.push((f.device.inclusive === false ? "Not on " : "Only on ") + f.device.list.join(", "));
    return out;
}
function liveFlagWords(l) {
    const out = [];
    if (l.repeat) out.push("Repeat");
    if (l.locked) out.push("Locked");
    if (l.release) out.push("Release");
    if (l.non_consuming) out.push("Pass-through");
    if (l.longPress) out.push("Long press");
    if (l.mouse) out.push("Mouse");
    if (l.catch_all) out.push("Catch-all");
    if (l.submap_universal === "true" || l.submap_universal === true) out.push("All submaps");
    return out;
}
// flags of a live bind, for the editor when the config could not be read
function liveFlags(l) {
    const f = {};
    if (l.repeat) f.repeating = true;
    if (l.locked) f.locked = true;
    if (l.release) f.release = true;
    if (l.non_consuming) f.non_consuming = true;
    if (l.longPress) f.long_press = true;
    if (l.submap_universal === "true" || l.submap_universal === true) f.submap_universal = true;
    if (l.allow_input_capture) f.allow_input_capture = true;
    // hyprctl's `mouse` is not copied: it is not an HL.BindOptions field in the 0.56.2 stubs
    if (l.description) f.description = String(l.description);
    return f;
}
function descOf(flags, top) {
    const f = isObj(flags) ? flags : {};
    return String(f.description ?? f.desc ?? top ?? "");
}
// flags as they are written: switched-on booleans, a non-empty description and device list, kept extras
function cleanFlags(f) {
    const o = {};
    if (!isObj(f))
        return o;
    for (const k of Object.keys(f)) {
        if (boolFlags.includes(k)) {
            if (f[k] === true)
                o[k] = true;
        } else if (k === "description") {
            const s = String(f[k] ?? "").trim();
            if (s)
                o.description = s;
        } else if (k === "device") {
            const d = f.device;
            const list = isObj(d) && Array.isArray(d.list) ? d.list.map(String).filter(x => x.trim() !== "") : [];
            if (list.length) {
                o.device = { list: list };
                if (d.inclusive === false)
                    o.device.inclusive = false;
            }
        } else if (f[k] !== undefined) {
            o[k] = clone(f[k]);
        }
    }
    return o;
}

// ── your shortcuts ──────────────────────────────────
function buildOwnRows(binds, entries, toDsp) {
    const out = [];
    for (let i = 0; i < binds.length; i++) {
        const b = binds[i];
        const d = b.dispatcher ?? {};
        const m = d.name ? matchDispatcher(entries, d.name, d.args) : null;
        const action = actionText(m, d.name, d.args, toDsp);
        const desc = descOf(b.flags, b.description);
        const words = flagWords(b.flags);
        const parts = [(m ? m.entry.groupLabel + " · " : "") + action];
        if (desc)
            parts.push(desc);
        if (words.length)
            parts.push(words.join(", "));
        if (b.replaces)
            parts.push("replaces " + Combo.fmtKeys(b.replaces));
        const lua = d.name ? toDsp(d.name, Array.isArray(d.args) ? d.args : []) : "";
        out.push({
            i: i,
            title: Combo.fmtKeys(b.keys),
            sub: parts.join(" · "),
            on: b.enabled !== false,
            hay: [Combo.fmtKeys(b.keys), b.keys, action, d.name, lua, desc, m ? m.entry.groupLabel : ""].map(x => Combo.lc(x)).join("\n")
        });
    }
    return out;
}
function replacedBy(binds, keys) {
    return binds.some(x => x.replaces === keys);
}
function without(list, k) {
    return list.filter(x => x !== k);
}

// ── existing shortcuts (hyprctl + config reader) ────
function buildExisting(own, unbinds, liveRaw, rdr, entries, toDsp) {
    const unb = unbinds.map(String);
    const liveList = [];
    for (const l of (Array.isArray(liveRaw) ? liveRaw : [])) {
        const key = Combo.liveKey(l);
        liveList.push({ l: l, key: key, combo: Combo.comboId(Number(l.modmask ?? 0), key, String(l.submap ?? "")) });
    }
    // your own binds are live too: drop one live entry per enabled own bind (the settings file loads last)
    const dropped = new Set();
    for (const b of own) {
        if (b.enabled === false || !b.dispatcher?.name)
            continue;
        const c = Combo.comboOf(b.keys, "");
        if (!c)
            continue;
        for (let j = liveList.length - 1; j >= 0; j--) {
            if (!dropped.has(j) && liveList[j].combo === c) {
                dropped.add(j);
                break;
            }
        }
    }
    // config binds by combo, in config order
    const byCombo = {};
    for (const x of (rdr?.binds ?? [])) {
        const c = Combo.comboOf(x?.keys, String(x?.submap ?? ""));
        if (c)
            (byCombo[c] = byCombo[c] ?? []).push(x);
    }
    const unbCombos = new Set(unb.map(k => Combo.comboOf(k, "")).filter(c => c !== ""));
    const used = {};
    const rows = [];
    const liveCombos = new Set();
    for (let j = 0; j < liveList.length; j++) {
        if (dropped.has(j))
            continue;
        const x = liveList[j];
        liveCombos.add(x.combo);
        const n = used[x.combo] ?? 0;
        used[x.combo] = n + 1;
        const rd = (byCombo[x.combo] ?? [])[n] ?? null;
        const submap = String(x.l.submap ?? "");
        const off = submap === "" && unbCombos.has(x.combo);
        rows.push(makeRow({
            live: x.l, rd: rd, combo: x.combo, submap: submap,
            keys: rd?.keys ? String(rd.keys) : Combo.joinKeys(Number(x.l.modmask ?? 0), x.key),
            active: !off, stillActive: off, notFound: false
        }, own, entries, toDsp));
    }
    // switched off here: gone from hyprctl after the reload, so they come from the config reader
    const seen = new Set();
    for (const k of unb) {
        const c = Combo.comboOf(k, "");
        if (c && (liveCombos.has(c) || seen.has(c)))
            continue;        // still live (listed above as "still active"), or already listed
        if (c)
            seen.add(c);
        const list = c ? (byCombo[c] ?? []) : [];
        if (list.length) {
            for (const rd of list)
                rows.push(makeRow({ live: null, rd: rd, combo: c, submap: "", keys: k, active: false, stillActive: false, notFound: false }, own, entries, toDsp));
        } else {
            rows.push(makeRow({ live: null, rd: null, combo: c, submap: "", keys: k, active: false, stillActive: false, notFound: true }, own, entries, toDsp));
        }
    }
    for (let i = 0; i < rows.length; i++)
        rows[i].uid = i;
    return rows;
}
function makeRow(o, ownBinds, entries, toDsp) {
    const l = o.live;
    const rd = o.rd;
    let dsp = null;
    let m = null;
    let note = "";
    if (rd && isObj(rd.dispatcher) && rd.dispatcher.name) {
        dsp = { name: String(rd.dispatcher.name), args: Array.isArray(rd.dispatcher.args) ? rd.dispatcher.args : [] };
        m = matchDispatcher(entries, dsp.name, dsp.args);
    }
    let action;
    if (dsp) {
        action = actionText(m, dsp.name, dsp.args, toDsp);
    } else if (rd) {
        action = "Lua function";
        note = "The original runs a Lua function, which can't be copied here. Pick an action for your version.";
    } else if (l) {
        action = l.dispatcher === "__lua" ? "Lua bind" : String(l.dispatcher ?? "") + (l.arg ? " " + l.arg : "");
        note = "The original action is unknown (the config couldn't be read). Pick an action for your version.";
    } else {
        action = "Not found in the config";
        note = "The original isn't in the config any more. Pick an action for your version.";
    }
    const rf = rd && isObj(rd.flags) ? rd.flags : null;
    const desc = l && l.description ? String(l.description) : descOf(rf, "");
    const words = l ? liveFlagWords(l) : flagWords(rf);
    const replaced = !o.active && ownBinds.some(b => b.replaces && Combo.comboOf(b.replaces, "") === o.combo && o.combo !== "");
    const parts = [desc || action];
    if (words.length)
        parts.push(words.join(", "));
    if (!desc && typeof rd?.source === "string" && rd.source)
        parts.push(rd.source.split("/").pop());
    if (o.stillActive)
        parts.push("still active (see the note above)");
    else if (replaced)
        parts.push("replaced by your shortcut");
    else if (!o.active)
        parts.push("off");
    const groupId = o.submap ? "submap" : (m ? m.entry.group : "unknown");
    const groupLabel = o.submap ? "Submap: " + o.submap : (m ? m.entry.groupLabel : "Lua functions / unknown");
    const lua = dsp ? toDsp(dsp.name, dsp.args) : "";
    return {
        keys: o.keys, combo: o.combo, submap: o.submap, active: o.active, stillActive: o.stillActive,
        dsp: dsp, note: dsp && !m ? "" : note, action: action,
        prefFlags: rf ? clone(rf) : (l ? liveFlags(l) : {}),
        group: groupId,
        title: Combo.fmtKeys(o.keys),
        sub: parts.join(" · "),
        hay: [Combo.fmtKeys(o.keys), o.keys, action, dsp?.name ?? (l?.dispatcher ?? ""), lua, desc, groupLabel, o.submap].map(x => Combo.lc(x)).join("\n")
    };
}

// ── pick lists for argument fields ──────────────────
function shq(a) {
    return /^[A-Za-z0-9_@%+=:,.\/-]+$/.test(a) ? a : "'" + a.replace(/'/g, "'\\''") + "'";
}
function regexEsc(s) {
    return s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}
function pickPlaceholder(a) {
    if (a?.picker === "app") return "Pick an app";
    if (a?.picker === "monitor") return "Pick a monitor";
    if (a?.picker === "window") return "Pick an open window";
    return "Quick picks";
}

// ── hyprctl output ──────────────────────────────────
function optBool(txt) {
    try {
        const o = JSON.parse(txt);
        if (typeof o.bool === "boolean")
            return o.bool;
        if (typeof o.int === "number")
            return o.int !== 0;
    } catch (err) {}
    return false;
}
// unique names, in order
function uniqueNames(list, field) {
    const s = [];
    for (const x of list) {
        const n = String(x?.[field] ?? "");
        if (n !== "" && !s.includes(n))
            s.push(n);
    }
    return s;
}
