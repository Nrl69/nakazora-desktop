// Actions and flags for the Keybinds page (../KeybindsPage.qml and its parts).
// `toDsp` is HyprConf.dsp, `entries` the flattened action catalog of data/dispatchers.json.
// Adapted from HyprMod (GPL-3.0).
.pragma library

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

// an action as text, the same for two ways of writing it (left-out arguments are the default ones)
function plainText(entries, d, toDsp) {
    const m = d?.name ? matchDispatcher(entries, d.name, d.args) : null;
    return m ? toDsp(m.entry.name, buildArgs(m.entry, m.vals)) : toDsp(d?.name ?? "", d?.args ?? []);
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

// ── pick lists for argument fields ──────────────────
function shq(a) {
    return /^[A-Za-z0-9_@%+=:,.\/-]+$/.test(a) ? a : "'" + a.replace(/'/g, "'\\''") + "'";
}
// shell command that starts a DesktopEntry the way the launcher does (services/Launcher.qml)
function appCommand(app) {
    // uwsm only takes simple desktop file names
    if (/^\w[\w.-]*$/.test(app.id))
        return "uwsm app -- " + app.id + ".desktop";
    const cd = app.workingDirectory ? "cd " + shq(app.workingDirectory) + " && " : "";
    return cd + "uwsm app " + (app.runInTerminal ? "-T " : "") + "-- " + Array.from(app.command).map(shq).join(" ");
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
