import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../components"

ScrollView {
    id: root
    readonly property real activeGutter: theme.gutter
    clip: true
    contentWidth: availableWidth

    ColumnLayout {
        width: root.availableWidth - activeGutter * 2
        x: theme.gutter
        y: theme.gutter
        spacing: 14

        SectionHeader {
            title: "Nodes"
            subtitle: "Every registered account is a Node with per-Node traffic accounting and session status."
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 8
            LabeledField {
                id: searchField
                Layout.fillWidth: true
                placeholder: "Search by username, display name, or Node ID…"
                iconName: "search"
                onAccepted: backend.refreshNodes(searchField.text)
            }
            AppButton {
                text: "Search"
                variant: "secondary"
                iconName: "search"
                onClicked: backend.refreshNodes(searchField.text)
            }
        }

        Rectangle {
            visible: backend.nodes.length === 0
            Layout.fillWidth: true
            implicitHeight: 160
            color: theme.surface
            border.width: 1
            border.color: theme.border
            radius: theme.radiusMd

            ColumnLayout {
                anchors.centerIn: parent
                spacing: 8
                Icon {
                    name: "nodes"
                    size: 30
                    color: theme.textMuted
                    Layout.alignment: Qt.AlignHCenter
                }
                Text {
                    text: "No nodes registered"
                    color: theme.textSecondary
                    font.pixelSize: 14
                    font.weight: Font.Medium
                    Layout.alignment: Qt.AlignHCenter
                }
                Text {
                    text: "Nodes appear here once a client registers against this Server."
                    color: theme.textMuted
                    font.pixelSize: 12
                    Layout.alignment: Qt.AlignHCenter
                }
            }
        }

        ListView {
            id: nodeList
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.preferredHeight: Math.max(120, contentHeight)
            clip: true
            spacing: 10
            model: backend.nodes
            boundsBehavior: Flickable.StopAtBounds
            interactive: false

            delegate: Rectangle {
                required property var modelData
                width: nodeList.width
                height: bodyColumn.implicitHeight + 32
                color: theme.surface
                border.width: 1
                border.color: theme.border
                radius: theme.radiusMd

                RowLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 16

                    Rectangle {
                        width: 38
                        height: 38
                        radius: 10
                        color: modelData.online ? theme.successSoft : theme.surfaceRaised
                        Layout.alignment: Qt.AlignTop
                        Icon {
                            anchors.centerIn: parent
                            name: "nodes"
                            size: 18
                            color: modelData.online ? theme.success : theme.textMuted
                        }
                    }

                    ColumnLayout {
                        id: bodyColumn
                        Layout.fillWidth: true
                        spacing: 6

                        RowLayout {
                            spacing: 8
                            Text {
                                text: modelData.displayName.length > 0
                                      ? modelData.displayName + "  ·  " + modelData.username
                                      : modelData.username
                                color: theme.textPrimary
                                font.pixelSize: 14
                                font.weight: Font.DemiBold
                            }
                            StatusBadge {
                                text: modelData.online ? "Online" : "Offline"
                                tone: modelData.online ? "ok" : "neutral"
                            }
                            StatusBadge {
                                text: modelData.status
                                tone: modelData.status === "active" ? "ok" : "danger"
                            }
                            Item { Layout.fillWidth: true }
                        }

                        Text {
                            text: "Node ID: " + modelData.nodeId
                                  + "   ·   Devices: " + modelData.activeDevices
                                  + "   ·   Sessions: " + modelData.activeSessions
                            color: theme.textMuted
                            font.pixelSize: 11
                        }

                        Text {
                            readonly property var tr: modelData.traffic || {}
                            text: "RX " + (tr.totalRxBytes || 0) + " B   ·   TX " + (tr.totalTxBytes || 0)
                                  + " B   ·   HTTP " + (tr.requestCount || 0)
                                  + "   ·   WS frames " + (tr.wsMessageCount || 0)
                            color: theme.textSecondary
                            font.pixelSize: 11
                        }
                    }

                    AppButton {
                        Layout.alignment: Qt.AlignTop
                        text: modelData.status === "active" ? "Suspend" : "Activate"
                        variant: modelData.status === "active" ? "secondary" : "success"
                        onClicked: backend.setNodeStatus(
                            modelData.nodeId,
                            modelData.status === "active" ? "suspended" : "active",
                            "dashboard_admin_action"
                        )
                    }
                }
            }
        }
    }
}
