import QtQuick
import Quickshell
import Quickshell.Services.Pipewire
import qs

// A few thin bars that follow the music. They read the player's own audio stream through PipeWire with a
// monitor stream (what volume meters use: nothing is played or changed, the output's sample rate isn't touched).
// The stream is found by the player's app name (and, for a browser, the tab playing the song); when no
// stream matches (e.g. a player that plays through mpv) they follow the default output instead.
// About 30 updates a second, and none while hidden or paused.
Item {
    id: root
    property var player: null
    property int count: 4
    property real barWidth: 3
    property real gap: 2
    property color color: Theme.primary
    property bool running: true
    implicitWidth: count * barWidth + (count - 1) * gap
    implicitHeight: 14

    function key(s: var): string {
        return String(s ?? "").toLowerCase().replace(/[^a-z0-9]/g, "");
    }
    // (not `enabled` ones: the island's invisible measuring copy of the bar is disabled)
    readonly property bool active: running && enabled && visible && (player?.isPlaying ?? false)
    // apps' audio output streams (Quickshell counts an output stream as a sink too, so not `isSink`)
    readonly property var streams: active ? Pipewire.nodes.values.filter(n => n.type === PwNodeType.AudioOutStream) : []
    // node properties (app name, tab title) are only filled in for bound nodes
    PwObjectTracker { objects: root.streams }
    readonly property var node: {
        const p = player;
        if (!p || !active)
            return null;
        const names = [p.identity, p.desktopEntry].map(root.key).filter(x => x.length >= 3);
        const title = String(p.trackTitle ?? "").toLowerCase();
        let best = null, bestScore = 0;
        for (const n of streams) {
            const pr = n.properties ?? {};
            const own = [n.name, pr["application.name"], pr["application.id"], pr["application.process.binary"]].map(root.key).filter(x => x.length >= 3);
            let s = names.some(a => own.some(b => b === a || b.includes(a) || a.includes(b))) ? 2 : 0;
            if (s && title && String(pr["media.name"] ?? "").toLowerCase().includes(title))
                s += 1;
            if (s > bestScore) {
                bestScore = s;
                best = n;
            }
        }
        return best ?? Pipewire.defaultAudioSink;
    }
    PwNodePeakMonitor {
        id: mon
        node: root.node
        enabled: root.active && root.node !== null
    }

    // each bar follows the level with its own slow wobble, so four bars read as a waveform, not one meter
    property var levels: [0, 0, 0, 0, 0, 0, 0, 0].slice(0, count)
    property real t: 0
    Timer {
        interval: 33
        repeat: true
        running: mon.enabled
        onTriggered: {
            root.t += 0.033;
            // -40 dB .. 0 dB -> 0 .. 1
            const db = mon.peak > 0 ? 20 * Math.log10(mon.peak) : -60;
            const lvl = Math.max(0, Math.min(1, (db + 40) / 40));
            const out = [];
            for (let i = 0; i < root.count; i++) {
                const wobble = 0.6 + 0.4 * Math.sin(root.t * (5.3 + i * 2.7) + i * 1.9);
                const want = lvl * wobble;
                const was = root.levels[i] ?? 0;
                // quick to rise, slower to fall
                out.push(want > was ? want : was * 0.82 + want * 0.18);
            }
            root.levels = out;
        }
        onRunningChanged: if (!running) root.levels = root.levels.map(() => 0)
    }

    Row {
        anchors.centerIn: parent
        spacing: root.gap
        Repeater {
            model: root.count
            Rectangle {
                required property int index
                anchors.verticalCenter: parent.verticalCenter
                width: root.barWidth
                height: Math.max(root.barWidth, root.height * (root.levels[index] ?? 0))
                radius: root.barWidth / 2
                color: root.color
            }
        }
    }
}
