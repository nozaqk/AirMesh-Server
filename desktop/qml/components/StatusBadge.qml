import QtQuick
import QtQuick.Layouts

Rectangle {
    id: badge
    property string text: "unknown"
    property string tone: "neutral" // ok, warn, danger, accent, neutral

    readonly property color fgColor: tone === "ok" ? "#57CA74"
                                   : tone === "warn" ? "#E3B341"
                                   : tone === "danger" ? "#FF7B72"
                                   : tone === "accent" ? theme.accent
                                   : theme.textSecondary
    readonly property color bdColor: tone === "ok" ? "#1B4630"
                                   : tone === "warn" ? "#4A3A12"
                                   : tone === "danger" ? "#4A1F1F"
                                   : tone === "accent" ? "#1E4C77"
                                   : theme.border

    color: Qt.rgba(fgColor.r, fgColor.g, fgColor.b, 0.10)
    radius: 5
    implicitWidth: label.implicitWidth + 14
    implicitHeight: 20
    border.width: 1
    border.color: bdColor

    Text {
        id: label
        anchors.centerIn: parent
        text: badge.text.toUpperCase()
        color: badge.fgColor
        font.pixelSize: 9
        font.weight: Font.Bold
        font.letterSpacing: 0.5
    }
}
