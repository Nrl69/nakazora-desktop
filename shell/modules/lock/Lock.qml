pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Services.Pam
import qs
import qs.services

// Lock: grab a still of each screen (JPEG, fast), then lock. Locks anyway after 700 ms.
Scope {
    id: root

    property string buffer: ""
    property string state: ""       // "", "checking", "wrong", "error"
    property int stamp: 0

    function shotPath(s: var): string {
        return Quickshell.cachePath("lock-" + (s?.name ?? "screen") + ".jpg");
    }
    function start(): void {
        if (lock.locked)
            return;
        const cmds = Quickshell.screens.map(s => `grim -t jpeg -q 80 -o '${s.name}' '${shotPath(s)}' &`).join(" ");
        shots.command = ["sh", "-c", cmds + " wait"];
        shots.running = true;
        failsafe.start();
    }
    function engage(): void {
        failsafe.stop();
        stamp++;
        buffer = "";
        state = "";
        lock.locked = true;
    }
    function submit(): void {
        if (pam.active || buffer === "")
            return;
        state = "checking";
        pam.start();
    }

    IpcHandler {
        target: "lock"
        function isLocked(): bool { return lock.locked; }
    }

    Connections {
        target: Panels
        function onLockedChanged() {
            if (Panels.locked) root.start();
        }
    }

    Process {
        id: shots
        onExited: root.engage()
    }
    Timer {
        id: failsafe
        interval: 700
        onTriggered: root.engage()
    }

    PamContext {
        id: pam
        configDirectory: Quickshell.shellPath("pam")
        config: "passwd"
        onResponseRequiredChanged: if (responseRequired) respond(root.buffer)
        onCompleted: res => {
            root.buffer = "";
            if (res === PamResult.Success) {
                root.state = "";
                lock.locked = false;
                Panels.locked = false;
            } else {
                root.state = res === PamResult.MaxTries ? "error" : "wrong";
            }
        }
        onError: root.state = "error"
    }

    WlSessionLock {
        id: lock
        WlSessionLockSurface {
            id: surf
            color: "black"
            LockSurface {
                anchors.fill: parent
                lockRoot: root
                // empty until the surface knows its screen (it is null for a moment at creation)
                shot: surf.screen ? "file://" + root.shotPath(surf.screen) + "?" + root.stamp : ""
            }
        }
    }
}
