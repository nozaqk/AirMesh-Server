#pragma once

#include <QObject>
#include <QString>
#include <QStringList>

/**
 * OS-native background Server service lifecycle manager & independent failure diagnostics.
 * Remains functional even when the AirMesh Server background service is stopped or crashed,
 * allowing administrators to inspect Server and OS wrapper logs and start/stop/restart the service.
 */
class ServiceController : public QObject {
    Q_OBJECT

public:
    explicit ServiceController(QObject *parent = nullptr);

    QString queryServiceStatus() const;
    bool startService(QString *outputMessage = nullptr) const;
    bool stopService(QString *outputMessage = nullptr) const;
    bool restartService(QString *outputMessage = nullptr) const;

    /**
     * Read trailing log lines directly from disk (including OS service wrapper stdout/stderr logs)
     * for diagnosing service startup failures when the background service IPC channel is unreachable.
     */
    QStringList readOfflineDiskLogs(int maxLines = 120) const;

    static QString resolveDefaultLogFilePath();
    static QStringList resolveOfflineLogPaths();

private:
    bool runOsCommand(const QString &program, const QStringList &args, QString *out,
                     int timeoutMs = 30000) const;
    QString resolveWindowsServiceWrapperPath() const;
#ifdef Q_OS_WIN
    bool waitForLocalIpc(int timeoutMs) const;
    bool runInstallScript(const QString &installScript, const QString &installRoot,
                          QString *outputMessage, const QString *previousOutput = nullptr) const;
#endif
    bool runLinuxSystemctl(const QString &action, QString *out) const;
    bool startStandaloneBundledServer(QString *out) const;
};
