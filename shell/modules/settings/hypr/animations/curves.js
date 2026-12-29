.pragma library

// Bezier curve data and number formatting for the Animations page: used by AnimationsPage.qml, tree.js and
// CurveEditor.qml.
// Adapted from HyprMod (GPL-3.0).

// Hyprland's own curves (live hyprctl values); never written with hl.curve
var builtins = [
    { name: "default", p: [0, 0.75, 0.15, 1] },
    { name: "linear", p: [0, 0, 1, 1] }
];
// editor presets (Material = the emphasized decelerate/accelerate curves)
var presets = [
    { key: "ease", label: "ease", p: [0.25, 0.1, 0.25, 1] },
    { key: "easeIn", label: "easeIn", p: [0.42, 0, 1, 1] },
    { key: "easeOut", label: "easeOut", p: [0, 0, 0.58, 1] },
    { key: "easeInOut", label: "easeInOut", p: [0.42, 0, 0.58, 1] },
    { key: "easeOutBack", label: "easeOutBack", p: [0.34, 1.56, 0.64, 1] },
    { key: "easeInBack", label: "easeInBack", p: [0.36, 0, 0.66, -0.56] },
    { key: "linear", label: "linear", p: [0, 0, 1, 1] },
    { key: "emphasizedDecel", label: "Material emphasized", p: [0.05, 0.7, 0.1, 1] },
    { key: "emphasizedAccel", label: "Emphasized accelerate", p: [0.3, 0, 0.8, 0.15] }
];

function r3(v) {
    return Math.round(Number(v) * 1000) / 1000;
}
function clamp(v, lo, hi) {
    return Math.max(lo, Math.min(hi, v));
}
function num(v) {
    return String(r3(v));
}
function fmtPts(p) {
    return p ? num(p[0]) + ", " + num(p[1]) + " · " + num(p[2]) + ", " + num(p[3]) : "";
}
function ptsOf(c) {
    const p = c?.spec?.points;
    // Repeater modelData turns JS arrays into sequence wrappers, where Array.isArray() is false
    if (!p || p.length !== 2 || !p[0] || !p[1]) return [0, 0, 1, 1];
    return [Number(p[0][0]) || 0, Number(p[0][1]) || 0, Number(p[1][0]) || 0, Number(p[1][1]) || 0];
}
