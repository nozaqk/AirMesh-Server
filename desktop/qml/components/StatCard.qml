import QtQuick
import QtQuick.Layouts

Rectangle {
    id: root
    property string title: ""
    property string value: "--"
    property string subtitle: ""
    property color accentColor: theme.accent
    property string iconName: "overview"

    color: theme.surface
    border.color: theme.border
    border.width: 1
    radius: theme.radiusMd
    implicitHeight: 108
    implicitWidth: 180

    // Tinted accent block so each card reads at a glance.
    Rectangle {
        width: 34
        height: 34
        radius: 9
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: 14
        color: Qt.rgba(root.accentColor.r, root.accentColor.g, root.accentColor.b, 0.12)
        Icon {
            anchors.centerIn: parent
            name: root.iconName
            size: 17
            color: root.accentColor
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 16
        anchors.rightMargin: 58
        spacing: 2

        Text {
            text: root.title
            color: theme.textSecondary
            font.pixelSize: 11
            font.weight: Font.Medium
            elide: Text.ElideRight
            Layout.fillWidth: true
            Layout.bottomMargin: 4
        }

        Text {
            text: root.value
            color: root.accentColor
            font.pixelSize: 25
            font.weight: Font.Bold
            elide: Text.ElideRight
            Layout.fillWidth: true
        }

        Item { Layout.fillHeight: true }

        Text {
            text: root.subtitle
            color: theme.textMuted
            font.pixelSize: 10
            elide: Text.ElideRight
            Layout.fillWidth: true
            visible: text.length > 0
        }
    }
}
