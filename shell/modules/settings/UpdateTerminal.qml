pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs
import qs.components
import qs.components.settings
import qs.services
import "terminal.js" as Term

// The update's terminal (scripts/update-start.sh writes everything it shows to <dir>/log; what is typed
// goes into the FIFO <dir>/in). Shown clean: colour codes dropped and lines styled by what they are
// (":: steps", errors, warnings, progress bars as bars). Its questions get buttons: Yes/No for [Y/n],
// "All" for pacman's selections, the numbered choices for providers, a password field for sudo; a text
// field and Enter answer anything else. Stop sends Ctrl+C (hidden while pacman changes packages).
Rectangle {
    id: term
    property string dir
    readonly property bool active: Updates.runActive
    radius: SLook.cardRadius
    color: Qt.alpha("#000000", Theme.light ? 0.06 : 0.35)
    implicitHeight: 460

    // ── reading the terminal ──
    // The screen (terminal.js: lines and a cursor, so pacman's download lines are updated in place) and a
    // ListModel with the same lines for the view. The model is only changed where the screen changed and
    // grows at the end: a view over a plain count is reset by every new line (back to the top).
    ListModel {
        id: rows
        ListElement { text: "" }
    }
    property var screen: Term.create()
    property string cur: ""         // the last line (a question waits there, without a newline)
    property var lastLines: []      // the last finished lines, for the choices of a question
    property int exitCode: -1       // from the run's last line (__ISLAND_UPDATE_DONE__ n)
    property bool changing: false   // pacman is changing packages: no Ctrl+C now

    function feed(chunk: string): void {
        const before = rows.count;
        const finished = [];
        const touched = Term.write(screen, chunk, line => keep(line, finished));
        const lines = screen.lines;
        for (const r of touched)
            if (r < before)
                rows.setProperty(r, "text", lines[r]);
        for (let r = before; r < lines.length; r++)
            rows.append({ text: lines[r] });
        if (lines.length > 3001) {
            const n = lines.length - 3001;
            lines.splice(0, n);
            rows.remove(0, n);
            screen.row = Math.max(0, screen.row - n);
        }
        if (finished.length)
            lastLines = lastLines.concat(finished).slice(-12);
        cur = lines[lines.length - 1];
        if (view.follow)
            Qt.callLater(stick);
    }
    // (asked again when it runs: a scroll may have started in between)
    function stick(): void {
        if (view.follow)
            view.positionViewAtEnd();
    }
    // a line finished: false drops it (script's own first and last lines, the run's end marker)
    function keep(line: string, finished: var): bool {
        if (line.startsWith("Script started on ") || line.startsWith("Script done on "))
            return false;
        const done = /^__ISLAND_UPDATE_DONE__ (\d+)/.exec(line);
        if (done) {
            exitCode = parseInt(done[1]);
            return false;
        }
        // from pacman's "Processing package changes" to its hooks, packages are being swapped
        if (/Processing package changes/.test(line))
            changing = true;
        else if (/Running post-transaction hooks/.test(line))
            changing = false;
        finished.push(line);
        return true;
    }
    // (started here, not with a `running` binding: that starts the reader before the folder's path is in its
    // command, so it would watch "/log")
    onDirChanged: {
        rows.clear();
        rows.append({ text: "" });
        screen = Term.create();
        lastLines = [];
        cur = "";
        view.follow = true;
        exitCode = -1;
        changing = false;
        reader.running = false;
        writer.running = false;
        if (dir === "")
            return;
        reader.command = ["python3", "-I", Quickshell.shellPath("scripts/term-follow.py"), dir + "/log"];
        reader.running = true;
        activeChanged();
    }
    // `running = true` also while a stopped writer is still on its way out: Process starts it again once that
    // one is gone. Skipping it then ("only if not running") would lose the writer when Settings is reopened during
    // a run (the handlers above run while the page is built, then once more from onCompleted), and no answer
    // would reach the update.
    onActiveChanged: {
        if (active && dir !== "") {
            writer.command = ["sh", "-c", "exec cat > \"$1\"", "_", dir + "/in"];
            writer.running = true;
        } else {
            writer.running = false;
        }
    }
    // in case the handlers didn't run while the page was built
    Component.onCompleted: if (dir !== "" && !reader.running) dirChanged()

    Process {
        id: reader
        // from the start of the log, then whatever comes (a run that was going on before Settings opened
        // is shown whole); scripts/term-follow.py hands over whole characters, escape sequences removed
        stdout: SplitParser {
            splitMarker: ""
            onRead: data => term.feed(data)
        }
    }
    // what is typed goes to the run's FIFO
    Process {
        id: writer
        stdinEnabled: true
    }
    function send(text: string): void {
        // not dropped quietly: a missing writer is started first (what is written waits until it runs)
        if (!writer.running) {
            console.warn("UpdateTerminal: the writer wasn't running, starting it again");
            activeChanged();
        }
        writer.write(text + "\n");
    }

    // ── what the terminal is asking ──
    readonly property string ask: {
        const q = cur;
        if (!active || !q.trim())
            return "";
        // (flatpak puts a colon after it: "[Y/n]: ")
        if (/\[(Y\/n|y\/N)\]:?\s*$/.test(q))
            return "yn";
        if (/password for .*:\s*$|^\s*\[sudo\].*:\s*$|^Password:\s*$/i.test(q))
            return "password";
        if (/Enter a number \(default=\d+\):\s*$/.test(q))
            return "number";
        if (/Enter a selection \(default=all\):\s*$/.test(q))
            return "selection";
        if (/[:?]\s*$/.test(q))
            return "text";
        return "";
    }
    readonly property bool yesDefault: /\[Y\/n\]:?\s*$/.test(cur)
    // "   1) foo  2) bar" choices printed above a number question
    readonly property var choices: {
        if (ask !== "number")
            return [];
        const out = [];
        // "   1) jre-openjdk  2) jre17-openjdk", not "Packages (3) bpf-7.3.1-1"
        const re = /(?:^|\s)(\d+)\)\s+(\S+)/g;
        for (const l of lastLines) {
            let m;
            re.lastIndex = 0;
            while ((m = re.exec(l)) !== null)
                out.push({ n: m[1], name: m[2] });
        }
        return out;
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 14
        spacing: 10

        // the output
        ListView {
            id: view
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            model: rows
            spacing: 1
            boundsBehavior: Flickable.StopAtBounds
            // Follows the end unless the reader scrolled up. A scroll stops the following at once: otherwise output
            // arriving during the scroll snaps it back to the end, and a redrawing progress bar makes scrolling up
            // impossible. A scroll down that ends at the end, give or take a line and the lines that arrived
            // meanwhile, follows again; a scroll up never does. (atYEnd alone fails because the end moves on, and
            // following after any scroll near the end snaps a single wheel notch up (24 px) straight back down.)
            property bool follow: true
            property real yAtStart: 0
            property real bottomAtStart: 0
            onMovementStarted: {
                follow = false;
                yAtStart = contentY;
                bottomAtStart = originY + contentHeight;
            }
            onMovementEnded: {
                const bottom = originY + contentHeight;
                follow = contentY > yAtStart && bottom - height - contentY <= Math.max(0, bottom - bottomAtStart) + 32;
            }
            delegate: Item {
                id: row
                required property int index
                required property string text
                readonly property var bar: /^(.*?)\s*\[([^\]]{4,})\]\s+(\d{1,3})%\s*$/.exec(text)
                readonly property bool step: /^:: /.test(text)
                readonly property bool err: /^(error|fatal)\b|^==> ERROR/i.test(text)
                readonly property bool warn: /^warning\b|^==> WARNING/i.test(text)
                // the live row takes no room while nothing is being written on it
                readonly property bool blank: text === "" && index === ListView.view.count - 1
                width: ListView.view.width
                implicitHeight: blank ? 0 : (step ? 30 : (bar ? 22 : t.implicitHeight + 2))
                Txt {
                    id: t
                    visible: !row.bar
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    text: row.step ? row.text.slice(3) : row.text
                    textFormat: Text.PlainText
                    wrapMode: Text.WrapAnywhere
                    elide: Text.ElideNone
                    font.family: row.step ? Config.s.font : Config.s.monoFont
                    font.pixelSize: row.step ? 14 : 12
                    font.weight: row.step ? Font.DemiBold : Font.Normal
                    color: row.err ? Theme.error : (row.warn ? "#e6b450" : (row.step ? Theme.primary : Theme.text))
                }
                // pacman's progress lines as real bars
                RowLayout {
                    visible: !!row.bar
                    anchors.fill: parent
                    spacing: 10
                    Txt { Layout.fillWidth: true; text: row.bar ? row.bar[1].trim() : ""; font.family: Config.s.monoFont; font.pixelSize: 12 }
                    Rectangle {
                        Layout.preferredWidth: 160
                        height: 5
                        radius: 3
                        color: Theme.containerHigh
                        Rectangle { width: parent.width * Math.min(1, (row.bar ? parseInt(row.bar[3]) : 0) / 100); height: parent.height; radius: 3; color: Theme.primary }
                    }
                    Txt { Layout.preferredWidth: 38; horizontalAlignment: Text.AlignRight; text: row.bar ? row.bar[3] + "%" : ""; font.pixelSize: 12; color: Theme.subtext; font.features: { "tnum": 1 } }
                }
            }
        }

        // the answers
        RowLayout {
            Layout.fillWidth: true
            spacing: 8
            visible: term.active
            SButton { visible: term.ask === "yn"; text: "Yes"; primary: term.yesDefault; onClicked: term.send("y") }
            SButton { visible: term.ask === "yn"; text: "No"; primary: !term.yesDefault; onClicked: term.send("n") }
            SButton { visible: term.ask === "selection"; text: "All"; primary: true; onClicked: term.send("") }
            Repeater {
                model: term.choices
                SButton {
                    required property var modelData
                    text: modelData.n + "  " + modelData.name
                    primary: modelData.n === "1"
                    onClicked: term.send(modelData.n)
                }
            }
            // password (sudo) or any other answer
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: SLook.control
                radius: SLook.radius
                color: SLook.field
                border.width: term.ask === "password" ? 1 : 0
                border.color: Theme.primary
                TextInput {
                    SoftType {}
                    id: answer
                    anchors.fill: parent
                    anchors.leftMargin: 12
                    anchors.rightMargin: 12
                    verticalAlignment: TextInput.AlignVCenter
                    color: Theme.text
                    font.family: Config.s.monoFont
                    font.pixelSize: 13
                    clip: true
                    echoMode: term.ask === "password" ? TextInput.Password : TextInput.Normal
                    onAccepted: { term.send(text); text = ""; }
                    Txt {
                        visible: answer.text === ""
                        anchors.verticalCenter: parent.verticalCenter
                        text: term.ask === "password" ? "Your password, then Enter" : "Type an answer, then Enter"
                        color: Theme.subtext
                        font.pixelSize: 12
                    }
                }
                // the field is ready as soon as a password is asked
                Connections {
                    target: term
                    function onAskChanged() { if (term.ask === "password") answer.forceActiveFocus(); }
                }
            }
            SButton { text: "Enter"; onClicked: { term.send(answer.text); answer.text = ""; } }
            SButton { visible: !term.changing; text: "Stop"; danger: true; onClicked: writer.write("\x03") }
        }

        // the end
        RowLayout {
            Layout.fillWidth: true
            visible: !term.active
            spacing: 10
            Icon { text: term.exitCode === 0 ? "check_circle" : "error"; size: 18; color: term.exitCode === 0 ? Theme.primary : Theme.error }
            Txt {
                Layout.fillWidth: true
                text: term.exitCode === 0 ? (Updates.runWhat === "removal" ? "Removal finished." : "Update finished.")
                    : (term.exitCode > 0 ? "The " + Updates.runWhat + " stopped (code " + term.exitCode + "). Nothing after the failed step ran." : "The " + Updates.runWhat + " ended.")
            }
            SButton { text: "Close"; primary: true; onClicked: Updates.closeRun() }
        }
    }
}
