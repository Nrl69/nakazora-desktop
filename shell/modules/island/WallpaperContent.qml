pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell.Widgets
import qs
import qs.components
import qs.services

// Wallpaper carousel: the picked one sits big in the middle, its neighbours shrink and fade towards the edges.
// ←/→ (or the wheel, or a click on a side card) moves; Enter or a click on the middle card applies.
// Thumbnails are cached JPEGs, not the full images.
Item {
    id: root
    focus: true
    Keys.onEscapePressed: Panels.close()
    Keys.onLeftPressed: list.decrementCurrentIndex()
    Keys.onRightPressed: list.incrementCurrentIndex()
    Keys.onReturnPressed: root.apply()
    Keys.onEnterPressed: root.apply()

    readonly property var current: Wallpapers.list[list.currentIndex] ?? null
    function apply(): void {
        if (current)
            Wallpapers.set(current.path);
    }
    // start on the wallpaper in use
    function syncIndex(): void {
        const i = Wallpapers.list.findIndex(w => w.path === Config.s.wallpaper);
        list.currentIndex = Math.max(0, i);
        list.positionViewAtIndex(Math.max(0, i), PathView.Center);
    }
    Component.onCompleted: {
        Wallpapers.refresh();
        syncIndex();
    }
    // the list is a new array after every rescan, which resets the view
    Connections {
        target: Wallpapers
        function onListChanged(): void { root.syncIndex(); }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 16
        spacing: 6
        RowLayout {
            Layout.fillWidth: true
            spacing: 24
            Txt { text: "Wallpaper"; font.pixelSize: 17; font.weight: Font.DemiBold }
            Txt {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignRight
                elide: Text.ElideMiddle
                text: Wallpapers.shorten(Wallpapers.folder) + "  ·  " + Wallpapers.note
                color: Theme.subtext
                font.pixelSize: 12
            }
        }

        // A carousel that loops: after the last wallpaper comes the first (and the other way round)
        PathView {
            id: list
            Layout.fillWidth: true
            Layout.fillHeight: true
            model: Wallpapers.list
            // five slots visible, the current one always in the middle one; one more slot of cards waits off screen on each side
            readonly property real slot: width / 5
            pathItemCount: Math.max(1, Math.min(7, count))
            preferredHighlightBegin: 0.5
            preferredHighlightEnd: 0.5
            highlightRangeMode: PathView.StrictlyEnforceRange
            highlightMoveDuration: Config.animations ? 260 : 0
            snapMode: PathView.SnapToItem
            // the cards grow a little past their slot; clipping keeps the off-screen ones from showing past the panel
            clip: true
            // the items sit on a straight line whose length is exactly one slot per item, centred on the view
            path: Path {
                startX: list.width / 2 - list.pathItemCount * list.slot / 2
                startY: list.height / 2
                PathLine {
                    x: list.width / 2 + list.pathItemCount * list.slot / 2
                    y: list.height / 2
                }
            }
            // the wheel steps one card per notch
            WheelHandler {
                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                property real acc: 0
                onWheel: e => {
                    acc += (Math.abs(e.angleDelta.y) > Math.abs(e.angleDelta.x) ? -e.angleDelta.y : e.angleDelta.x);
                    while (acc >= 120) { list.incrementCurrentIndex(); acc -= 120; }
                    while (acc <= -120) { list.decrementCurrentIndex(); acc += 120; }
                }
            }

            delegate: Item {
                id: cell
                required property var modelData
                required property int index
                readonly property bool isCurrent: PathView.isCurrentItem
                readonly property bool inUse: Config.s.wallpaper === modelData.path
                width: list.slot
                height: list.height
                // how many slots away from the middle (follows the slide, so sizes change smoothly while moving)
                readonly property real dist: Math.min(2, Math.abs(x + width / 2 - list.width / 2) / list.slot)
                z: 10 - dist
                // async thumbs fade in instead of popping in (kept apart from the distance fade, which must not lag)
                property real shown: thumb.status === Image.Ready || thumb.status === Image.Error ? 1 : 0
                Behavior on shown { Anim { spring: false; ms: 150 } }

                ClippingRectangle {
                    anchors.centerIn: parent
                    width: cell.width - 14
                    height: width * 0.6
                    scale: 1.1 - 0.12 * cell.dist
                    opacity: (1 - 0.22 * cell.dist) * cell.shown
                    radius: 14
                    color: Theme.container
                    contentUnderBorder: true   // the ring is drawn over the photo instead of shrinking it
                    border.width: cell.isCurrent ? 3 : 0
                    border.color: Theme.primary
                    Image {
                        id: thumb
                        anchors.fill: parent
                        source: "file://" + cell.modelData.thumb
                        sourceSize: Qt.size(400, 225)
                        mipmap: true
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                    }
                    // the side cards sink into the dark a little
                    Rectangle {
                        anchors.fill: parent
                        color: "black"
                        opacity: 0.3 * cell.dist
                    }
                    // a small dot on the wallpaper that is in use, when it isn't the middle card
                    Rectangle {
                        visible: cell.inUse && !cell.isCurrent
                        anchors { top: parent.top; right: parent.right; margins: 8 }
                        width: 8; height: 8; radius: 4
                        color: Theme.primary
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (cell.isCurrent)
                                root.apply();
                            else
                                list.currentIndex = cell.index;
                        }
                    }
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 12
            Txt {
                Layout.fillWidth: true
                text: root.current ? root.current.path.split("/").pop() : ""
                color: Theme.subtext
                font.pixelSize: 12
            }
            Txt {
                text: Wallpapers.list.length ? (list.currentIndex + 1) + "/" + Wallpapers.list.length + "  ·  "
                    + (root.current && root.current.path === Config.s.wallpaper ? "In use" : "Click it or press Enter to use it") : ""
                color: Theme.subtext
                font.pixelSize: 12
            }
        }
    }
}
