import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "components"

// The navigation rail. Slides in over the workspace as an overlay so the content keeps
// the full window width, and can be pinned open for users who prefer it.
Rectangle {
    id: root

    signal navigate(int index)
    signal signOut()
    signal restartService()
    signal stopService()
    signal togglePin()

    property int currentIndex: 0
    property bool pinned: false
    property bool serviceOnline: false
    property string adminName: ""

    readonly property var navModel: [
        { label: "Overview",          icon: "overview"  },
        { label: "Nodes",             icon: "nodes"     },
        { label: "Devices & Sessions", icon: "devices"  },
        { label: "Network & Hotspot", icon: "network"   },
        { label: "Logs & Audit",      icon: "logs"      },
        { label: "Security",          icon: "security"  },
        { label: "Backups & DB",      icon: "backups"   },
        { label: "Settings & Updates", icon: "settings" }
    ]

    color: theme.sidebar
    implicitWidth: theme.sidebarWidth

    // Hairline separator so the rail reads as a distinct surface.
    Rectangle {
        width: 1
        height: parent.height
        anchors.right: parent.right
        color: theme.border
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        // ── Brand ────────────────────────────────────────────────────────────
        Item {
            Layout.fillWidth: true
            Layout.preferredHeight: theme.topBarHeight

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 18
                anchors.rightMargin: 10
                spacing: 10

                Rectangle {
                    width: 28
                    height: 28
                    radius: 8
                    color: theme.accentSoft
                    border.width: 1
                    border.color: "#1E4C77"
                    Icon {
                        anchors.centerIn: parent
                        name: "server"
                        size: 16
                        color: theme.accent
                    }
                }

                ColumnLayout {
                    spacing: 1
                    Layout.fillWidth: true
                    Text {
                        text: "AirMesh"
                        color: theme.textPrimary
                        font.pixelSize: 15
                        font.weight: Font.DemiBold
                    }
                    Text {
                        text: "Server Administration"
                        color: theme.textMuted
                        font.pixelSize: 10
                    }
                }

                // Pin toggle: keeps the rail docked instead of overlaying.
                Item {
                    width: 28
                    height: 28
                    Icon {
                        anchors.centerIn: parent
                        name: "chevron"
                        size: 14
                        color: root.pinned ? theme.accent : theme.textMuted
                        rotation: root.pinned ? 180 : 0
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.togglePin()
                    }
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.leftMargin: 14
            Layout.rightMargin: 14
            Layout.preferredHeight: 1
            color: theme.border
        }

        // ── Service state ────────────────────────────────────────────────────
        Rectangle {
            Layout.fillWidth: true
            Layout.leftMargin: 12
            Layout.rightMargin: 12
            Layout.topMargin: 14
            implicitHeight: 40
            radius: theme.radiusSm
            color: root.serviceOnline ? theme.successSoft : theme.dangerSoft
            border.width: 1
            border.color: root.serviceOnline ? "#1B4630" : "#4A1F1F"

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 11
                anchors.rightMargin: 11
                spacing: 8

                Rectangle {
                    width: 7
                    height: 7
                    radius: 4
                    color: root.serviceOnline ? theme.success : theme.danger

                    SequentialAnimation on opacity {
                        running: root.serviceOnline
                        loops: Animation.Infinite
                        NumberAnimation { to: 0.35; duration: 1100; easing.type: Easing.InOutQuad }
                        NumberAnimation { to: 1.0;  duration: 1100; easing.type: Easing.InOutQuad }
                    }
                }
                Text {
                    text: root.serviceOnline ? "Service running" : "Service offline"
                    color: root.serviceOnline ? "#57CA74" : "#FF7B72"
                    font.pixelSize: 12
                    font.weight: Font.Medium
                    Layout.fillWidth: true
                }
            }
        }

        // ── Navigation ───────────────────────────────────────────────────────
        ListView {
            id: navList
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.topMargin: 14
            Layout.leftMargin: 10
            Layout.rightMargin: 10
            clip: true
            spacing: 2
            boundsBehavior: Flickable.StopAtBounds
            model: root.navModel
            currentIndex: root.currentIndex

            delegate: Item {
                required property var modelData
                required property int index

                width: navList.width
                height: 40

                readonly property bool selected: root.currentIndex === index

                Rectangle {
                    anchors.fill: parent
                    radius: theme.radiusSm
                    color: parent.selected ? theme.accentSoft
                         : (hoverArea.containsMouse ? theme.surfaceHover : "transparent")
                    Behavior on color { ColorAnimation { duration: 90 } }

                    // Accent rail on the selected item.
                    Rectangle {
                        width: 3
                        height: 18
                        radius: 2
                        anchors.left: parent.left
                        anchors.leftMargin: 0
                        anchors.verticalCenter: parent.verticalCenter
                        color: theme.accent
                        visible: parent.parent.selected
                    }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 14
                        anchors.rightMargin: 12
                        spacing: 11

                        Icon {
                            name: modelData.icon
                            size: 17
                            color: parent.parent.parent.selected ? theme.accent : theme.textMuted
                        }
                        Text {
                            text: modelData.label
                            color: parent.parent.parent.selected ? theme.textPrimary : theme.textSecondary
                            font.pixelSize: 13
                            font.weight: parent.parent.parent.selected ? Font.Medium : Font.Normal
                            Layout.fillWidth: true
                            elide: Text.ElideRight
                        }
                    }
                }

                MouseArea {
                    id: hoverArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.navigate(index)
                }
            }
        }

        // ── Account & service controls ───────────────────────────────────────
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 1
            color: theme.border
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.margins: 10
            spacing: 8

            RowLayout {
                Layout.fillWidth: true
                Layout.leftMargin: 4
                Layout.rightMargin: 4
                spacing: 8

                Rectangle {
                    width: 26
                    height: 26
                    radius: 13
                    color: theme.surfaceRaised
                    border.width: 1
                    border.color: theme.borderStrong
                    Icon {
                        anchors.centerIn: parent
                        name: "user"
                        size: 13
                        color: theme.textSecondary
                    }
                }
                ColumnLayout {
                    spacing: 0
                    Layout.fillWidth: true
                    Text {
                        text: root.adminName.length > 0 ? root.adminName : "Administrator"
                        color: theme.textPrimary
                        font.pixelSize: 12
                        font.weight: Font.Medium
                        elide: Text.ElideRight
                        Layout.fillWidth: true
                    }
                    Text {
                        text: "Local administrator"
                        color: theme.textMuted
                        font.pixelSize: 10
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 6
                AppButton {
                    Layout.fillWidth: true
                    variant: "secondary"
                    iconName: "restart"
                    text: "Restart"
                    font.pixelSize: 12
                    implicitHeight: 32
                    leftPadding: 10
                    rightPadding: 10
                    onClicked: root.restartService()
                }
                AppButton {
                    Layout.fillWidth: true
                    variant: "secondary"
                    iconName: "stop"
                    text: "Stop"
                    font.pixelSize: 12
                    implicitHeight: 32
                    leftPadding: 10
                    rightPadding: 10
                    onClicked: root.stopService()
                }
            }

            AppButton {
                Layout.fillWidth: true
                variant: "ghost"
                iconName: "logout"
                text: "Sign out"
                font.pixelSize: 12
                implicitHeight: 32
                onClicked: root.signOut()
            }
        }
    }
}
