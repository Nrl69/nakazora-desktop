pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// System numbers for the lock screen and the media card, read every 5 s by scripts/perf.py. Nothing runs
// while nobody shows them: whoever does adds 1 to `users` and takes it off again.
Singleton {
    id: root

    property int users: 0
    property var s: ({})     // { cpu, memUsed, memTotal, swapUsed, swapTotal, temp, uptime, disks }

    Process {
        running: root.users > 0
        command: [Quickshell.shellPath("scripts/perf.py")]
        stdout: SplitParser {
            onRead: line => {
                try {
                    root.s = JSON.parse(line);
                } catch (e) {
                    console.warn("Perf:", e);
                }
            }
        }
    }
}
