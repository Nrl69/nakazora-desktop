.pragma library
.import "curves.js" as Curves

// Hyprland's animation tree (leaves, cards, styles) and the style string helpers: used by AnimationsPage.qml
// and LeafRow.qml.
// Adapted from HyprMod (GPL-3.0).

// Names checked against Hyprland 0.56.2: the leaf tree and styles from the wiki tree and the live
// `hyprctl -j animations`.

// Constant tables, not derived from HyprConf.d, so rows are never recreated while editing.
// up = parent leaf, depth = indent inside its card, kind = which styles the leaf takes
var leafTable = [
    { leaf: "global", up: "", depth: 0, card: "G", label: "Global", sub: "Unset animations use these values", kind: "" },

    { leaf: "windows", up: "global", depth: 0, card: "W", label: "Windows", sub: "", kind: "WIN" },
    { leaf: "windowsIn", up: "windows", depth: 1, card: "W", label: "Open", sub: "Window open", kind: "WIN" },
    { leaf: "windowsOut", up: "windows", depth: 1, card: "W", label: "Close", sub: "Window close", kind: "WIN" },
    { leaf: "windowsMove", up: "windows", depth: 1, card: "W", label: "Move", sub: "Moving, dragging, resizing", kind: "" },
    { leaf: "layers", up: "global", depth: 0, card: "W", label: "Layers", sub: "Bars, panels, overlays", kind: "LAYER" },
    { leaf: "layersIn", up: "layers", depth: 1, card: "W", label: "Open", sub: "Layer open", kind: "LAYER" },
    { leaf: "layersOut", up: "layers", depth: 1, card: "W", label: "Close", sub: "Layer close", kind: "LAYER" },

    { leaf: "fade", up: "global", depth: 0, card: "F", label: "Fade", sub: "", kind: "" },
    { leaf: "fadeIn", up: "fade", depth: 1, card: "F", label: "Fade in", sub: "Window open", kind: "" },
    { leaf: "fadeOut", up: "fade", depth: 1, card: "F", label: "Fade out", sub: "Window close", kind: "" },
    { leaf: "fadeSwitch", up: "fade", depth: 1, card: "F", label: "Switch", sub: "Active window change and its opacity", kind: "" },
    { leaf: "fadeShadow", up: "fade", depth: 1, card: "F", label: "Shadow", sub: "Shadows on active window change", kind: "" },
    { leaf: "fadeGlow", up: "fade", depth: 1, card: "F", label: "Glow", sub: "Glow on active window change", kind: "" },
    { leaf: "fadeDim", up: "fade", depth: 1, card: "F", label: "Dim", sub: "Dimming of inactive windows", kind: "" },
    { leaf: "fadeLayers", up: "fade", depth: 1, card: "F", label: "Layers", sub: "", kind: "" },
    { leaf: "fadeLayersIn", up: "fadeLayers", depth: 2, card: "F", label: "Layers in", sub: "Layer open", kind: "" },
    { leaf: "fadeLayersOut", up: "fadeLayers", depth: 2, card: "F", label: "Layers out", sub: "Layer close", kind: "" },
    { leaf: "fadePopups", up: "fade", depth: 1, card: "F", label: "Popups", sub: "Wayland popups", kind: "" },
    { leaf: "fadePopupsIn", up: "fadePopups", depth: 2, card: "F", label: "Popups in", sub: "", kind: "" },
    { leaf: "fadePopupsOut", up: "fadePopups", depth: 2, card: "F", label: "Popups out", sub: "", kind: "" },
    { leaf: "fadeDpms", up: "fade", depth: 1, card: "F", label: "DPMS", sub: "When DPMS is toggled", kind: "" },

    { leaf: "workspaces", up: "global", depth: 0, card: "S", label: "Workspaces", sub: "", kind: "WS" },
    { leaf: "workspacesIn", up: "workspaces", depth: 1, card: "S", label: "Switch in", sub: "", kind: "WS" },
    { leaf: "workspacesOut", up: "workspaces", depth: 1, card: "S", label: "Switch out", sub: "", kind: "WS" },
    { leaf: "specialWorkspace", up: "workspaces", depth: 1, card: "S", label: "Special", sub: "", kind: "WS" },
    { leaf: "specialWorkspaceIn", up: "specialWorkspace", depth: 2, card: "S", label: "Special in", sub: "", kind: "WS" },
    { leaf: "specialWorkspaceOut", up: "specialWorkspace", depth: 2, card: "S", label: "Special out", sub: "", kind: "WS" },

    { leaf: "border", up: "global", depth: 0, card: "O", label: "Border", sub: "Border colour change", kind: "" },
    { leaf: "borderangle", up: "global", depth: 0, card: "O", label: "Border angle", sub: "Border gradient angle", kind: "ANGLE" },
    { leaf: "shadowangle", up: "global", depth: 0, card: "O", label: "Shadow angle", sub: "Shadow gradient angle", kind: "ANGLE" },
    { leaf: "glowangle", up: "global", depth: 0, card: "O", label: "Glow angle", sub: "Glow gradient angle", kind: "ANGLE" },
    { leaf: "zoomFactor", up: "global", depth: 0, card: "O", label: "Zoom factor", sub: "Screen zoom", kind: "" },
    { leaf: "monitorAdded", up: "global", depth: 0, card: "O", label: "Monitor added", sub: "Zoom when a monitor is added", kind: "" }
];

var cards = [
    { id: "G", title: "Global" },
    { id: "W", title: "Windows & layers" },
    { id: "F", title: "Fading" },
    { id: "S", title: "Workspaces" },
    { id: "O", title: "Borders & other" }
];

// styles per kind (wiki animation tree); parameters: popin N% (windows), slide side (windows, layers),
// N% for slide/slidevert/slidefade/slidefadevert (workspaces)
var styleKinds = {
    WIN: ["slide", "popin", "gnomed"],
    LAYER: ["slide", "popin", "fade"],
    WS: ["slide", "slidevert", "fade", "slidefade", "slidefadevert"],
    ANGLE: ["once", "loop"]
};
var sides = [
    { value: "", label: "Auto" }, { value: "top", label: "Top" }, { value: "bottom", label: "Bottom" },
    { value: "left", label: "Left" }, { value: "right", label: "Right" }
];

// leafTable keyed by leaf name
var info = {};
for (const l of leafTable)
    info[l.leaf] = l;

function labelOf(leaf) {
    return info[leaf]?.label ?? leaf;
}
function stylesOf(leaf) {
    return styleKinds[info[leaf]?.kind ?? ""] ?? [];
}
// which parameter a style takes on this leaf: "pct", "side" or ""
function paramKind(leaf, base) {
    const k = info[leaf]?.kind ?? "";
    if (k === "WIN") return base === "popin" ? "pct" : (base === "slide" ? "side" : "");
    if (k === "LAYER") return base === "slide" ? "side" : "";
    if (k === "WS") return ["slide", "slidevert", "slidefade", "slidefadevert"].includes(base) ? "pct" : "";
    return "";
}
function composeStyle(base, param) {
    return base ? base + (param ? " " + param : "") : "";
}
// percent field text -> style ("" = no suffix); null = not a number
function stylePct(base, t) {
    const s = String(t).trim();
    if (s === "") return base;
    const digits = s.replace(/[^0-9]/g, "");
    if (digits === "") return null;
    return base + " " + Curves.clamp(parseInt(digits), 0, 100) + "%";
}
