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
            title: "Logs & Audit"
            subtitle: "Passwords, recovery keys, bearer tokens, and message bodies are automatically redacted."
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            ComboBox {
                id: levelFilter
                implicitWidth: 130
                model: ["all", "info", "warn", "error"]
                onCurrentTextChanged: backend.refreshLogs(currentText, logSearch.text)
            }

            LabeledField {
                id: logSearch
                Layout.fillWidth: true
                placeholder: "Filter logs by message or component…"
                iconName: "search"
                onAccepted: backend.refreshLogs(levelFilter.currentText, logSearch.text)
            }

            AppButton {
                text: "Filter"
                variant: "secondary"
                onClicked: backend.refreshLogs(levelFilter.currentText, logSearch.text)
            }
        }

        // ── Service log ─────────────────────────────────────────────────────
        RowLayout {
            spacing: 8
            Text {
                text: "Service log"
                color: theme.textPrimary
                font.pixelSize: 14
                font.weight: Font.DemiBold
            }
            StatusBadge { text: String(backend.logs.length); tone: "neutral" }
            Item { Layout.fillWidth: true }
        }

        Rectangle {
            Layout.fillWidth: true
            implicitHeight: Math.max(120, serviceList.contentHeight + 12)
            color: theme.surface
            border.width: 1
            border.color: theme.border
            radius: theme.radiusMd

            ListView {
                id: serviceList
                anchors.fill: parent
                anchors.margins: 6
                clip: true
                spacing: 2
                model: backend.logs
                interactive: false

                delegate: Rectangle {
                    required property var modelData
                    width: serviceList.width
                    height: 34
                    radius: theme.radiusSm
                    color: rowHover.containsMouse ? theme.surfaceHover : "transparent"

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        spacing: 10

                        StatusBadge {
                            text: modelData.level || "info"
                            tone: modelData.level === "error" ? "danger"
                                  : (modelData.level === "warn" ? "warn" : "neutral")
                        }
                        Text {
                            text: modelData.timestamp || ""
                            color: theme.textMuted
                            font.family: "monospace"
                            font.pixelSize: 10
                        }
                        Text {
                            text: (modelData.component || "") + "  " + (modelData.message || "")
                            color: theme.textSecondary
                            font.family: "monospace"
                            font.pixelSize: 11
                            elide: Text.ElideRight
                            Layout.fillWidth: true
                        }
                    }

                    MouseArea {
                        id: rowHover
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.NoButton
                    }
                }
            }
        }

        // ── Audit log ───────────────────────────────────────────────────────
        RowLayout {
            spacing: 8
            Text {
                text: "Security & administrative audit"
                color: theme.textPrimary
                font.pixelSize: 14
                font.weight: Font.DemiBold
            }
            StatusBadge { text: String(backend.auditEvents.length); tone: "neutral" }
            Item { Layout.fillWidth: true }
        }

        Repeater {
            model: backend.auditEvents
            delegate: Rectangle {
                required property var modelData
                Layout.fillWidth: true
                implicitHeight: 32
                radius: theme.radiusSm
                color: modelData.outcome === "success" ? "transparent" : theme.dangerSoft

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    spacing: 10

                    StatusBadge {
                        text: modelData.outcome || "ok"
                        tone: modelData.outcome === "success" ? "ok" : "danger"
                    }
                    Text {
                        text: modelData.occurredAt || ""
                        color: theme.textMuted
                        font.family: "monospace"
                        font.pixelSize: 10
                    }
                    Text {
                        text: (modelData.action || "")
                              + "   " + (modelData.actorType || "") + ":" + (modelData.actorId || "anon")
                        color: theme.textSecondary
                        font.family: "monospace"
                        font.pixelSize: 11
                        elide: Text.ElideRight
                        Layout.fillWidth: true
                    }
                }
            }
        }
    }
}
