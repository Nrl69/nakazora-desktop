pragma ComponentBehavior: Bound
import QtQuick

// Quick look (Space): the selected item shown large without opening an app. A picture is shown itself, a text file
// its beginning (coloured like code by its name), an archive what it holds, two selected text files side by side
// with their differences, anything else its thumbnail (or icon) and details. Space or Esc closes, the arrows go to
// the neighbours, Enter opens it. Everything behind is blocked; a click outside closes.
// (Pictures, videos and songs normally open in Nakazora View instead; this shows them when it can't start.)
Item {
    id: root
    anchors.fill: parent
    z: 150
    visible: opened
    property Item focusReturn
    property bool opened: false
    property int row: -1
    property url url
    property var info: ({})
    property string mime: ""
    property string text: ""
    // what is shown: "image", "text", "archive", "compare" or "thumb" ("" while changing to another item)
    property string kind: "thumb"
    // an archive: what it holds (from Opener.listArchive)
    property string archivePath: ""
    property var archiveFiles: []
    property int archiveTotal: 0
    property string archiveSummary: ""
    property string archiveError: ""
    // two text files: the rows of the comparison (from Opener.compareTexts)
    property var compareRows: []
    property int compareChanges: -1
    property string compareError: ""
    property string compareTicket: ""
    property var compareNames: []
    signal step(int delta)
    signal openRequested

    readonly property var textTypes: ["application/json", "application/xml", "application/x-shellscript", "application/javascript",
        "application/x-yaml", "application/toml", "application/x-desktop", "application/sql", "application/x-php", "application/x-perl"]

    property int asked: 0
    function show(r) {
        kind = ""   // what shows the item before is taken down first: it must not be handed the new one
        row = r
        url = Dir.urlAt(r)
        mime = Dir.mimeAt(r)
        info = Opener.onShare(url) ? Dir.known(url) : Opener.info(url)
        asked++
        text = ""
        archivePath = ""
        let k = "thumb"
        if (!info.isDir && info.isLocal) {
            if (mime.startsWith("image/")) {
                k = "image"
            } else if (isText(mime)) {
                // (from a network share the text comes later and takes the place of the icon)
                const mine = ++asked
                Opener.startOfText(url, 65536, root, t => {
                    if (mine !== root.asked || t === "") return
                    root.text = t
                    if (root.kind === "thumb") root.kind = "text"
                })
                if (text !== "") k = "text"
            } else if (Opener.isArchive(mime)) {
                archiveFiles = []
                archiveTotal = 0
                archiveSummary = ""
                archiveError = ""
                archivePath = info.path
                Opener.listArchive(archivePath)
                k = "archive"
            }
        }
        kind = k
        opened = true
        forceActiveFocus()
    }
    function isText(m) { return m.startsWith("text/") || textTypes.indexOf(m) >= 0 }
    // two text files side by side; the details line names both
    function compare(r1, r2) {
        kind = ""
        asked++
        row = r1
        url = Dir.urlAt(r1)
        mime = Dir.mimeAt(r1)
        info = Opener.onShare(url) ? Dir.known(url) : Opener.info(url)
        compareNames = [Dir.urlAt(r1).toString().split("/").pop(), Dir.urlAt(r2).toString().split("/").pop()].map(n => decodeURIComponent(n))
        compareRows = []
        compareChanges = -1
        compareError = ""
        compareTicket = Date.now() + "-" + Math.random()
        Opener.compareTexts(Dir.urlAt(r1), Dir.urlAt(r2), compareTicket)
        kind = "compare"
        opened = true
        forceActiveFocus()
    }
    Connections {
        target: Opener
        function onArchiveListed(path, files, total, summary, error) {
            if (root.kind !== "archive" || path !== root.archivePath) return
            root.archiveFiles = files
            root.archiveTotal = total
            root.archiveSummary = summary
            root.archiveError = error
        }
        function onTextsCompared(ticket, rows, changes, error) {
            if (ticket !== root.compareTicket) return
            root.compareRows = rows
            root.compareChanges = changes
            root.compareError = error
        }
    }
    function close() {
        opened = false
        asked++
        text = ""
        archiveFiles = []
        compareRows = []
        compareTicket = ""
        if (focusReturn) focusReturn.forceActiveFocus()
    }
    Keys.onPressed: e => {
        e.accepted = true
        switch (e.key) {
        case Qt.Key_Escape: case Qt.Key_Space: close(); break
        case Qt.Key_Left: case Qt.Key_Up: if (kind !== "compare") step(-1); break
        case Qt.Key_Right: case Qt.Key_Down: if (kind !== "compare") step(1); break
        case Qt.Key_Return: case Qt.Key_Enter: close(); openRequested(); break
        }
    }

    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.AllButtons
        hoverEnabled: true
        onPressed: root.close()
        onWheel: w => w.accepted = true
        Rectangle { anchors.fill: parent; color: Theme.dim }
    }

    Rectangle {
        id: card
        anchors.centerIn: parent
        width: Math.round(parent.width * 0.82)
        height: Math.round(parent.height * 0.86)
        radius: 12
        color: Theme.menuBg
        border.color: Theme.line
        MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; onWheel: w => w.accepted = true }   // the card itself doesn't close it

        Item {
            id: stage
            anchors.fill: parent
            anchors.margins: 14
            anchors.bottomMargin: 62
            clip: true

            Loader {
                anchors.fill: parent
                active: root.opened
                sourceComponent: ({ image: imageC, text: textC, thumb: thumbC, archive: archiveC, compare: compareC })[root.kind] ?? null
            }
        }

        Component {
            id: imageC
            Item {
                Image {
                    id: full
                    anchors.fill: parent
                    source: root.url
                    asynchronous: true
                    autoTransform: true
                    fillMode: Image.PreserveAspectFit
                    // never decoded larger than it is shown
                    sourceSize: Qt.size(Math.round(stage.width * Screen.devicePixelRatio), Math.round(stage.height * Screen.devicePixelRatio))
                    cache: false
                }
                // a format Qt can't read falls back to the thumbnail
                Loader { anchors.fill: parent; active: full.status === Image.Error; sourceComponent: thumbC }
            }
        }
        Component {
            id: textC
            Flickable {
                id: textFlick
                contentWidth: width
                contentHeight: body.implicitHeight + 16
                boundsBehavior: Flickable.StopAtBounds
                clip: true
                TextEdit {
                    id: body
                    x: 8; y: 8
                    width: textFlick.width - 24
                    text: root.text
                    textFormat: TextEdit.PlainText
                    wrapMode: TextEdit.WrapAnywhere
                    readOnly: true
                    activeFocusOnPress: false // the keys stay with quick look (Space and Esc close it)
                    color: Theme.text
                    selectionColor: Theme.selectionLine
                    font.family: "monospace"
                    font.pixelSize: 13
                }
                Loader {
                    source: "CodeColours.qml"
                    onLoaded: { item.fileName = root.info.name ?? ""; item.textEdit = body }
                }
                Scroller { target: textFlick }
            }
        }
        Component {
            id: archiveC
            Item {
                Text {
                    id: archHead
                    width: parent.width
                    text: root.archiveError !== "" ? root.archiveError
                        : root.archiveSummary !== "" ? root.archiveSummary + (root.archiveTotal > root.archiveFiles.length ? qsTr("  ·  the first %1 shown").arg(root.archiveFiles.length) : "")
                        : qsTr("Reading…")
                    color: root.archiveError !== "" ? Theme.danger : Theme.textDim
                    font.family: Theme.font; font.pixelSize: 13
                    elide: Text.ElideRight
                }
                ListView {
                    id: archList
                    anchors.fill: parent
                    anchors.topMargin: 26
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    model: root.archiveFiles
                    delegate: Item {
                        required property var modelData
                        width: archList.width - 14
                        height: 22
                        Text {
                            anchors.left: parent.left; anchors.right: sz.left; anchors.rightMargin: 12
                            anchors.verticalCenter: parent.verticalCenter
                            text: modelData.name
                            elide: Text.ElideMiddle
                            color: Theme.text
                            font.family: Theme.font; font.pixelSize: 13
                        }
                        Text {
                            id: sz
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            text: modelData.size ?? ""
                            color: Theme.textDim
                            font.family: Theme.font; font.pixelSize: 12
                        }
                    }
                    Scroller { target: archList }
                }
            }
        }
        Component {
            id: compareC
            Item {
                id: cmp
                readonly property real half: (width - 14) / 2
                Row {
                    id: cmpHead
                    width: parent.width
                    Repeater {
                        model: 2
                        Text {
                            required property int index
                            width: cmp.half
                            text: root.compareNames[index] ?? ""
                            elide: Text.ElideMiddle
                            color: Theme.text
                            font.family: Theme.font; font.pixelSize: 13; font.weight: Font.Medium
                        }
                    }
                }
                Text {
                    anchors.top: cmpHead.bottom; anchors.topMargin: 2
                    width: parent.width
                    text: root.compareError !== "" ? root.compareError
                        : root.compareChanges < 0 ? qsTr("Comparing…")
                        : root.compareChanges === 0 ? qsTr("The same, line for line")
                        : root.compareChanges === 1 ? qsTr("1 place differs") : qsTr("%1 places differ").arg(root.compareChanges)
                    color: root.compareError !== "" ? Theme.danger : Theme.textDim
                    font.family: Theme.font; font.pixelSize: 12
                }
                ListView {
                    id: cmpList
                    anchors.fill: parent
                    anchors.topMargin: 44
                    clip: true
                    focus: false
                    boundsBehavior: Flickable.StopAtBounds
                    model: root.compareRows
                    reuseItems: true
                    delegate: Row {
                        id: cmpRow
                        required property var modelData
                        height: 18
                        Repeater {
                            model: 2
                            Rectangle {
                                required property int index
                                readonly property bool isLeft: index === 0
                                readonly property int num: isLeft ? cmpRow.modelData.ln : cmpRow.modelData.rn
                                width: cmp.half
                                height: 18
                                // removed lines red on the left, added green on the right, changed yellow on both
                                color: {
                                    const k = cmpRow.modelData.kind
                                    if (num === 0) return Qt.rgba(1, 1, 1, 0.03)
                                    if (k === "changed") return Qt.rgba(0.90, 0.75, 0.30, 0.16)
                                    if (k === "removed") return Qt.rgba(0.93, 0.42, 0.43, 0.20)
                                    if (k === "added") return Qt.rgba(0.35, 0.78, 0.45, 0.20)
                                    return "transparent"
                                }
                                Text {
                                    id: lineNo
                                    width: 44
                                    anchors.verticalCenter: parent.verticalCenter
                                    horizontalAlignment: Text.AlignRight
                                    text: parent.num > 0 ? parent.num : ""
                                    color: Theme.textFaint
                                    font.family: "monospace"; font.pixelSize: 12
                                }
                                Text {
                                    anchors.left: lineNo.right; anchors.leftMargin: 8
                                    anchors.right: parent.right; anchors.rightMargin: 6
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: parent.isLeft ? cmpRow.modelData.l : cmpRow.modelData.r
                                    textFormat: Text.PlainText
                                    elide: Text.ElideRight
                                    color: Theme.text
                                    font.family: "monospace"; font.pixelSize: 12
                                }
                            }
                        }
                    }
                    Scroller { target: cmpList }
                }
            }
        }
        Component {
            id: thumbC
            Item {
                Image {
                    id: thumb
                    anchors.centerIn: parent
                    width: Math.min(parent.width, 512)
                    height: Math.min(parent.height, 512)
                    source: root.info.isDir ? "" : Src.source(root.url, 512, root.info.modified)
                    sourceSize: Qt.size(512, 512)
                    asynchronous: true
                    fillMode: Image.PreserveAspectFit
                    visible: status === Image.Ready
                }
                Icon {
                    anchors.centerIn: parent
                    visible: thumb.status !== Image.Ready
                    // "@": the picture for a file or folder, with the file's ending on it
                    name: root.info.iconName ? root.info.iconName + "@" + Src.ending(root.info.name) : ""
                    px: 160
                }
            }
        }

        Column {
            anchors.left: parent.left; anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.margins: 16
            spacing: 3
            Text {
                width: parent.width
                text: root.kind === "compare" ? root.compareNames.join("   ·   ") : (root.info.name ?? "")
                elide: Text.ElideMiddle
                color: Theme.text
                font.family: Theme.font; font.pixelSize: 14; font.weight: Font.Medium
            }
            Text {
                width: parent.width
                elide: Text.ElideRight
                color: Theme.textDim
                font.family: Theme.font; font.pixelSize: 12
                text: {
                    const parts = [root.info.type ?? ""]
                    if (!root.info.isDir && root.info.size >= 0) parts.push(Opener.formatSize(root.info.size))
                    if (root.info.modified) parts.push(Qt.formatDateTime(root.info.modified, ClockStyle.dateTime))
                    return parts.filter(p => p !== "").join("   ·   ")
                }
            }
        }
    }
}
