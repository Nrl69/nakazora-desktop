pragma Singleton
import QtQuick
import Quickshell
import qs

// Every time/date format the shell shows, built from Settings → Desktop → Clock.
Singleton {
    id: root

    // `c`: the settings the format is made from, Config.s or the unsaved ones of the Settings window (Draft.s)
    function time(withSeconds: bool, c: var): string {
        if (c.clockCustom)
            return c.clockCustom;
        const h = c.use24h ? (c.leadingZero ? "HH" : "H") : (c.leadingZero ? "hh" : "h");
        let f = h + ":mm" + (withSeconds ? ":ss" : "");
        if (!c.use24h && c.ampm !== "hidden")
            f += c.ampm === "lower" ? " ap" : " AP";
        return f;
    }
    function date(c: var): string {
        return c.dateFormat || "ddd d MMM";
    }
    // outside the bar the time has no seconds
    readonly property string shortFormat: time(false, Config.s)
    readonly property string dateFormat: date(Config.s)

    // first day of the week: 1 = Monday, 0 = Sunday (Date.getDay() numbering)
    readonly property int weekStart: Config.s.weekStart === "sunday" ? 0 : 1

    // ISO-8601 week number (weeks start Monday; week 1 contains the first Thursday)
    function weekNumber(d: date): int {
        const t = new Date(Date.UTC(d.getFullYear(), d.getMonth(), d.getDate()));
        const day = t.getUTCDay() || 7;
        t.setUTCDate(t.getUTCDate() + 4 - day);
        const y0 = new Date(Date.UTC(t.getUTCFullYear(), 0, 1));
        return Math.ceil(((t - y0) / 86400000 + 1) / 7);
    }
}
