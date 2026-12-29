pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import qs

// System updates (Settings → Updates). scripts/update-check.py looks for them 2 minutes after the shell
// starts and then every Config.s.updateHours (12) — never touching pacman's real database, so there is no
// partial upgrade. "Important" ones get a notification, once each:
//  - news since the last full upgrade (Arch Linux, CachyOS announcements): they post when an update needs
//    something done by hand
//  - updates that fix a known security issue (security.archlinux.org)
//  - updates that want a reboot (kernel, NVIDIA, mesa, systemd, glibc, firmware, microcode...)
//  - a big backlog: 7+ days since the last full upgrade, or 50+ updates
//  - any update of a package on your own watch list (Config.s.updateWatch)
// The update itself runs in its own pseudo-terminal inside its own user unit (scripts/update-start.sh), so
// it carries on if the shell restarts; Settings shows it and answers its questions.
Singleton {
    id: root

    property var data: null              // the last check (update-check.py's JSON)
    property real checkedAt: 0           // ms since epoch
    property bool checking: false
    property var notified: []            // important-reason keys already notified
    readonly property var repo: data?.repo ?? []
    readonly property var aur: data?.aur ?? []
    readonly property var flatpak: data?.flatpak ?? []
    readonly property var news: data?.news ?? []
    readonly property var security: data?.security ?? []
    readonly property var reboot: data?.reboot ?? []
    readonly property var pacnew: data?.pacnew ?? []
    readonly property var errors: data?.errors ?? ({})
    readonly property int total: repo.length + aur.length + flatpak.length
    readonly property real daysSince: data?.lastUpgrade ? (Date.now() - Date.parse(data.lastUpgrade)) / 86400000 : 0
    readonly property bool backlog: total > 0 && (daysSince >= 7 || total >= 50)
    readonly property var watched: {
        const w = Config.s.updateWatch ?? [];
        return [...repo, ...aur, ...flatpak].filter(u => w.includes(u.name));
    }

    // why the current updates are important: [{ key, icon, text, link? }]
    readonly property var important: {
        const out = [];
        for (const n of news)
            out.push({ key: "news:" + n.link, icon: "campaign", text: n.source + " news: " + n.title, link: n.link });
        for (const s of security)
            out.push({ key: "security:" + s.name + ":" + s.avg, icon: "shield", text: s.name + " fixes a known security issue (" + (s.severity || "?") + ", " + s.avg + ")" });
        if (reboot.length)
            out.push({ key: "reboot:" + reboot.map(n => n + "@" + (repo.find(u => u.name === n)?.new ?? "")).join(","), icon: "restart_alt", text: "Restart after updating: " + reboot.join(", ") });
        for (const w of watched)
            out.push({ key: "watch:" + w.name + "@" + w.new, icon: "visibility", text: w.name + " " + (w.old ? w.old + " → " : "") + w.new });
        if (backlog)
            out.push({ key: "backlog:" + (data?.lastUpgrade ?? "") + ":" + (total >= 50 ? "50" : "") + Math.floor(daysSince / 7), icon: "schedule",
                      text: total + " updates waiting, " + Math.floor(daysSince) + " days since the last full update" });
        return out;
    }

    function check(): void {
        // not while an update runs: it would read a half-updated system (the run's end checks again)
        if (checking || runActive)
            return;
        checking = true;
        checker.running = true;
    }
    Process {
        id: checker
        command: ["nice", "-n", "19", Quickshell.shellPath("scripts/update-check.py")]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    root.data = JSON.parse(text);
                    root.checkedAt = Date.now();
                    root.save();
                    root.notifyNew();
                } catch (e) {
                    console.warn("Updates: bad check output", e, text.slice(0, 200));
                }
            }
        }
        stderr: StdioCollector { onStreamFinished: if (text.trim()) console.warn("Updates: check said:", text.trim().slice(-400)) }
        onExited: root.checking = false
    }

    // a notification for important reasons not notified before; its button opens Settings → Updates
    function notifyNew(): void {
        const fresh = important.filter(r => !notified.includes(r.key));
        // forget keys that no longer apply, so the list doesn't grow forever
        notified = important.map(r => r.key);
        save();
        if (!fresh.length || !Config.s.updateNotify)
            return;
        Notifs.push({
            appName: "Updates", appIcon: "", image: "", n: null,
            summary: fresh.length === 1 ? "Important update" : fresh.length + " important updates",
            body: fresh.map(r => r.text).join("\n"),
            actions: [{ id: "open", text: "Open updates" }],
            run: id => root.openPage()
        });
    }
    function openPage(): void {
        Panels.openSettings("Updates");
    }

    // ── when to check ──
    readonly property real everyMs: Math.max(1, Config.s.updateHours) * 3600 * 1000
    Timer {
        id: first
        // 2 minutes after start: check if one is due (the last check's time survives restarts, updates.json),
        // then every updateHours
        interval: 120000
        onTriggered: {
            const due = root.everyMs - (Date.now() - root.checkedAt);
            if (due <= 60000)
                root.check();
            later.interval = due > 60000 ? due : root.everyMs;
            later.restart();
        }
    }
    Timer {
        id: later
        onTriggered: {
            root.check();
            interval = root.everyMs;
            restart();
        }
    }

    // ── saved state ──
    function save(): void {
        store.setText(JSON.stringify({ data: data, checkedAt: checkedAt, notified: notified }));
    }
    FileView {
        id: store
        path: Quickshell.statePath("updates.json")
        atomicWrites: true
        onLoaded: {
            try {
                const s = JSON.parse(text());
                root.data = s.data ?? null;
                root.checkedAt = s.checkedAt ?? 0;
                root.notified = s.notified ?? [];
            } catch (e) {
                console.warn("Updates: bad updates.json", e);
            }
            first.start();
        }
        onLoadFailed: first.start()
    }

    // ── the update run (scripts/update-start.sh) ──
    property string runDir: ""           // set while a run is shown (running, or finished and not closed)
    property bool runActive: false
    property string runError: ""         // why the update couldn't start (shown in Settings → Updates)
    property string runWhat: "update"    // what the run is: "update", or "removal" (Settings → Apps)
    function startUpdate(): void {
        runError = "";
        runWhat = "update";
        starter.command = [Quickshell.shellPath("scripts/update-start.sh"), "start"];
        starter.running = true;
    }
    // Settings → Apps: remove one program in the same terminal (scripts/apps-remove.sh; kind: pacman,
    // flatpak or appimage). The command line is read by a shell, so only plain names get through.
    function startRemoval(kind: string, id: string): void {
        if (!/^[A-Za-z0-9@._+-]+$/.test(id) || !/^[a-z]+$/.test(kind)) {
            runError = "\"" + id + "\" is not a name that can be removed from here";
            console.warn("Updates:", runError);
            return;
        }
        runError = "";
        runWhat = "removal";
        starter.command = [Quickshell.shellPath("scripts/update-start.sh"), "start",
            "'" + Quickshell.shellPath("scripts/apps-remove.sh") + "' " + kind + " '" + id + "'"];
        starter.running = true;
    }
    // Settings opened while a run goes on (e.g. after a shell restart): show it again
    function findRun(): void {
        if (runDir)
            return;
        starter.command = [Quickshell.shellPath("scripts/update-start.sh"), "status"];
        starter.running = true;
    }
    function closeRun(): void {
        if (runActive)
            return;
        runDir = "";
        check();
    }
    Process {
        id: starter
        stderr: StdioCollector { id: starterErr }
        onExited: code => {
            if (code !== 0) {
                root.runError = (starterErr.text.trim() || "update-start.sh failed") + " (exit " + code + ")";
                console.warn("Updates:", root.runError);
            }
        }
        stdout: StdioCollector {
            onStreamFinished: {
                const m = /^(running|idle) (\S+)/.exec(text.trim());
                if (m && m[1] === "running") {
                    root.runDir = m[2];
                    root.runActive = true;
                    watch.restart();
                }
            }
        }
    }
    // the unit's state, every 2 s while a run is shown
    Timer {
        id: watch
        interval: 2000
        repeat: true
        onTriggered: status.running = true
    }
    Process {
        id: status
        command: [Quickshell.shellPath("scripts/update-start.sh"), "status"]
        stdout: StdioCollector {
            onStreamFinished: {
                if (text.startsWith("idle")) {
                    root.runActive = false;
                    watch.stop();
                    // the run is over: look again at once, so the page doesn't wait for "Close" to show the result
                    root.check();
                }
            }
        }
    }

    IpcHandler {
        target: "updates"
        function check(): void { root.check(); }
        function summary(): string { return JSON.stringify({ total: root.total, repo: root.repo.length, aur: root.aur.length, flatpak: root.flatpak.length, important: root.important.map(r => r.text), checkedAt: root.checkedAt, checking: root.checking, runDir: root.runDir, runActive: root.runActive }); }
        function open(): void { root.openPage(); }
    }
}
