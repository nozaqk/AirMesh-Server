import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "components"
import "views"

ApplicationWindow {
    id: win
    visible: true
    width: 1280
    height: 840
    minimumWidth: 980
    minimumHeight: 660
    title: "AirMesh Server"
    color: theme.bg

    property int currentTab: 0
    // Set only by the --screenshot review mode; -1 means "no override".
    property int previewTabIndex: typeof previewTab !== "undefined" ? previewTab : -1

    Component.onCompleted: {
        if (previewTabIndex >= 0) currentTab = previewTabIndex
        // Screenshot review only: show the rail without a click.
        if (typeof previewRail !== "undefined" && previewRail) railOpen = true
    }
    // Rail auto-hides on narrow windows; the pin keeps it docked.
    property bool railPinned: false
    property bool railOpen: false
    readonly property bool railDocked: railPinned && width >= 1040

    readonly property var navTitles: [
        "Overview",
        "Nodes",
        "Devices & Sessions",
        "Network & Hotspot",
        "Logs & Audit",
        "Security",
        "Backups & Database",
        "Settings & Updates"
    ]

    function openRail() { railOpen = true }
    function closeRail() { if (!railDocked) railOpen = false }
    function toggleRail() {
        if (railDocked) { railPinned = false; railOpen = false }
        else { railOpen = !railOpen }
    }

    // First-run setup / admin login / offline diagnostics gate
    FirstRunSetupDialog {
        anchors.fill: parent
        // Screenshot review of the dashboard itself must not need real credentials; the
        // login gate is captured by pointing the screenshot at tab 0 with auth off.
        visible: !backend.authenticated && (win.previewTabIndex < 0)
    }

    Dialog {
        id: stopServerDialog
        modal: true
        anchors.centerIn: parent
        width: 460
        padding: 0
        title: ""

        background: Rectangle {
            color: theme.surface
            radius: theme.radiusLg
            border.width: 1
            border.color: theme.borderStrong
        }

        contentItem: ColumnLayout {
            spacing: 0
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 1
                color: "transparent"
            }
            ColumnLayout {
                Layout.fillWidth: true
                Layout.margins: 24
                spacing: 12

                RowLayout {
                    spacing: 10
                    Rectangle {
                        width: 32; height: 32; radius: 9
                        color: theme.dangerSoft
                        Icon { anchors.centerIn: parent; name: "stop"; size: 16; color: theme.danger }
                    }
                    Text {
                        text: "Stop AirMesh Server?"
                        color: theme.textPrimary
                        font.pixelSize: 16
                        font.weight: Font.DemiBold
                        Layout.fillWidth: true
                    }
                }

                Text {
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    color: theme.textSecondary
                    font.pixelSize: 13
                    lineHeight: 1.35
                    text: "Stopping the Server disconnects connected AirMesh clients and interrupts local messaging until the background service is started again. The dashboard can stay open. Are you sure?"
                }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.topMargin: 6
                    spacing: 8
                    Item { Layout.fillWidth: true }
                    AppButton {
                        text: "Cancel"
                        variant: "secondary"
                        onClicked: stopServerDialog.close()
                    }
                    AppButton {
                        text: "Stop Server"
                        variant: "danger"
                        iconName: "stop"
                        onClicked: { stopServerDialog.close(); backend.stopBackgroundService() }
                    }
                }
            }
        }
    }

    // ── Authenticated dashboard ──────────────────────────────────────────────
    Item {
        anchors.fill: parent
        visible: backend.authenticated

        // Rail sits underneath the scrim so a click outside closes it.
        NavRail {
            id: rail
            height: parent.height
            // Off-canvas when hidden, flush when open or docked.
            x: railDocked ? 0 : (win.railOpen ? 0 : -width)
            y: 0
            z: 2
            currentIndex: win.currentTab
            pinned: win.railPinned
            serviceOnline: backend.serviceReachable
            adminName: backend.adminUsername
            Behavior on x { NumberAnimation { duration: 190; easing.type: Easing.OutCubic } }
            onNavigate: function(index) { win.currentTab = index; win.closeRail() }
            onSignOut: backend.logoutAdmin()
            onRestartService: backend.restartBackgroundService()
            onStopService: stopServerDialog.open()
            onTogglePin: {
                if (win.railPinned) { win.railPinned = false }
                else { win.railPinned = true }
                win.railOpen = win.railPinned
            }
        }

        // Dismiss layer for the overlay rail.
        MouseArea {
            anchors.fill: parent
            anchors.leftMargin: win.railDocked ? rail.width : 0
            visible: win.railOpen && !win.railDocked
            z: 1
            Rectangle {
                anchors.fill: parent
                color: "#000000"
                opacity: 0.45
            }
            onClicked: win.closeRail()
        }

        // ── Workspace ───────────────────────────────────────────────────────
        Item {
            id: workspace
            anchors.fill: parent
            // Docked rail pushes the content; an overlay does not.
            anchors.leftMargin: win.railDocked ? rail.width : 0
            z: 0

            ColumnLayout {
                anchors.fill: parent
                spacing: 0

                // Top bar
                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: theme.topBarHeight
                    color: theme.surface
                    z: 3

                    Rectangle {
                        anchors.bottom: parent.bottom
                        width: parent.width
                        height: 1
                        color: theme.border
                    }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 14
                        anchors.rightMargin: 18
                        spacing: 12

                        // Menu / rail toggle
                        Item {
                            width: 34
                            height: 34
                            Icon {
                                anchors.centerIn: parent
                                name: "menu"
                                size: 18
                                color: toggleArea.containsMouse ? theme.textPrimary : theme.textSecondary
                            }
                            Rectangle {
                                anchors.fill: parent
                                radius: theme.radiusSm
                                color: toggleArea.containsMouse ? theme.surfaceHover : "transparent"
                                border.width: toggleArea.containsMouse ? 1 : 0
                                border.color: theme.border
                            }
                            MouseArea {
                                id: toggleArea
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: win.toggleRail()
                            }
                        }

                        Text {
                            text: win.navTitles[win.currentTab]
                            color: theme.textPrimary
                            font.pixelSize: 15
                            font.weight: Font.DemiBold
                        }

                        Item { Layout.fillWidth: true }

                        // Inline status pill
                        Rectangle {
                            implicitHeight: 26
                            implicitWidth: statusRow.implicitWidth + 22
                            radius: 13
                            color: backend.serviceReachable ? theme.successSoft : theme.dangerSoft
                            border.width: 1
                            border.color: backend.serviceReachable ? "#1B4630" : "#4A1F1F"

                            RowLayout {
                                id: statusRow
                                anchors.centerIn: parent
                                spacing: 7
                                Rectangle {
                                    width: 6; height: 6; radius: 3
                                    color: backend.serviceReachable ? theme.success : theme.danger
                                }
                                Text {
                                    text: backend.serviceReachable ? "Online" : "Offline"
                                    color: backend.serviceReachable ? "#57CA74" : "#FF7B72"
                                    font.pixelSize: 11
                                    font.weight: Font.Medium
                                }
                            }
                        }

                        // Signed-in identity
                        Rectangle {
                            implicitHeight: 30
                            implicitWidth: identityRow.implicitWidth + 20
                            radius: 15
                            color: theme.surfaceRaised
                            border.width: 1
                            border.color: theme.border

                            RowLayout {
                                id: identityRow
                                anchors.centerIn: parent
                                spacing: 7
                                Icon { name: "user"; size: 13; color: theme.textSecondary }
                                Text {
                                    text: backend.adminUsername.length > 0 ? backend.adminUsername : "Administrator"
                                    color: theme.textSecondary
                                    font.pixelSize: 11
                                }
                            }
                        }

                        AppButton {
                            text: "Refresh"
                            variant: "secondary"
                            iconName: "refresh"
                            implicitHeight: 32
                            onClicked: backend.refreshAll()
                        }
                    }
                }

                // Notice / error strip
                Rectangle {
                    Layout.fillWidth: true
                    visible: backend.lastError.length > 0 || backend.lastNotice.length > 0
                    implicitHeight: 40
                    color: backend.lastError.length > 0 ? theme.dangerSoft : theme.successSoft

                    Rectangle {
                        anchors.bottom: parent.bottom
                        width: parent.width
                        height: 1
                        color: backend.lastError.length > 0 ? "#4A1F1F" : "#1B4630"
                    }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 18
                        anchors.rightMargin: 18
                        spacing: 10
                        Icon {
                            name: backend.lastError.length > 0 ? "shield-alert" : "check"
                            size: 15
                            color: backend.lastError.length > 0 ? theme.danger : theme.success
                        }
                        Text {
                            text: backend.lastError.length > 0 ? backend.lastError : backend.lastNotice
                            color: backend.lastError.length > 0 ? "#FF7B72" : "#57CA74"
                            font.pixelSize: 12
                            elide: Text.ElideRight
                            Layout.fillWidth: true
                        }
                        Item {
                            width: 22; height: 22
                            Icon {
                                anchors.centerIn: parent
                                name: "close"
                                size: 12
                                color: backend.lastError.length > 0 ? "#FF7B72" : "#57CA74"
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: backend.dismissMessages()
                            }
                        }
                    }
                }

                StackLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    currentIndex: win.currentTab

                    OverviewView {}
                    NodesView {}
                    DevicesSessionsView {}
                    NetworkView {}
                    ActivityLogsView {}
                    SecurityView {}
                    BackupsDatabaseView {}
                    SettingsUpdatesView {}
                }
            }
        }
    }

    // Keyboard: Ctrl+B toggles the rail, Esc closes it.
    Shortcut {
        sequence: "Ctrl+B"
        onActivated: win.toggleRail()
    }
    Shortcut {
        sequence: "Esc"
        enabled: win.railOpen && !win.railDocked
        onActivated: win.closeRail()
    }
}
