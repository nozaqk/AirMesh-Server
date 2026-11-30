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
    readonly property string hotspotPassword: hotspotState.passphrase || ""

    // Broadcasting is not the same as joinable. When the server reports that a phone would
    // hang on "Obtaining IP address", that outranks any "phones can join now" message.
    readonly property var joinProblem: hotspotState.joinProblem || null
    readonly property var joinReasons: joinProblem && joinProblem.reasons ? joinProblem.reasons : []
    // Password is shown by default while broadcasting: the whole point is to hand it to a
    // phone. The eye toggle exists for screen-sharing, not for security theatre.
    property bool passwordVisible: true

    // Live edits. They start empty and only become authoritative once the operator types,
    // so the fields never fight the value that is actually broadcasting.
    property string draftSsid: ""
    property string draftPassword: ""

    readonly property string activeSsid: hotspotState.ssid || ""
    readonly property bool passwordTouched: draftPassword.length > 0
    readonly property bool ssidTouched: draftSsid.length > 0

    // Mirrors checkHotspotPassphrase() on the server: 8-63 printable ASCII characters.
    function printableAscii(s) {
        for (let i = 0; i < s.length; i++) {
            const c = s.charCodeAt(i)
            if (c < 32 || c > 126) return false
        }
        return true
    }
    readonly property string passwordProblem: {
        if (!passwordTouched) return ""
        const n = draftPassword.length
        if (n < 8) return "Use at least 8 characters."
        if (n > 63) return "Use 63 characters or fewer."
        if (!printableAscii(draftPassword)) return "Use letters, numbers and standard symbols only."
        return ""
    }
    readonly property string ssidProblem: {
        if (!ssidTouched) return ""
        if (draftSsid.length > 32) return "Use 32 characters or fewer."
        return ""
    }
    readonly property bool draftValid: passwordProblem.length === 0 && ssidProblem.length === 0

    // The server's status is authoritative. When the broadcast details change, the drafts
    // have served their purpose and must be cleared or the fields keep showing stale input.
    function clearDrafts() {
        draftSsid = ""
        draftPassword = ""
    }
    Connections {
        target: root
        function onHotspotPasswordChanged() { root.clearDrafts() }
        function onActiveSsidChanged() { root.clearDrafts() }
    }
    readonly property bool draftDirty: (root.ssidTouched && draftSsid !== root.activeSsid)
                                      || (root.passwordTouched && draftPassword !== root.hotspotPassword)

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
                                  ? (root.joinReasons.length > 0
                                     ? "Broadcasting “" + (hotspotState.ssid || hotspotCap.ssid || "AirMesh") + "” — but phones cannot get an address yet."
                                     : "Broadcasting “" + (hotspotState.ssid || hotspotCap.ssid || "AirMesh") + "” — phones can join now.")
                                  : (root.canHost
                                     ? "Your Wi-Fi card can broadcast. AirMesh turns it on itself — no Windows Mobile Hotspot step."
                                     : "No Wi-Fi adapter was detected on this PC.")
                            color: (root.hosting && root.joinReasons.length === 0) ? "#4ADE9E" : theme.textMuted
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

                // Controls. A RowLayout, not a grid: the window minimum is wide enough for
                // one line, and a wrapping grid put the buttons on a second row that read as
                // unrelated to the fields.
                RowLayout {
                    Layout.fillWidth: true
                    visible: root.canHost
                    spacing: 8

                    LabeledField {
                        id: ssidField
                        Layout.fillWidth: true
                        Layout.preferredWidth: 220
                        Layout.minimumWidth: 150
                        label: "Network name"
                        placeholder: root.hosting ? root.activeSsid : "AirMesh"
                        iconName: "wifi"
                        text: root.ssidTouched ? root.draftSsid : (root.hosting ? root.activeSsid : "AirMesh")
                        enabled: !root.busy
                        // Alias changes surface on the component itself; guard so the
                        // binding above cannot fight the operator's typing.
                        onTextChanged: if (ssidField.activeFocus) root.draftSsid = ssidField.text
                    }
                    LabeledField {
                        id: hsPassField
                        Layout.fillWidth: true
                        Layout.preferredWidth: 240
                        Layout.minimumWidth: 170
                        // AirMesh ships with its own network, so this is never blank and
                        // never random: it shows the password that is actually in use and
                        // can be replaced at any time.
                        label: root.hosting ? "New password (optional)" : "Password"
                        placeholder: root.hosting ? "Keep current, or type a new one"
                                                 : "AIRMESH123@"
                        iconName: "lock"
                        echoMode: TextInput.Password
                        text: root.draftPassword
                        enabled: !root.busy
                        onTextChanged: if (hsPassField.activeFocus) root.draftPassword = hsPassField.text
                    }
                    AppButton {
                        Layout.alignment: Qt.AlignBottom
                        Layout.preferredWidth: 168
                        text: root.busy ? "Working…"
                              : (root.hosting ? (root.draftDirty ? "Apply changes" : "Restart") : "Start hotspot")
                        variant: "primary"
                        busy: root.busy
                        enabled: !root.busy && root.draftValid
                        onClicked: {
                            if (root.hosting) {
                                backend.updateHotspotCredentials(root.draftSsid, root.draftPassword)
                            } else {
                                backend.startHotspot(ssidField.text, hsPassField.text)
                            }
                        }
                    }
                    AppButton {
                        Layout.alignment: Qt.AlignBottom
                        Layout.preferredWidth: 92
                        text: "Stop"
                        variant: "secondary"
                        enabled: root.hosting && !root.busy
                        onClicked: backend.stopHotspot()
                    }
                }

                // Inline validation: the Apply button disables itself, so say why.
                RowLayout {
                    Layout.fillWidth: true
                    visible: root.canHost && (root.passwordProblem.length > 0 || root.ssidProblem.length > 0)
                    spacing: 8
                    Icon { name: "shield-alert"; size: 13; color: theme.warning }
                    Text {
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        color: theme.warning
                        font.pixelSize: 11
                        text: root.passwordProblem.length > 0 ? root.passwordProblem : root.ssidProblem
                    }
                }

                // ── Join details, shown for as long as it broadcasts ──────────
                Rectangle {
                    Layout.fillWidth: true
                    visible: root.hosting
                    implicitHeight: joinCol.implicitHeight + 26
                    radius: theme.radiusSm
                    color: theme.brandSoft
                    border.width: 1
                    border.color: theme.brandBorder

                    ColumnLayout {
                        id: joinCol
                        anchors.fill: parent
                        anchors.margins: 13
                        spacing: 9

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8
                            Icon { name: "wifi"; size: 13; color: theme.brand }
                            Text {
                                Layout.fillWidth: true
                                text: "Join from a phone"
                                color: theme.textPrimary
                                font.pixelSize: 12
                                font.weight: Font.DemiBold
                            }
                            Text {
                                text: "WPA2/WPA3"
                                color: theme.textMuted
                                font.pixelSize: 10
                            }
                        }

                        GridLayout {
                            Layout.fillWidth: true
                            columns: 2
                            columnSpacing: 18
                            rowSpacing: 6

                            Text { text: "Network"; color: theme.textMuted; font.pixelSize: 11 }
                            Text {
                                text: hotspotState.ssid || "AirMesh"
                                color: theme.textPrimary
                                font.pixelSize: 12
                                font.family: "monospace"
                                Layout.fillWidth: true
                                elide: Text.ElideRight
                            }

                            Text { text: "Password"; color: theme.textMuted; font.pixelSize: 11 }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                TextEdit {
                                    id: passText
                                    Layout.fillWidth: true
                                    readOnly: true
                                    selectByMouse: true
                                    text: root.passwordVisible
                                          ? (root.hotspotPassword.length > 0 ? root.hotspotPassword : "(set when the hotspot starts)")
                                          : "••••••••••••"
                                    color: theme.brandBright
                                    font.pixelSize: 12
                                    font.family: "monospace"
                                    wrapMode: TextEdit.WrapAnywhere
                                    selectionColor: theme.brandDeep
                                }

                                AppButton {
                                    visible: root.hotspotPassword.length > 0
                                    text: root.passwordVisible ? "Hide" : "Show"
                                    variant: "ghost"
                                    implicitHeight: 26
                                    onClicked: root.passwordVisible = !root.passwordVisible
                                }
                            }

                            // A phone that authenticates and then waits forever for an
                            // address cannot reach the server at all. Say why, in the same
                            // panel where the password is handed out.
                            Item {
                                visible: root.joinReasons.length > 0
                                Layout.fillWidth: true
                                Layout.columnSpan: 2
                                implicitHeight: joinProblemCol.implicitHeight

                                ColumnLayout {
                                    id: joinProblemCol
                                    width: parent.width
                                    spacing: 6
                                    Repeater {
                                        model: root.joinReasons
                                        RowLayout {
                                            Layout.fillWidth: true
                                            spacing: 8
                                            Icon { name: "shield-alert"; size: 13; color: theme.warning }
                                            Text {
                                                Layout.fillWidth: true
                                                wrapMode: Text.WordWrap
                                                color: theme.warning
                                                font.pixelSize: 11
                                                text: modelData
                                            }
                                        }
                                    }
                                }
                            }
                        }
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
