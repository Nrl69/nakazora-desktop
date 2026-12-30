.pragma library

// Monitor data for the Monitors page and its parts: saved and live matching, modes and scales, drafts,
// layout geometry and the list to save. Everything it works on is passed in.
// Adapted from HyprMod (GPL-3.0).

var modeKeywords = ["preferred", "highres", "highrr", "maxwidth"]

var hdrSpecs = [
    { k: "sdrbrightness", label: "SDR brightness", sub: "SDR content in HDR mode; typical 1.0–2.0", def: 1, defText: "1.0", from: 0, to: 2, step: 0.05, isInt: false },
    { k: "sdrsaturation", label: "SDR saturation", sub: "SDR content in HDR mode", def: 1, defText: "1.0", from: 0, to: 2, step: 0.05, isInt: false },
    { k: "sdr_min_luminance", label: "SDR min luminance", sub: "For SDR to HDR mapping", def: 0.2, defText: "0.2", from: 0, to: 1, step: 0.01, isInt: false },
    { k: "sdr_max_luminance", label: "SDR max luminance", sub: "For SDR to HDR mapping", def: 80, defText: "80", from: 0, to: 2000, step: 10, isInt: true },
    { k: "min_luminance", label: "Monitor min luminance", sub: "Lowest luminance of the panel", def: 0, defText: "-1", from: 0, to: 1, step: 0.01, isInt: false },
    { k: "max_luminance", label: "Monitor max luminance", sub: "Highest luminance of the panel", def: 0, defText: "-1", from: 0, to: 2000, step: 10, isInt: true },
    { k: "max_avg_luminance", label: "Monitor max average luminance", sub: "Highest average luminance of the panel", def: 0, defText: "-1", from: 0, to: 2000, step: 10, isInt: true }
]

// stub fields the page does not edit; kept as they are in the saved entry
var extraKeys = ["icc", "sdr_eotf", "reserved", "reserved_area", "supports_hdr", "supports_wide_color"]

function clone(v) {
    return v === undefined ? null : JSON.parse(JSON.stringify(v));
}

// key-order independent JSON
function canon(v) {
    if (v === null || typeof v !== "object") return JSON.stringify(v) ?? "undefined";
    if (Array.isArray(v)) return "[" + v.map(x => canon(x)).join(",") + "]";
    return "{" + Object.keys(v).filter(k => v[k] !== undefined).sort().map(k => JSON.stringify(k) + ":" + canon(v[k])).join(",") + "}";
}

function fmtNum(v) {
    const n = Number(v);
    return isFinite(n) ? n.toFixed(2).replace(/\.?0+$/, "") : String(v);
}

function liveOf(live, name) {
    return live.find(m => m.name === name) ?? null;
}

function titleOf(m) {
    if (!m) return "";
    const t = ((m.make ?? "") + " " + (m.model ?? "")).trim();
    return t || String(m.name ?? "");
}

function descPrefix(m) {
    return String(m?.description ?? "").split(",")[0].trim();
}

function entryMatches(e, m) {
    if (!e || !m) return false;
    const o = String(e.output ?? "");
    if (o === "") return false;            // the catch-all rule belongs to no monitor
    if (o === m.name) return true;
    const want = o.startsWith("desc:") ? o.slice(5).trim() : "";
    return want !== "" && String(m.description ?? "").startsWith(want);
}

// the saved entry for a live monitor (the last one wins, like later rules do)
function savedIndexFor(saved, m) {
    if (!m) return -1;
    let k = -1;
    saved.forEach((e, i) => { if (entryMatches(e, m)) k = i; });
    return k;
}

// true when the saved entry of this monitor also belongs to another connected one
function sharesEntry(saved, m, live) {
    const si = savedIndexFor(saved, m);
    return si >= 0 && live.some(o => o.name !== m.name && savedIndexFor(saved, o) === si);
}

function parseMode(s) {
    const t = String(s ?? "").trim();
    let m = t.match(/^(\d+)x(\d+)(?:@([\d.]+)(?:Hz)?)?$/i);
    if (m) return { w: +m[1], h: +m[2], hz: m[3] !== undefined ? +m[3] : null };
    m = t.match(/^modeline\s+[\d.]+\s+(\d+)\s+\d+\s+\d+\s+\d+\s+(\d+)/);
    if (m) return { w: +m[1], h: +m[2], hz: null };
    return null;
}

// availableModes entry with this size and the closest refresh rate (within 0.5 Hz)
function nearestMode(modes, w, h, hz) {
    let best = null, bd = 0.5;
    for (const s of (modes ?? [])) {
        const p = parseMode(s);
        if (!p || p.w !== w || p.h !== h || p.hz === null) continue;
        const dd = Math.abs(p.hz - Number(hz));
        if (dd <= bd) {
            bd = dd;
            best = s;
        }
    }
    return best;
}

// pixel size of the draft's mode, before rotation; keyword modes use the live size
function modeSize(d, live) {
    if (!d) return { w: 0, h: 0, hz: null };
    const p = parseMode(d.mode);
    if (p) return p;
    const lv = liveOf(live, d.name);
    if (lv && lv.width > 0 && lv.height > 0) return { w: lv.width, h: lv.height, hz: lv.refreshRate };
    return parseMode(lv?.availableModes?.[0]) ?? { w: 0, h: 0, hz: null };
}

// size in the layout: w/h swap for transforms 1/3/5/7, then divided by scale
function logical(d, live) {
    if (!d) return { w: 0, h: 0 };
    const z = modeSize(d, live);
    let w = z.w, h = z.h;
    if (Number(d.transform) % 2 === 1) {
        const t = w;
        w = h;
        h = t;
    }
    const sc = d.scale === "auto" ? (Number(liveOf(live, d.name)?.scale) || 1) : (Number(d.scale) || 1);
    return { w: Math.round(w / sc), h: Math.round(h / sc) };
}

function rectOf(d, live) {
    const l = logical(d, live);
    return { x: d.x, y: d.y, w: l.w, h: l.h };
}

function adjacent(a, b) {
    const xo = a.x < b.x + b.w && a.x + a.w > b.x;
    const yo = a.y < b.y + b.h && a.y + a.h > b.y;
    return ((a.x + a.w === b.x || b.x + b.w === a.x) && yo) || ((a.y + a.h === b.y || b.y + b.h === a.y) && xo);
}

// The names of the monitors that lie on top of each other, as "A and B". activeIdx stays the first argument
// here and in hasGap: the page's bindings must read it before drafts, or they run with indexes of monitors
// that are gone.
function overlapPairs(activeIdx, drafts, live) {
    const out = [];
    const a = activeIdx;
    for (let p = 0; p < a.length; p++)
        for (let q = p + 1; q < a.length; q++) {
            const A = rectOf(drafts[a[p]], live), B = rectOf(drafts[a[q]], live);
            if (A.x < B.x + B.w && A.x + A.w > B.x && A.y < B.y + B.h && A.y + A.h > B.y)
                out.push(drafts[a[p]].name + " and " + drafts[a[q]].name);
        }
    return out;
}

// the enabled, non-mirrored monitors must form one edge-connected group
function hasGap(activeIdx, drafts, live) {
    const r = activeIdx.map(i => rectOf(drafts[i], live));
    if (r.length <= 1)
        return false;
    const seen = [0];
    const stack = [0];
    while (stack.length) {
        const k = stack.pop();
        for (let j = 0; j < r.length; j++)
            if (!seen.includes(j) && adjacent(r[k], r[j])) {
                seen.push(j);
                stack.push(j);
            }
    }
    return seen.length !== r.length;
}

// canvas fit (layout pixels -> canvas pixels) of the shown boxes in a W × H canvas
function fitView(boxes, W, H) {
    const bs = boxes.filter(b => b.show);
    if (!bs.length || W <= 40 || H <= 40)
        return { s: 0.1, ox: 16, oy: 16, minX: 0, minY: 0 };
    let x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity;
    for (const b of bs) {
        x0 = Math.min(x0, b.x);
        y0 = Math.min(y0, b.y);
        x1 = Math.max(x1, b.x + b.w);
        y1 = Math.max(y1, b.y + b.h);
    }
    const bw = Math.max(1, x1 - x0), bh = Math.max(1, y1 - y0);
    const s = Math.min((W - 32) / bw, (H - 32) / bh);
    return { s: s, ox: (W - bw * s) / 2, oy: (H - bh * s) / 2, minX: x0, minY: y0 };
}

// scales Hyprland accepts: multiples of 1/120 that divide w and h into
// whole pixels, 0.5–4, logical size at least 512 px
function scalesFor(w, h) {
    const out = [];
    if (!(w > 0) || !(h > 0)) return out;
    const seen = {};
    for (let t = 60; t <= 480; t++) {
        if ((w * 120) % t !== 0 || (h * 120) % t !== 0) continue;
        if ((w * 120) / t < 512 || (h * 120) / t < 512) break;
        const v = t / 120;
        const label = fmtNum(v);
        if (seen[label]) continue;
        seen[label] = true;
        out.push({ value: v, label: label });
    }
    return out;
}

function nearestScale(valid, target) {
    let best = valid[0].value;
    for (const o of valid)
        if (Math.abs(o.value - target) < Math.abs(best - target)) best = o.value;
    return best;
}

function liveMirrorName(live, m) {
    const v = String(m?.mirrorOf ?? "none");
    if (v === "none" || v === "") return "";
    const src = live.find(x => x.name === v || String(x.id) === v);
    return src ? src.name : v;
}

function makeDraft(m, saved, live) {
    const si = savedIndexFor(saved, m);
    const e = si >= 0 ? saved[si] : null;
    const has = k => e !== null && e[k] !== undefined && e[k] !== null;
    const modes = m.availableModes ?? [];
    const d = { name: m.name, enabled: true, mode: "", x: 0, y: 0, posKeyword: "", scale: 1, transform: 0, mirror: "",
                bitdepth: null, cm: "", vrr: null, hdr: {}, byDesc: false, removed: false };
    d.enabled = has("disabled") ? e.disabled !== true : !m.disabled;
    // mode: keyword or exact availableModes string kept; "WxH@R" matched to the closest available mode
    if (has("mode")) {
        const sm = String(e.mode);
        const p = parseMode(sm);
        d.mode = (modeKeywords.includes(sm) || modes.includes(sm) || !p || p.hz === null) ? sm : (nearestMode(modes, p.w, p.h, p.hz) ?? sm);
    } else if (m.width > 0 && m.height > 0) {
        d.mode = nearestMode(modes, m.width, m.height, m.refreshRate) ?? (m.width + "x" + m.height + "@" + Number(m.refreshRate || 60).toFixed(2) + "Hz");
    } else {
        d.mode = "preferred";
    }
    // position: exact "XxY" or a keyword (auto, auto-right, ...) kept until edited
    const pos = has("position") ? String(e.position).trim() : "";
    const pm = pos.match(/^(-?\d+)\s*x\s*(-?\d+)$/);
    if (pm) {
        d.x = +pm[1];
        d.y = +pm[2];
    } else {
        d.x = Math.round(Number(m.x) || 0);
        d.y = Math.round(Number(m.y) || 0);
        d.posKeyword = pos;
    }
    // scale: snapped to the nearest valid value for the mode
    const sc = has("scale") ? e.scale : m.scale;
    if (String(sc) === "auto") {
        d.scale = "auto";
    } else {
        const z = modeSize(d, live);
        const valid = scalesFor(z.w, z.h);
        const n = Number(sc) || 1;
        d.scale = valid.length ? nearestScale(valid, n) : n;
    }
    d.transform = has("transform") ? (Number(e.transform) || 0) : (Number(m.transform) || 0);
    d.mirror = has("mirror") ? String(e.mirror) : liveMirrorName(live, m);
    if (has("bitdepth")) d.bitdepth = Number(e.bitdepth) === 10 ? 10 : 8;
    if (has("cm")) d.cm = String(e.cm);
    if (has("vrr")) {
        const v = typeof e.vrr === "boolean" ? (e.vrr ? 1 : 0) : Number(e.vrr);
        d.vrr = v >= 0 && v <= 3 ? v : null;
    }
    for (const s of hdrSpecs)
        if (has(s.k)) d.hdr[s.k] = Number(e[s.k]);
    d.byDesc = e !== null && String(e.output ?? "").startsWith("desc:");
    return d;
}

function differs(drafts, base, i) {
    return !!drafts[i] && !!base[i] && canon(drafts[i]) !== canon(base[i]);
}

// after a size change, monitors right of / below this one move with its edge
function adjustNeighbors(ds, i, oldW, oldH, live) {
    const d = ds[i];
    if (d.posKeyword || d.mirror) return;
    const n = logical(d, live);
    const dw = n.w - oldW, dh = n.h - oldH;
    if (!dw && !dh) return;
    ds.forEach((o, j) => {
        if (j === i || o.mirror || o.posKeyword || !o.enabled) return;
        if (dw && o.x >= d.x + oldW) o.x += dw;
        if (dh && o.y >= d.y + oldH) o.y += dh;
    });
}

// keep the scale valid for a new mode
function snapScale(d, live) {
    if (d.scale === "auto") return;
    const z = modeSize(d, live);
    const valid = scalesFor(z.w, z.h);
    if (valid.length && !valid.some(o => Math.abs(o.value - Number(d.scale)) < 1e-9))
        d.scale = nearestScale(valid, Number(d.scale) || 1);
}

function touchesEnabled(ds, i, live) {
    const a = rectOf(ds[i], live);
    return ds.some((o, j) => {
        if (j === i || !o.enabled || o.mirror) return false;
        const b = rectOf(o, live);
        const over = a.x < b.x + b.w && a.x + a.w > b.x && a.y < b.y + b.h && a.y + a.h > b.y;
        return over || adjacent(a, b);
    });
}

function hdrVal(d, k) {
    return d && d.hdr && d.hdr[k] !== undefined ? d.hdr[k] : undefined;
}

// push out of overlapped monitors along the axis it approached from
function resolveCollisions(others, dw, dh, x, y, sx, sy) {
    for (const o of others) {
        const ox = o.x, oy = o.y, ow = o.w, oh = o.h;
        if (!(x < ox + ow && x + dw > ox && y < oy + oh && y + dh > oy)) continue;
        const hSep = (sx + dw <= ox) || (sx >= ox + ow);
        const vSep = (sy + dh <= oy) || (sy >= oy + oh);
        const cand = [];
        if (hSep) {
            if (x + dw / 2 < ox + ow / 2) cand.push([ox - dw, y, (x + dw) - ox]);
            else cand.push([ox + ow, y, (ox + ow) - x]);
        }
        if (vSep) {
            if (y + dh / 2 < oy + oh / 2) cand.push([x, oy - dh, (y + dh) - oy]);
            else cand.push([x, oy + oh, (oy + oh) - y]);
        }
        if (!cand.length) {
            if (Math.abs(x + dw / 2 - ox - ow / 2) * (dh + oh) >= Math.abs(y + dh / 2 - oy - oh / 2) * (dw + ow))
                x = (x + dw / 2 < ox + ow / 2) ? ox - dw : ox + ow;
            else
                y = (y + dh / 2 < oy + oh / 2) ? oy - dh : oy + oh;
            continue;
        }
        let best = cand[0];
        for (const c of cand)
            if (c[2] < best[2]) best = c;
        x = best[0];
        y = best[1];
    }
    return { x: x, y: y };
}

// the layout's bounding box stays within 3x the summed monitor sizes
function clampExtent(others, dw, dh, x, y) {
    if (others.length < 1) return { x: x, y: y };
    let cw = dw, ch = dh;
    for (const o of others) {
        cw += o.w;
        ch += o.h;
    }
    const maxW = cw * 3, maxH = ch * 3;
    const minOx = Math.min(...others.map(o => o.x)), minOy = Math.min(...others.map(o => o.y));
    const maxOx = Math.max(...others.map(o => o.x + o.w)), maxOy = Math.max(...others.map(o => o.y + o.h));
    x = Math.max(x, Math.min(minOx, maxOx - maxW));
    x = Math.min(x, Math.max(maxOx, minOx + maxW) - dw);
    y = Math.max(y, Math.min(minOy, maxOy - maxH));
    y = Math.min(y, Math.max(maxOy, minOy + maxH) - dh);
    return { x: x, y: y };
}

function outputFor(d, e, m) {
    if (d.byDesc) {
        if (e && String(e.output ?? "").startsWith("desc:")) return String(e.output);
        const p = descPrefix(m);
        if (p) return "desc:" + p;
    }
    return d.name;
}

function putKey(o, k, v) {
    if (v === null || v === undefined || v === "") delete o[k];
    else o[k] = v;
}

function buildEntry(d, e, m) {
    if (!d.enabled)
        return { output: outputFor(d, e, m), disabled: true };
    const o = e ? clone(e) : {};             // keeps icc, sdr_eotf, reserved_area, supports_* ...
    o.output = outputFor(d, e, m);
    o.disabled = false;                      // hl.monitor is additive: say it explicitly
    o.mode = d.mode;
    o.position = d.posKeyword || (d.x + "x" + d.y);
    o.scale = d.scale;
    o.transform = d.transform;
    putKey(o, "bitdepth", d.bitdepth);
    putKey(o, "cm", d.cm);
    putKey(o, "vrr", d.vrr);
    putKey(o, "mirror", d.mirror);
    for (const s of hdrSpecs)
        putKey(o, s.k, d.hdr ? d.hdr[s.k] : null);
    return o;
}

// Unmatched entries stay where they are, edited ones are replaced in place, new ones are appended;
// an unchanged monitor keeps its saved entry exactly as it is. Identical monitors can share one "desc:" entry:
// it stays for the unchanged ones, and each changed one gets an entry of its own, under its port name and at
// the end, because Hyprland uses the last entry that matches.
function buildMonitors(drafts, base, saved, live) {
    const owners = saved.map(() => []);
    drafts.forEach((d, i) => {
        const si = savedIndexFor(saved, liveOf(live, d.name));
        if (si >= 0) owners[si].push(i);
    });
    const out = [];
    const own = [];
    saved.forEach((e, si) => {
        if (!owners[si].length) {
            out.push(e);
            return;
        }
        if (owners[si].length > 1) {
            const dropped = owners[si].some(i => drafts[i].removed);
            if (!dropped) out.push(e);
            for (const i of owners[si]) {
                const d = drafts[i];
                if (d.removed) continue;
                if (differs(drafts, base, i))
                    own.push(buildEntry(Object.assign({}, d, { byDesc: false }), e, liveOf(live, d.name)));
                else if (dropped)
                    own.push(Object.assign(clone(e), { output: d.name }));
            }
            return;
        }
        const i = owners[si][0];
        const d = drafts[i];
        if (d.removed) return;
        out.push(differs(drafts, base, i) ? buildEntry(d, e, liveOf(live, d.name)) : e);
    });
    drafts.forEach((d, i) => {
        const m = liveOf(live, d.name);
        if (d.removed || savedIndexFor(saved, m) >= 0) return;
        if (differs(drafts, base, i)) out.push(buildEntry(d, null, m));
    });
    // Hyprland merges entries with the same output, so an older one for the port would mix into the new one
    return out.filter(e => !own.some(o => o.output === e.output)).concat(own);
}
