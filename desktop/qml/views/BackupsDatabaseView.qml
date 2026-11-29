import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../components"

ScrollView {
    id: root
    readonly property real activeGutter: theme.gutter
    clip: true
    contentWidth: availableWidth

    readonly property var db: backend.databaseStatus || {}
    readonly property var dbStats: db.stats || {}
    readonly property var mig: db.migrations || {}
    readonly property var integrity: db.integrity || {}

    ColumnLayout {
        width: root.availableWidth - activeGutter * 2
        x: theme.gutter
        y: theme.gutter
        spacing: 14

        SectionHeader {
            title: "Backups & Database"
            subtitle: "Consistent online SQLite WAL backups with automated restore integrity verification."
        }

        // ── Database status ─────────────────────────────────────────────────
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: dbRow.implicitHeight + 32
            color: theme.surface
            border.width: 1
            border.color: theme.border
            radius: theme.radiusMd

            RowLayout {
                id: dbRow
                anchors.fill: parent
                anchors.margins: 16
                spacing: 14

                Rectangle {
                    width: 36; height: 36; radius: 9
                    color: theme.accentSoft
                    Icon { anchors.centerIn: parent; name: "database"; size: 18; color: theme.accent }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 4
                    RowLayout {
                        spacing: 8
                        Text {
                            text: "SQLite " + (dbStats.sqliteVersion || "--")
                            color: theme.textPrimary
                            font.pixelSize: 13
                            font.weight: Font.DemiBold
                        }
                        StatusBadge {
                            text: (dbStats.journalMode || "--") + " journal"
                            tone: "accent"
                        }
                        StatusBadge {
                            text: "Schema v" + (mig.currentVersion || 0)
                            tone: "neutral"
                        }
                        StatusBadge {
                            text: root.integrity.ok ? "Integrity OK" : "Check needed"
                            tone: root.integrity.ok ? "ok" : "warn"
                        }
                    }
                    Text {
                        text: db.databasePath || "--"
                        color: theme.textMuted
                        font.family: "monospace"
                        font.pixelSize: 10
                        elide: Text.ElideMiddle
                        Layout.fillWidth: true
                    }
                }

                AppButton {
                    text: "Run integrity check"
                    variant: "secondary"
                    onClicked: backend.runDatabaseIntegrityCheck()
                }
            }
        }

        // ── Create backup ───────────────────────────────────────────────────
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: backupRow.implicitHeight + 32
            color: theme.surface
            border.width: 1
            border.color: theme.border
            radius: theme.radiusMd

            RowLayout {
                id: backupRow
                anchors.fill: parent
                anchors.margins: 16
                spacing: 12

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    Text {
                        text: "Create an encrypted backup"
                        color: theme.textPrimary
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                    }
                    LabeledField {
                        id: backupPassField
                        Layout.fillWidth: true
                        placeholder: "Optional passphrase — 12+ characters for AES-256-GCM"
                        iconName: "lock"
                        echoMode: TextInput.Password
                        onAccepted: backend.createBackup(backupPassField.text)
                    }
                }

                AppButton {
                    text: "Create backup"
                    variant: "primary"
                    iconName: "backups"
                    onClicked: backend.createBackup(backupPassField.text)
                }
            }
        }

        // ── Backup history ──────────────────────────────────────────────────
        RowLayout {
            spacing: 8
            Text {
                text: "Backups"
                color: theme.textPrimary
                font.pixelSize: 14
                font.weight: Font.DemiBold
            }
            StatusBadge { text: String(backend.backups.length); tone: "neutral" }
            Item { Layout.fillWidth: true }
        }

        Text {
            visible: backend.backups.length === 0
            text: "No backups yet. Create one above; it stays on this machine."
            color: theme.textMuted
            font.pixelSize: 12
        }

        Repeater {
            model: backend.backups
            delegate: Rectangle {
                required property var modelData
                Layout.fillWidth: true
                implicitHeight: backupCol.implicitHeight + 28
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
                        Icon { anchors.centerIn: parent; name: "backups"; size: 17; color: theme.textSecondary }
                    }

                    ColumnLayout {
                        id: backupCol
                        Layout.fillWidth: true
                        spacing: 4
                        RowLayout {
                            spacing: 8
                            Text {
                                text: modelData.filename
                                color: theme.textPrimary
                                font.pixelSize: 13
                                font.weight: Font.Medium
                                elide: Text.ElideMiddle
                                Layout.fillWidth: true
                            }
                            StatusBadge {
                                text: modelData.encrypted ? "Encrypted" : "Plain"
                                tone: modelData.encrypted ? "ok" : "warn"
                            }
                            StatusBadge {
                                text: modelData.status
                                tone: modelData.status === "verified" ? "ok" : "neutral"
                            }
                        }
                        Text {
                            text: "Schema v" + modelData.schemaVersion
                                  + "   ·   " + modelData.sizeBytes + " B"
                                  + "   ·   " + (modelData.verificationNotes || modelData.createdAt || "")
                            color: theme.textMuted
                            font.pixelSize: 11
                        }
                    }

                    AppButton {
                        text: "Verify"
                        variant: "secondary"
                        onClicked: backend.verifyBackup(modelData.id, backupPassField.text)
                    }
                }
            }
        }
    }
}
