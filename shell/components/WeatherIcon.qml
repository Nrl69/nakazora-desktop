import QtQuick
import qs

// A weather icon by its file name in assets/weather, e.g. "rain" or "clear-night". The weather itself is drawn with
// Meteocons, cropped to the drawing; dark/ has brighter rain, light/ darker clouds, so both show on their card.
// The four values (thermometer, umbrella, humidity, wind) are Phosphor's duotone icons in the colour of the text.
Image {
    property string name
    property int size: 24
    width: size
    height: size
    source: name ? Qt.resolvedUrl("../assets/weather/" + (Theme.light ? "light/" : "dark/") + name + ".svg") : ""
    sourceSize: Qt.size(size, size)
}
