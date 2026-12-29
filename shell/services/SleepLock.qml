pragma Singleton
import QtQuick
import Quickshell.Io
import Quickshell
import qs

// Locks the screen before the computer sleeps, whatever put it to sleep: the lid, the menu or being idle.
// It holds a "delay" lock on sleeping, so the lock screen is there before the screen goes dark.
Singleton {
    id: root

    readonly property bool wanted: Config.ready && !Config.testMode && Config.s.idleLock > 0

    Process {
        id: watcher
        running: root.wanted
        command: ["systemd-inhibit", "--what=sleep", "--mode=delay", "--who=Nakazora", "--why=Lock the screen first",
            "gdbus", "monitor", "--system", "--dest", "org.freedesktop.login1", "--object-path", "/org/freedesktop/login1"]
        stdout: SplitParser {
            onRead: line => {
                if (line.includes("PrepareForSleep (true")) {
                    Panels.locked = true;
                    release.restart();
                }
            }
        }
        onExited: if (root.wanted) again.restart()
    }
    // ending the process lets go of the delay lock: the computer sleeps now. logind waits 5 s at most.
    Timer {
        id: release
        interval: 800
        onTriggered: watcher.running = false
    }
    // timers stand still while the computer sleeps, so this is after it woke up
    Timer {
        id: again
        interval: 3000
        onTriggered: watcher.running = root.wanted
    }
}
