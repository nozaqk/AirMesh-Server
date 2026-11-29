// Offscreen smoke test: loads every QML screen with a stub backend so a broken binding
// or missing property fails CI instead of shipping to users.
#include <QGuiApplication>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQmlComponent>
#include <QQuickStyle>
#include <QUrl>
#include <QVariantMap>
#include <QDebug>
#include <QTimer>

class StubBackend : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool authenticated READ authenticated CONSTANT)
    Q_PROPERTY(bool serviceReachable CONSTANT true)
    Q_PROPERTY(bool startWithWindowsSupported CONSTANT true)
    Q_PROPERTY(bool startWithWindows CONSTANT false)
    Q_PROPERTY(bool passwordChangeRequired CONSTANT false)
    Q_PROPERTY(bool initialized CONSTANT true)
    Q_PROPERTY(bool serviceBusy CONSTANT false)
    Q_PROPERTY(QString adminUsername CONSTANT "AirMesh.Bit")
    Q_PROPERTY(QString osServiceStatus CONSTANT "running")
    Q_PROPERTY(QString ipcPath CONSTANT QStringLiteral("\\\\.\\pipe\\airmesh-server-admin"))
    Q_PROPERTY(QString lastError CONSTANT QString())
    Q_PROPERTY(QString lastNotice CONSTANT QString())
    Q_PROPERTY(QStringList offlineDiskLogs CONSTANT QStringList())
    Q_PROPERTY(QVariantMap overview CONSTANT QVariantMap())
    Q_PROPERTY(QVariantMap serverConfig CONSTANT QVariantMap())
    Q_PROPERTY(QVariantMap updateStatus CONSTANT QVariantMap())
    Q_PROPERTY(QVariantMap databaseStatus CONSTANT QVariantMap())
    Q_PROPERTY(QVariantMap networkInfo CONSTANT QVariantMap())
    Q_PROPERTY(QVariantMap securityInfo CONSTANT QVariantMap())
    Q_PROPERTY(QVariantList nodes CONSTANT QVariantList())
    Q_PROPERTY(QVariantList devices CONSTANT QVariantList())
    Q_PROPERTY(QVariantList sessions CONSTANT QVariantList())
    Q_PROPERTY(QVariantList logs CONSTANT QVariantList())
    Q_PROPERTY(QVariantList auditEvents CONSTANT QVariantList())
    Q_PROPERTY(QVariantList backups CONSTANT QVariantList())
public:
    bool authenticated() const { return false; }
    Q_INVOKABLE void refreshAll() {}
    Q_INVOKABLE void dismissMessages() {}
    Q_INVOKABLE void checkServerStatus() {}
    Q_INVOKABLE void startBackgroundService() {}
    Q_INVOKABLE void stopBackgroundService() {}
    Q_INVOKABLE void restartBackgroundService() {}
    Q_INVOKABLE void loadOfflineDiagnostics() {}
    Q_INVOKABLE void loginAdmin(const QString &, const QString &) {}
    Q_INVOKABLE void logoutAdmin() {}
    Q_INVOKABLE void changeAdminPassword(const QString &, const QString &) {}
    Q_INVOKABLE void setStartWithWindows(bool) {}
    Q_INVOKABLE void refreshNodes(const QString & = QString()) {}
    Q_INVOKABLE void setNodeStatus(const QString &, const QString &, const QString & = QString()) {}
    Q_INVOKABLE void revokeDevice(const QString &) {}
    Q_INVOKABLE void revokeSession(const QString &) {}
    Q_INVOKABLE void cleanupExpiredSessions() {}
    Q_INVOKABLE void refreshLogs(const QString & = QString(), const QString & = QString()) {}
    Q_INVOKABLE void createBackup(const QString &) {}
    Q_INVOKABLE void verifyBackup(const QString &, const QString &) {}
    Q_INVOKABLE void runDatabaseIntegrityCheck() {}
    Q_INVOKABLE void startHotspot(const QString &, const QString &) {}
    Q_INVOKABLE void stopHotspot() {}
    Q_INVOKABLE void createVpnProfile(const QString &, const QString &, const QString &, int, const QString &) {}
    Q_INVOKABLE void deleteVpnProfile(const QString &) {}
};

int main(int argc, char *argv[]) {
    qputenv("QT_QPA_PLATFORM", "offscreen");
    QGuiApplication app(argc, argv);
    QQuickStyle::setStyle(QStringLiteral("Basic"));

    StubBackend stub;
    QQmlApplicationEngine engine;
    engine.rootContext()->setContextProperty(QStringLiteral("backend"), &stub);

    // Load from the source tree: this exercises the real QML without depending on how
    // Qt lays out the resource system for the application target.
    const QString qmlDir = QStringLiteral(AIRMESH_QML_DIR);

    QObject *theme = nullptr;
    QQmlComponent themeComponent(&engine, QUrl::fromLocalFile(qmlDir + QStringLiteral("/theme.js")));
    if (!themeComponent.isReady()) {
        qCritical() << "theme.js failed:" << themeComponent.errorString();
        return 1;
    }
    theme = themeComponent.create();
    if (!theme) {
        qCritical() << "theme.js did not instantiate";
        return 1;
    }
    engine.rootContext()->setContextProperty(QStringLiteral("theme"), theme);

    int failures = 0;
    QStringList screens = {
        "Main.qml", "FirstRunSetupDialog.qml",
        "components/AppButton.qml", "components/LabeledField.qml", "components/NavRail.qml",
        "components/StatCard.qml", "components/StatusBadge.qml", "components/SectionHeader.qml",
        "components/Icon.qml",
        "views/OverviewView.qml", "views/NodesView.qml", "views/DevicesSessionsView.qml",
        "views/NetworkView.qml", "views/ActivityLogsView.qml", "views/SecurityView.qml",
        "views/BackupsDatabaseView.qml", "views/SettingsUpdatesView.qml"
    };
    for (const QString &screen : screens) {
        QQmlComponent component(&engine, QUrl::fromLocalFile(qmlDir + QLatin1Char('/') + screen));
        if (!component.isReady()) {
            qCritical().noquote() << "FAIL" << screen << component.errorString();
            failures++;
            continue;
        }
        QObject *obj = component.create();
        if (!obj) {
            qCritical().noquote() << "FAIL (create)" << screen << component.errorString();
            failures++;
            continue;
        }
        delete obj;
        qInfo().noquote() << "ok" << screen;
    }

    if (failures > 0) {
        qCritical() << failures << "QML screen(s) failed to load";
        return 1;
    }
    qInfo() << "all QML screens loaded";
    return 0;
}

#include "qml_smoke_main.moc"
