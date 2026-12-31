pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import qs
import "timeparse.js" as TimeParse

// Calendar reminders, saved to reminders.json. A reminder pops up as a notification at its time
// (09:00 when no time was given). One timer aimed at the next one; no polling.
// Repeats: repeat "days" with days: [0..6] (0 = Sunday, like Date.getDay()) comes back on those
// weekdays, from its date on. Older "daily" (every day) and "weekly" (the weekday of its date) still work.
// `last` is the date of the last time a repeating one popped up. Reminders from before repeats existed have no
// `repeat` and behave as before. Times are stored as 24-hour "HH:mm" in local time.
Singleton {
    id: root

    property var list: []     // [{id, date: "YYYY-MM-DD", time: "HH:mm" | "", text, repeat, days, fired, last}]
    // ask the desktop calendar to open the new-reminder editor already filled in ({time, text, days}); see IPC openEditor
    property var editRequest: null

    readonly property var dayNames: ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

    function key(d: date): string {
        return Qt.formatDate(d, "yyyy-MM-dd");
    }
    // the weekdays a repeating reminder comes back on ([] = doesn't repeat)
    function daysOf(r: var): var {
        if (r.repeat === "daily")
            return [0, 1, 2, 3, 4, 5, 6];
        if (r.repeat === "weekly")
            return [dueOf(r).getDay()];
        if (r.repeat === "days")
            return (r.days ?? []).slice().sort();
        return [];
    }
    function repeats(r: var): bool {
        return daysOf(r).length > 0;
    }
    // "Every day", "Every Sunday", "Sun, Tue, Thu" ("" for a one-off)
    function describe(r: var): string {
        const ds = daysOf(r);
        if (ds.length === 0)
            return "";
        if (ds.length === 7)
            return "Every day";
        if (ds.length === 1)
            return "Every " + Qt.locale().standaloneDayName(ds[0], Locale.LongFormat);
        const order = Clock.weekStart === 0 ? [0, 1, 2, 3, 4, 5, 6] : [1, 2, 3, 4, 5, 6, 0];
        return order.filter(d => ds.includes(d)).map(d => dayNames[d]).join(", ");
    }
    // the reminder's start (its date and time)
    function dueOf(r: var): date {
        const [y, m, d] = r.date.split("-").map(Number);
        const [hh, mm] = (r.time || "09:00").split(":").map(Number);
        return new Date(y, m - 1, d, hh || 0, mm || 0);
    }
    // its time as the clock shows it (12- or 24-hour, Settings → Desktop → Clock)
    function timeText(r: var): string {
        return Qt.formatDateTime(dueOf(r), Clock.shortFormat);
    }
    function addDays(d: date, n: int): date {
        return new Date(d.getFullYear(), d.getMonth(), d.getDate() + n, d.getHours(), d.getMinutes());
    }
    // reminder r on day d, at its time
    function atDay(r: var, d: date): date {
        const s = dueOf(r);
        return new Date(d.getFullYear(), d.getMonth(), d.getDate(), s.getHours(), s.getMinutes());
    }
    // does it come up on day d?
    function onDay(r: var, d: date): bool {
        if (!repeats(r))
            return r.date === key(d);
        const start = dueOf(r);
        const day = new Date(d.getFullYear(), d.getMonth(), d.getDate());
        const startDay = new Date(start.getFullYear(), start.getMonth(), start.getDate());
        return day >= startDay && daysOf(r).includes(d.getDay());
    }
    // next time it pops up after `after` (repeating), or its own time (one-off)
    function nextDue(r: var, after: date): date {
        if (!repeats(r))
            return dueOf(r);
        const start = dueOf(r);
        let day = after > start ? after : start;
        for (let i = 0; i < 9; i++) {
            const t = atDay(r, addDays(day, i));
            if (t > after && t >= start && onDay(r, t))
                return t;
        }
        return addDays(after, 3650);   // can't happen with at least one weekday
    }
    // the latest time it popped up (or should have) at or before `now`, from its start on; null = none yet
    function prevDue(r: var, now: date): var {
        const start = dueOf(r);
        for (let i = 0; i < 8; i++) {
            const t = atDay(r, addDays(now, -i));
            if (t < start)
                return null;
            if (t <= now && onDay(r, t))
                return t;
        }
        return null;
    }
    function forDay(d: date): var {
        return list.filter(r => onDay(r, d)).sort((a, b) => (a.time || "09:00").localeCompare(b.time || "09:00"));
    }
    function has(d: date): bool {
        return list.some(r => onDay(r, d));
    }
    // the next `n` reminders from now, within `days` days: [{r, due}]
    function upcoming(n: int, days: int): var {
        const now = new Date();
        const limit = addDays(now, days);
        const out = [];
        for (const r of list) {
            if (!repeats(r) && r.fired)
                continue;
            let due = repeats(r) ? nextDue(r, new Date(now.getTime() - 60000)) : dueOf(r);
            if (repeats(r) && key(due) === r.last && due <= now)
                due = nextDue(r, due);   // that one already popped up: the next time
            if (due <= limit)
                out.push({ r, due });
        }
        return out.sort((a, b) => a.due - b.due).slice(0, n);
    }

    // a typed or pasted time ("7:30", "7pm", "23 -5 utc", "11pm EST", ISO...) on day d -> see timeparse.js
    function parseTime(text: string, d: date, pm: bool): var {
        return TimeParse.parse(text, d, Config.s.use24h, pm);
    }

    // days: weekdays to repeat on ([] = once; all 7 = every day)
    function add(d: date, time: string, text: string, days: var): void {
        if (!text.trim())
            return;
        const r = Object.assign({ id: Date.now(), date: key(d), time: time.trim(), text: text.trim(), fired: false, last: "" }, repeatFields(days));
        markPast(r);
        list = [...list, r];
        save();
    }
    // change an existing reminder (text, time, date, repeat days)
    function update(id: real, d: date, time: string, text: string, days: var): void {
        if (!text.trim())
            return;
        list = list.map(x => {
            if (x.id !== id)
                return x;
            const r = Object.assign({}, x, { date: key(d), time: time.trim(), text: text.trim(), fired: false, last: "" }, repeatFields(days));
            if (r.repeat !== "days")
                delete r.days;
            markPast(r);
            return r;
        });
        save();
    }
    function repeatFields(days: var): var {
        const ds = [...new Set((days ?? []).filter(x => x >= 0 && x <= 6))].sort();
        if (ds.length === 0)
            return { repeat: "" };
        if (ds.length === 7)
            return { repeat: "daily" };
        return { repeat: "days", days: ds };
    }
    // a time already in the past doesn't pop up (a repeating one waits for its next time)
    function markPast(r: var): void {
        const now = new Date();
        if (repeats(r)) {
            const p = prevDue(r, now);
            r.last = p ? key(p) : "";
        } else {
            r.fired = dueOf(r).getTime() <= now.getTime();
        }
    }
    function remove(r: var): void {
        list = list.filter(x => x.id !== r.id);
        save();
    }
    function save(): void {
        file.setText(JSON.stringify(list, null, 2));
        schedule();
    }
    function schedule(): void {
        const now = new Date();
        let next = Infinity;
        let changed = false;
        for (const r of list) {
            if (repeats(r)) {
                // the latest time at or before now: pops up once if it hasn't yet (also after a restart)
                const p = prevDue(r, now);
                if (p && key(p) > (r.last || "")) {
                    fire(r, p);
                    changed = true;
                }
                const t = nextDue(r, now).getTime();
                if (t < next)
                    next = t;
            } else {
                if (r.fired)
                    continue;
                const t = dueOf(r).getTime();
                if (t <= now.getTime()) {
                    fire(r, dueOf(r));
                    changed = true;
                } else if (t < next) {
                    next = t;
                }
            }
        }
        if (changed) {
            list = list.slice();   // refresh bindings (fired / last changed in place)
            file.setText(JSON.stringify(list, null, 2));
        }
        if (next !== Infinity) {
            // looks again after a minute at most: timers stand still while the computer sleeps
            timer.interval = Math.min(next - now.getTime() + 500, 60000);
            timer.restart();
        } else {
            timer.stop();
        }
    }
    function fire(r: var, due: date): void {
        if (repeats(r))
            r.last = key(due);
        else
            r.fired = true;
        const rep = describe(r);
        Notifs.push({ appName: "Reminder", appIcon: "", summary: r.text, body: Qt.formatDateTime(due, "dddd d MMMM · " + Clock.shortFormat) + (rep ? " · " + rep : ""), image: "", actions: [], n: null });
    }

    Timer {
        id: timer
        onTriggered: root.schedule()
    }

    FileView {
        id: file
        path: Quickshell.statePath("reminders.json")
        onLoaded: {
            try {
                root.list = JSON.parse(text());
            } catch (e) {
                console.warn("reminders: reminders.json can't be read, kept as reminders.json.unreadable", e);
                Quickshell.execDetached(["cp", "--", file.path, file.path + ".unreadable"]);
                root.list = [];
            }
            root.schedule();
        }
    }

    IpcHandler {
        target: "reminders"
        // e.g. nakazora ipc reminders add 2026-10-20 18:30 "Call mom" "0,2,4"   (days: "" once, 0 = Sunday ... 6 = Saturday)
        function add(day: string, time: string, text: string, days: string): void {
            root.add(new Date(day + "T00:00:00"), time, text, days.trim() ? days.split(",").map(Number) : []);
        }
        function removeText(text: string): void { root.list = root.list.filter(r => r.text !== text); root.save(); }
        function upcoming(): string { return JSON.stringify(root.upcoming(5, 30).map(x => ({ text: x.r.text, due: Qt.formatDateTime(x.due, "yyyy-MM-dd HH:mm"), repeat: root.describe(x.r) }))); }
        // fill in the desktop calendar's new-reminder editor (nothing is saved until ✓; while a game is open the
        // widgets are unloaded and it opens when they come back): openEditor "11pm EST" "Raid" "0,2,4"
        function openEditor(time: string, text: string, days: string): void {
            root.editRequest = { time: time, text: text, days: days.trim() ? days.split(",").map(Number) : [] };
        }
        // check what a typed time turns into: nakazora ipc reminders parse "11pm EST" 2026-10-19 false
        function parse(text: string, day: string, pm: bool): string {
            const p = root.parseTime(text, new Date(day + "T00:00:00"), pm);
            return JSON.stringify(p.ok && !p.empty ? { date: Qt.formatDateTime(p.date, "ddd yyyy-MM-dd HH:mm"), converted: p.converted, zone: p.zone, note: p.note } : p);
        }
    }
}
