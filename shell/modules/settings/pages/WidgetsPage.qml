import QtQuick
import "../controls"

Columns {
    Side {
        Group {
            Toggle { label: "Calendar"; sub: "Reminders still go off while it is hidden."; keywords: "desktop widget month"; key: "widgetCalendar" }
            Toggle { label: "To-do and notes"; sub: "Nothing is lost while it is hidden."; keywords: "desktop widget todo tasks list"; key: "widgetTodo" }
        }
    }
    Side {
        Group {
            Toggle { label: "Weather"; keywords: "desktop widget forecast"; key: "widgetWeather" }
        }
    }
}
