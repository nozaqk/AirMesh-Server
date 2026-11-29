import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../components"

ScrollView {
    id: root
    readonly property real activeGutter: theme.gutter
    clip: true

    readonly property var sec: backend.securityInfo || {}
    readonly property var tls: sec.tls || {}
    readonly property var cert: tls.certificate || {}
    readonly property var ev24: sec.securityEvents24h || {}

    ColumnLayout {
        width: root.availableWidth - activeGutter * 2
        x: theme.gutter
        y: theme.gutter
        spacing: 16

        SectionHeader {
            title: "Security & Transport Posture"
            subtitle: "TLS certificate identity, administrator sessions, and brute-force protection telemetry."
        }

        GridLayout {
            Layout.fillWidth: true
            columns: 3
            columnSpacing: 12

            StatCard {
                Layout.fillWidth: true
                title: "TLS Transport"
                value: tls.enabled ? "HTTPS / WSS" : "HTTP (LAN Only)"
                subtitle: tls.enabled ? ("Expires in " + (cert.daysRemaining || 0) + " days") : "Configure AIRMESH_TLS_CERT & KEY"
                accentColor: tls.enabled ? theme.success : theme.warning
                iconName: "lock"
            }
            StatCard {
                Layout.fillWidth: true
                title: "Auth Failures (24h)"
                value: String(ev24.failures || 0)
                subtitle: "Denied: " + (ev24.denied || 0) + "  Rate-limited: " + (ev24.rateLimited || 0)
                accentColor: (ev24.denied || 0) > 0 ? theme.danger : theme.success
                iconName: "shield-alert"
            }
            StatCard {
                Layout.fillWidth: true
                title: "Admin IPC Boundary"
                value: "Local Only"
                subtitle: "Unix socket 0600 / Named pipe (No Web Admin)"
                accentColor: theme.accent
                iconName: "server"
            }
        }

        Rectangle {
            Layout.fillWidth: true
            color: theme.surface
            border.width: 1
            border.color: theme.border
            radius: theme.radiusMd
            implicitHeight: certCol.implicitHeight + 32

            ColumnLayout {
                id: certCol
                anchors.fill: parent
                anchors.margins: 16
                spacing: 8

                RowLayout {
                    spacing: 8
                    Icon { name: "lock"; size: 15; color: theme.textSecondary }
                    Text {
                        text: "TLS certificate pinning fingerprint (SHA-256)"
                        color: theme.textPrimary
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                    }
                    Item { Layout.fillWidth: true }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.topMargin: 2
                    implicitHeight: fingerprintText.implicitHeight + 20
                    color: theme.bg
                    radius: theme.radiusSm
                    border.width: 1
                    border.color: theme.border

                    Text {
                        id: fingerprintText
                        anchors.fill: parent
                        anchors.margins: 10
                        text: cert.fingerprint256 || "TLS not configured"
                        color: cert.fingerprint256 ? theme.accent : theme.textMuted
                        font.family: "monospace"
                        font.pixelSize: 11
                        wrapMode: Text.WrapAnywhere
                    }
                }
            }
        }
    }
}
