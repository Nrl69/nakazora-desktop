.pragma library
.import "catalog.js" as Catalog

// Window-rule functions that read no page state: cleaning a rule, its one-line summary, values taken from
// an open window and the text forms of effect values. Used by WindowRulesPage.qml and its parts.
// Adapted from HyprMod (GPL-3.0).

// ── helpers ─────────────────────────────────────────
function isObj(v) {
    return v !== null && typeof v === "object" && !Array.isArray(v);
}
function effectKeysOf(r) {
    return Object.keys(r ?? {}).filter(k => !Catalog.reserved.includes(k));
}
function truthy(v) {
    return v === true || v === 1 || v === "1" || v === "true" || v === "on" || v === "yes";
}
function esc(s) {
    return String(s).replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}
function anchored(s) {
    return "^(" + esc(s) + ")$";
}
// "^(kitty)$" -> "kitty", "org\.kde\.dolphin" -> "org.kde.dolphin"
function pretty(s) {
    let t = String(s);
    let m = t.match(/^\^\((.*)\)\$$/);
    if (m)
        t = m[1];
    else {
        m = t.match(/^\^(.*)\$$/);
        if (m)
            t = m[1];
    }
    return t.replace(/\\(.)/g, "$1");
}
function showValue(v) {
    if (v === undefined || v === null)
        return "";
    return typeof v === "object" ? JSON.stringify(v) : String(v);
}
// custom values: true/false -> bool, plain numbers -> number, [..]/{..} -> JSON, else text
function parseValue(t) {
    const s = String(t).trim();
    if (s === "true")
        return true;
    if (s === "false")
        return false;
    if (/^-?\d+(\.\d+)?$/.test(s))
        return Number(s);
    if (/^[\[{]/.test(s)) {
        try {
            return JSON.parse(s);
        } catch (e) {}
    }
    return t;
}
function sameList(a, b) {
    return a.length === b.length && a.every((x, i) => x === b[i]);
}

// ── summaries ───────────────────────────────────────
function matchText(k, v) {
    const n = Catalog.sumNames[k] ?? k.replace(/_/g, " ");
    if (typeof v === "boolean")
        return v ? n : "not " + n;
    if (typeof v === "number")
        return n + " " + v;
    let s = String(v ?? "");
    let neg = false;
    if (s.startsWith("negative:")) {
        neg = true;
        s = s.slice(9);
    }
    return (neg ? "not " : "") + n + " " + pretty(s);
}
function matchSummary(m) {
    const o = isObj(m) ? m : {};
    const first = ["class", "initial_class", "title", "initial_title"];
    const keys = first.filter(k => k in o).concat(Object.keys(o).filter(k => !first.includes(k)).sort());
    return keys.length ? keys.map(k => matchText(k, o[k])).join(", ") : "all windows";
}
function effectText(k, v) {
    const n = k.replace(/_/g, " ");
    if (v === true)
        return n;
    if (v === false)
        return n + " off";
    if (Array.isArray(v))
        return n + " " + v.join(k === "move" ? ", " : "×");
    if (isObj(v))
        return n + " " + (k === "border_color" ? "gradient" : JSON.stringify(v));
    return n + " " + v;
}
function effectSummary(r) {
    const keys = effectKeysOf(r);
    const known = Catalog.effectCatalog.map(e => e.key).filter(k => keys.includes(k));
    const all = known.concat(keys.filter(k => !Catalog.effectsByKey[k]));
    return all.length ? all.map(k => effectText(k, r[k])).join(", ") : "(no action)";
}
function summary(r) {
    return matchSummary(r?.match) + "  →  " + effectSummary(r ?? {});
}
function ruleSub(r) {
    const parts = [];
    if (r?.name)
        parts.push("Name: " + r.name);
    if (r?.enabled === false)
        parts.push("Disabled, not written to the config");
    return parts.join(" · ");
}
// what gets saved: empty conditions and effects dropped, strings trimmed, enabled only when false
function cleaned(src) {
    const r = JSON.parse(JSON.stringify(src ?? {}));
    const m = {};
    const mm = isObj(r.match) ? r.match : {};
    for (const k of Object.keys(mm)) {
        const v = mm[k];
        if (typeof v === "string") {
            const t = v.trim();
            if (t && t !== "negative:")
                m[k] = t;
        } else if (v !== null && v !== undefined) {
            m[k] = v;
        }
    }
    r.match = m;
    if (typeof r.name === "string")
        r.name = r.name.trim();
    if (!r.name)
        delete r.name;
    if (r.enabled !== false)
        delete r.enabled;
    for (const k of effectKeysOf(r)) {
        const v = r[k];
        if (v === null || v === undefined)
            delete r[k];
        else if (typeof v === "string") {
            if (v.trim())
                r[k] = v.trim();
            else
                delete r[k];
        } else if (Array.isArray(v) && v.some(x => x === "" || x === null || x === undefined)) {
            delete r[k];
        }
    }
    return r;
}

// ── effect value helpers ────────────────────────────
// [w, h] from an array, "W H" or "WxH"
function pairOf(v) {
    if (Array.isArray(v))
        return [showValue(v[0]), showValue(v[1])];
    const s = String(v ?? "").trim();
    const p = /^\d+x\d+$/.test(s) ? s.split("x") : s.split(/\s+/);
    return [p[0] ?? "", p[1] ?? ""];
}
// both numbers, or both expression strings (never mixed)
function pairSet(v, i, t) {
    const p = pairOf(v);
    p[i] = t.trim();
    return p.every(x => /^-?\d+(\.\d+)?$/.test(x)) ? p.map(Number) : p;
}
function parseOpacity(v) {
    const vals = [];
    let ov = false;
    for (const t of String(v ?? "").trim().split(/\s+/)) {
        if (t === "override")
            ov = true;
        else if (t !== "" && !isNaN(parseFloat(t)))
            vals.push(parseFloat(t));
    }
    if (!vals.length)
        vals.push(1);
    return { vals: vals.slice(0, 3), override: ov };
}
function formatOpacity(vals, ov) {
    return vals.map(x => Number(x).toFixed(2) + (ov ? " override" : "")).join(" ");
}
function hasEvent(v, ev) {
    return String(v ?? "").split(/\s+/).includes(ev);
}
function toggleEvent(v, ev) {
    const set = String(v ?? "").split(/\s+/).filter(x => x);
    const i = set.indexOf(ev);
    if (i >= 0)
        set.splice(i, 1);
    else
        set.push(ev);
    return set.join(" ");
}
function fsPair(v) {
    const a = String(v ?? "0 0").trim().split(/\s+/).map(x => parseInt(x));
    return [isNaN(a[0]) ? 0 : a[0], isNaN(a[1]) ? 0 : a[1]];
}
// border_color: "rgba(..)" or { colors: [...], angle } <-> GradientEdit's "c1 c2 45deg"
function gradText(v) {
    if (isObj(v))
        return (v.colors ?? []).join(" ") + (v.angle !== undefined ? " " + v.angle + "deg" : "");
    return String(v ?? "");
}
function gradValue(t) {
    const cols = t.match(/rgba?\([0-9a-fA-F]{6,8}\)|0x[0-9a-fA-F]{8}/g) ?? [];
    const am = t.match(/(-?\d+)deg/);
    const angle = am ? parseInt(am[1]) : 0;
    if (cols.length <= 1 && !angle)
        return cols[0] ?? "";
    return { colors: cols, angle: angle };
}
// the monitor list of the dropdown; a saved monitor that isn't connected stays in it
function monitorOptions(monitors, cur) {
    const o = monitors.map(m => ({ value: m.name, label: m.name + (m.description ? " · " + m.description : "") }));
    if (cur && !o.some(x => x.value === cur))
        o.push({ value: cur, label: cur });
    return o;
}

// ── picked windows (hyprctl -j clients) ─────────────
function baseMatch(c) {
    return c["class"] ? { "class": anchored(c["class"]) } : { title: anchored(c.title) };
}
// a condition's value taken from a picked window (hyprctl -j clients fields)
function prefill(key, c) {
    switch (key) {
    case "class":
        return c["class"] ? anchored(c["class"]) : "";
    case "title":
        return c.title ? anchored(c.title) : "";
    case "initial_class":
        return c.initialClass ? anchored(c.initialClass) : "";
    case "initial_title":
        return c.initialTitle ? anchored(c.initialTitle) : "";
    case "xdg_tag":
        return c.xdgTag ? anchored(c.xdgTag) : "";
    case "xwayland":
        return !!c.xwayland;
    case "float":
        return !!c.floating;
    case "fullscreen":
        return (c.fullscreen ?? 0) !== 0;
    case "pin":
        return !!c.pinned;
    case "group":
        return (c.grouped?.length ?? 0) > 0;
    case "workspace":
        return (c.workspace?.id ?? 0) > 0 ? String(c.workspace.id) : "";
    case "content":
        return c.contentType || "";
    case "fullscreen_state_internal":
        return c.fullscreen ?? 0;
    case "fullscreen_state_client":
        return c.fullscreenClient ?? 0;
    }
    return undefined;
}
function winTitle(c) {
    return c.title || c["class"] || "(untitled)";
}
function winSub(c) {
    const ws = c.workspace ? (c.workspace.name || String(c.workspace.id)) : "?";
    return [c["class"] || "(no class)", "workspace " + ws, c.xwayland ? "XWayland" : ""].filter(x => x).join(" · ");
}
