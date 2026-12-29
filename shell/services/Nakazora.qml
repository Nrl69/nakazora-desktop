pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs

// Nakazora's own updates, for Settings → Updates. The work is done by bin/nakazora; this only shows its
// state and tells it when the shell may be restarted.
Singleton {
    id: root

    readonly property string program: Quickshell.shellPath("../bin/nakazora")
    // { version, previous, waiting, checked, updated (seconds), notes, problem, needs: [packages] }
    property var status: ({})
    readonly property string version: status.version ?? ""
    readonly property bool busy: action.running
    property string message: ""      // what the last action said

    function refresh(): void {
        reader.running = true;
    }
    function act(name: string): void {
        if (busy)
            return;
        message = "";
        action.command = [program, name];
        action.running = true;
    }

    // An update restarts the shell. That goes unnoticed only when nobody is there; and never while the screen
    // is locked, because the lock screen belongs to the shell.
    readonly property bool quiet: idle.isIdle && !Panels.locked && !Panels.caffeine && !Game.running && !Updates.runActive
    IdleMonitor {
        id: idle
        timeout: 300
        respectInhibitors: true
    }
    // the timer looks only every 15 minutes, and the screen may be locked by then
    onQuietChanged: {
        if (quiet)
            Quickshell.execDetached(["systemctl", "--user", "start", "--no-block", "nakazora-update.service"]);
    }

    Component.onCompleted: refresh()
    Process {
        id: reader
        command: [root.program, "status", "--json"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    root.status = JSON.parse(text);
                } catch (e) {
                    console.warn("Nakazora: no status:", e);
                }
            }
        }
    }
    Process {
        id: action
        stdout: StdioCollector { id: said }
        stderr: StdioCollector { id: failed }
        onExited: {
            root.message = (failed.text.trim() || said.text.trim()).split("\n").pop();
            root.refresh();
        }
    }

    IpcHandler {
        target: "nakazora"
        function quiet(): string { return root.quiet ? "yes" : "no"; }
    }
}
