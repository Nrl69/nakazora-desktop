pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import qs
import qs.components
import qs.components.settings
import "model.js" as Model
import "labels.js" as Labels

// The drawing of the monitor arrangement, draggable. Used by MonitorsPage, which holds the drafts, the
// canvas fit and the drag state, so it takes the whole page. Adapted from HyprMod (GPL-3.0).
Item {
    id: canvas
    required property var page
    Layout.fillWidth: true
    Layout.preferredHeight: 220
    Layout.leftMargin: 10
    Layout.rightMargin: 10
    Layout.topMargin: 2
    clip: true
    Rectangle {
        anchors.fill: parent
        radius: SLook.radius
        color: SLook.card
    }
    Repeater {
        model: canvas.page.nCards
        Rectangle {
            id: box
            required property int index
            readonly property var dr: canvas.page.drafts[index] ?? null
            readonly property var bx: canvas.page.boxes[index] ?? null
            readonly property var lv: dr ? Model.liveOf(canvas.page.live, dr.name) : null
            readonly property bool focusedMon: !!lv && lv.focused === true
            readonly property bool grabbed: canvas.page.dragIdx === index
            readonly property var mirrors: dr ? canvas.page.drafts.filter(o => o.enabled && o.mirror === box.dr.name).map(o => o.name) : []
            visible: !!bx && bx.show
            x: bx ? canvas.page.view.ox + (bx.x - canvas.page.view.minX) * canvas.page.view.s : 0
            y: bx ? canvas.page.view.oy + (bx.y - canvas.page.view.minY) * canvas.page.view.s : 0
            width: bx ? Math.max(8, bx.w * canvas.page.view.s) : 0
            height: bx ? Math.max(8, bx.h * canvas.page.view.s) : 0
            z: grabbed ? 3 : (dr && dr.enabled ? 2 : 1)
            radius: 10
            clip: true
            color: focusedMon ? Qt.alpha(Theme.primary, 0.18) : Theme.containerHigh
            border.width: grabbed || focusedMon ? 2 : 1
            border.color: grabbed || focusedMon ? Theme.primary : Theme.outline
            opacity: dr && dr.enabled && !dr.removed ? 1 : 0.35
            Behavior on x { enabled: canvas.page.dragIdx < 0; Anim { spring: false } }
            Behavior on y { enabled: canvas.page.dragIdx < 0; Anim { spring: false } }
            Behavior on width { enabled: canvas.page.dragIdx < 0; Anim { spring: false } }
            Behavior on height { enabled: canvas.page.dragIdx < 0; Anim { spring: false } }

            Column {
                anchors.centerIn: parent
                width: parent.width - 12
                spacing: 1
                Txt {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: box.dr?.name ?? ""
                    font.weight: Font.DemiBold
                }
                Txt {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: box.dr ? (box.dr.enabled ? Labels.modeShort(box.dr, canvas.page.live) : "Off") : ""
                    font.pixelSize: 11
                    color: Theme.subtext
                }
                Txt {
                    visible: !!box.dr && box.dr.enabled && box.dr.scale !== 1
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: "×" + Labels.fmtScale(box.dr?.scale ?? 1)
                    font.pixelSize: 11
                    color: Theme.subtext
                }
                Txt {
                    visible: box.mirrors.length > 0
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: "Mirrored on " + box.mirrors.join(", ")
                    font.pixelSize: 10
                    color: Theme.primary
                }
            }
            Rectangle {
                x: 6; y: 6
                width: 18; height: 18; radius: 9
                color: box.focusedMon ? Theme.primary : Theme.container
                Txt {
                    anchors.centerIn: parent
                    text: String(box.index + 1)
                    font.pixelSize: 10
                    font.weight: Font.DemiBold
                    color: box.focusedMon ? Theme.primaryText : Theme.subtext
                }
            }
            Icon {
                visible: !!box.dr && box.dr.name === canvas.page.mainName
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 6
                text: "star"
                fill: 1
                size: 16
                color: Theme.primary
            }
            MouseArea {
                id: boxArea
                property real px: 0
                property real py: 0
                property int sx: 0
                property int sy: 0
                anchors.fill: parent
                enabled: canvas.page.canDrag && !!box.dr && box.dr.enabled && !box.dr.mirror && !box.dr.removed
                hoverEnabled: true
                preventStealing: true
                cursorShape: boxArea.pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                onPressed: m => {
                    const p = boxArea.mapToItem(canvas, m.x, m.y);
                    boxArea.px = p.x;
                    boxArea.py = p.y;
                    boxArea.sx = box.dr.x;
                    boxArea.sy = box.dr.y;
                    canvas.page.startDrag(box.index);
                }
                onPositionChanged: m => {
                    if (!boxArea.pressed) return;
                    const p = boxArea.mapToItem(canvas, m.x, m.y);
                    const s = canvas.page.view.s || 1;
                    canvas.page.dragTo(box.index, boxArea.sx, boxArea.sy, boxArea.sx + (p.x - boxArea.px) / s, boxArea.sy + (p.y - boxArea.py) / s);
                }
                onReleased: canvas.page.endDrag()
                onCanceled: canvas.page.endDrag()
            }
        }
    }
}
