// What the Keybinds page (../KeybindsPage.qml) reads from outside: the config reader's view of
// hyprland.lua, the pick lists for the editor and the action catalog. Writes nothing.
// Adapted from HyprMod (GPL-3.0).
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import qs
import qs.services
import "binds.js" as Binds

Scope {
    id: queries

    property var catalog: ({ groups: [] })      // data/dispatchers.json
    property var reader: null                   // scripts/hypr-binds.lua output { binds, shortcuts, errors }
    property string readerSaid: ""              // what is in it apart from the picked keys
    property bool readerRan: false
    property bool readerTimedOut: false
    property string readerStderr: ""
    property bool grabOffLive: false            // binds:disable_keybind_grabbing (live)
    property bool bySymLive: false              // input:resolve_binds_by_sym (live)
    property var monitorNames: []
    property var clientClasses: []
    property var deviceNames: []

    readonly property string entryFile: Config.hyprDir + "/hyprland.lua"

    function runReader() {
        if (readerProc.running)
            return;
        readerTimedOut = false;
        readerProc.running = true;
        readerKill.restart();
    }
    function refreshPickers() {
        monProc.running = true;
        clientProc.running = true;
        devProc.running = true;
        grabProbe.running = true;
        symProbe.running = true;
    }
    function parseClients(txt) {
        try {
            const j = JSON.parse(txt);
            clientClasses = Binds.uniqueNames(Array.isArray(j) ? j : [], "class").sort((a, b) => a.localeCompare(b));
        } catch (err) {}
    }
    function parseDevices(txt) {
        try {
            const j = JSON.parse(txt);
            deviceNames = Binds.uniqueNames((j.keyboards ?? []).concat(j.mice ?? []), "name");
        } catch (err) {}
    }
    function parseReader(txt) {
        readerRan = true;
        try {
            const j = JSON.parse(txt);
            if (!Binds.isObj(j))
                throw new Error("not an object");
            const list = v => Array.isArray(v) ? v : [];
            // every change of a key reloads Hyprland: the list only has to be made anew when more than that is new
            const said = JSON.stringify([list(j.shortcuts).map(s => [s.name, s.group, s.set, s.default]), list(j.binds).filter(b => !b.named), j.errors]);
            if (reader && said === readerSaid)
                return;
            readerSaid = said;
            reader = { binds: list(j.binds), shortcuts: list(j.shortcuts), errors: list(j.errors).map(String) };
        } catch (err) {
            reader = null;
        }
    }
    readonly property string readerProblem: {
        if (!readerRan || reader)
            return "";
        const s = readerStderr.trim();
        if (/^lua5\.4: cannot open \S*hypr-binds\.lua\b/.test(s))
            return "The config reader (scripts/hypr-binds.lua) isn't installed, so only your own shortcuts are listed.";
        const why = readerTimedOut ? "it took longer than 10 s" : (s.split("\n")[0] || "no output");
        return "Couldn't read the config: " + why + ". Only your own shortcuts are listed.";
    }
    readonly property string readerPartial: reader && reader.errors.length ? "Parts of the config couldn't be read: " + reader.errors.join("; ") : ""

    Process {
        id: readerProc
        command: ["lua5.4", Quickshell.shellPath("scripts/hypr-binds.lua"), queries.entryFile, HyprConf.target]
        stdout: StdioCollector {
            id: readerOut
            onStreamFinished: queries.parseReader(readerOut.text)
        }
        stderr: StdioCollector {
            id: readerErr
            onStreamFinished: queries.readerStderr = readerErr.text
        }
    }
    Timer {
        id: readerKill
        interval: 10000
        onTriggered: {
            if (readerProc.running) {
                queries.readerTimedOut = true;
                readerProc.running = false;
            }
        }
    }
    Process {
        id: monProc
        command: ["hyprctl", "-j", "monitors", "all"]
        stdout: StdioCollector {
            id: monOut
            onStreamFinished: {
                try {
                    queries.monitorNames = JSON.parse(monOut.text).map(m => String(m.name)).filter(n => n !== "");
                } catch (err) {}
            }
        }
    }
    Process {
        id: clientProc
        command: ["hyprctl", "-j", "clients"]
        stdout: StdioCollector {
            id: clientOut
            onStreamFinished: queries.parseClients(clientOut.text)
        }
    }
    Process {
        id: devProc
        command: ["hyprctl", "-j", "devices"]
        stdout: StdioCollector {
            id: devOut
            onStreamFinished: queries.parseDevices(devOut.text)
        }
    }
    Process {
        id: grabProbe
        command: ["hyprctl", "-j", "getoption", "binds:disable_keybind_grabbing"]
        stdout: StdioCollector {
            id: grabOut
            onStreamFinished: queries.grabOffLive = Binds.optBool(grabOut.text)
        }
    }
    Process {
        id: symProbe
        command: ["hyprctl", "-j", "getoption", "input:resolve_binds_by_sym"]
        stdout: StdioCollector {
            id: symOut
            onStreamFinished: queries.bySymLive = Binds.optBool(symOut.text)
        }
    }
    FileView {
        id: catFile
        path: Quickshell.shellPath("data/dispatchers.json")
        onLoaded: {
            try {
                queries.catalog = JSON.parse(catFile.text());
            } catch (err) {
                console.warn("KeybindsPage: bad data/dispatchers.json", err);
            }
        }
    }
    // someone may have changed user.lua
    Timer {
        id: readTimer
        interval: 500
        onTriggered: queries.runReader()
    }
    Connections {
        target: Hyprland
        function onRawEvent(e) {
            if (e.name === "configreloaded")
                readTimer.restart();
        }
    }
    Component.onCompleted: {
        runReader();
        grabProbe.running = true;
        symProbe.running = true;
    }
}
