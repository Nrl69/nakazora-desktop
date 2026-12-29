// What the Keybinds page (../KeybindsPage.qml) reads from outside: the live binds, the config reader's
// view of hyprland.lua, the pick lists for the editor and the action catalog. Writes nothing.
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
    property var live: []                       // hyprctl -j binds
    property string liveError: ""
    property var reader: null                   // scripts/hypr-binds.lua output { binds, unbinds, errors }
    property bool readerRan: false
    property bool readerTimedOut: false
    property string readerStderr: ""
    property bool grabOffLive: false            // binds:disable_keybind_grabbing (live)
    property bool bySymLive: false              // input:resolve_binds_by_sym (live)
    property var monitorNames: []
    property var clientClasses: []
    property var deviceNames: []

    readonly property string entryFile: Config.hyprDir + "/hyprland.lua"

    function refreshAll() {
        refreshLive();
        runReader();
    }
    function refreshLive() {
        if (liveProc.running)
            liveTimer.restart();        // try again once the running query is done
        else
            liveProc.running = true;
    }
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
    function parseLive(txt) {
        try {
            const j = JSON.parse(txt);
            live = Array.isArray(j) ? j : [];
            liveError = "";
        } catch (err) {
            liveError = "hyprctl gave no readable list of shortcuts.";
        }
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
            reader = {
                binds: Array.isArray(j.binds) ? j.binds : [],
                unbinds: Array.isArray(j.unbinds) ? j.unbinds : [],
                errors: Array.isArray(j.errors) ? j.errors.map(String) : []
            };
        } catch (err) {
            reader = null;
        }
    }
    readonly property string readerProblem: {
        if (!readerRan || reader)
            return "";
        const s = readerStderr.trim();
        if (/^lua5\.4: cannot open \S*hypr-binds\.lua\b/.test(s))
            return "The config reader (scripts/hypr-binds.lua) isn't installed, so existing shortcuts show their action as “Lua bind”.";
        const why = readerTimedOut ? "it took longer than 10 s" : (s.split("\n")[0] || "no output");
        return "Couldn't read the config: " + why + " — actions shown as “Lua bind”.";
    }
    readonly property string readerPartial: reader && reader.errors.length ? "Parts of the config couldn't be read: " + reader.errors.join("; ") : ""

    Process {
        id: liveProc
        command: ["hyprctl", "-j", "binds"]
        stdout: StdioCollector {
            id: liveOut
            onStreamFinished: queries.parseLive(liveOut.text)
        }
    }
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
    // HyprConf saves 300 ms after a change and then reloads Hyprland
    Timer {
        id: liveTimer
        interval: 1200
        onTriggered: queries.refreshLive()
    }
    Connections {
        target: HyprConf
        function onDChanged() {
            liveTimer.restart();
        }
    }
    Connections {
        target: Hyprland
        function onRawEvent(e) {
            if (e.name === "configreloaded")
                liveTimer.restart();
        }
    }
    Component.onCompleted: {
        refreshAll();
        grabProbe.running = true;
        symProbe.running = true;
    }
}
