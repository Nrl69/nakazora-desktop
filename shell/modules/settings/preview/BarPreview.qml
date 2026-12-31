import QtQuick
import qs
import qs.components

// The top of the screen with the bar in its real size; larger on the Clock page.
Preview {
    id: pre
    MiniIsland {
        scale: pre.page === "Clock" ? 1.7 : 1
        Behavior on scale { Anim { spring: false } }
    }
}
