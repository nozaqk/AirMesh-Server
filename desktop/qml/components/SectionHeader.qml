import QtQuick
import QtQuick.Layouts

RowLayout {
    id: root
    property string title: ""
    property string subtitle: ""

    Layout.fillWidth: true
    spacing: 12

    ColumnLayout {
        spacing: 3
        Layout.fillWidth: true

        Text {
            text: root.title
            color: theme.textPrimary
            font.pixelSize: 19
            font.weight: Font.DemiBold
        }

        Text {
            text: root.subtitle
            color: theme.textMuted
            font.pixelSize: 12
            visible: text.length > 0
            wrapMode: Text.WordWrap
            Layout.fillWidth: true
        }
    }
}
