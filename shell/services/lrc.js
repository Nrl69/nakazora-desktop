.pragma library

// LRC lyrics -> sorted lines for services/Media.qml.
// parse(text) -> { synced, lines: [{ time (s; -1 when not synced), text }] }
//   "[01:02.50]text", "[01:02]", "[01:02:50]", several stamps on one line ("[00:10][01:10]chorus"),
//   "[offset:+500]" (ms, positive = lyrics come sooner), tags like [ar:...] are dropped, enhanced-LRC word
//   stamps "<01:02.50>" are stripped. A stamp with no text is kept as an empty line (an instrumental gap,
//   so the highlight leaves the last sung line). Text without any stamps comes back as plain lines.

var STAMP = /^\s*\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]/;
var WORD = /<\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?>/g;
var TAG = /^\s*\[[A-Za-z#][A-Za-z0-9#_ -]*:[^\]]*\]\s*$/;
var OFFSET = /^\s*\[offset:\s*([+-]?\d+)\s*\]\s*$/i;

function stampSeconds(m) {
    var frac = 0;
    if (m[3] !== undefined)
        frac = parseInt(m[3], 10) / Math.pow(10, m[3].length);
    return parseInt(m[1], 10) * 60 + parseInt(m[2], 10) + frac;
}

// plain lines: trimmed, no blank lines at the ends, runs of blank lines kept as one (verse breaks)
function plainLines(rows) {
    var out = [];
    for (var i = 0; i < rows.length; i++) {
        var t = rows[i].trim();
        if (t === "" && (out.length === 0 || out[out.length - 1].text === ""))
            continue;
        out.push({ time: -1, text: t });
    }
    while (out.length && out[out.length - 1].text === "")
        out.pop();
    return out;
}

function parse(text) {
    var rows = String(text || "").replace(/^﻿/, "").replace(/\r\n?/g, "\n").split("\n");
    var timed = [];
    var plain = [];
    var offsetMs = 0;
    for (var i = 0; i < rows.length; i++) {
        var row = rows[i];
        var off = OFFSET.exec(row);
        if (off) {
            offsetMs = parseInt(off[1], 10);
            continue;
        }
        var times = [];
        var m;
        while ((m = STAMP.exec(row)) !== null) {
            times.push(stampSeconds(m));
            row = row.slice(m[0].length);
        }
        if (times.length) {
            var t = row.replace(WORD, "").trim();
            for (var k = 0; k < times.length; k++)
                timed.push({ time: times[k], text: t, n: timed.length });
        } else if (!TAG.test(row)) {
            plain.push(row);
        }
    }
    if (timed.length === 0)
        return { synced: false, lines: plainLines(plain) };
    // stable: lines with the same time keep their order in the file
    timed.sort(function (a, b) { return a.time - b.time || a.n - b.n; });
    var lines = [];
    for (var j = 0; j < timed.length; j++)
        lines.push({ time: Math.max(0, timed[j].time - offsetMs / 1000), text: timed[j].text });
    // leading empty stamps (a "[00:00.00]" placeholder) would only blank the first seconds
    while (lines.length && lines[0].text === "")
        lines.shift();
    return { synced: lines.length > 0, lines: lines.length ? lines : plainLines(plain) };
}

// index of the line being sung at `t` seconds (-1 before the first line or when not synced)
function indexAt(lines, t) {
    if (!lines || !lines.length || lines[0].time < 0 || t < lines[0].time)
        return -1;
    var lo = 0, hi = lines.length - 1;
    while (lo < hi) {
        var mid = (lo + hi + 1) >> 1;
        if (lines[mid].time <= t)
            lo = mid;
        else
            hi = mid - 1;
    }
    return lo;
}
