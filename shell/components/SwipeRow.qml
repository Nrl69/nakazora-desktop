import QtQuick
import qs
import qs.services

// A notification you can drag to the right:
//  - a short drag (past ~half of the options) and let go: it stays open on a few options
//    (Open, Mute app, Clear) shown on its left;
//  - keep dragging (past ~55 % of its width) or fling it: it slides away and is cleared.
// With canSwipeUp (the pop-up in the island): drag or fling it up and it goes to the notification centre
// (only the pop-up hides; nothing is muted or cleared).
// It has some weight: it trails the pointer a little and a bit less far, flings carry on with the
// pointer's speed, and letting go settles it with a soft spring (at once while animations are off).
// A click on it while open closes it again. `content` is the notification itself.
Item {
    id: root
    default property alias content: front.data
    property var entry: null              // Notifs entry
    property real radius: 18
    property color color: Theme.container
    property bool canSwipeUp: false
    signal cleared()
    signal swipedUp()
    readonly property bool open: front.x > 1
    readonly property real optionsW: options.implicitWidth + 16

    clip: true

    function snap(to: real): void {
        outAnim.stop();
        if (Config.animations) {
            settleX.to = to;
            settleX.restart();
        } else {
            // animations off (game mode): it is there at once, like everything else then
            settleX.stop();
            front.x = to;
        }
        if (to === 0)
            Notifs.holdPopup(false);   // closed again: a pop-up times out as usual
    }
    // back down after an upward drag that did not go far enough
    function settleBack(): void {
        if (Config.animations) {
            settleY.restart();
        } else {
            settleY.stop();
            front.y = 0;
        }
    }
    function clearIt(): void {
        settleX.stop();
        outAnim.restart();
    }

    // the options under the notification (revealed on its left as it moves right)
    Row {
        id: options
        anchors.left: parent.left
        anchors.leftMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        spacing: 6
        opacity: Math.min(1, front.x / Math.max(1, root.optionsW))
        visible: front.x > 0
        Opt {
            visible: !!root.entry?.n
            icon: "open_in_new"
            label: "Open"
            onTapped: { Notifs.invoke(root.entry, "default"); root.snap(0); }
        }
        Opt {
            readonly property bool muted: Notifs.isMuted(root.entry?.appName ?? "")
            icon: muted ? "notifications_active" : "notifications_off"
            label: muted ? "Unmute" : "Mute app"
            onTapped: { Notifs.toggleMute(root.entry?.appName ?? ""); root.snap(0); }
        }
        Opt {
            icon: "delete"
            label: "Clear"
            onTapped: root.clearIt()
        }
    }

    Rectangle {
        id: front
        width: root.width
        height: root.height
        radius: root.radius
        color: root.color
        // going up it fades out with the distance
        opacity: root.canSwipeUp ? Math.max(0, 1 + y / Math.max(1, root.height * 1.2)) : 1

        // while dragging it chases the pointer with a little lag (its weight); otherwise it doesn't move
        Behavior on x {
            enabled: drag.active && Config.animations
            SpringAnimation { spring: 5; damping: 0.42; mass: 1.25; epsilon: 0.25 }
        }
        Behavior on y {
            enabled: drag.active && Config.animations
            SpringAnimation { spring: 5; damping: 0.42; mass: 1.25; epsilon: 0.25 }
        }

        DragHandler {
            id: drag
            target: null
            // in a list a vertical drag scrolls the list, so only the pop-up listens for it
            yAxis.enabled: root.canSwipeUp
            // which way this drag goes is decided once it has moved a few pixels
            property string axis: ""
            property real startX: 0
            // where the pointer has taken it (the card itself trails behind)
            property real goalX: 0
            property real goalY: 0
            onActiveChanged: {
                if (active) {
                    settleX.stop();
                    settleY.stop();
                    outAnim.stop();
                    upAnim.stop();
                    axis = "";
                    startX = front.x;
                    goalX = front.x;
                    goalY = 0;
                    Notifs.holdPopup(true);
                    return;
                }
                const vx = centroid.velocity.x, vy = centroid.velocity.y;
                if (axis === "y") {
                    // up far enough, or flung up: into the notification centre
                    if (goalY < -root.height * 0.32 || vy < -650) {
                        upAnim.restart();
                    } else {
                        Notifs.holdPopup(root.open);
                        root.settleBack();
                    }
                    return;
                }
                Notifs.holdPopup(root.open);
                // a fling to the right clears it too
                if (goalX > root.width * 0.55 || (vx > 900 && goalX > root.optionsW * 0.5))
                    root.clearIt();
                else if (goalX > root.optionsW * 0.5 && vx > -500)
                    root.snap(root.optionsW);
                else
                    root.snap(0);
            }
            onActiveTranslationChanged: {
                const t = activeTranslation;
                if (axis === "") {
                    if (Math.abs(t.x) < 6 && Math.abs(t.y) < 6)
                        return;
                    axis = root.canSwipeUp && t.y < 0 && Math.abs(t.y) > Math.abs(t.x) ? "y" : "x";
                }
                if (axis === "y") {
                    // up follows a bit less than the pointer, down barely moves
                    goalY = t.y < 0 ? t.y * 0.9 : t.y * 0.15;
                    front.y = goalY;
                } else {
                    // heavier than the pointer: it moves a bit less far, and past the width it resists
                    const raw = Math.max(0, startX + t.x * 0.86);
                    goalX = raw < root.width ? raw : root.width + (raw - root.width) * 0.25;
                    front.x = goalX;
                }
            }
        }
        // while open, a click on the notification closes the options again
        TapHandler {
            enabled: root.open && !drag.active
            onTapped: { root.snap(0); Notifs.holdPopup(false); }
        }
    }

    // letting go: it settles with a soft spring (slightly past, then back)
    SpringAnimation { id: settleX; target: front; property: "x"; spring: 3.2; damping: 0.3; mass: 1.15; epsilon: 0.25 }
    SpringAnimation { id: settleY; target: front; property: "y"; to: 0; spring: 3.2; damping: 0.3; mass: 1.15; epsilon: 0.25 }
    SequentialAnimation {
        id: outAnim
        // slides on out with its momentum, slowing as it leaves
        NumberAnimation { target: front; property: "x"; to: root.width + 24; duration: Config.animations ? 260 : 0; easing.type: Easing.OutCubic }
        ScriptAction { script: { Notifs.holdPopup(false); root.cleared(); } }
    }
    SequentialAnimation {
        id: upAnim
        NumberAnimation { target: front; property: "y"; to: -root.height - 8; duration: Config.animations ? 220 : 0; easing.type: Easing.OutCubic }
        ScriptAction { script: { Notifs.holdPopup(false); root.swipedUp(); } }
    }

    component Opt: Rectangle {
        id: o
        property string icon
        property string label
        signal tapped()
        implicitWidth: Math.max(48, ol.implicitWidth + 12)
        implicitHeight: Math.min(root.height - 12, 46)
        radius: 14
        color: om.containsMouse ? Theme.containerHigh : Qt.alpha(Theme.text, 0.06)
        Column {
            anchors.centerIn: parent
            spacing: 1
            Icon { anchors.horizontalCenter: parent.horizontalCenter; text: o.icon; size: 16 }
            Txt { id: ol; anchors.horizontalCenter: parent.horizontalCenter; text: o.label; font.pixelSize: 10 }
        }
        MouseArea { id: om; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: o.tapped() }
    }
}
