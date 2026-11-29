import QtQuick
import QtQuick.Layouts

// AirMesh brand lockup: the real app mark (mint/emerald hexagon-circuit icon) plus the
// wordmark. Used wherever AirMesh identifies itself, so the product looks like one thing
// across the login screen, the sidebar and the window chrome.
Item {
    id: root

    property real markSize: 34
    property real titleSize: 19
    property string title: "AirMesh"
    property string subtitle: "Local-first networking"
    property bool showSubtitle: true
    // Plates are off by default: the asset carries its own glow and looks cleaner
    // composited straight onto the surface.
    property bool plate: false

    implicitWidth: row.implicitWidth
    implicitHeight: Math.max(markSize, row.implicitHeight)

    RowLayout {
        id: row
        anchors.verticalCenter: parent.verticalCenter
        spacing: 11

        Item {
            Layout.preferredWidth: root.markSize
            Layout.preferredHeight: root.markSize

            Rectangle {
                anchors.fill: parent
                radius: root.markSize * 0.28
                // The mark asset is transparent, so a plate only adds noise. Kept as an
                // opt-in for surfaces where the glow needs a little separation.
                visible: root.plate
                color: theme.brandSoft
                border.width: 1
                border.color: theme.brandBorder
            }

            Image {
                anchors.fill: parent
                anchors.margins: root.plate ? 2 : 0
                source: "qrc:/icons/airmesh-mark.png"
                sourceSize.width: 256
                sourceSize.height: 256
                fillMode: Image.PreserveAspectFit
                smooth: true
                mipmap: true
            }
        }

        ColumnLayout {
            spacing: 1
            Layout.alignment: Qt.AlignVCenter

            Text {
                text: root.title
                color: theme.textPrimary
                font.pixelSize: root.titleSize
                font.weight: Font.Bold
                font.letterSpacing: -0.2
            }
            Text {
                visible: root.showSubtitle
                text: root.subtitle
                color: theme.textMuted
                font.pixelSize: 11
            }
        }
    }
}
