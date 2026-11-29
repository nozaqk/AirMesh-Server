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

    ColumnLayout {
        width: root.availableWidth - activeGutter * 2
        x: theme.gutter
        y: theme.gutter
        spacing: 16

        SectionHeader {
            title: "Network & Hotspot"
            subtitle: "Local communication operates independently of Internet availability."
        }

        // ── Mode 1: hosted Wi-Fi hotspot ────────────────────────────────────
        Rectangle {
            Layout.fillWidth: true
            color: theme.surface
            border.width: 1
            border.color: theme.border
            radius: theme.radiusMd
            implicitHeight: hsCol.implicitHeight + 32

            ColumnLayout {
                id: hsCol
                anchors.fill: parent
                anchors.margins: 16
                spacing: 10

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 9
                    Icon { name: "wifi"; size: 16; color: theme.textSecondary }
                    Text {
                        text: "Direct computer Wi-Fi hotspot"
                        color: theme.textPrimary
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                        Layout.fillWidth: true
                    }
                    StatusBadge {
                        text: hotspotState.active ? "Active" : (hotspotCap.supported ? "Capable" : "Unsupported")
                        tone: hotspotState.active ? "ok" : (hotspotCap.supported ? "warn" : "neutral")
                    }
                }

                Text {
                    text: hotspotCap.supported
                          ? "Adapter: " + (hotspotCap.adapter || "--") + "   ·   " + (hotspotCap.permissionNote || "Ready")
                          : "Unavailable: " + (hotspotCap.reason || "Hardware or OS does not expose programmatic AP hosting.")
                    color: theme.textMuted
                    font.pixelSize: 11
                    wrapMode: Text.WordWrap
                    Layout.fillWidth: true
                }

                RowLayout {
                    visible: Boolean(hotspotCap.supported)
                    Layout.fillWidth: true
                    spacing: 8
                    LabeledField {
                        id: ssidField
                        Layout.preferredWidth: 210
                        placeholder: "SSID"
                        iconName: "wifi"
                        text: "AirMesh-Local"
                    }
                    LabeledField {
                        id: hsPassField
                        Layout.fillWidth: true
                        placeholder: "WPA2/WPA3 passphrase (auto if blank)"
                        iconName: "lock"
                        echoMode: TextInput.Password
                    }
                    AppButton {
                        text: "Start hotspot"
                        variant: "primary"
                        enabled: !hotspotState.active
                        onClicked: backend.startHotspot(ssidField.text, hsPassField.text)
                    }
                    AppButton {
                        text: "Stop"
                        variant: "secondary"
                        enabled: Boolean(hotspotState.active)
                        onClicked: backend.stopHotspot()
                    }
                }
            }
        }

        // ── Mode 2: router / Ethernet LAN ───────────────────────────────────
        Rectangle {
            Layout.fillWidth: true
            color: theme.surface
            border.width: 1
            border.color: theme.border
            radius: theme.radiusMd
            implicitHeight: lanCol.implicitHeight + 32

            ColumnLayout {
                id: lanCol
                anchors.fill: parent
                anchors.margins: 16
                spacing: 10

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 9
                    Icon { name: "network"; size: 16; color: theme.textSecondary }
                    Text {
                        text: "Router / Ethernet LAN endpoints"
                        color: theme.textPrimary
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                        Layout.fillWidth: true
                    }
                }

                Repeater {
                    model: ifaces.recommendedLanUrls || []
                    delegate: RowLayout {
                        required property var modelData
                        spacing: 10
                        StatusBadge { text: modelData.interface; tone: "neutral" }
                        Text {
                            text: modelData.url
                            color: theme.accent
                            font.family: "monospace"
                            font.pixelSize: 12
                            Layout.fillWidth: true
                        }
                    }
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

        // ── Mode 3: VPN profiles ────────────────────────────────────────────
        Rectangle {
            Layout.fillWidth: true
            color: theme.surface
            border.width: 1
            border.color: theme.border
            radius: theme.radiusMd
            implicitHeight: vpnCol.implicitHeight + 32

            ColumnLayout {
                id: vpnCol
                anchors.fill: parent
                anchors.margins: 16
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
                        Layout.preferredWidth: 170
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
