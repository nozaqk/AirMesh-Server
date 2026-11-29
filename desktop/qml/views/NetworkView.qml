import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../components"

ScrollView {
    id: root
    readonly property real activeGutter: theme.gutter
    clip: true
    contentWidth: availableWidth

    readonly property var net: backend.networkInfo || {}
    readonly property var hotspot: net.hotspot || {}
    readonly property var hotspotCap: hotspot.capability || {}
    readonly property var hotspotState: hotspot.status || {}
    readonly property var ifaces: net.interfaces || {}
    readonly property var vpnProfiles: net.vpnProfiles || []

    // Capable means "this PC has a Wi-Fi card that can broadcast". Deliberately not tied to
    // an Internet connection: AirMesh is built to work with no Internet at all.
    readonly property bool canHost: Boolean(hotspotCap.supported)
    readonly property bool hosting: Boolean(hotspotState.active) || hotspotCap.active === true
    readonly property bool busy: backend.hotspotBusy === true

    ColumnLayout {
        width: root.availableWidth - activeGutter * 2
        x: theme.gutter
        y: theme.gutter
        spacing: 16

        SectionHeader {
            title: "Network & Hotspot"
            subtitle: "Share the Server over your own Wi-Fi. No router, no Internet, no PC setup."
        }

        // ── Primary: AirMesh broadcasts its own Wi-Fi ────────────────────────
        Rectangle {
            Layout.fillWidth: true
            color: theme.surface
            border.width: 1
            border.color: root.canHost ? theme.brandBorder : theme.border
            radius: theme.radiusMd
            implicitHeight: hsCol.implicitHeight + 34

            // Mint edge marks this as the recommended path, matching the app mark.
            Rectangle {
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.topMargin: 1
                anchors.leftMargin: 16
                anchors.rightMargin: 16
                height: 2
                radius: 1
                visible: root.canHost
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0; color: "transparent" }
                    GradientStop { position: 0.4; color: theme.brand }
                    GradientStop { position: 1.0; color: "transparent" }
                }
                opacity: 0.5
            }

            ColumnLayout {
                id: hsCol
                anchors.fill: parent
                anchors.margins: 18
                spacing: 12

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    Rectangle {
                        width: 34; height: 34; radius: 10
                        color: root.hosting ? theme.brandSoft : theme.surfaceRaised
                        border.width: 1
                        border.color: root.hosting ? theme.brandBorder : theme.border
                        Icon {
                            anchors.centerIn: parent
                            name: "wifi"
                            size: 17
                            color: root.hosting ? theme.brand : theme.textSecondary
                        }
                    }

                    ColumnLayout {
                        spacing: 2
                        Layout.fillWidth: true
                        Text {
                            text: "AirMesh Wi-Fi hotspot"
                            color: theme.textPrimary
                            font.pixelSize: 14
                            font.weight: Font.DemiBold
                        }
                        Text {
                            text: root.hosting
                                  ? "Broadcasting “" + (hotspotState.ssid || hotspotCap.ssid || "AirMesh-Local") + "” — phones can join now."
                                  : (root.canHost
                                     ? "Your Wi-Fi card can broadcast. AirMesh turns it on itself — no Windows Mobile Hotspot step."
                                     : "No Wi-Fi adapter was detected on this PC.")
                            color: root.hosting ? "#4ADE9E" : theme.textMuted
                            font.pixelSize: 11
                            wrapMode: Text.WordWrap
                            Layout.fillWidth: true
                        }
                    }

                    StatusBadge {
                        text: root.hosting ? "Broadcasting" : (root.canHost ? "Ready" : "No Wi-Fi card")
                        tone: root.hosting ? "ok" : (root.canHost ? "neutral" : "warn")
                    }
                }

                // Controls. Shown whenever the hardware can host, even before the first
                // start, so the operator never has to leave the app.
                GridLayout {
                    Layout.fillWidth: true
                    visible: root.canHost
                    columns: root.width >= 900 ? 4 : 2
                    columnSpacing: 8
                    rowSpacing: 8

                    LabeledField {
                        id: ssidField
                        Layout.fillWidth: true
                        Layout.preferredWidth: 220
                        Layout.columnSpan: root.width >= 900 ? 1 : 2
                        label: "Network name"
                        placeholder: "AirMesh-Local"
                        iconName: "wifi"
                        text: "AirMesh-Local"
                        enabled: !root.hosting
                    }
                    LabeledField {
                        id: hsPassField
                        Layout.fillWidth: true
                        Layout.preferredWidth: 240
                        Layout.columnSpan: root.width >= 900 ? 1 : 2
                        label: "Password"
                        placeholder: "Leave blank to generate one"
                        iconName: "lock"
                        echoMode: TextInput.Password
                        enabled: !root.hosting
                    }
                    AppButton {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 150
                        Layout.columnSpan: root.width >= 900 ? 1 : 1
                        Layout.alignment: Qt.AlignBottom
                        text: root.busy ? "Starting…" : (root.hosting ? "Restart" : "Start hotspot")
                        variant: "primary"
                        busy: root.busy
                        enabled: !root.busy
                        onClicked: backend.startHotspot(ssidField.text, hsPassField.text)
                    }
                    AppButton {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 110
                        Layout.columnSpan: root.width >= 900 ? 1 : 1
                        Layout.alignment: Qt.AlignBottom
                        text: "Stop"
                        variant: "secondary"
                        enabled: root.hosting && !root.busy
                        onClicked: backend.stopHotspot()
                    }
                }

                // Honest, specific blocker text instead of a vague "Unsupported".
                RowLayout {
                    Layout.fillWidth: true
                    visible: !root.canHost
                    spacing: 8
                    Icon { name: "shield-alert"; size: 14; color: theme.warning }
                    Text {
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        color: theme.textSecondary
                        font.pixelSize: 11
                        text: hotspotCap.reason
                              || "This PC has no Wi-Fi adapter, so it cannot broadcast a network. Connect one, or use a router below."
                    }
                }

                // Guided fallback only for machines where Windows truly refuses.
                ColumnLayout {
                    Layout.fillWidth: true
                    visible: root.canHost && hotspotCap.winrtCapability === "DisabledByPolicy"
                    spacing: 6
                    Text {
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        color: theme.warning
                        font.pixelSize: 11
                        text: "Windows group policy has disabled the hotspot on this PC. An administrator must allow Mobile Hotspot, or use a router below."
                    }
                }
            }
        }

        // ── Reaching the Server from other devices ──────────────────────────
        Rectangle {
            Layout.fillWidth: true
            color: theme.surface
            border.width: 1
            border.color: theme.border
            radius: theme.radiusMd
            implicitHeight: lanCol.implicitHeight + 34

            ColumnLayout {
                id: lanCol
                anchors.fill: parent
                anchors.margins: 18
                spacing: 10

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 9
                    Icon { name: "network"; size: 16; color: theme.textSecondary }
                    Text {
                        text: "Server address"
                        color: theme.textPrimary
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                        Layout.fillWidth: true
                    }
                    StatusBadge {
                        text: "Port 8787"
                        tone: "neutral"
                    }
                }

                Text {
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    color: theme.textMuted
                    font.pixelSize: 11
                    text: "Phones and other computers on the same network open one of these addresses in a browser."
                }

                Repeater {
                    model: ifaces.recommendedLanUrls || []
                    delegate: Rectangle {
                        required property var modelData
                        Layout.fillWidth: true
                        implicitHeight: 44
                        radius: theme.radiusSm
                        color: theme.surfaceRaised
                        border.width: 1
                        border.color: theme.border

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 12
                            anchors.rightMargin: 12
                            spacing: 10
                            StatusBadge { text: modelData.interface; tone: "neutral" }
                            Text {
                                text: modelData.url
                                color: theme.accent
                                font.family: "monospace"
                                font.pixelSize: 12
                                Layout.fillWidth: true
                            }
                            Text {
                                text: modelData.interfaceKind || "LAN"
                                color: theme.textMuted
                                font.pixelSize: 10
                            }
                        }
                    }
                }

                Text {
                    Layout.fillWidth: true
                    visible: (ifaces.recommendedLanUrls || []).length === 0
                    wrapMode: Text.WordWrap
                    color: theme.textMuted
                    font.pixelSize: 11
                    text: "No LAN address yet. Start the hotspot above, or connect this PC to a router with an Ethernet cable."
                }

                Text {
                    visible: Boolean(ifaces.publicExposureWarning)
                    text: "Security warning: " + (ifaces.publicExposureWarning || "")
                    color: theme.warning
                    font.pixelSize: 11
                    wrapMode: Text.WordWrap
                    Layout.fillWidth: true
                }
            }
        }

        // ── Multi-location VPN / private links ──────────────────────────────
        Rectangle {
            Layout.fillWidth: true
            color: theme.surface
            border.width: 1
            border.color: theme.border
            radius: theme.radiusMd
            implicitHeight: vpnCol.implicitHeight + 34

            ColumnLayout {
                id: vpnCol
                anchors.fill: parent
                anchors.margins: 18
                spacing: 10

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 9
                    Icon { name: "security"; size: 16; color: theme.textSecondary }
                    Text {
                        text: "Multi-location VPN / private links"
                        color: theme.textPrimary
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                        Layout.fillWidth: true
                    }
                    StatusBadge { text: String(vpnProfiles.length); tone: "neutral" }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    LabeledField {
                        id: vpnName
                        Layout.preferredWidth: 180
                        placeholder: "Profile name"
                    }
                    LabeledField {
                        id: vpnHost
                        Layout.fillWidth: true
                        placeholder: "VPN IP or private DNS"
                        iconName: "network"
                    }
                    LabeledField {
                        id: vpnPort
                        Layout.preferredWidth: 100
                        placeholder: "Port"
                    }
                    AppButton {
                        text: "Add profile"
                        variant: "secondary"
                        iconName: "plus"
                        onClicked: backend.createVpnProfile(vpnName.text, "wireguard", vpnHost.text,
                                                            parseInt(vpnPort.text || "8787"), vpnHost.text)
                    }
                }

                Text {
                    visible: vpnProfiles.length === 0
                    text: "No profiles yet. Add one to reach this Server across sites."
                    color: theme.textMuted
                    font.pixelSize: 11
                }

                Repeater {
                    model: vpnProfiles
                    delegate: Rectangle {
                        required property var modelData
                        Layout.fillWidth: true
                        implicitHeight: 44
                        radius: theme.radiusSm
                        color: theme.surfaceRaised
                        border.width: 1
                        border.color: theme.border

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 12
                            anchors.rightMargin: 8
                            spacing: 10
                            Text {
                                text: modelData.name + "  ·  " + modelData.provider
                                color: theme.textPrimary
                                font.pixelSize: 12
                                Layout.fillWidth: true
                            }
                            Text {
                                text: modelData.endpointHost + ":" + modelData.endpointPort
                                color: theme.textMuted
                                font.family: "monospace"
                                font.pixelSize: 11
                            }
                            AppButton {
                                text: "Remove"
                                variant: "ghost"
                                onClicked: backend.deleteVpnProfile(modelData.id)
                            }
                        }
                    }
                }
            }
        }
    }
}
