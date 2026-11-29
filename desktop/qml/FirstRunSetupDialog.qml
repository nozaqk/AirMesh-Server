import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Rectangle {
    id: root
    color: "#0d1117"

    ColumnLayout {
        anchors.centerIn: parent
        width: Math.min(parent.width - 48, 460)
        spacing: 16

        Text {
            text: "AirMesh Server Administration"
            color: "#f0f6fc"
            font.pixelSize: 24
            font.weight: Font.Bold
            Layout.alignment: Qt.AlignHCenter
        }

        Text {
            text: !backend.serviceReachable
                  ? "The background AirMesh Server service is not currently reachable over local IPC. You can start the service or inspect offline disk logs below."
                  : (backend.passwordChangeRequired
                     ? "Set a new password for " + backend.adminUsername + " to continue. The default password can only be used once, to sign in."
                     : "Sign in with your Server Administrator credentials. Node account passwords cannot access Server administration.")
            color: "#8b949e"
            wrapMode: Text.WordWrap
            horizontalAlignment: Text.AlignHCenter
            Layout.fillWidth: true
        }

        Rectangle {
            Layout.fillWidth: true
            color: "#161b22"
            border.color: "#30363d"
            border.width: 1
            radius: 10
            implicitHeight: formLayout.implicitHeight + 32

            ColumnLayout {
                id: formLayout
                anchors.fill: parent
                anchors.margins: 16
                spacing: 12

                // Offline Service Recovery Mode (accessible independently of background service!)
                ColumnLayout {
                    visible: !backend.serviceReachable
                    Layout.fillWidth: true
                    spacing: 10

                    Text {
                        text: "OS Service Status: " + backend.osServiceStatus
                        color: "#d29922"
                        font.weight: Font.DemiBold
                    }
                    Text {
                        text: "IPC Endpoint: " + backend.ipcPath
                        color: "#8b949e"
                        font.pixelSize: 11
                        elide: Text.ElideMiddle
                        Layout.fillWidth: true
                    }

                    RowLayout {
                        spacing: 8
                        Button {
                            text: backend.serviceBusy ? "Starting..." : "Start Service"
                            enabled: !backend.serviceBusy
                            onClicked: backend.startBackgroundService()
                        }
                        Button {
                            text: "Retry IPC"
                            enabled: !backend.serviceBusy
                            onClicked: backend.checkServerStatus()
                        }
                        Button {
                            text: "Read Disk Logs"
                            onClicked: backend.loadOfflineDiagnostics()
                        }
                    }

                    // Start the administration window automatically after sign-in.
                    CheckBox {
                        visible: backend.startWithWindowsSupported
                        text: "Start AirMesh Server automatically after sign-in"
                        checked: backend.startWithWindows
                        onToggled: backend.setStartWithWindows(checked)
                    }

                    ScrollView {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 160
                        TextArea {
                            readOnly: true
                            text: backend.offlineDiskLogs.join("\n")
                            color: "#c9d1d9"
                            font.family: "monospace"
                            font.pixelSize: 11
                            background: Rectangle { color: "#0d1117"; radius: 6 }
                        }
                    }
                }

                // Mandatory password change for the built-in default administrator
                ColumnLayout {
                    visible: backend.serviceReachable && backend.passwordChangeRequired
                    Layout.fillWidth: true
                    spacing: 10

                    TextField {
                        id: currentPassField
                        placeholderText: "Current password"
                        echoMode: TextInput.Password
                        Layout.fillWidth: true
                    }
                    TextField {
                        id: newPassField
                        placeholderText: "New password (12+ characters)"
                        echoMode: TextInput.Password
                        Layout.fillWidth: true
                    }
                    TextField {
                        id: confirmPassField
                        placeholderText: "Confirm new password"
                        echoMode: TextInput.Password
                        Layout.fillWidth: true
                        onAccepted: backend.changeAdminPassword(currentPassField.text, newPassField.text)
                    }
                    Text {
                        visible: confirmPassField.text.length > 0 && newPassField.text !== confirmPassField.text
                        text: "The new passwords do not match."
                        color: "#d29922"
                        font.pixelSize: 12
                    }
                    Button {
                        text: "Set New Password"
                        Layout.fillWidth: true
                        enabled: newPassField.text.length > 0 && newPassField.text === confirmPassField.text
                        onClicked: backend.changeAdminPassword(currentPassField.text, newPassField.text)
                    }
                }

                // Returning Administrator Sign-In
                ColumnLayout {
                    visible: backend.serviceReachable && backend.initialized && !backend.passwordChangeRequired
                    Layout.fillWidth: true
                    spacing: 10

                    TextField {
                        id: loginUserField
                        text: "AirMesh.Bit"
                        placeholderText: "Administrator Username"
                        Layout.fillWidth: true
                    }
                    TextField {
                        id: loginPassField
                        placeholderText: "Administrator Password"
                        echoMode: TextInput.Password
                        Layout.fillWidth: true
                        onAccepted: backend.loginAdmin(loginUserField.text, loginPassField.text)
                    }
                    Button {
                        text: "Sign In to Server Dashboard"
                        Layout.fillWidth: true
                        onClicked: backend.loginAdmin(loginUserField.text, loginPassField.text)
                    }
                }

                Text {
                    visible: backend.lastNotice.length > 0 && backend.lastError.length === 0
                    text: backend.lastNotice
                    color: "#3fb950"
                    wrapMode: Text.WordWrap
                    font.pixelSize: 12
                    Layout.fillWidth: true
                }

                Text {
                    visible: backend.lastError.length > 0
                    text: backend.lastError
                    color: "#f85149"
                    wrapMode: Text.WordWrap
                    font.pixelSize: 12
                    Layout.fillWidth: true
                }
            }
        }
    }
}
