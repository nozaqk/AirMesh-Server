import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "components"

// Sign-in / first-run gate. Two panes on wide windows: brand panel on the left, form on
// the right. The offline service-recovery panel is preserved verbatim in behaviour.
Rectangle {
    id: root
    color: theme.bg

    readonly property bool wide: width >= 900

    Row {
        anchors.fill: parent
        spacing: 0

        // ── Brand panel ─────────────────────────────────────────────────────
        Rectangle {
            width: root.wide ? parent.width * 0.42 : 0
            height: parent.height
            visible: root.wide
            color: theme.sidebar

            Rectangle {
                width: 1
                height: parent.height
                anchors.right: parent.right
                color: theme.border
            }

            // Brand glow, sampled from the mint/emerald app mark.
            Rectangle {
                width: 460; height: 460
                radius: 230
                x: -170; y: -170
                color: theme.brand
                opacity: 0.06
            }
            Rectangle {
                width: 340; height: 340
                radius: 170
                x: 90; y: 400
                color: theme.brandDeep
                opacity: 0.05
            }

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 44
                spacing: 0

                BrandMark { markSize: 36; titleSize: 19 }

                Item { Layout.fillHeight: true }

                // The oversized mark carries the panel, so the empty lower half reads as
                // deliberate brand artwork instead of missing content.
                Item {
                    id: markStage
                    Layout.fillWidth: true
                    Layout.preferredHeight: Math.min(parent.height * 0.3, 180)
                    Layout.bottomMargin: 18

                    readonly property real mark: Math.min(width, height) * 0.92

                    Image {
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.verticalCenter: parent.verticalCenter
                        width: markStage.mark
                        height: markStage.mark
                        source: "qrc:/icons/airmesh-mark.png"
                        sourceSize.width: 512
                        sourceSize.height: 512
                        fillMode: Image.PreserveAspectFit
                        smooth: true
                        mipmap: true
                    }
                    // Soft mint echo behind the mark.
                    Rectangle {
                        anchors.centerIn: parent
                        width: markStage.mark * 1.12
                        height: markStage.mark * 1.12
                        radius: width / 2
                        color: theme.brand
                        opacity: 0.05
                        z: -1
                    }
                }

                ColumnLayout {
                    spacing: 16
                    Layout.fillWidth: true

                    Text {
                        text: "Server\nadministration"
                        color: theme.textPrimary
                        font.pixelSize: 34
                        font.weight: Font.Bold
                        lineHeight: 1.1
                        Layout.fillWidth: true
                    }
                    Text {
                        text: "Manage nodes, devices, sessions, mesh networking and encrypted backups from one place — even when the internet is down."
                        color: theme.textSecondary
                        font.pixelSize: 13
                        lineHeight: 1.5
                        wrapMode: Text.WordWrap
                        Layout.fillWidth: true
                    }

                    Flow {
                        Layout.topMargin: 6
                        Layout.fillWidth: true
                        spacing: 8
                        Repeater {
                            model: [
                                { t: "Offline capable", i: "wifi" },
                                { t: "Encrypted backups", i: "lock" },
                                { t: "Local IPC", i: "shield-alert" }
                            ]
                            delegate: Rectangle {
                                required property var modelData
                                implicitHeight: 28
                                implicitWidth: chipRow.implicitWidth + 22
                                radius: 14
                                color: theme.surfaceRaised
                                border.width: 1
                                border.color: theme.border
                                RowLayout {
                                    id: chipRow
                                    anchors.centerIn: parent
                                    spacing: 6
                                    Icon { name: modelData.i; size: 13; color: theme.textSecondary }
                                    Text {
                                        text: modelData.t
                                        color: theme.textSecondary
                                        font.pixelSize: 11
                                    }
                                }
                            }
                        }
                    }
                }

                Text {
                    text: "AirMesh Server · Local administrator console"
                    color: theme.textMuted
                    font.pixelSize: 10
                }
            }
        }

        // ── Form panel: the card sits dead centre of the available space ──────
        Item {
            width: root.wide ? parent.width * 0.58 : parent.width
            height: parent.height

            Flickable {
                anchors.fill: parent
                contentWidth: width
                // Symmetric padding: equal top and bottom means the card is optically as
                // well as mathematically centered, and it scrolls once the window is short.
                contentHeight: formColumn.height + 96
                clip: true
                boundsBehavior: Flickable.StopAtBounds

                ColumnLayout {
                    id: formColumn
                    width: Math.min(parent.width - 56, 392)
                    x: (parent.width - width) / 2
                    y: Math.max(48, (parent.height - height) / 2)
                    spacing: 0

                    // The card is centered and self-contained: the brand lockup sits above
                    // it on every window size, so the form never looks stranded.
                    BrandMark {
                        Layout.alignment: Qt.AlignHCenter
                        Layout.bottomMargin: 22
                        markSize: 52
                        titleSize: 23
                        showSubtitle: false
                    }

                    Text {
                        text: backend.passwordChangeRequired ? "Set a new password"
                            : (!backend.serviceReachable ? "Service offline" : "Sign in")
                        color: theme.textPrimary
                        font.pixelSize: 24
                        font.weight: Font.Bold
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignHCenter
                    }

                    Text {
                        Layout.topMargin: 6
                        Layout.bottomMargin: 20
                        Layout.preferredWidth: 340
                        Layout.alignment: Qt.AlignHCenter
                        horizontalAlignment: Text.AlignHCenter
                        text: !backend.serviceReachable
                              ? "The background service is not reachable over local IPC. Start it below, or inspect the offline logs."
                              : (backend.passwordChangeRequired
                                 ? "The built-in default password for " + backend.adminUsername + " can only be used once. Choose a new one to continue."
                                 : "Enter your Server Administrator credentials. Node account passwords cannot access Server administration.")
                        color: theme.textSecondary
                        wrapMode: Text.WordWrap
                        lineHeight: 1.4
                        font.pixelSize: 13
                        Layout.fillWidth: true
                    }

                    // ── Form card ───────────────────────────────────────────
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: formLayout.implicitHeight + 44
                        color: theme.surface
                        border.width: 1
                        border.color: theme.borderStrong
                        radius: theme.radiusLg

                        // Thin mint edge on top ties the card to the brand mark.
                        Rectangle {
                            anchors.top: parent.top
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.margins: 1
                            height: 2
                            radius: 1
                            gradient: Gradient {
                                orientation: Gradient.Horizontal
                                GradientStop { position: 0.0; color: "transparent" }
                                GradientStop { position: 0.5; color: theme.brand }
                                GradientStop { position: 1.0; color: "transparent" }
                            }
                            opacity: 0.55
                        }

                        ColumnLayout {
                            id: formLayout
                            anchors.fill: parent
                            anchors.margins: 20
                            spacing: 14

                            // ── Offline recovery ────────────────────────────
                            ColumnLayout {
                                visible: !backend.serviceReachable
                                Layout.fillWidth: true
                                spacing: 12

                                Rectangle {
                                    Layout.fillWidth: true
                                    implicitHeight: 38
                                    radius: theme.radiusSm
                                    color: theme.warningSoft
                                    border.width: 1
                                    border.color: "#4A3A12"
                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 11
                                        anchors.rightMargin: 11
                                        spacing: 8
                                        Icon { name: "shield-alert"; size: 14; color: theme.warning }
                                        Text {
                                            text: "OS service status: " + backend.osServiceStatus
                                            color: "#E3B341"
                                            font.pixelSize: 12
                                            font.weight: Font.Medium
                                            Layout.fillWidth: true
                                            elide: Text.ElideRight
                                        }
                                    }
                                }

                                Text {
                                    text: backend.ipcPath
                                    color: theme.textMuted
                                    font.pixelSize: 10
                                    font.family: "monospace"
                                    elide: Text.ElideMiddle
                                    Layout.fillWidth: true
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 8
                                    AppButton {
                                        Layout.fillWidth: true
                                        variant: "primary"
                                        text: backend.serviceBusy ? "Starting…" : "Start service"
                                        busy: backend.serviceBusy
                                        enabled: !backend.serviceBusy
                                        onClicked: backend.startBackgroundService()
                                    }
                                    AppButton {
                                        text: "Retry"
                                        enabled: !backend.serviceBusy
                                        onClicked: backend.checkServerStatus()
                                    }
                                    AppButton {
                                        text: "Logs"
                                        enabled: !backend.serviceBusy
                                        onClicked: backend.loadOfflineDiagnostics()
                                    }
                                }

                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 170
                                    radius: theme.radiusSm
                                    color: theme.bg
                                    border.width: 1
                                    border.color: theme.border

                                    ScrollView {
                                        anchors.fill: parent
                                        anchors.margins: 8
                                        TextArea {
                                            readOnly: true
                                            text: backend.offlineDiskLogs.join("\n")
                                            color: theme.textSecondary
                                            font.family: "monospace"
                                            font.pixelSize: 10
                                            background: Item {}
                                        }
                                    }
                                }
                            }

                            // ── Mandatory password change ───────────────────
                            ColumnLayout {
                                visible: backend.serviceReachable && backend.passwordChangeRequired
                                Layout.fillWidth: true
                                spacing: 12

                                LabeledField {
                                    id: currentPassField
                                    Layout.fillWidth: true
                                    label: "Current password"
                                    placeholder: "Default password"
                                    iconName: "lock"
                                    echoMode: TextInput.Password
                                }
                                LabeledField {
                                    id: newPassField
                                    Layout.fillWidth: true
                                    label: "New password"
                                    placeholder: "At least 12 characters"
                                    iconName: "lock"
                                    echoMode: TextInput.Password
                                }
                                LabeledField {
                                    id: confirmPassField
                                    Layout.fillWidth: true
                                    label: "Confirm new password"
                                    placeholder: "Repeat the new password"
                                    iconName: "lock"
                                    echoMode: TextInput.Password
                                    onAccepted: {
                                        if (newPassField.text.length > 0 && newPassField.text === confirmPassField.text)
                                            backend.changeAdminPassword(currentPassField.text, newPassField.text)
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 7
                                    visible: confirmPassField.text.length > 0
                                    Icon {
                                        name: newPassField.text === confirmPassField.text ? "check" : "shield-alert"
                                        size: 13
                                        color: newPassField.text === confirmPassField.text ? theme.success : theme.warning
                                    }
                                    Text {
                                        text: newPassField.text === confirmPassField.text
                                              ? "Passwords match"
                                              : "The new passwords do not match"
                                        color: newPassField.text === confirmPassField.text ? theme.success : theme.warning
                                        font.pixelSize: 11
                                    }
                                }

                                AppButton {
                                    Layout.fillWidth: true
                                    Layout.topMargin: 2
                                    variant: "primary"
                                    text: "Set new password"
                                    implicitHeight: 40
                                    enabled: newPassField.text.length > 0 && newPassField.text === confirmPassField.text
                                    onClicked: backend.changeAdminPassword(currentPassField.text, newPassField.text)
                                }
                            }

                            // ── Sign in ─────────────────────────────────────
                            ColumnLayout {
                                visible: backend.serviceReachable && backend.initialized && !backend.passwordChangeRequired
                                Layout.fillWidth: true
                                spacing: 12

                                LabeledField {
                                    id: loginUserField
                                    Layout.fillWidth: true
                                    label: "Administrator"
                                    placeholder: "Username"
                                    iconName: "user"
                                    text: "AirMesh.Bit"
                                }
                                LabeledField {
                                    id: loginPassField
                                    Layout.fillWidth: true
                                    label: "Password"
                                    placeholder: "Password"
                                    iconName: "lock"
                                    echoMode: TextInput.Password
                                    onAccepted: backend.loginAdmin(loginUserField.text, loginPassField.text)
                                }
                                AppButton {
                                    Layout.fillWidth: true
                                    Layout.topMargin: 2
                                    variant: "primary"
                                    text: "Sign in to dashboard"
                                    implicitHeight: 40
                                    onClicked: backend.loginAdmin(loginUserField.text, loginPassField.text)
                                }
                            }

                            // ── Feedback ────────────────────────────────────
                            Rectangle {
                                visible: backend.lastError.length > 0
                                Layout.fillWidth: true
                                implicitHeight: errorText.implicitHeight + 18
                                radius: theme.radiusSm
                                color: theme.dangerSoft
                                border.width: 1
                                border.color: "#4A1F1F"
                                RowLayout {
                                    anchors.fill: parent
                                    anchors.margins: 9
                                    spacing: 8
                                    Icon { name: "shield-alert"; size: 14; color: theme.danger; Layout.alignment: Qt.AlignTop }
                                    Text {
                                        id: errorText
                                        text: backend.lastError
                                        color: "#FF7B72"
                                        wrapMode: Text.WordWrap
                                        font.pixelSize: 12
                                        Layout.fillWidth: true
                                    }
                                }
                            }

                            Rectangle {
                                visible: backend.lastNotice.length > 0 && backend.lastError.length === 0
                                Layout.fillWidth: true
                                implicitHeight: noticeText.implicitHeight + 18
                                radius: theme.radiusSm
                                color: theme.successSoft
                                border.width: 1
                                border.color: "#1B4630"
                                RowLayout {
                                    anchors.fill: parent
                                    anchors.margins: 9
                                    spacing: 8
                                    Icon { name: "check"; size: 14; color: theme.success; Layout.alignment: Qt.AlignTop }
                                    Text {
                                        id: noticeText
                                        text: backend.lastNotice
                                        color: "#57CA74"
                                        wrapMode: Text.WordWrap
                                        font.pixelSize: 12
                                        Layout.fillWidth: true
                                    }
                                }
                            }
                        }

                        // Thin mint edge along the top of the card: brand cue, drawn last
                        // so it sits above the card body rather than under the content.
                        Rectangle {
                            anchors.top: parent.top
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.topMargin: 1
                            anchors.leftMargin: 14
                            anchors.rightMargin: 14
                            height: 2
                            radius: 1
                            gradient: Gradient {
                                orientation: Gradient.Horizontal
                                GradientStop { position: 0.0; color: "transparent" }
                                GradientStop { position: 0.5; color: theme.brand }
                                GradientStop { position: 1.0; color: "transparent" }
                            }
                            opacity: 0.6
                        }
                    }

                    Item { Layout.preferredHeight: 14 }

                    Text {
                        Layout.fillWidth: true
                        text: "Traffic to this console stays on this machine over local IPC."
                        color: theme.textMuted
                        font.pixelSize: 10
                        horizontalAlignment: Text.AlignHCenter
                    }
                }
            }
        }
    }
}
