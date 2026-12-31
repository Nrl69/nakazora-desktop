import QtQuick
import qs
import qs.components

// The top of the screen with the bar in its real size. On the Clock page it is larger, and there even when the bar is
// off: the lock screen and the calendar show the clock too.
Preview {
    id: pre
    MiniIsland {
        always: pre.page === "Clock"
        scale: pre.page === "Clock" ? 1.7 : 1
        Behavior on scale { Anim { spring: false } }
    }
}
