.pragma library

// Reads a reminder time typed or pasted in almost any form and turns it into local time.
//   "7:30", "19:30", "7:30 pm", "7pm", "٧:٣٠ م", "23 -5 utc", "11pm EST", "11:30 PM GMT+2", "18:00 UTC+05:30",
//   "9 et" (US Eastern, summer time worked out), "2026-10-20T23:00:00Z", "2026-10-20 23:00 -05:00"
// parse(text, baseDay, use24h, pm) -> { ok, empty, date (local Date, may be another day), converted, zone, note, error }
//   baseDay: the day the reminder is for (when the text has no date of its own)
//   use24h:  the shell's clock setting; in 12-hour mode a bare "7:30" uses the AM/PM picker (pm = true/false)

// fixed offsets in minutes from UTC
var ZONES = {
    utc: 0, gmt: 0, z: 0, wet: 0, west: 60, bst: 60, cet: 60, cest: 120, eet: 120, eest: 180,
    msk: 180, ast: 180, ksa: 180, trt: 180, gst: 240, irst: 210, pkt: 300, ist: 330, npt: 345,
    ict: 420, wib: 420, sgt: 480, hkt: 480, awst: 480, pht: 480, jst: 540, kst: 540, acst: 570,
    aest: 600, aedt: 660, nzst: 720, nzdt: 780,
    hst: -600, akst: -540, akdt: -480, pst: -480, pdt: -420, mst: -420, mdt: -360,
    cst: -360, cdt: -300, est: -300, edt: -240, brt: -180, art: -180,
    nst: -210, ndt: -150, wat: 60, cat: 120, eat: 180, sast: 120, idt: 180, aft: 270, mmt: 390,
    myt: 480, wita: 480, wit: 540, chst: 600, acdt: 630, chast: 765, chadt: 825, lint: 840, sst: -660, hdt: -540
};
// names that mean two things: the one used here is the first (CST = US Central, not China; IST = India, not
// Israel/Ireland; AST = Arabia, not Atlantic). Write the offset ("+8 utc") to be sure.
// US time zones whose offset depends on summer time: standard offset
var US_GENERIC = { et: -300, ct: -360, mt: -420, pt: -480, eastern: -300, central: -360, mountain: -420, pacific: -480 };
var US_STANDARD = { est: "EDT", cst: "CDT", mst: "MDT", pst: "PDT" };

function nthSunday(year, month, n) {         // n-th Sunday of a month (n = -1: last)
    if (n > 0) {
        var d = new Date(Date.UTC(year, month, 1));
        var first = (7 - d.getUTCDay()) % 7;
        return 1 + first + (n - 1) * 7;
    }
    var last = new Date(Date.UTC(year, month + 1, 0));
    return last.getUTCDate() - last.getUTCDay();
}
function usSummer(y, m, d) {                // 2nd Sunday of March .. 1st Sunday of November
    var v = m * 100 + d;
    return v >= 2 * 100 + nthSunday(y, 2, 2) && v < 10 * 100 + nthSunday(y, 10, 1);
}
function euSummer(y, m, d) {                // last Sunday of March .. last Sunday of October
    var v = m * 100 + d;
    return v >= 2 * 100 + nthSunday(y, 2, -1) && v < 9 * 100 + nthSunday(y, 9, -1);
}

function label(min) {
    if (min === 0)
        return "UTC";
    var a = Math.abs(min);
    return "UTC" + (min < 0 ? "−" : "+") + Math.floor(a / 60) + (a % 60 ? ":" + ("0" + a % 60).slice(-2) : "");
}

function normalise(s) {
    s = String(s || "").trim().toLowerCase();
    s = s.replace(/[٠-٩]/g, function (c) { return String(c.charCodeAt(0) - 0x660); });
    s = s.replace(/[۰-۹]/g, function (c) { return String(c.charCodeAt(0) - 0x6f0); });
    s = s.replace(/صباحاً|صباحا|الصبح|ص/g, " am").replace(/مساءً|مساء|م/g, " pm");
    s = s.replace(/a\.m\.?/g, "am").replace(/p\.m\.?/g, "pm");
    return s.replace(/\s+/g, " ").trim();
}

// the time-zone part after the time: "", "utc", "-5 utc", "utc-5", "gmt+2", "+05:30", "-0500", "est", "et"
// returns { off: minutes or null (local), note, error }
function readZone(rest, y, m, d) {
    rest = rest.trim();
    if (!rest)
        return { off: null };
    var r = rest.match(/^(?:(utc|gmt|z)\s*)?([+-−])\s*(\d{1,2})(?::?(\d{2}))?(?:\s*(utc|gmt))?$/);
    if (r) {
        var h = Number(r[3]), mm = Number(r[4] || 0);
        if (h > 14 || mm > 59)
            return { error: "That time-zone offset isn't valid" };
        return { off: (r[2] === "+" ? 1 : -1) * (h * 60 + mm) };
    }
    if (ZONES.hasOwnProperty(rest)) {
        var note = "";
        if (US_STANDARD[rest] && usSummer(y, m, d))
            note = rest.toUpperCase() + " is winter time; the US is on " + US_STANDARD[rest] + " now (one hour earlier). Use \"" + rest.charAt(0) + "t\" for the current time there.";
        else if (rest === "cet" && euSummer(y, m, d))
            note = "CET is winter time; Europe is on CEST now. Use \"cest\" for the current time there.";
        return { off: ZONES[rest], note: note };
    }
    if (US_GENERIC.hasOwnProperty(rest))
        return { off: US_GENERIC[rest] + (usSummer(y, m, d) ? 60 : 0) };
    return { error: "Unknown time zone \"" + rest + "\"" };
}

function parse(text, baseDay, use24h, pm) {
    var s = normalise(text);
    if (!s)
        return { ok: true, empty: true };
    var y = baseDay.getFullYear(), mo = baseDay.getMonth(), d = baseDay.getDate();
    var hh, mm, ampm = "", rest;

    // with its own date: 2026-10-20T23:00(:00)(Z | +03:00 | utc...)
    var iso = s.match(/^(\d{4})-(\d{1,2})-(\d{1,2})[t ](\d{1,2})[:.](\d{2})(?::\d{2}(?:\.\d+)?)?\s*(.*)$/);
    if (iso) {
        y = Number(iso[1]); mo = Number(iso[2]) - 1; d = Number(iso[3]);
        hh = Number(iso[4]); mm = Number(iso[5]); rest = iso[6];
    } else {
        var t = s.match(/^(\d{1,2})(?:[:.](\d{2}))?(?::\d{2})?\s*(am|pm|a|p)?(?![a-z])\s*(.*)$/);
        if (!t)
            return { ok: false, error: "Can't read that time" };
        hh = Number(t[1]); mm = Number(t[2] || 0); ampm = t[3] || ""; rest = t[4];
        if (ampm === "a") ampm = "am";
        if (ampm === "p") ampm = "pm";
    }
    if (mm > 59)
        return { ok: false, error: "Minutes go up to 59" };
    if (ampm) {
        if (hh < 1 || hh > 12)
            return { ok: false, error: "With am/pm the hour is 1–12" };
        hh = hh % 12 + (ampm === "pm" ? 12 : 0);
    } else if (!use24h && hh >= 1 && hh <= 12 && !iso) {
        hh = hh % 12 + (pm ? 12 : 0);            // 12-hour mode: the AM/PM picker decides
    }
    if (hh > 23)
        return { ok: false, error: "Hours go up to 23" };

    var z = readZone(rest, y, mo, d);
    if (z.error)
        return { ok: false, error: z.error };
    if (z.off === null || z.off === undefined)
        return { ok: true, date: new Date(y, mo, d, hh, mm), converted: false, zone: "", note: "", fromIso: !!iso };
    var date = new Date(Date.UTC(y, mo, d, hh, mm) - z.off * 60000);
    var local = -date.getTimezoneOffset();
    return { ok: true, date: date, converted: z.off !== local, zone: label(z.off), note: z.note || "", fromIso: !!iso };
}
