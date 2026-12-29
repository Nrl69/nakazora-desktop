import QtQuick

// A theme icon (from the system icon theme) at a fixed pixel size.
Image {
    id: root
    property string name
    property int px: 16
    // a dark-looking icon (a toolbar glyph the theme draws in CSS black) is recoloured to this
    property string tint: "e6e7ea"
    width: px
    height: px
    sourceSize: Qt.size(px * 2, px * 2)
    source: name ? "image://icon/" + name + "?" + px * 2 + (tint ? "&" + tint : "") : ""
    smooth: true
    mipmap: true
    asynchronous: false
    cache: true
    fillMode: Image.PreserveAspectFit
}
