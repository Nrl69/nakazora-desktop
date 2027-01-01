.pragma library
.import "model.js" as Model

// The option lists and on-screen texts of the Monitors page and its parts.
// Adapted from HyprMod (GPL-3.0).

var scalePresets = [1, 1.25, 1.5, 1.75, 2]
var scaleSegs = scalePresets.map(v => ({ label: Model.fmtNum(v), value: v })).concat([{ label: "Custom", value: "custom" }])

var rotOptions = [
    { value: 0, label: "Normal" },
    { value: 1, label: "90°" },
    { value: 2, label: "180°" },
    { value: 3, label: "270°" },
    { value: 4, label: "Flipped" },
    { value: 5, label: "Flipped + 90°" },
    { value: 6, label: "Flipped + 180°" },
    { value: 7, label: "Flipped + 270°" }
]
// auto, dcip3 and dp3 are only in Hyprland's wiki, not in the program, so they aren't offered
var cmOptions = [
    { value: "", label: "Default (sRGB)" },
    { value: "srgb", label: "sRGB" },
    { value: "adobe", label: "Adobe RGB" },
    { value: "wide", label: "Wide gamut (BT.2020)" },
    { value: "edid", label: "From EDID (often inaccurate)" },
    { value: "hdr", label: "HDR (experimental)" },
    { value: "hdredid", label: "HDR, EDID primaries (experimental)" }
]
var vrrOptions = [
    { value: "", label: "Use global (misc:vrr)" },
    { value: 0, label: "Off" },
    { value: 1, label: "On" },
    { value: 2, label: "Fullscreen only" },
    { value: 3, label: "Fullscreen game or video" }
]

function fmtScale(v) {
    return v === "auto" ? "auto" : Model.fmtNum(v);
}

function keywordLabel(s) {
    const k = { preferred: "Preferred (the display's own mode)", highres: "Highest resolution", highrr: "Highest refresh rate", maxwidth: "Widest resolution" };
    if (k[s]) return k[s];
    return s.startsWith("modeline") ? "Custom modeline" : s;
}

function modeLabel(s) {
    const p = Model.parseMode(s);
    if (p && !String(s).startsWith("modeline"))
        return p.w + " × " + p.h + (p.hz !== null ? " · " + Model.fmtNum(p.hz) + " Hz" : "");
    return keywordLabel(String(s ?? ""));
}

function modeShort(d, live) {
    if (!d) return "";
    const p = Model.parseMode(d.mode);
    if (p && !String(d.mode).startsWith("modeline"))
        return p.w + "×" + p.h + (p.hz !== null ? " · " + Model.fmtNum(p.hz) + " Hz" : "");
    const z = Model.modeSize(d, live);
    return d.mode + (z.w ? " · " + z.w + "×" + z.h : "");
}

function modeOptions(d, lv) {
    const out = [];
    const seen = {};
    for (const s of (lv?.availableModes ?? [])) {
        if (seen[s]) continue;
        seen[s] = true;
        out.push({ value: s, label: modeLabel(s) });
    }
    if (d && d.mode && !seen[d.mode])
        out.unshift({ value: d.mode, label: modeLabel(d.mode) });
    return out;
}

function scaleOptions(valid, cur) {
    const o = valid.map(v => ({ value: v.value, label: v.label }));
    if (cur === "auto")
        o.unshift({ value: "auto", label: "Automatic (auto)" });
    else if (cur !== undefined && cur !== null && !o.some(x => x.value === cur))
        o.push({ value: cur, label: Model.fmtNum(cur) });
    return o;
}

function rotLabel(t) {
    return rotOptions.find(o => o.value === Number(t))?.label ?? String(t);
}

function vrrLabel(v) {
    const c = v === null || v === undefined ? "" : v;
    return vrrOptions.find(o => o.value === c)?.label ?? String(v);
}

function cmLabel(v) {
    return cmOptions.find(o => o.value === v)?.label ?? v;
}

function cmChoices(cur) {
    const c = String(cur ?? "");
    return cmOptions.some(o => o.value === c) ? cmOptions : cmOptions.concat([{ value: c, label: c }]);
}

function mirrorOptions(drafts, i, live) {
    const d = drafts[i];
    const o = [{ value: "", label: "Off" }];
    if (!d) return o;
    drafts.forEach((x, j) => {
        if (j === i || !x.enabled || x.mirror) return;
        const t = Model.titleOf(Model.liveOf(live, x.name));
        o.push({ value: x.name, label: x.name + (t && t !== x.name ? " · " + t : "") });
    });
    if (d.mirror && !o.some(x => x.value === d.mirror))
        o.push({ value: d.mirror, label: d.mirror + " (not available)" });
    return o;
}

function posText(d) {
    return d.posKeyword ? d.posKeyword : d.x + "," + d.y;
}

function liveLine(lv) {
    if (!lv) return "";
    if (lv.disabled || !(lv.width > 0)) return lv.name + " · off now";
    return lv.name + " · now " + lv.width + "×" + lv.height + " @ " + Model.fmtNum(lv.refreshRate) + " Hz · scale " + Model.fmtNum(lv.scale) + (lv.focused ? " · focused" : "");
}

function advSummary(d) {
    if (!d) return "";
    const p = [];
    p.push(d.mirror ? "mirrors " + d.mirror : "no mirroring");
    p.push((d.bitdepth === 10 ? "10" : "8") + "-bit");
    p.push(d.cm ? cmLabel(d.cm) : "default colour");
    p.push("VRR: " + vrrLabel(d.vrr));
    if (d.byDesc) p.push("matched by description");
    return p.join(" · ");
}

function describeChanges(drafts, base, live) {
    const out = [];
    drafts.forEach((d, i) => {
        const b = base[i];
        if (!b || !Model.differs(drafts, base, i)) return;
        const p = [];
        if (d.removed) {
            p.push("saved settings removed");
        } else {
            if (d.enabled !== b.enabled) p.push(d.enabled ? "turned on" : "turned off");
            if (d.enabled) {
                if (d.mode !== b.mode) p.push(modeShort(b, live) + " → " + modeShort(d, live));
                if (Model.canon(d.scale) !== Model.canon(b.scale)) p.push("scale " + fmtScale(b.scale) + " → " + fmtScale(d.scale));
                if (d.transform !== b.transform) p.push("rotation " + rotLabel(b.transform) + " → " + rotLabel(d.transform));
                if (d.x !== b.x || d.y !== b.y || d.posKeyword !== b.posKeyword) p.push("position " + posText(b) + " → " + posText(d));
                if (d.mirror !== b.mirror) p.push(d.mirror ? "mirrors " + d.mirror : "mirroring off");
                if (d.bitdepth !== b.bitdepth) p.push((d.bitdepth === 10 ? "10" : "8") + "-bit");
                if (d.cm !== b.cm) p.push("colour " + (d.cm ? cmLabel(d.cm) : "default"));
                if (d.vrr !== b.vrr) p.push("VRR " + vrrLabel(d.vrr));
                if (Model.canon(d.hdr) !== Model.canon(b.hdr)) p.push("HDR values");
                if (d.byDesc !== b.byDesc) p.push(d.byDesc ? "matched by description" : "matched by port name");
            }
        }
        if (p.length) out.push(d.name + ": " + p.join(" · "));
    });
    return out.join("\n");
}
