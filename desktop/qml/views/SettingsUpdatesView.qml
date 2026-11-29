import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../components"

ScrollView {
    id: root
    readonly property real activeGutter: theme.gutter
    clip: true

    readonly property var cfg: backend.serverConfig || {}
    readonly property var upd: backend.updateStatus || {}

    ColumnLayout {
        width: root.availableWidth - activeGutter * 2
        x: theme.gutter
        y: theme.gutter
        spacing: 16

        SectionHeader {
            title: "Settings & Updates"
            subtitle: "Active Server runtime settings, desktop options, and verified release status."
        }

        Rectangle {
            Layout.fillWidth: true
            color: theme.surface
            border.width: 1
            border.color: theme.border
            radius: theme.radiusMd
            implicitHeight: cfgCol.implicitHeight + 24

            ColumnLayout {
                id: cfgCol
                anchors.fill: parent
                anchors.margins: 16
                spacing: 6
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 9
                    Text { text: "Runtime configuration"; color: theme.textPrimary; font.pixelSize: 13; font.weight: Font.DemiBold; Layout.fillWidth: true }
                    StatusBadge { text: "Self-hosted"; tone: "accent" }
                }

                GridLayout {
                    Layout.fillWidth: true
                    Layout.topMargin: 4
                    columns: 2
                    columnSpacing: 28
                    rowSpacing: 8

                    Text { text: "Display name"; color: theme.textMuted; font.pixelSize: 11 }
                    Text { text: cfg.displayName || "--"; color: theme.textPrimary; font.pixelSize: 12 }

                    Text { text: "Bind address"; color: theme.textMuted; font.pixelSize: 11 }
                    Text { text: (cfg.host || "--") + ":" + (cfg.port || "--"); color: theme.textPrimary; font.pixelSize: 12; font.family: "monospace" }

                    Text { text: "Deployment mode"; color: theme.textMuted; font.pixelSize: 11 }
                    Text { text: (cfg.deploymentMode || "--") + " / " + (cfg.networkMode || "--"); color: theme.textPrimary; font.pixelSize: 12 }

                    Text { text: "Session TTL"; color: theme.textMuted; font.pixelSize: 11 }
                    Text { text: (cfg.tokenTtl || "--") + "  ·  refresh " + (cfg.refreshTtl || "--"); color: theme.textPrimary; font.pixelSize: 12 }

                    Text { text: "Data directory"; color: theme.textMuted; font.pixelSize: 11 }
                    Text { text: cfg.dataDir || "--"; color: theme.textSecondary; font.pixelSize: 11; font.family: "monospace"; elide: Text.ElideMiddle; Layout.fillWidth: true }

                    Text { text: "Local IPC"; color: theme.textMuted; font.pixelSize: 11 }
                    Text { text: cfg.ipcPath || "--"; color: theme.textSecondary; font.pixelSize: 11; font.family: "monospace"; elide: Text.ElideMiddle; Layout.fillWidth: true }
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            visible: backend.startWithWindowsSupported
            color: theme.surface
            border.width: 1
            border.color: theme.border
            radius: theme.radiusMd
            implicitHeight: deskCol.implicitHeight + 24

            ColumnLayout {
                id: deskCol
                anchors.fill: parent
                anchors.margins: 16
                spacing: 6
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 9
                    Text { text: "Desktop app"; color: theme.textPrimary; font.pixelSize: 13; font.weight: Font.DemiBold; Layout.fillWidth: true }
                }
                CheckBox {
                    text: "Start the AirMesh Server window automatically after I sign in"
                    checked: backend.startWithWindows
                    onToggled: backend.setStartWithWindows(checked)
                }
                Text {
                    text: "The background Server service already starts with Windows. " +
                          "This option only opens this administration window after you sign in."
                    color: theme.textMuted
                    font.pixelSize: 11
                    wrapMode: Text.WordWrap
                    Layout.fillWidth: true
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            color: theme.surface
            border.width: 1
            border.color: theme.border
            radius: theme.radiusMd
            implicitHeight: updCol.implicitHeight + 24

            ColumnLayout {
                id: updCol
                anchors.fill: parent
                anchors.margins: 16
                spacing: 6
                RowLayout {
                    Text { text: "Software updates"; color: theme.textPrimary; font.pixelSize: 13; font.weight: Font.DemiBold; Layout.fillWidth: true }
                    StatusBadge {
                        text: upd.updateAvailable ? ("UPDATE " + upd.availableVersion) : ("UP TO DATE v" + (upd.installedVersion || "1.3.0"))
                        tone: upd.updateAvailable ? "warn" : "ok"
                    }
                }
                Text {
                    text: upd.policy || "Updates require verified SHA-256 checksums and explicit administrator approval."
                    font.pixelSize: 11
                    color: theme.textMuted
                    wrapMode: Text.WordWrap
                    Layout.fillWidth: true
                }
            }
        }
    }
}
