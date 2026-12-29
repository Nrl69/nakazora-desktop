import QtQuick
import qs
import qs.components
import qs.services
import "../controls"

Group {
    Toggle { label: "Calendar"; sub: "The month, and your reminders. Reminders still go off while it is hidden."; keywords: "desktop widget"; key: "widgetCalendar" }
    Toggle { label: "To-do and notes"; sub: "Your list and notes are kept while it is hidden."; keywords: "desktop widget todo tasks"; key: "widgetTodo" }
    Toggle { label: "Weather"; keywords: "desktop widget forecast"; key: "widgetWeather" }
}
