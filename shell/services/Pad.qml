pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import qs

// Game controller activity. Hyprland doesn't count controllers as input, so playing with one looked like
// nobody was there. scripts/padwatch (a small C program, ~2 MB of memory; source padwatch.c) reads the joystick devices
// (no root needed) and prints "active" at most every 10 s while a controller is used; Idle.qml treats
// that like keyboard/mouse input.
// Only runs while an idle action (lock / screens off / suspend) is set.
Singleton {
    id: root

    property real last: 0       // Date.now() of the last controller use; 0 = not since start
    signal used()

    function ping(): void {
        last = Date.now();
        used();
    }

    readonly property bool wanted: Config.s.idleLock > 0 || Config.s.idleScreenOff > 0 || Config.s.idleSuspend > 0
    onWantedChanged: proc.running = wanted
    Component.onCompleted: proc.running = wanted

    Process {
        id: proc
        command: [Quickshell.shellPath("scripts/padwatch")]
        stdout: SplitParser { onRead: line => { if (line === "active") root.ping(); } }
        // it shouldn't stop on its own; if it stops or fails to start (then Quickshell only changes
        // `running`, no exited signal), try again a bit later
        onRunningChanged: if (!running && root.wanted) restart.restart()
    }
    Timer {
        id: restart
        interval: 30000
        onTriggered: if (root.wanted && !proc.running) proc.running = true
    }
}
