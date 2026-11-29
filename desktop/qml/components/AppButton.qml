import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

// Flat, theme-aware button. Variants: primary, secondary, ghost, danger, success.
Button {
    id: root

    property string variant: "secondary"
    property string iconName: ""
    property bool busy: false
    readonly property int padH: 16

    implicitHeight: 36
    implicitWidth: Math.max(implicitBackgroundWidth + leftInset + rightInset,
                            implicitContentWidth + leftPadding + rightPadding)
    leftPadding: padH
    rightPadding: padH
    font.pixelSize: 13
    font.weight: Font.Medium
    hoverEnabled: true
    opacity: enabled ? 1.0 : 0.45

    readonly property color fillColor: {
        // Primary actions use the brand mint so buttons match the app mark. Text on it is
        // near-black: white on mint fails contrast badly.
        if (variant === "primary") return root.down ? theme.brandDeep : (root.hovered ? Qt.lighter(theme.brand, 1.06) : theme.brand)
        if (variant === "danger") return root.down ? "#B4291F" : (root.hovered ? "#DA3D33" : theme.danger)
        if (variant === "success") return root.down ? "#237A33" : (root.hovered ? "#2FAC4C" : theme.success)
        if (variant === "ghost") return root.down ? theme.surfaceHover : (root.hovered ? theme.surfaceHover : "transparent")
        return root.down ? theme.surfaceHover : (root.hovered ? "#1E2B3A" : theme.surfaceRaised)
    }
    readonly property color borderColor: {
        if (variant === "primary" || variant === "danger" || variant === "success") return "transparent"
        if (variant === "ghost") return root.hovered ? theme.border : "transparent"
        return theme.borderStrong
    }
    readonly property color labelColor: {
        if (variant === "primary") return "#04231A"
        if (variant === "danger" || variant === "success") return "#FFFFFF"
        if (variant === "ghost") return root.hovered ? theme.textPrimary : theme.textSecondary
        return theme.textPrimary
    }

    contentItem: RowLayout {
        spacing: 8
        Icon {
            visible: root.iconName.length > 0
            name: root.iconName
            size: 16
            color: root.labelColor
            Layout.alignment: Qt.AlignVCenter
        }
        BusyIndicator {
            visible: root.busy
            running: root.busy
            implicitWidth: 16
            implicitHeight: 16
        }
        Text {
            text: root.text
            color: root.labelColor
            font: root.font
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            elide: Text.ElideRight
            Layout.alignment: Qt.AlignVCenter
        }
    }

    background: Rectangle {
        radius: theme.radiusSm
        color: root.fillColor
        border.width: root.borderColor === "transparent" ? 0 : 1
        border.color: root.borderColor
        Behavior on color { ColorAnimation { duration: 90 } }
    }
}
