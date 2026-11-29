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
            title: "Devices & Sessions"
            subtitle: "Revoking a device or session immediately terminates its authenticated realtime WebSocket connections."
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 8
            AppButton {
                text: "Clean up expired sessions"
                variant: "secondary"
                onClicked: backend.cleanupExpiredSessions()
            }
            AppButton {
                text: "Refresh"
                variant: "secondary"
                iconName: "refresh"
                onClicked: backend.refreshAll()
            }
            Item { Layout.fillWidth: true }
        }

        // ── Devices ─────────────────────────────────────────────────────────
        RowLayout {
            spacing: 8
            Text {
                text: "Registered devices"
                color: theme.textPrimary
                font.pixelSize: 14
                font.weight: Font.DemiBold
            }
            StatusBadge {
                text: String(backend.devices.length)
                tone: "neutral"
            }
        }

        Text {
            visible: backend.devices.length === 0
            text: "No devices have been paired with this Server yet."
            color: theme.textMuted
            font.pixelSize: 12
        }

        Repeater {
            model: backend.devices
            delegate: Rectangle {
                required property var modelData
                Layout.fillWidth: true
                implicitHeight: deviceColumn.implicitHeight + 28
                color: theme.surface
                border.width: 1
                border.color: theme.border
                radius: theme.radiusMd

                RowLayout {
                    anchors.fill: parent
                    anchors.margins: 14
                    spacing: 14

                    Rectangle {
                        width: 34; height: 34; radius: 9
                        color: theme.surfaceRaised
                        Icon {
                            anchors.centerIn: parent
                            name: "devices"
                            size: 17
                            color: modelData.trustStatus === "revoked" ? theme.textMuted : theme.accent
                        }
                    }

                    ColumnLayout {
                        id: deviceColumn
                        Layout.fillWidth: true
                        spacing: 4
                        RowLayout {
                            spacing: 8
                            Text {
                                text: modelData.displayName + " · " + modelData.platform
                                color: theme.textPrimary
                                font.pixelSize: 13
                                font.weight: Font.Medium
                            }
                            StatusBadge {
                                text: modelData.trustStatus
                                tone: modelData.trustStatus === "revoked" ? "danger" : "ok"
                            }
                            Item { Layout.fillWidth: true }
                        }
                        Text {
                            text: "Node: " + (modelData.username || modelData.nodeId)
                                  + "   ·   Active sessions: " + modelData.activeSessions
                            color: theme.textMuted
                            font.pixelSize: 11
                        }
                        Text {
                            text: modelData.id
                            color: theme.textMuted
                            font.pixelSize: 10
                            font.family: "monospace"
                            elide: Text.ElideMiddle
                            Layout.fillWidth: true
                        }
                    }

                    AppButton {
                        text: "Revoke"
                        variant: "secondary"
                        enabled: modelData.trustStatus !== "revoked"
                        onClicked: backend.revokeDevice(modelData.id)
                    }
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.topMargin: 6
            Layout.preferredHeight: 1
            color: theme.border
        }

        // ── Sessions ────────────────────────────────────────────────────────
        RowLayout {
            spacing: 8
            Text {
                text: "Sessions"
                color: theme.textPrimary
                font.pixelSize: 14
                font.weight: Font.DemiBold
            }
            StatusBadge {
                text: String(backend.sessions.length)
                tone: "neutral"
            }
        }

        Text {
            visible: backend.sessions.length === 0
            text: "No sessions recorded."
            color: theme.textMuted
            font.pixelSize: 12
        }

        Repeater {
            model: backend.sessions
            delegate: Rectangle {
                required property var modelData
                Layout.fillWidth: true
                implicitHeight: sessionColumn.implicitHeight + 28
                color: theme.surface
                border.width: 1
                border.color: theme.border
                radius: theme.radiusMd

                RowLayout {
                    anchors.fill: parent
                    anchors.margins: 14
                    spacing: 14

                    ColumnLayout {
                        id: sessionColumn
                        Layout.fillWidth: true
                        spacing: 4
                        RowLayout {
                            spacing: 8
                            Text {
                                text: (modelData.username || modelData.nodeId) + " · " + (modelData.deviceName || "Unbound device")
                                color: theme.textPrimary
                                font.pixelSize: 13
                                font.weight: Font.Medium
                            }
                            StatusBadge {
                                text: modelData.status
                                tone: modelData.status === "active" ? "ok"
                                      : (modelData.status === "expired" ? "warn" : "danger")
                            }
                            Item { Layout.fillWidth: true }
                        }
                        Text {
                            text: "Expires " + modelData.expiresAt
                            color: theme.textMuted
                            font.pixelSize: 11
                        }
                        Text {
                            text: modelData.id
                            color: theme.textMuted
                            font.pixelSize: 10
                            font.family: "monospace"
                            elide: Text.ElideMiddle
                            Layout.fillWidth: true
                        }
                    }

                    AppButton {
                        text: "Revoke"
                        variant: "secondary"
                        enabled: modelData.status === "active"
                        onClicked: backend.revokeSession(modelData.id)
                    }
                }
            }
        }
    }
}
