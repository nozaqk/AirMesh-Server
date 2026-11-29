// Offscreen smoke test: loads every QML screen with a stub backend so a broken binding
// or missing property fails CI instead of shipping to users.
#include <QGuiApplication>
#include <QQmlApplicationEngine>
#include <QFile>
#include <QJSEngine>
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
    Q_PROPERTY(bool serviceReachable READ serviceReachable CONSTANT)
    Q_PROPERTY(bool startWithWindowsSupported READ startWithWindowsSupported CONSTANT)
    Q_PROPERTY(bool startWithWindows READ startWithWindows CONSTANT)
    Q_PROPERTY(bool passwordChangeRequired READ passwordChangeRequired CONSTANT)
    Q_PROPERTY(bool initialized READ initialized CONSTANT)
    Q_PROPERTY(bool serviceBusy READ serviceBusy CONSTANT)
    Q_PROPERTY(QString adminUsername READ adminUsername CONSTANT)
    Q_PROPERTY(QString osServiceStatus READ osServiceStatus CONSTANT)
    Q_PROPERTY(QString ipcPath READ ipcPath CONSTANT)
    Q_PROPERTY(QString lastError READ lastError CONSTANT)
    Q_PROPERTY(QString lastNotice READ lastNotice CONSTANT)
    Q_PROPERTY(QStringList offlineDiskLogs READ offlineDiskLogs CONSTANT)
    Q_PROPERTY(QVariantMap overview READ overview CONSTANT)
    Q_PROPERTY(QVariantMap serverConfig READ serverConfig CONSTANT)
    Q_PROPERTY(QVariantMap updateStatus READ updateStatus CONSTANT)
    Q_PROPERTY(QVariantMap databaseStatus READ databaseStatus CONSTANT)
    Q_PROPERTY(QVariantMap networkInfo READ networkInfo CONSTANT)
    Q_PROPERTY(QVariantMap securityInfo READ securityInfo CONSTANT)
    Q_PROPERTY(QVariantList nodes READ nodes CONSTANT)
    Q_PROPERTY(QVariantList devices READ devices CONSTANT)
    Q_PROPERTY(QVariantList sessions READ sessions CONSTANT)
    Q_PROPERTY(QVariantList logs READ logs CONSTANT)
    Q_PROPERTY(QVariantList auditEvents READ auditEvents CONSTANT)
    Q_PROPERTY(QVariantList backups READ backups CONSTANT)
public:
    bool authenticated() const { return false; }
    bool serviceReachable() const { return true; }
    bool startWithWindowsSupported() const { return true; }
    bool startWithWindows() const { return false; }
    bool passwordChangeRequired() const { return false; }
    bool initialized() const { return true; }
    bool serviceBusy() const { return false; }
    QString adminUsername() const { return QStringLiteral("AirMesh.Bit"); }
    QString osServiceStatus() const { return QStringLiteral("running"); }
    QString ipcPath() const { return QStringLiteral("\\\\.\\pipe\\airmesh-server-admin"); }
    QString lastError() const { return QString(); }
    QString lastNotice() const { return QString(); }
    QStringList offlineDiskLogs() const { return QStringList(); }
    QVariantMap overview() const { return QVariantMap(); }
    QVariantMap serverConfig() const { return QVariantMap(); }
    QVariantMap updateStatus() const { return QVariantMap(); }
    QVariantMap databaseStatus() const { return QVariantMap(); }
    QVariantMap networkInfo() const { return QVariantMap(); }
    QVariantMap securityInfo() const { return QVariantMap(); }
    QVariantList nodes() const { return QVariantList(); }
    QVariantList devices() const { return QVariantList(); }
    QVariantList sessions() const { return QVariantList(); }
    QVariantList logs() const { return QVariantList(); }
    QVariantList auditEvents() const { return QVariantList(); }
    QVariantList backups() const { return QVariantList(); }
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

    QJSEngine themeEngine;
    QFile themeFile(qmlDir + QStringLiteral("/theme.js"));
    if (!themeFile.open(QIODevice::ReadOnly | QIODevice::Text)) {
        qCritical() << "could not open theme.js";
        return 1;
    }
    QJSValue tokens = themeEngine.evaluate(QString::fromUtf8(themeFile.readAll()),
                                           QStringLiteral("theme.js"));
    themeFile.close();
    if (tokens.isError()) {
        qCritical() << "theme.js failed:" << tokens.toString();
        return 1;
    }
    engine.rootContext()->setContextProperty(QStringLiteral("theme"), tokens.toVariant());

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
