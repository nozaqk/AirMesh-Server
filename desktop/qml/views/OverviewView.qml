import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../components"

ScrollView {
    id: root
    readonly property real activeGutter: theme.gutter
    clip: true

    readonly property var metrics: backend.overview.metrics || {}
    readonly property var server: backend.overview.server || {}
    readonly property var nodesStats: metrics.nodes || {}
    readonly property var devStats: metrics.devices || {}
    readonly property var sessStats: metrics.sessions || {}
    readonly property var procStats: metrics.process || {}
    readonly property var hostStats: metrics.host || {}
    readonly property var storageStats: metrics.storage || {}
    readonly property var trafficStats: metrics.traffic || {}

    function fmtBytes(bytes) {
        if (!bytes || bytes <= 0) return "0 B"
        const units = ["B", "KB", "MB", "GB"]
        let idx = 0
        let val = bytes
        while (val >= 1024 && idx < units.length - 1) { val /= 1024; idx++ }
        return val.toFixed(1) + " " + units[idx]
    }

    ColumnLayout {
        width: root.availableWidth - activeGutter * 2
        x: theme.gutter
        y: theme.gutter
        spacing: 16

        SectionHeader {
            title: "Overview"
            subtitle: "Server ID: " + (server.serverId || "--") + "  |  Mode: " + (server.deploymentMode || "--") + " / " + (server.networkMode || "--")
        }

        GridLayout {
            Layout.fillWidth: true
            columns: 4
            columnSpacing: 12
            rowSpacing: 12

            StatCard {
                Layout.fillWidth: true
                title: "Registered Nodes"
                value: String(nodesStats.total || 0)
                subtitle: "Online: " + (nodesStats.onlineWebsocket || 0) + "  Offline: " + (nodesStats.offlineWebsocket || 0)
                accentColor: theme.accent
                iconName: "nodes"
            }
            StatCard {
                Layout.fillWidth: true
                title: "Active Devices"
                value: String(devStats.active || 0)
                subtitle: "Total: " + (devStats.total || 0) + "  Revoked: " + (devStats.revoked || 0)
                accentColor: theme.success
                iconName: "devices"
            }
            StatCard {
                Layout.fillWidth: true
                title: "Active Sessions"
                value: String(sessStats.active || 0)
                subtitle: "Expired: " + (sessStats.expired || 0) + "  Revoked: " + (sessStats.revoked || 0)
                accentColor: theme.purple
                iconName: "security"
            }
            StatCard {
                Layout.fillWidth: true
                title: "Server Uptime"
                value: Math.floor((metrics.uptimeSeconds || 0) / 60) + "m"
                subtitle: (metrics.uptimeSeconds || 0) + "s  |  PID " + (procStats.pid || "--")
                accentColor: theme.warning
                iconName: "server"
            }
        }

        GridLayout {
            Layout.fillWidth: true
            columns: 3
            columnSpacing: 12
            rowSpacing: 12

            StatCard {
                Layout.fillWidth: true
                title: "CPU & Memory"
                value: (procStats.cpuPercent || 0) + "% CPU"
                subtitle: "Process RSS: " + fmtBytes(procStats.rssBytes) + " / Host Free: " + fmtBytes(hostStats.freeMemoryBytes)
                accentColor: theme.accent
                iconName: "overview"
            }
            StatCard {
                Layout.fillWidth: true
                title: "Managed Storage"
                value: fmtBytes(storageStats.totalManagedBytes)
                subtitle: "DB: " + fmtBytes(storageStats.databaseBytes) + "  Media: " + fmtBytes(storageStats.mediaBytes) + "  Backups: " + fmtBytes(storageStats.backupBytes)
                accentColor: theme.warning
                iconName: "backups"
            }
            StatCard {
                Layout.fillWidth: true
                title: "Application Traffic"
                value: fmtBytes(trafficStats.appRxBytesPerSec) + "/s ↓"
                subtitle: "Out: " + fmtBytes(trafficStats.appTxBytesPerSec) + "/s ↑  |  Total RX: " + fmtBytes(trafficStats.appRxBytes) + "  TX: " + fmtBytes(trafficStats.appTxBytes)
                accentColor: theme.success
                iconName: "network"
            }
        }

        Rectangle {
            visible: Boolean(server.tlsWarning)
            Layout.fillWidth: true
            color: theme.warningSoft
            border.width: 1
            border.color: "#4A3A12"
            radius: theme.radiusMd
            implicitHeight: tlsWarnText.implicitHeight + 24

            RowLayout {
                anchors.fill: parent
                anchors.margins: 12
                spacing: 10
                Icon {
                    name: "shield-alert"
                    size: 16
                    color: theme.warning
                    Layout.alignment: Qt.AlignTop
                }
                Text {
                    id: tlsWarnText
                    text: server.tlsWarning || ""
                    color: "#E3B341"
                    wrapMode: Text.WordWrap
                    font.pixelSize: 12
                    lineHeight: 1.35
                    Layout.fillWidth: true
                    // Needed for WordWrap inside a RowLayout: without a width the text
                    // takes its implicit single-line width and the banner clips it.
                    Layout.preferredWidth: 0
                }
            }
        }
    }
}
