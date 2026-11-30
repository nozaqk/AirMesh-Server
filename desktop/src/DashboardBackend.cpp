#include "DashboardBackend.h"

#include <QCoreApplication>
#include <QJsonArray>
#include <QJsonObject>
#include <QSettings>

DashboardBackend::DashboardBackend(QObject *parent)
    : QObject(parent)
    , m_ipc(this)
    , m_service(this)
    , m_pollTimer(this)
    , m_startupTimer(this)
{
    reloadStartWithWindows();
    m_pollTimer.setInterval(5000);
    connect(&m_pollTimer, &QTimer::timeout, this, [this]() {
        if (m_serviceBusy) {
            return;
        }
        if (m_authenticated) {
            refreshAll();
        } else {
            checkServerStatus();
        }
    });

    m_startupTimer.setInterval(750);
    connect(&m_startupTimer, &QTimer::timeout, this, &DashboardBackend::pollStartupReadiness);

    m_pollTimer.start();
    checkServerStatus();
}

void DashboardBackend::setIpcPath(const QString &path) {
    m_ipc.setIpcPath(path);
    emit stateChanged();
    checkServerStatus();
}

void DashboardBackend::setError(const QString &message) {
    m_lastError = message;
    emit errorChanged();
}

void DashboardBackend::setNotice(const QString &message) {
    m_lastNotice = message;
    emit noticeChanged();
}

void DashboardBackend::beginStartupPolling() {
    m_serviceBusy = true;
    m_startupAttemptsRemaining = 20; // up to ~15 seconds for Node/SQLite/Argon2id cold start
    setError(QString());
    setNotice(QStringLiteral("Starting AirMesh Server background service... waiting for local IPC."));
    emit stateChanged();
    m_startupTimer.start();
}

void DashboardBackend::pollStartupReadiness() {
    m_osServiceStatus = m_service.queryServiceStatus();
    m_ipc.sendRequest(QStringLiteral("admin.status"), QJsonObject(),
        [this](bool ok, const QJsonObject &res, const QString &err) {
            if (ok) {
                m_startupTimer.stop();
                m_serviceBusy = false;
                m_startupAttemptsRemaining = 0;
                m_serviceReachable = true;
                m_initialized = res.value(QStringLiteral("initialized")).toBool(false);
                setError(QString());
                setNotice(QStringLiteral("AirMesh Server is online and ready."));
                emit stateChanged();
                if (m_authenticated) {
                    refreshAll();
                }
                return;
            }

            m_startupAttemptsRemaining--;
            if (m_startupAttemptsRemaining <= 0) {
                m_startupTimer.stop();
                m_serviceBusy = false;
                m_serviceReachable = false;
                m_osServiceStatus = m_service.queryServiceStatus();
                m_offlineDiskLogs = m_service.readOfflineDiskLogs(120);
                setNotice(QString());
                setError(err);
                emit dataChanged();
            }
            emit stateChanged();
        }, 2500);
}

void DashboardBackend::checkServerStatus() {
    m_osServiceStatus = m_service.queryServiceStatus();
    // A retry clears credential/session errors left over from a previous attempt, so the
    // next action is interpreted fresh instead of showing a stale "authentication required".
    if (m_lastError.contains(QStringLiteral("authentication"), Qt::CaseInsensitive) ||
        m_lastError.contains(QStringLiteral("session"), Qt::CaseInsensitive)) {
        setError(QString());
    }
    m_ipc.sendRequest(QStringLiteral("admin.status"), QJsonObject(),
        [this](bool ok, const QJsonObject &res, const QString &err) {
            m_serviceReachable = ok;
            if (ok) {
                m_initialized = res.value(QStringLiteral("initialized")).toBool(false);
                if (!m_lastError.isEmpty() &&
                    (m_lastError.contains(QStringLiteral("IPC")) || m_lastError.contains(QStringLiteral("reachable")))) {
                    setError(QString());
                }
            } else if (!m_serviceBusy) {
                m_offlineDiskLogs = m_service.readOfflineDiskLogs(120);
                setError(err);
                emit dataChanged();
            }
            emit stateChanged();
        }, 4000);
}

void DashboardBackend::changeAdminPassword(const QString &currentPassword, const QString &newPassword) {
    QJsonObject params;
    params.insert(QStringLiteral("currentPassword"), currentPassword);
    params.insert(QStringLiteral("newPassword"), newPassword);

    m_ipc.sendRequest(QStringLiteral("admin.changePassword"), params,
        [this](bool ok, const QJsonObject &, const QString &err) {
            if (!ok) {
                setError(err);
                return;
            }
            m_passwordChangeRequired = false;
            m_authenticated = true;
            setError(QString());
            setNotice(QStringLiteral("Password changed. Signed in as administrator %1.").arg(m_adminUsername));
            emit stateChanged();
            refreshAll();
        });
}

void DashboardBackend::loginAdmin(const QString &username, const QString &password) {
    QJsonObject params;
    params.insert(QStringLiteral("username"), username.trimmed());
    params.insert(QStringLiteral("password"), password);
    params.insert(QStringLiteral("clientInfo"), QStringLiteral("airmesh-desktop-qt6"));

    m_ipc.sendRequest(QStringLiteral("admin.login"), params,
        [this](bool ok, const QJsonObject &res, const QString &err) {
            if (!ok) {
                setError(err);
                return;
            }
            m_ipc.setAuthToken(res.value(QStringLiteral("token")).toString());
            const QJsonObject admin = res.value(QStringLiteral("admin")).toObject();
            m_adminUsername = admin.value(QStringLiteral("username")).toString();
            setError(QString());
            if (admin.value(QStringLiteral("passwordChangeRequired")).toBool(false)) {
                // The default administrator must set a new password before the dashboard opens.
                m_passwordChangeRequired = true;
                m_authenticated = false;
                setNotice(QStringLiteral("Set a new password for %1 to continue.").arg(m_adminUsername));
                emit stateChanged();
                return;
            }
            m_passwordChangeRequired = false;
            m_authenticated = true;
            setNotice(QStringLiteral("Signed in as administrator %1.").arg(m_adminUsername));
            emit stateChanged();
            refreshAll();
        });
}

void DashboardBackend::logoutAdmin() {
    m_ipc.sendRequest(QStringLiteral("admin.logout"), QJsonObject(),
        [this](bool, const QJsonObject &, const QString &) {
            m_ipc.setAuthToken(QString());
            m_authenticated = false;
            m_passwordChangeRequired = false;
            m_adminUsername.clear();
            setNotice(QStringLiteral("Administrator session signed out."));
            emit stateChanged();
        });
}

void DashboardBackend::dismissMessages() {
    // Clears the top notice/error strip without touching service state.
    setError(QString());
    setNotice(QString());
}

void DashboardBackend::loadDemoState(bool withLogin) {
    m_authenticated = !withLogin;
    // A real launch may already have logged a failed IPC probe; leaving it would render a
    // red "service not running" banner next to a green "Online" badge.
    setError(QString());
    setNotice(QString());
    m_initialized = true;
    m_serviceReachable = true;
    m_osServiceStatus = QStringLiteral("Running (automatic)");
    m_adminUsername = QStringLiteral("AirMesh.Bit");

    // Shape mirrors MetricsService::snapshot() exactly; the views read nested maps.
    m_overview = QVariantMap{
        {QStringLiteral("server"), QVariantMap{
            {QStringLiteral("serverId"), QStringLiteral("srv_cf89202a148a41a392aabff35ec88120")},
            {QStringLiteral("deploymentMode"), QStringLiteral("self-hosted")},
            {QStringLiteral("networkMode"), QStringLiteral("lan")},
            {QStringLiteral("tlsWarning"), QStringLiteral("TLS is disabled (HTTP/WS). Suitable only for trusted private LANs.")}}},
        {QStringLiteral("metrics"), QVariantMap{
            {QStringLiteral("uptimeSeconds"), 3725},
            {QStringLiteral("nodes"), QVariantMap{
                {QStringLiteral("total"), 3},
                {QStringLiteral("activeAccounts"), 3},
                {QStringLiteral("suspended"), 0},
                {QStringLiteral("disabled"), 0},
                {QStringLiteral("onlineWebsocket"), 2},
                {QStringLiteral("withActiveSessions"), 2},
                {QStringLiteral("offlineWebsocket"), 1}}},
            {QStringLiteral("devices"), QVariantMap{
                {QStringLiteral("total"), 4},
                {QStringLiteral("active"), 4},
                {QStringLiteral("revoked"), 0}}},
            {QStringLiteral("sessions"), QVariantMap{
                {QStringLiteral("total"), 2},
                {QStringLiteral("active"), 2},
                {QStringLiteral("expired"), 0},
                {QStringLiteral("revoked"), 0}}},
            {QStringLiteral("process"), QVariantMap{
                {QStringLiteral("pid"), 12544},
                {QStringLiteral("cpuPercent"), 1.88},
                {QStringLiteral("rssBytes"), 60.3 * 1024 * 1024},
                {QStringLiteral("heapUsedBytes"), 24.0 * 1024 * 1024}}},
            {QStringLiteral("host"), QVariantMap{
                {QStringLiteral("hostname"), QStringLiteral("airmesh-desktop")},
                {QStringLiteral("cpus"), 8},
                {QStringLiteral("totalMemoryBytes"), 8.0 * 1024 * 1024 * 1024},
                {QStringLiteral("freeMemoryBytes"), 1.3 * 1024 * 1024 * 1024}}},
            {QStringLiteral("storage"), QVariantMap{
                {QStringLiteral("databaseBytes"), 1.2 * 1024 * 1024},
                {QStringLiteral("mediaBytes"), 0},
                {QStringLiteral("backupBytes"), 982.2 * 1024},
                {QStringLiteral("logBytes"), 4096},
                {QStringLiteral("totalManagedBytes"), 2.2 * 1024 * 1024}}},
            {QStringLiteral("traffic"), QVariantMap{
                {QStringLiteral("appRxBytes"), 18.4 * 1024 * 1024},
                {QStringLiteral("appTxBytes"), 4.3 * 1024 * 1024},
                {QStringLiteral("appRxBytesPerSec"), 0},
                {QStringLiteral("appTxBytesPerSec"), 0},
                {QStringLiteral("totalHttpRequests"), 214}}}
        }}
    };

    m_networkInfo = QVariantMap{
        {QStringLiteral("hotspot"), QVariantMap{
            {QStringLiteral("status"), QVariantMap{
                {QStringLiteral("active"), true},
                {QStringLiteral("ssid"), QStringLiteral("AirMesh-Local")},
                // Screenshot fixture: shows the join panel exactly as it appears while
                // broadcasting. A real launch gets this from the server.
                {QStringLiteral("passphrase"), QStringLiteral("mK9tR2vXqL7pN4wZ")},
                {QStringLiteral("interfaceName"), QStringLiteral("Wi-Fi")},
                {QStringLiteral("security"), QStringLiteral("WPA2/WPA3-PSK")}}},
            {QStringLiteral("capability"), QVariantMap{
                {QStringLiteral("supported"), true},
                {QStringLiteral("adapter"), QStringLiteral("windows-winrt-tethering")},
                {QStringLiteral("winrtCapability"), QStringLiteral("Enabled")},
                {QStringLiteral("hotspotState"), QStringLiteral("Off")},
                {QStringLiteral("autoStart"), true},
                {QStringLiteral("requiresElevation"), true},
                {QStringLiteral("permissionNote"),
                 QStringLiteral("Windows will ask once for elevation the first time AirMesh starts the hotspot.")}}}
        }},
        {QStringLiteral("interfaces"), QVariantMap{
            {QStringLiteral("recommendedLanUrls"), QVariantList{
                QVariantMap{{QStringLiteral("interface"), QStringLiteral("Ethernet")},
                            {QStringLiteral("url"), QStringLiteral("http://10.11.10.29:8787")},
                            {QStringLiteral("interfaceKind"), QStringLiteral("LAN")}},
                QVariantMap{{QStringLiteral("interface"), QStringLiteral("Wi-Fi hotspot")},
                            {QStringLiteral("url"), QStringLiteral("http://192.168.137.1:8787")},
                            {QStringLiteral("interfaceKind"), QStringLiteral("HOTSPOT")}},
                QVariantMap{{QStringLiteral("interface"), QStringLiteral("Local Area Connection* 8")},
                            {QStringLiteral("url"), QStringLiteral("http://192.168.191.1:8787")},
                            {QStringLiteral("interfaceKind"), QStringLiteral("LAN")}}}},
            {QStringLiteral("publicExposureWarning"), QVariant()}}}
    };

    m_securityInfo = QVariantMap{
        {QStringLiteral("tlsEnabled"), false},
        {QStringLiteral("sessionsActive"), 2}};
    // Matches the adminIpcServer "database.status" reply: stats / migrations / integrity.
    m_databaseStatus = QVariantMap{
        {QStringLiteral("databasePath"), QStringLiteral("C:/ProgramData/AirMesh/data/airmesh.db")},
        {QStringLiteral("stats"), QVariantMap{
            {QStringLiteral("fileSizeBytes"), 1.2 * 1024 * 1024},
            {QStringLiteral("walSizeBytes"), 65536},
            {QStringLiteral("totalDiskBytes"), 1.3 * 1024 * 1024},
            {QStringLiteral("journalMode"), QStringLiteral("wal")},
            {QStringLiteral("sqliteVersion"), QStringLiteral("3.45.1")}}},
        {QStringLiteral("migrations"), QVariantMap{
            {QStringLiteral("currentVersion"), 7},
            {QStringLiteral("latestVersion"), 7},
            {QStringLiteral("pending"), 0}}},
        {QStringLiteral("integrity"), QVariantMap{
            {QStringLiteral("ok"), true},
            {QStringLiteral("checkedAt"), QStringLiteral("2026-11-29T20:41:00Z")}}},
        {QStringLiteral("backups"), 1}};
    m_serverConfig = QVariantMap{
        {QStringLiteral("port"), 8787},
        {QStringLiteral("host"), QStringLiteral("0.0.0.0")},
        {QStringLiteral("mode"), QStringLiteral("lan")}};
    m_updateStatus = QVariantMap{
        {QStringLiteral("currentVersion"), QStringLiteral("1.3.9")},
        {QStringLiteral("latestVersion"), QStringLiteral("1.3.9")},
        {QStringLiteral("updateAvailable"), false}};
    emit stateChanged();
    emit dataChanged();
}

void DashboardBackend::refreshAll() {
    if (!m_authenticated) {
        checkServerStatus();
        return;
    }
    m_osServiceStatus = m_service.queryServiceStatus();

    m_ipc.sendRequest(QStringLiteral("overview.get"), QJsonObject(), [this](bool ok, const QJsonObject &res, const QString &err) {
        if (!ok) {
            m_serviceReachable = false;
            setError(err);
            emit stateChanged();
            return;
        }
        m_serviceReachable = true;
        m_overview = res.toVariantMap();
        emit stateChanged();
        emit dataChanged();
    });

    refreshNodes();

    m_ipc.sendRequest(QStringLiteral("devices.list"), QJsonObject(), [this](bool ok, const QJsonObject &res, const QString &) {
        if (ok) {
            m_devices = res.value(QStringLiteral("devices")).toArray().toVariantList();
            emit dataChanged();
        }
    });

    m_ipc.sendRequest(QStringLiteral("sessions.list"), QJsonObject(), [this](bool ok, const QJsonObject &res, const QString &) {
        if (ok) {
            m_sessions = res.value(QStringLiteral("sessions")).toArray().toVariantList();
            emit dataChanged();
        }
    });

    refreshNetwork();
    refreshLogs();

    m_ipc.sendRequest(QStringLiteral("audit.query"), QJsonObject{{QStringLiteral("limit"), 100}}, [this](bool ok, const QJsonObject &res, const QString &) {
        if (ok) {
            m_auditEvents = res.value(QStringLiteral("events")).toArray().toVariantList();
            emit dataChanged();
        }
    });

    m_ipc.sendRequest(QStringLiteral("security.overview"), QJsonObject(), [this](bool ok, const QJsonObject &res, const QString &) {
        if (ok) {
            m_securityInfo = res.toVariantMap();
            emit dataChanged();
        }
    });

    m_ipc.sendRequest(QStringLiteral("backups.list"), QJsonObject(), [this](bool ok, const QJsonObject &res, const QString &) {
        if (ok) {
            m_backups = res.value(QStringLiteral("backups")).toArray().toVariantList();
            emit dataChanged();
        }
    });

    m_ipc.sendRequest(QStringLiteral("database.status"), QJsonObject(), [this](bool ok, const QJsonObject &res, const QString &) {
        if (ok) {
            m_databaseStatus = res.toVariantMap();
            emit dataChanged();
        }
    });

    m_ipc.sendRequest(QStringLiteral("config.get"), QJsonObject(), [this](bool ok, const QJsonObject &res, const QString &) {
        if (ok) {
            m_serverConfig = res.toVariantMap();
            emit dataChanged();
        }
    });

    m_ipc.sendRequest(QStringLiteral("updates.status"), QJsonObject(), [this](bool ok, const QJsonObject &res, const QString &) {
        if (ok) {
            m_updateStatus = res.toVariantMap();
            emit dataChanged();
        }
    });
}

void DashboardBackend::refreshNodes(const QString &search) {
    QJsonObject params;
    if (!search.trimmed().isEmpty()) params.insert(QStringLiteral("search"), search.trimmed());
    m_ipc.sendRequest(QStringLiteral("nodes.list"), params, [this](bool ok, const QJsonObject &res, const QString &) {
        if (ok) {
            m_nodes = res.value(QStringLiteral("nodes")).toArray().toVariantList();
            emit dataChanged();
        }
    });
}

void DashboardBackend::setNodeStatus(const QString &nodeId, const QString &status, const QString &reason) {
    QJsonObject params{
        {QStringLiteral("nodeId"), nodeId},
        {QStringLiteral("status"), status},
        {QStringLiteral("reason"), reason}
    };
    m_ipc.sendRequest(QStringLiteral("nodes.setStatus"), params, [this, status](bool ok, const QJsonObject &, const QString &err) {
        if (!ok) setError(err);
        else {
            setNotice(QStringLiteral("Node status updated to %1.").arg(status));
            refreshAll();
        }
    });
}

void DashboardBackend::revokeDevice(const QString &deviceId) {
    m_ipc.sendRequest(QStringLiteral("devices.revoke"), QJsonObject{{QStringLiteral("deviceId"), deviceId}},
        [this](bool ok, const QJsonObject &, const QString &err) {
            if (!ok) setError(err);
            else {
                setNotice(QStringLiteral("Device revoked and active sessions disconnected."));
                refreshAll();
            }
        });
}

void DashboardBackend::revokeSession(const QString &sessionId) {
    m_ipc.sendRequest(QStringLiteral("sessions.revoke"), QJsonObject{{QStringLiteral("sessionId"), sessionId}},
        [this](bool ok, const QJsonObject &, const QString &err) {
            if (!ok) setError(err);
            else {
                setNotice(QStringLiteral("Session revoked and realtime sockets disconnected."));
                refreshAll();
            }
        });
}

void DashboardBackend::cleanupExpiredSessions() {
    m_ipc.sendRequest(QStringLiteral("sessions.cleanup"), QJsonObject(),
        [this](bool ok, const QJsonObject &res, const QString &err) {
            if (!ok) setError(err);
            else {
                setNotice(QStringLiteral("Cleaned up %1 expired session row(s).").arg(res.value(QStringLiteral("deletedRows")).toInt()));
                refreshAll();
            }
        });
}

void DashboardBackend::refreshNetwork() {
    m_ipc.sendRequest(QStringLiteral("network.overview"), QJsonObject(), [this](bool ok, const QJsonObject &res, const QString &) {
        if (ok) {
            m_networkInfo = res.toVariantMap();
            emit dataChanged();
        }
    });
}

void DashboardBackend::startHotspot(const QString &ssid, const QString &passphrase) {
    if (m_hotspotBusy) return;
    QJsonObject params{{QStringLiteral("ssid"), ssid}};
    if (!passphrase.isEmpty()) params.insert(QStringLiteral("passphrase"), passphrase);
    m_hotspotBusy = true;
    emit stateChanged();
    m_ipc.sendRequest(QStringLiteral("network.hotspot.start"), params,
        [this](bool ok, const QJsonObject &res, const QString &err) {
            m_hotspotBusy = false;
            emit stateChanged();
            if (!ok) setError(err);
            else {
                const QString generated = res.value(QStringLiteral("passphrase")).toString();
                setNotice(generated.isEmpty()
                    ? QStringLiteral("Hotspot “%1” is broadcasting.").arg(
                          res.value(QStringLiteral("ssid")).toString())
                    : QStringLiteral("Hotspot “%1” is broadcasting. Password: %2").arg(
                          res.value(QStringLiteral("ssid")).toString(), generated));
                refreshNetwork();
            }
        });
}

void DashboardBackend::updateHotspotCredentials(const QString &ssid, const QString &passphrase) {
    if (m_hotspotBusy) return;
    QJsonObject params;
    // Empty means "leave this one as it is", so the operator can change just the password
    // or just the name without retyping the other.
    if (!ssid.trimmed().isEmpty()) params.insert(QStringLiteral("ssid"), ssid.trimmed());
    if (!passphrase.isEmpty()) params.insert(QStringLiteral("passphrase"), passphrase);
    if (params.isEmpty()) return;

    m_hotspotBusy = true;
    emit stateChanged();
    m_ipc.sendRequest(QStringLiteral("network.hotspot.updateCredentials"), params,
        [this](bool ok, const QJsonObject &res, const QString &err) {
            m_hotspotBusy = false;
            emit stateChanged();
            if (!ok) {
                setError(err);
                return;
            }
            const QString newPass = res.value(QStringLiteral("passphrase")).toString();
            setNotice(newPass.isEmpty()
                ? QStringLiteral("Hotspot details updated.")
                : QStringLiteral("Hotspot updated. New password: %1").arg(newPass));
            refreshNetwork();
        });
}

void DashboardBackend::stopHotspot() {
    if (m_hotspotBusy) return;
    m_hotspotBusy = true;
    emit stateChanged();
    m_ipc.sendRequest(QStringLiteral("network.hotspot.stop"), QJsonObject(),
        [this](bool ok, const QJsonObject &, const QString &err) {
            m_hotspotBusy = false;
            emit stateChanged();
            if (!ok) setError(err);
            else {
                setNotice(QStringLiteral("Wi-Fi hotspot stopped."));
                refreshNetwork();
            }
        });
}

void DashboardBackend::createVpnProfile(const QString &name, const QString &provider, const QString &host, int port, const QString &dnsName) {
    QJsonObject params{
        {QStringLiteral("name"), name},
        {QStringLiteral("provider"), provider},
        {QStringLiteral("endpointHost"), host},
        {QStringLiteral("endpointPort"), port},
        {QStringLiteral("dnsName"), dnsName}
    };
    m_ipc.sendRequest(QStringLiteral("network.vpn.create"), params,
        [this](bool ok, const QJsonObject &, const QString &err) {
            if (!ok) setError(err);
            else {
                setNotice(QStringLiteral("VPN profile saved."));
                refreshNetwork();
            }
        });
}

void DashboardBackend::deleteVpnProfile(const QString &profileId) {
    m_ipc.sendRequest(QStringLiteral("network.vpn.delete"), QJsonObject{{QStringLiteral("profileId"), profileId}},
        [this](bool ok, const QJsonObject &, const QString &err) {
            if (!ok) setError(err);
            else {
                setNotice(QStringLiteral("VPN profile deleted."));
                refreshNetwork();
            }
        });
}

void DashboardBackend::refreshLogs(const QString &level, const QString &search) {
    QJsonObject params{{QStringLiteral("limit"), 150}};
    if (!level.isEmpty() && level != QStringLiteral("all")) params.insert(QStringLiteral("level"), level);
    if (!search.trimmed().isEmpty()) params.insert(QStringLiteral("search"), search.trimmed());
    m_ipc.sendRequest(QStringLiteral("logs.query"), params, [this](bool ok, const QJsonObject &res, const QString &) {
        if (ok) {
            m_logs = res.value(QStringLiteral("entries")).toArray().toVariantList();
            emit dataChanged();
        }
    });
}

void DashboardBackend::createBackup(const QString &passphrase) {
    QJsonObject params;
    if (!passphrase.isEmpty()) params.insert(QStringLiteral("passphrase"), passphrase);
    m_ipc.sendRequest(QStringLiteral("backups.create"), params,
        [this](bool ok, const QJsonObject &res, const QString &err) {
            if (!ok) setError(err);
            else {
                const QString fname = res.value(QStringLiteral("backup")).toObject().value(QStringLiteral("filename")).toString();
                setNotice(QStringLiteral("Backup created: %1").arg(fname));
                refreshAll();
            }
        }, 30000);
}

void DashboardBackend::verifyBackup(const QString &backupId, const QString &passphrase) {
    QJsonObject params{{QStringLiteral("backupId"), backupId}};
    if (!passphrase.isEmpty()) params.insert(QStringLiteral("passphrase"), passphrase);
    m_ipc.sendRequest(QStringLiteral("backups.verify"), params,
        [this](bool ok, const QJsonObject &res, const QString &err) {
            if (!ok) setError(err);
            else {
                setNotice(res.value(QStringLiteral("notes")).toString(QStringLiteral("Backup verified successfully.")));
                refreshAll();
            }
        }, 30000);
}

void DashboardBackend::runDatabaseIntegrityCheck() {
    m_ipc.sendRequest(QStringLiteral("database.integrityCheck"), QJsonObject(),
        [this](bool ok, const QJsonObject &res, const QString &err) {
            if (!ok) setError(err);
            else {
                const bool healthy = res.value(QStringLiteral("ok")).toBool(false);
                setNotice(healthy ? QStringLiteral("SQLite integrity_check and foreign_key_check passed.")
                                  : QStringLiteral("Database integrity check reported issues!"));
                refreshAll();
            }
        });
}

void DashboardBackend::setStartWithWindows(bool enabled) {
#if defined(Q_OS_WIN)
    // HKCU run entry: the dashboard is a per-user UI that also opens the local IPC
    // channel, so launching it after sign-in means the administration window and the
    // service connection are ready without the user starting anything by hand. The
    // background service itself already starts automatically at boot.
    QSettings runKey(QStringLiteral("HKEY_CURRENT_USER\\Software\\Microsoft\\Windows\\CurrentVersion\\Run"),
                     QSettings::NativeFormat);
    if (enabled) {
        runKey.setValue(QStringLiteral("AirMeshServerDashboard"), QCoreApplication::applicationFilePath());
    } else {
        runKey.remove(QStringLiteral("AirMeshServerDashboard"));
    }
    runKey.sync();
    m_startWithWindows = enabled;
    setNotice(enabled ? QStringLiteral("AirMesh Server will start automatically after you sign in.")
                      : QStringLiteral("AirMesh Server will no longer start automatically after sign-in."));
    emit stateChanged();
#else
    Q_UNUSED(enabled);
    m_startWithWindows = false;
    setError(QStringLiteral("Automatic start after sign-in is currently managed on Windows only."));
#endif
}

void DashboardBackend::reloadStartWithWindows() {
#if defined(Q_OS_WIN)
    QSettings runKey(QStringLiteral("HKEY_CURRENT_USER\\Software\\Microsoft\\Windows\\CurrentVersion\\Run"),
                     QSettings::NativeFormat);
    m_startWithWindows = runKey.contains(QStringLiteral("AirMeshServerDashboard"));
#else
    m_startWithWindows = false;
#endif
}

void DashboardBackend::startBackgroundService() {
    if (m_serviceBusy) return;
    QString out;
    if (m_service.startService(&out)) {
        beginStartupPolling();
    } else {
        m_osServiceStatus = m_service.queryServiceStatus();
        m_offlineDiskLogs = m_service.readOfflineDiskLogs(120);
        setNotice(QString());
        setError(QStringLiteral("Could not start OS service (%1). Inspect offline logs below.").arg(out));
        emit stateChanged();
        emit dataChanged();
    }
}

void DashboardBackend::stopBackgroundService() {
    m_startupTimer.stop();
    m_serviceBusy = false;
    m_startupAttemptsRemaining = 0;

    if (m_authenticated && m_serviceReachable) {
        m_ipc.sendRequest(QStringLiteral("service.shutdown"), QJsonObject(), [this](bool ok, const QJsonObject &, const QString &err) {
            if (ok) setNotice(QStringLiteral("Graceful Server shutdown initiated."));
            else setError(err);
            QTimer::singleShot(800, this, &DashboardBackend::checkServerStatus);
        });
        return;
    }
    QString out;
    if (m_service.stopService(&out)) {
        setNotice(QStringLiteral("Background Server service stopped."));
    } else {
        setError(QStringLiteral("Could not stop OS service: %1").arg(out));
    }
    checkServerStatus();
}

void DashboardBackend::restartBackgroundService() {
    if (m_serviceBusy) return;
    QString out;
    if (m_service.restartService(&out)) {
        beginStartupPolling();
    } else {
        setError(QStringLiteral("Could not restart OS service: %1").arg(out));
        QTimer::singleShot(1000, this, &DashboardBackend::checkServerStatus);
    }
}

void DashboardBackend::loadOfflineDiagnostics() {
    m_osServiceStatus = m_service.queryServiceStatus();
    m_offlineDiskLogs = m_service.readOfflineDiskLogs(150);
    emit stateChanged();
    emit dataChanged();
}
