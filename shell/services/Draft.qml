pragma Singleton
import QtQuick
import Quickshell
import qs
import "../modules/settings/pages.js" as Pages

// The changes in the Settings window that wait for Save. On a page that has a `waits` list in pages.js the controls and
// the preview show a change, and the desktop follows with Save. Every other setting is written at once.
//
// Draft.s.<name> reads and writes a setting like Config.s.<name>, with the waiting value in place of the saved one.
// Hyprland's options go through value(), isSet(), set() and reset(), as in HyprConf. Only the Settings window uses
// these; the desktop itself reads Config.s.
Singleton {
    id: root

    property var settings: ({})   // name in Config -> value
    property var options: ({})    // Hyprland option -> value, or undefined to go back to its default
    property var savedAt: ({})    // what was saved when the change was made, by name or option
    // the app whose window transparency was changed last: the preview shows it
    property string app: ""

    readonly property var pages: Pages.LIST.filter(p => p.waits).map(p => {
        const sections = [].concat(...HyprConf.schema.groups.filter(g => (p.groups ?? []).includes(g.id)).map(g => g.sections));
        return { label: p.label, settings: p.waits, options: [].concat(...sections.map(s => s.options)).map(o => o.key) };
    })
    readonly property var waitingSettings: new Set([].concat(...pages.map(p => p.settings)))
    readonly property var waitingOptions: new Set([].concat(...pages.map(p => p.options)))

    // settings that one control changes together with a switch: the two count as one change, and while the switch is off the
    // other one means nothing
    readonly property var partOf: ({ opacity: "transparency", wsStyle: "showWorkspaces" })
    // the pages with changes: [{ label, count }]
    readonly property var changes: pages.map(p => ({
        label: p.label,
        count: p.settings.filter(name => name in settings && !(partOf[name] in settings)).length + p.options.filter(key => key in options).length
    })).filter(p => p.count > 0)
    readonly property int count: changes.reduce((sum, p) => sum + p.count, 0)

    // changed somewhere else meanwhile (the control centre, a profile that was loaded): the newer change stays
    readonly property var outdated: Object.keys(settings).concat(Object.keys(options)).filter(key => savedText(key) !== savedAt[key])
    onOutdatedChanged: if (outdated.length) Qt.callLater(dropOutdated)
    function dropOutdated(): void {
        settings = without(settings, outdated);
        options = without(options, outdated);
    }

    // ── the shell's settings ────────────────────────────
    readonly property var s: new Proxy({}, {
        get: (target, name) => name in root.settings ? root.settings[name] : Config.s[name],
        set: (target, name, value) => {
            if (!root.waitingSettings.has(name)) {
                Config.s[name] = value;
                return true;
            }
            root.keep(name);
            root.settings = root.put(root.settings, name, value, root.text(value) === root.text(Config.s[name]));
            if (!value)
                root.settings = root.without(root.settings, Object.keys(root.partOf).filter(part => root.partOf[part] === name));
            return true;
        }
    })
    // whether it has another value than its default, or is about to get one
    function changed(name: string): bool {
        return name in settings || Config.changed(name);
    }
    // Theme's colours for them
    readonly property color island: Theme.glass(s.blackIsland, s.transparency ? s.opacity : 1)
    readonly property color containerHigh: Theme.raised(s.blackIsland)

    // ── Hyprland's options ──────────────────────────────
    function value(key: string): var {
        if (key in options)
            return options[key] !== undefined ? options[key] : HyprConf.optionsByKey[key]?.default;
        return HyprConf.value(key);
    }
    function isSet(key: string): bool {
        return key in options ? options[key] !== undefined : HyprConf.isSet(key);
    }
    function set(key: string, v: var): void {
        if (waitingOptions.has(key)) {
            keep(key);
            options = put(options, key, v, plain(v) === plain(HyprConf.value(key)));
        } else {
            HyprConf.set(key, v);
        }
    }
    function reset(key: string): void {
        if (waitingOptions.has(key)) {
            keep(key);
            options = put(options, key, undefined, !HyprConf.isSet(key));
        } else {
            HyprConf.reset(key);
        }
    }

    function save(): void {
        for (const name in settings)
            Config.s[name] = settings[name];
        for (const key in options) {
            if (options[key] !== undefined)
                HyprConf.set(key, options[key]);
            else
                HyprConf.reset(key);
        }
        discard();
    }
    function discard(): void {
        settings = {};
        options = {};
        app = "";
    }

    function savedText(key: string): string {
        return text(waitingOptions.has(key) ? HyprConf.d.options[key] : Config.s[key]);
    }
    function keep(key: string): void {
        savedAt = Object.assign({}, savedAt, { [key]: savedText(key) });
    }
    function without(map: var, keys: var): var {
        const copy = Object.assign({}, map);
        for (const key of keys)
            delete copy[key];
        return copy;
    }
    // a copy of `map` with the change in it, or without it when it is back at the saved value
    function put(map: var, key: string, v: var, saved: bool): var {
        return saved ? without(map, [key]) : Object.assign({}, map, { [key]: v });
    }
    // for comparing two values; the order of an object's keys doesn't count
    function text(v: var): string {
        return String(JSON.stringify(v !== null && typeof v === "object" ? Object.entries(v).sort() : v));
    }
    // Hyprland gives a gap as its four sides ("5 5 5 5"), a pair of numbers as a list and a switch as 0 or 1
    function plain(v: var): string {
        return typeof v === "boolean" ? String(Number(v)) : String(v).replace(/[\s,]+/g, " ").replace(/^(\S+)( \1){3}$/, "$1");
    }
}
