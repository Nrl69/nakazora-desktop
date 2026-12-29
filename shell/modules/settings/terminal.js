.pragma library

// The update terminal's screen (UpdateTerminal.qml): lines of text and a cursor, written to like a real
// terminal so the progress lines pacman and paru redraw in place stay in place. scripts/term-follow.py has
// already dropped every escape sequence except these: cursor up / down / next line / previous line / column
// (CSI A-G) and erasing in the line (CSI K). pacman draws one line per download plus a "Total" line, then
// moves the cursor up and down between them to update each one; without those moves every update would
// become a new line.
// The cursor goes up only into lines on the screen (never past the first one) and down only to the last
// line: a newline on the last line starts a new one.
// One difference from a terminal: a line written again from its start (after \r, a newline or a move to a
// line start) loses what is left of the old text past the new one once the cursor leaves it or goes back to
// its start. flatpak redraws its progress with \r and a shorter text and no erase (it asks the terminal
// where the cursor is, and nobody answers here), so the old end would leave "3.0 MB/s/s00:00". Not at once: a line cut in
// two between reads keeps the old end until the rest comes, so a progress bar doesn't blink to plain text.

// a cursor move or erase · \r \n \b · a run of text · anything else (dropped)
const TOKEN = /\x1b\[([0-9;]*)([A-Za-z])|([\r\n\b])|([^\x00-\x08\x0a-\x1f\x7f\x1b]+)|[\s\S]/g;

function create() {
    // fresh: the cursor is at a line start and nothing was written yet; reach: how far the text written
    // since then goes (-1: no such text on this line)
    return { lines: [""], row: 0, col: 0, fresh: true, reach: -1, pending: "" };
}

// Writes `text` to the screen `st`. `onLine(line)` is called for each line finished on the last line (by a
// newline) and returns false to drop it (its line is then written over again). Returns the indexes of the
// lines that changed.
function write(st, text, onLine) {
    const lines = st.lines;
    let row = st.row, col = st.col, fresh = st.fresh, reach = st.reach;
    const touched = {};
    // the old end of a line written again from its start goes
    const settle = () => {
        if (reach >= 0 && lines[row].length > reach) {
            lines[row] = lines[row].slice(0, reach);
            touched[row] = true;
        }
        reach = -1;
    };
    // a cursor move cut in two between reads waits for the rest (else "[1F" would show as text)
    text = st.pending + text;
    const cut = /\x1b(\[[0-9;]*)?$/.exec(text);
    st.pending = cut ? cut[0] : "";
    if (cut)
        text = text.slice(0, cut.index);
    TOKEN.lastIndex = 0;
    let m;
    while ((m = TOKEN.exec(text)) !== null) {
        if (m[2] !== undefined) {
            const p = parseInt(m[1]) || 0;
            const n = Math.max(1, p);
            const last = lines.length - 1;
            if ("ABEF".includes(m[2])) {
                settle();
                fresh = m[2] === "E" || m[2] === "F";
            }
            switch (m[2]) {
            case "A": row = Math.max(0, row - n); break;
            case "B": row = Math.min(last, row + n); break;
            case "C": col += n; break;
            case "D": col = Math.max(0, col - n); break;
            case "E": row = Math.min(last, row + n); col = 0; break;
            case "F": row = Math.max(0, row - n); col = 0; break;
            case "G": col = n - 1; break;
            case "K": {
                const t = lines[row];
                // 0: from the cursor to the end, 1: from the start to the cursor, 2: the whole line
                lines[row] = p === 0 ? t.slice(0, col) : p === 1 ? " ".repeat(Math.min(col + 1, t.length)) + t.slice(col + 1) : "";
                touched[row] = true;
                break;
            }
            }
        } else if (m[3] === "\n") {
            settle();
            if (row === lines.length - 1) {
                if (onLine(lines[row])) {
                    lines.push("");
                    row++;
                } else {
                    lines[row] = "";
                    touched[row] = true;
                }
            } else {
                row++;
            }
            col = 0;
            fresh = true;
        } else if (m[3] === "\r") {
            settle();
            col = 0;
            fresh = true;
        } else if (m[3] === "\b") {
            col = Math.max(0, col - 1);
            fresh = false;
        } else if (m[4] !== undefined) {
            // written over what is there (spaces fill a gap after the line's end)
            const s = m[4], t = lines[row];
            lines[row] = (col > t.length ? t + " ".repeat(col - t.length) : t.slice(0, col)) + s + t.slice(col + s.length);
            col += s.length;
            if (fresh)
                reach = 0;
            if (reach >= 0)
                reach = Math.max(reach, col);
            fresh = false;
            touched[row] = true;
        }
    }
    st.row = row;
    st.col = col;
    st.fresh = fresh;
    st.reach = reach;
    return Object.keys(touched).map(Number);
}
