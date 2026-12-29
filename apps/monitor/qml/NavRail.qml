import QtQuick

// Left navigation: hamburger, the seven pages, Settings at the bottom. Collapsed it shows icons only.
Item {
    id: nav
    property string current: "processes"
    property bool expanded: true
    signal select(string page)
    signal toggleExpanded()
    implicitWidth: expanded ? Theme.navWideWidth : Theme.navWidth

    readonly property var pages: [
        { id: "processes", label: "Processes", icon: "grid" },
        { id: "performance", label: "Performance", icon: "pulse" },
        { id: "history", label: "App history", icon: "history" },
        { id: "startup", label: "Startup apps", icon: "gauge" },
        { id: "users", label: "Users", icon: "people" },
        { id: "details", label: "Details", icon: "text_bullet_list" },
        { id: "services", label: "Services", icon: "puzzle_piece" }
    ]
    function step(d) {
        const ids = pages.map(p => p.id)
        let i = ids.indexOf(current)
        i = (i < 0 ? 0 : i + d + ids.length) % ids.length
        select(ids[i])
    }

    component NavItem: Item {
        id: item
        property string pageId
        property string label
        property string iconName
        property bool hamburger: false
        readonly property bool isCurrent: !hamburger && nav.current === pageId
        width: nav.width
        height: 40
        Rectangle {
            anchors.fill: parent
            anchors.leftMargin: 4; anchors.rightMargin: 4
            anchors.topMargin: 2; anchors.bottomMargin: 2
            radius: 4
            color: area.pressed ? Theme.pressed : (item.isCurrent || area.containsMouse) ? Theme.hover : "transparent"
            Rectangle { // selection pill
                visible: item.isCurrent
                x: 0
                anchors.verticalCenter: parent.verticalCenter
                width: 3; height: 16; radius: 1.5
                color: Theme.accent
            }
            Image {
                x: 12
                anchors.verticalCenter: parent.verticalCenter
                width: 20; height: 20
                sourceSize: Qt.size(20, 20)
                source: Theme.icon(item.iconName + (item.isCurrent ? "_filled" : "_regular"), Theme.text)
            }
            Text {
                x: 48
                anchors.verticalCenter: parent.verticalCenter
                visible: nav.expanded
                text: item.label
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: Theme.fontSize
            }
        }
        MouseArea {
            id: area
            anchors.fill: parent
            hoverEnabled: true
            onClicked: item.hamburger ? nav.toggleExpanded() : nav.select(item.pageId)
        }
    }

    Column {
        anchors.top: parent.top
        anchors.topMargin: 2
        width: parent.width
        NavItem { hamburger: true; iconName: "navigation"; label: "" }
        Repeater {
            model: nav.pages
            NavItem { pageId: modelData.id; label: modelData.label; iconName: modelData.icon }
        }
    }
    NavItem {
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 6
        pageId: "settings"; label: "Settings"; iconName: "settings"
    }
}
