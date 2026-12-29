pragma Singleton
import QtQuick
import Quickshell

// The Settings window's search text, shared with the rows of its pages: their inline components (Toggle,
// Range…) can't see the window's ids, so every row asks here whether it matches. The window sets `query`
// and clears it when it closes.
Singleton {
    id: root

    property string query: ""
    readonly property var words: split(query)
    readonly property bool active: words.length > 0

    // lower case, and "SUPER + T" / "super+t" both become "super+t", so key combos match however they're typed
    function norm(s: string): string {
        return s.toLowerCase().replace(/\s*\+\s*/g, "+");
    }
    function split(q: string): var {
        return norm(q).split(/\s+/).filter(w => w !== "");
    }
    // every word appears somewhere in the texts (so "wall folder" finds "Wallpaper folder"); no words = true
    function test(ws: var, texts: var): bool {
        if (!ws.length)
            return true;
        const hay = norm(texts.join(" "));
        return ws.every(w => hay.includes(w));
    }
    function matches(texts: var): bool {
        return test(words, texts);
    }
}
