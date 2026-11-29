import QtQuick
import QtQuick.Controls

// Labelled input with a leading icon, focus ring and inline hint text.
Column {
    id: root

    property string label: ""
    property string placeholder: ""
    property string iconName: ""
    property alias text: field.text
    property alias echoMode: field.echoMode
    property alias field: field
    property string hint: ""

    spacing: 6
    signal accepted()

    Text {
        visible: root.label.length > 0
        text: root.label
        color: theme.textSecondary
        font.pixelSize: 12
        font.weight: Font.Medium
    }

    Rectangle {
        width: root.width
        height: 40
        radius: theme.radiusSm
        color: theme.bg
        border.width: 1
        border.color: field.activeFocus ? theme.accent : theme.borderStrong
        Behavior on border.color { ColorAnimation { duration: 110 } }

        Row {
            anchors.fill: parent
            anchors.leftMargin: 12
            anchors.rightMargin: 12
            spacing: 9

            Icon {
                name: root.iconName
                size: 16
                color: field.activeFocus ? theme.accent : theme.textMuted
                anchors.verticalCenter: parent.verticalCenter
                visible: root.iconName.length > 0
            }

            TextField {
                id: field
                width: parent.width - (root.iconName.length > 0 ? 25 : 0)
                height: parent.height
                placeholderText: root.placeholder
                color: theme.textPrimary
                placeholderTextColor: theme.textMuted
                font.pixelSize: 13
                verticalAlignment: TextInput.AlignVCenter
                background: Item {}
                onAccepted: root.accepted()
            }
        }
    }

    Text {
        visible: root.hint.length > 0
        text: root.hint
        color: theme.textMuted
        font.pixelSize: 11
        wrapMode: Text.WordWrap
        width: root.width
    }
}
