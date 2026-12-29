.pragma library

// Geometry for the snipping tool's drawings. A stroke is { tool, colour, width, pts: [x, y, x, y, ...] }
// in screen pixels (so drawings stay on what they mark when the snip is moved or resized). Pen and
// highlighter keep every point; line, arrow, rect and ellipse keep two (start, end). A text is
// { tool: "text", colour, width: font size, pts: [left, top], text, w, h }.

// which colour/size set a tool uses ("" = none: the pointer and the eraser)
function kind(tool) {
    return tool === "pen" || tool === "highlighter" || tool === "text" ? tool : tool === "eraser" || tool === "select" ? "" : "shape";
}

// the same stroke moved by (dx, dy)
function moved(s, dx, dy) {
    const o = Object.assign({}, s);
    o.pts = s.pts.map((v, i) => v + (i % 2 ? dy : dx));
    return o;
}

function f(n) {
    return Math.round(n * 10) / 10;
}

// the arrow head: two short lines back from the tip
function head(s) {
    const p = s.pts, ax = p[0], ay = p[1], bx = p[2], by = p[3];
    const a = Math.atan2(by - ay, bx - ax);
    const len = Math.min(Math.max(12, s.width * 4), Math.hypot(bx - ax, by - ay) * 0.6);
    return [bx - len * Math.cos(a - 0.5), by - len * Math.sin(a - 0.5), bx - len * Math.cos(a + 0.5), by - len * Math.sin(a + 0.5)];
}

// SVG path for a stroke (for PathSvg)
function svg(s) {
    if (!s || !s.pts || s.pts.length < 2 || s.tool === "text")
        return "";
    const p = s.pts;
    if (kind(s.tool) !== "shape") {
        // a click: a dot (the round/square cap draws it)
        if (p.length < 4)
            return "M " + f(p[0]) + " " + f(p[1]) + " L " + f(p[0] + 0.1) + " " + f(p[1]);
        // smoothed: curves through the midpoints, so fast strokes don't look like polygons
        let d = "M " + f(p[0]) + " " + f(p[1]);
        for (let i = 2; i < p.length - 2; i += 2)
            d += " Q " + f(p[i]) + " " + f(p[i + 1]) + " " + f((p[i] + p[i + 2]) / 2) + " " + f((p[i + 1] + p[i + 3]) / 2);
        return d + " L " + f(p[p.length - 2]) + " " + f(p[p.length - 1]);
    }
    if (p.length < 4)
        return "";
    const ax = f(p[0]), ay = f(p[1]), bx = f(p[2]), by = f(p[3]);
    if (s.tool === "line")
        return `M ${ax} ${ay} L ${bx} ${by}`;
    if (s.tool === "arrow") {
        const h = head(s);
        return `M ${ax} ${ay} L ${bx} ${by} M ${f(h[0])} ${f(h[1])} L ${bx} ${by} L ${f(h[2])} ${f(h[3])}`;
    }
    if (s.tool === "rect")
        return `M ${ax} ${ay} L ${bx} ${ay} L ${bx} ${by} L ${ax} ${by} Z`;
    // ellipse in the box from start to end: two half arcs
    const rx = f(Math.abs(p[2] - p[0]) / 2), ry = f(Math.abs(p[3] - p[1]) / 2);
    const cx = f((p[0] + p[2]) / 2), cy = f((p[1] + p[3]) / 2);
    if (rx < 0.5 || ry < 0.5)
        return `M ${ax} ${ay} L ${bx} ${by}`;
    return `M ${f(cx - rx)} ${cy} A ${rx} ${ry} 0 1 0 ${f(cx + rx)} ${cy} A ${rx} ${ry} 0 1 0 ${f(cx - rx)} ${cy} Z`;
}

// the box a stroke covers, with room for its line width
function bounds(s) {
    if (!s || !s.pts || s.pts.length < 2)
        return { x: 0, y: 0, width: 0, height: 0 };
    if (s.tool === "text")
        return { x: s.pts[0], y: s.pts[1], width: s.w, height: s.h };
    let xs = [], ys = [];
    for (let i = 0; i < s.pts.length; i += 2) {
        xs.push(s.pts[i]);
        ys.push(s.pts[i + 1]);
    }
    if (s.tool === "arrow" && s.pts.length >= 4) {
        const h = head(s);
        xs.push(h[0], h[2]);
        ys.push(h[1], h[3]);
    }
    const pad = s.width + 2;
    const x = Math.floor(Math.min.apply(null, xs) - pad), y = Math.floor(Math.min.apply(null, ys) - pad);
    return { x: x, y: y, width: Math.ceil(Math.max.apply(null, xs) + pad) - x, height: Math.ceil(Math.max.apply(null, ys) + pad) - y };
}

function segDist(px, py, x1, y1, x2, y2) {
    const dx = x2 - x1, dy = y2 - y1, l = dx * dx + dy * dy;
    const t = l === 0 ? 0 : Math.max(0, Math.min(1, ((px - x1) * dx + (py - y1) * dy) / l));
    return Math.hypot(px - (x1 + t * dx), py - (y1 + t * dy));
}

// is (x, y) on the stroke (within its width plus `slack`)? The eraser removes whole strokes, like Windows.
function hits(s, x, y, slack) {
    if (s.tool === "text")
        return x >= s.pts[0] - slack && x <= s.pts[0] + s.w + slack && y >= s.pts[1] - slack && y <= s.pts[1] + s.h + slack;
    const p = s.pts, r = s.width / 2 + slack;
    let segs = [];
    if (kind(s.tool) !== "shape") {
        if (p.length < 4)
            return Math.hypot(x - p[0], y - p[1]) <= r;
        for (let i = 0; i + 3 < p.length; i += 2)
            segs.push([p[i], p[i + 1], p[i + 2], p[i + 3]]);
    } else if (s.tool === "line" || s.tool === "arrow") {
        segs.push([p[0], p[1], p[2], p[3]]);
    } else if (s.tool === "rect") {
        segs.push([p[0], p[1], p[2], p[1]], [p[2], p[1], p[2], p[3]], [p[2], p[3], p[0], p[3]], [p[0], p[3], p[0], p[1]]);
    } else {
        const cx = (p[0] + p[2]) / 2, cy = (p[1] + p[3]) / 2, rx = Math.abs(p[2] - p[0]) / 2, ry = Math.abs(p[3] - p[1]) / 2;
        let px = cx + rx, py = cy;
        for (let i = 1; i <= 48; i++) {
            const a = i / 48 * 2 * Math.PI, nx = cx + rx * Math.cos(a), ny = cy + ry * Math.sin(a);
            segs.push([px, py, nx, ny]);
            px = nx;
            py = ny;
        }
    }
    return segs.some(g => segDist(x, y, g[0], g[1], g[2], g[3]) <= r);
}
