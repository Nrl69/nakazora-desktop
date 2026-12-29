pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs

// Idle actions: lock, screen off, suspend after no input.
// Anything that inhibits idle blocks them: video players, games (through a Hyprland window rule
// that sets idle_inhibit) and "Keep awake" in the control centre.
// A game controller counts as input too (Pad.qml): an action waits until keyboard/mouse AND the
// controller have both been unused for its time, and using the controller turns screens back on.
// Each timer is a fresh IdleMonitor per setting value: changing `timeout` on a live IdleMonitor leaves it
// stuck in "idle" (the screen stays off after moving the mouse), so a changed
// setting replaces the monitor instead.
Singleton {
    id: root

    // what has been done (lock / screens off / suspend) since the last keyboard/mouse or controller input
    property bool lockIdle: false
    property bool screenOff: false
    property bool suspendIdle: false

    // keyboard/mouse unused for each action's time (the IdleMonitors below; idle inhibitors hold them back)
    property bool kbLock: false
    property bool kbOff: false
    property bool kbSuspend: false

    function dpms(on: bool): void {
        Quickshell.execDetached(["hyprctl", "eval", `hl.dispatch(hl.dsp.dpms({ action = "${on ? "enable" : "disable"}" }))`]);
    }

    // run every action whose keyboard/mouse time is up and whose controller time is up too;
    // otherwise come back when the controller time will be up
    function evaluate(): void {
        const pad = Pad.last ? Date.now() - Pad.last : Infinity;
        let next = Infinity;
        function check(secs, kbIdle, done, act) {
            if (secs <= 0 || !kbIdle || done)
                return;
            if (pad >= secs * 1000)
                act();
            else
                next = Math.min(next, secs * 1000 - pad);
        }
        check(Config.s.idleLock, kbLock, lockIdle, () => {
            root.acted();
            root.lockIdle = true;
            Panels.locked = true;
        });
        check(Config.s.idleScreenOff, kbOff, screenOff, () => {
            root.acted();
            root.screenOff = true;
            root.dpms(false);
        });
        check(Config.s.idleSuspend, kbSuspend, suspendIdle, () => {
            root.acted();
            root.suspendIdle = true;
            if (Config.s.idleLock > 0)
                Panels.locked = true;
            Panels.power("suspend");
        });
        if (next === Infinity) {
            due.stop();
        } else {
            due.interval = next + 250;
            due.restart();
        }
    }
    Timer {
        id: due
        onTriggered: root.evaluate()
    }
    Connections {
        target: Pad
        function onUsed(): void {
            if (root.screenOff) {   // the controller wakes the screens like the mouse does
                root.screenOff = false;
                root.dpms(true);
            }
            // and the other actions can happen again once it has been unused for their time
            // (a lock that is still up stays done: locking again would change nothing)
            root.suspendIdle = false;
            if (!Panels.locked)
                root.lockIdle = false;
            root.evaluate();
        }
    }

    Variants {
        model: Config.s.idleLock > 0 ? [Config.s.idleLock] : []
        IdleMonitor {
            required property int modelData
            timeout: modelData
            respectInhibitors: true
            onIsIdleChanged: {
                root.kbLock = isIdle;
                if (!isIdle) {
                    if (root.lockIdle)
                        root.checkUndone();
                    root.lockIdle = false;
                }
                root.evaluate();
            }
            Component.onDestruction: {
                root.kbLock = false;
                root.lockIdle = false;
            }
        }
    }
    Variants {
        model: Config.s.idleScreenOff > 0 ? [Config.s.idleScreenOff] : []
        IdleMonitor {
            required property int modelData
            timeout: modelData
            respectInhibitors: true
            // screens come back on with any input
            onIsIdleChanged: {
                root.kbOff = isIdle;
                if (!isIdle && root.screenOff) {
                    root.checkUndone();
                    root.screenOff = false;
                    root.dpms(true);
                }
                root.evaluate();
            }
            // setting changed (or turned off) while the screens were off: turn them back on
            Component.onDestruction: {
                if (root.screenOff)
                    root.dpms(true);
                root.screenOff = false;
                root.kbOff = false;
            }
        }
    }
    Variants {
        model: Config.s.idleSuspend > 0 ? [Config.s.idleSuspend] : []
        IdleMonitor {
            required property int modelData
            timeout: modelData
            respectInhibitors: true
            onIsIdleChanged: {
                root.kbSuspend = isIdle;
                if (!isIdle) {
                    if (root.suspendIdle)
                        root.checkUndone();
                    root.suspendIdle = false;
                }
                root.evaluate();
            }
            Component.onDestruction: {
                root.kbSuspend = false;
                root.suspendIdle = false;
            }
        }
    }

    // ── why didn't it happen? ───────────────────────────────────────────
    // One more timer at the shortest idle time that ignores whatever blocks idle (plain keyboard/mouse
    // idleness). If it has run out and none of the actions has happened a minute later, the reasons go
    // to idle-blocked.log (scripts/idlewhy.py adds the windows Hyprland says keep it awake). Also logged:
    // an action undone without keyboard/mouse (Hyprland reset its timers), and a line when you're back.
    readonly property int firstSecs: {
        const t = [Config.s.idleLock, Config.s.idleScreenOff, Config.s.idleSuspend].filter(x => x > 0);
        return t.length ? Math.min(...t) : 0;
    }
    property bool rawIdle: false
    property real rawSince: 0
    property bool blockLogged: false
    property real actedAt: 0        // when the first action of this idle stretch happened (0 = none yet)

    function acted(): void {
        if (!actedAt)
            actedAt = Date.now();
    }
    // a keyboard/mouse timer came back while plain keyboard/mouse idleness didn't: no real input. Checked a
    // second later, because real input brings both back in the same moment.
    function checkUndone(): void {
        if (rawIdle)
            undoneCheck.restart();
    }

    function idleMinutes(): int {   // minutes without keyboard/mouse so far
        return Math.round((Date.now() - rawSince + firstSecs * 1000) / 60000);
    }
    function logLine(msg: string): void {
        Quickshell.execDetached(["python3", "-I", Quickshell.shellPath("scripts/idlewhy.py"), Quickshell.statePath("idle-blocked.log"), msg]);
    }
    // things worth knowing next to a blocked or undone idle action
    function context(): var {
        const c = [];
        if (Panels.caffeine)
            c.push("Keep awake (control centre) is on");
        if (Media.playing)
            c.push(`media playing (may or may not be the cause): ${Media.active?.identity ?? "?"}${Media.active?.trackTitle ? " - " + Media.active.trackTitle : ""}`);
        return c;
    }
    function logWhy(): void {
        const firstKb = firstSecs === Config.s.idleScreenOff ? kbOff : (firstSecs === Config.s.idleLock ? kbLock : kbSuspend);
        const pad = Pad.last ? Date.now() - Pad.last : Infinity;
        const why = [];
        if (!firstKb)
            why.push("the idle timers were held back (an app or window inhibiting idle, or Hyprland restarted them)");
        else if (pad < firstSecs * 1000)
            why.push(`controller in use (last ${Math.round(pad / 1000)} s ago)`);
        why.push(...context());
        logLine(`no keyboard/mouse for ${idleMinutes()} min but nothing happened: ${why.join("; ") || "no reason found"}`);
        blockLogged = true;
    }
    Variants {
        model: root.firstSecs > 0 ? [root.firstSecs] : []
        IdleMonitor {
            required property int modelData
            timeout: modelData
            respectInhibitors: false
            onIsIdleChanged: {
                root.rawIdle = isIdle;
                if (isIdle) {
                    root.rawSince = Date.now();
                    whyTimer.restart();
                    return;
                }
                whyTimer.stop();
                undoneCheck.stop();
                if (root.blockLogged) {
                    const first = root.actedAt ? Math.round((root.actedAt - root.rawSince + root.firstSecs * 1000) / 60000) : 0;
                    root.logLine(`input again after ${root.idleMinutes()} min without keyboard/mouse; ` + (root.actedAt ? `the first lock/screens off/suspend happened after ${first} min` : "nothing happened the whole time"));
                }
                root.blockLogged = false;
                root.actedAt = 0;
            }
            Component.onDestruction: {
                root.rawIdle = false;
                root.actedAt = 0;
                whyTimer.stop();
                undoneCheck.stop();
            }
        }
    }
    Timer {
        id: whyTimer
        interval: 60000
        onTriggered: if (root.rawIdle && !root.actedAt) root.logWhy()
    }
    Timer {
        id: undoneCheck
        interval: 1000
        onTriggered: {
            if (!root.rawIdle)
                return;
            root.logLine(`screens/lock/suspend reset after ${root.idleMinutes()} min without keyboard/mouse: Hyprland restarted its idle timers (an app or window started inhibiting idle)` + root.context().map(x => "; " + x).join(""));
            root.blockLogged = true;
        }
    }

    IpcHandler {
        target: "idle"
        function state(): string {
            return JSON.stringify({ lock: root.lockIdle, screenOff: root.screenOff, suspend: root.suspendIdle, kb: { lock: root.kbLock, off: root.kbOff, suspend: root.kbSuspend }, rawIdle: root.rawIdle, padLast: Pad.last ? Math.round((Date.now() - Pad.last) / 1000) + " s ago" : "never", lockAfter: Config.s.idleLock, offAfter: Config.s.idleScreenOff, suspendAfter: Config.s.idleSuspend, caffeine: Panels.caffeine });
        }
        // testing: pretend the controller was used
        function padPing(): void { Pad.ping(); }
    }
}
