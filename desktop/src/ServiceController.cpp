#include "ServiceController.h"

#include <QByteArray>
#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QFileDevice>
#include <QFileInfo>
#include <QProcess>
#include <QProcessEnvironment>
#include <QRandomGenerator>
#include <QStandardPaths>
#include <QTextStream>

#ifndef Q_OS_WIN
#include <unistd.h>
#endif

namespace {

QStringList readTailLinesFromFile(const QString &path, int maxLines) {
    QFile file(path);
    if (!file.exists() || !file.open(QIODevice::ReadOnly | QIODevice::Text)) {
        return {};
    }
    QStringList lines;
    QTextStream in(&file);
    while (!in.atEnd()) {
        const QString line = in.readLine();
        if (!line.trimmed().isEmpty()) {
            lines.append(line);
        }
    }
    if (lines.size() > maxLines) {
        return lines.mid(lines.size() - maxLines);
    }
    return lines;
}

QString generateRandomBase64Secret() {
    QByteArray bytes(48, Qt::Uninitialized);
    for (int i = 0; i < bytes.size(); ++i) {
        bytes[i] = static_cast<char>(QRandomGenerator::system()->bounded(256));
    }
    return QString::fromLatin1(bytes.toBase64());
}

} // namespace

ServiceController::ServiceController(QObject *parent)
    : QObject(parent)
{
}

bool ServiceController::runOsCommand(const QString &program, const QStringList &args, QString *out) const {
    QProcess proc;
    proc.start(program, args);
    if (!proc.waitForFinished(30000)) {
        if (out) *out = QStringLiteral("Timed out waiting for %1").arg(program);
        return false;
    }
    const QString stdoutStr = QString::fromUtf8(proc.readAllStandardOutput()).trimmed();
    const QString stderrStr = QString::fromUtf8(proc.readAllStandardError()).trimmed();
    if (out) {
        *out = !stderrStr.isEmpty() ? stderrStr : stdoutStr;
    }
    return proc.exitStatus() == QProcess::NormalExit && proc.exitCode() == 0;
}

QString ServiceController::resolveWindowsServiceWrapperPath() const {
    const QString configured = qEnvironmentVariable("BITVOID_SERVICE_WRAPPER");
    if (!configured.trimmed().isEmpty()) {
        return configured.trimmed();
    }
#ifdef Q_OS_WIN
    const QString appDir = QCoreApplication::applicationDirPath();
    const QString relativeCandidate = QDir::cleanPath(QDir(appDir).filePath(QStringLiteral("../BitVoidServer.exe")));
    if (QFileInfo::exists(relativeCandidate)) {
        return relativeCandidate;
    }
    const QString progFiles = qEnvironmentVariable("ProgramFiles", QStringLiteral("C:/Program Files"));
    const QStringList fallbacks = {
        QDir(progFiles + QStringLiteral("/BitVoid Server")).filePath(QStringLiteral("BitVoidServer.exe")),
        QDir(progFiles + QStringLiteral("/AirMesh Server")).filePath(QStringLiteral("BitVoidServer.exe"))
    };
    for (const QString &candidate : fallbacks) {
        if (QFileInfo::exists(candidate)) {
            return QDir::cleanPath(candidate);
        }
    }
    return relativeCandidate;
#else
    return QString();
#endif
}

bool ServiceController::runLinuxSystemctl(const QString &action, QString *out) const {
#if !defined(Q_OS_WIN) && !defined(Q_OS_MACOS)
    const QStringList unitArgs = {action, QStringLiteral("bitvoid-server.service")};
    if (::geteuid() != 0) {
        const QString pkexec = QStandardPaths::findExecutable(QStringLiteral("pkexec"));
        if (!pkexec.isEmpty()) {
            QStringList pkArgs = {QStringLiteral("systemctl")};
            pkArgs.append(unitArgs);
            return runOsCommand(pkexec, pkArgs, out);
        }
    }
    return runOsCommand(QStringLiteral("systemctl"), unitArgs, out);
#else
    Q_UNUSED(action);
    Q_UNUSED(out);
    return false;
#endif
}

bool ServiceController::startStandaloneBundledServer(QString *out) const {
#if !defined(Q_OS_WIN) && !defined(Q_OS_MACOS)
    const QString appDir = QCoreApplication::applicationDirPath();
    const QString nodeBin = QDir::cleanPath(QDir(appDir).filePath(QStringLiteral("../runtime/bin/node")));
    const QString serverEntry = QDir::cleanPath(QDir(appDir).filePath(QStringLiteral("../server/src/server.js")));
    const QString serverDir = QDir::cleanPath(QDir(appDir).filePath(QStringLiteral("../server")));
    if (!QFileInfo::exists(nodeBin) || !QFileInfo::exists(serverEntry)) {
        return false;
    }

    QString dataDir = qEnvironmentVariable("BITVOID_DATA_DIR");
    if (dataDir.trimmed().isEmpty()) {
        const QString xdg = QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation);
        dataDir = QDir(xdg).filePath(QStringLiteral("bitvoid-server"));
    }
    QDir().mkpath(dataDir);
    QFile::setPermissions(dataDir, QFileDevice::ReadOwner | QFileDevice::WriteOwner | QFileDevice::ExeOwner);

    const QString envPath = QDir(dataDir).filePath(QStringLiteral("server.env"));
    if (!QFileInfo::exists(envPath)) {
        QFile envFile(envPath);
        if (envFile.open(QIODevice::WriteOnly | QIODevice::Text | QIODevice::Truncate)) {
            QTextStream ts(&envFile);
            ts << "BITVOID_TOKEN_SECRET=" << generateRandomBase64Secret() << "\n"
               << "BITVOID_HOST=0.0.0.0\n"
               << "BITVOID_PORT=8787\n"
               << "BITVOID_DISPLAY_NAME=AirMesh Local Server\n"
               << "BITVOID_USE_OS_DATA_DIR=true\n"
               << "BITVOID_DATA_DIR=" << dataDir << "\n"
               << "BITVOID_DEPLOYMENT_MODE=self-hosted\n"
               << "BITVOID_NETWORK_MODE=lan\n";
            envFile.close();
            envFile.setPermissions(QFileDevice::ReadOwner | QFileDevice::WriteOwner);
        }
    }

    QProcess proc;
    proc.setProgram(nodeBin);
    proc.setArguments({serverEntry});
    proc.setWorkingDirectory(serverDir);
    QProcessEnvironment env = QProcessEnvironment::systemEnvironment();
    env.insert(QStringLiteral("BITVOID_USE_OS_DATA_DIR"), QStringLiteral("true"));
    env.insert(QStringLiteral("BITVOID_DATA_DIR"), dataDir);
    env.insert(QStringLiteral("DOTENV_CONFIG_PATH"), envPath);
    proc.setProcessEnvironment(env);

    qint64 pid = 0;
    if (proc.startDetached(&pid)) {
        if (out) *out = QStringLiteral("Started bundled AirMesh Server process (PID %1)").arg(pid);
        return true;
    }
    if (out) *out = QStringLiteral("Could not launch bundled AirMesh Server runtime.");
    return false;
#else
    Q_UNUSED(out);
    return false;
#endif
}

QString ServiceController::queryServiceStatus() const {
    QString out;
#ifdef Q_OS_WIN
    if (runOsCommand(QStringLiteral("sc.exe"), {QStringLiteral("query"), QStringLiteral("BitVoidServer")}, &out)) {
        if (out.contains(QStringLiteral("RUNNING"), Qt::CaseInsensitive)) return QStringLiteral("running");
        if (out.contains(QStringLiteral("STOPPED"), Qt::CaseInsensitive)) return QStringLiteral("stopped");
        return QStringLiteral("transitioning");
    }
    return QStringLiteral("not-installed");
#elif defined(Q_OS_MACOS)
    if (runOsCommand(QStringLiteral("launchctl"), {QStringLiteral("list")}, &out)) {
        const QStringList lines = out.split(QLatin1Char('\n'));
        for (const QString &line : lines) {
            if (!line.trimmed().endsWith(QStringLiteral("com.bitvoid.server"))) continue;
            const QStringList columns = line.simplified().split(QLatin1Char(' '), Qt::SkipEmptyParts);
            if (columns.size() >= 3) {
                return columns.first() == QStringLiteral("-")
                    ? QStringLiteral("stopped")
                    : QStringLiteral("running");
            }
        }
    }
    return QStringLiteral("not-installed");
#else
    if (runOsCommand(QStringLiteral("systemctl"), {QStringLiteral("is-active"), QStringLiteral("bitvoid-server.service")}, &out)) {
        return QStringLiteral("running");
    }
    if (out.contains(QStringLiteral("inactive")) || out.contains(QStringLiteral("failed")) || out.contains(QStringLiteral("activating"))) {
        return out.trimmed();
    }
    return QStringLiteral("not-installed");
#endif
}

bool ServiceController::startService(QString *outputMessage) const {
    const QString currentStatus = queryServiceStatus();
    if (currentStatus == QStringLiteral("running")) {
        if (outputMessage) *outputMessage = QStringLiteral("Service is already running.");
        return true;
    }

#ifdef Q_OS_WIN
    if (currentStatus == QStringLiteral("not-installed")) {
        const QString appDir = QCoreApplication::applicationDirPath();
        const QString installRoot = QDir::cleanPath(QDir(appDir).filePath(QStringLiteral("..")));
        const QString installScript = QDir(installRoot).filePath(QStringLiteral("packaging/windows/install-service.ps1"));
        if (QFileInfo::exists(installScript)) {
            return runOsCommand(
                QStringLiteral("powershell.exe"),
                {
                    QStringLiteral("-NoProfile"),
                    QStringLiteral("-ExecutionPolicy"),
                    QStringLiteral("Bypass"),
                    QStringLiteral("-File"),
                    QDir::toNativeSeparators(installScript),
                    QStringLiteral("-Action"),
                    QStringLiteral("install"),
                    QStringLiteral("-InstallDir"),
                    QDir::toNativeSeparators(installRoot)
                },
                outputMessage
            );
        }
    }
    const QString wrapper = resolveWindowsServiceWrapperPath();
    if (QFileInfo::exists(wrapper)) {
        return runOsCommand(wrapper, {QStringLiteral("start")}, outputMessage);
    }
    return runOsCommand(QStringLiteral("sc.exe"), {QStringLiteral("start"), QStringLiteral("BitVoidServer")}, outputMessage);
#elif defined(Q_OS_MACOS)
    const QString domain = QStringLiteral("gui/%1").arg(static_cast<qulonglong>(::getuid()));
    if (currentStatus == QStringLiteral("not-installed")) {
        const QString appDir = QCoreApplication::applicationDirPath();
        const QString plistTemplate = QDir::cleanPath(QDir(appDir).filePath(QStringLiteral("../Resources/com.bitvoid.server.plist")));
        const QString bundleRoot = QDir::cleanPath(QDir(appDir).filePath(QStringLiteral("../..")));
        if (QFileInfo::exists(plistTemplate)) {
            QFile srcFile(plistTemplate);
            if (srcFile.open(QIODevice::ReadOnly | QIODevice::Text)) {
                QString plistContent = QString::fromUtf8(srcFile.readAll());
                srcFile.close();
                plistContent.replace(QStringLiteral("/Applications/AirMesh Server.app"), bundleRoot);
                plistContent.replace(QStringLiteral("/Applications/BitVoid Server.app"), bundleRoot);
                const QString launchAgentsDir = QDir::home().filePath(QStringLiteral("Library/LaunchAgents"));
                QDir().mkpath(launchAgentsDir);
                const QString plistDest = QDir(launchAgentsDir).filePath(QStringLiteral("com.bitvoid.server.plist"));
                QFile dstFile(plistDest);
                if (dstFile.open(QIODevice::WriteOnly | QIODevice::Text | QIODevice::Truncate)) {
                    dstFile.write(plistContent.toUtf8());
                    dstFile.close();
                    dstFile.setPermissions(QFileDevice::ReadOwner | QFileDevice::WriteOwner);
                    QString ignored;
                    runOsCommand(QStringLiteral("launchctl"), {QStringLiteral("bootout"), domain, plistDest}, &ignored);
                    runOsCommand(QStringLiteral("launchctl"), {QStringLiteral("bootstrap"), domain, plistDest}, outputMessage);
                    runOsCommand(QStringLiteral("launchctl"), {QStringLiteral("enable"), domain + QStringLiteral("/com.bitvoid.server")}, &ignored);
                }
            }
        }
    }
    if (runOsCommand(QStringLiteral("launchctl"), {QStringLiteral("kickstart"), QStringLiteral("-k"), domain + QStringLiteral("/com.bitvoid.server")}, outputMessage)) {
        return true;
    }
    return runOsCommand(QStringLiteral("launchctl"), {QStringLiteral("start"), QStringLiteral("com.bitvoid.server")}, outputMessage);
#else
    if (currentStatus == QStringLiteral("not-installed")) {
        if (startStandaloneBundledServer(outputMessage)) {
            return true;
        }
    }
    return runLinuxSystemctl(QStringLiteral("start"), outputMessage);
#endif
}

bool ServiceController::stopService(QString *outputMessage) const {
#ifdef Q_OS_WIN
    const QString wrapper = resolveWindowsServiceWrapperPath();
    if (QFileInfo::exists(wrapper)) {
        return runOsCommand(wrapper, {QStringLiteral("stop")}, outputMessage);
    }
    return runOsCommand(QStringLiteral("sc.exe"), {QStringLiteral("stop"), QStringLiteral("BitVoidServer")}, outputMessage);
#elif defined(Q_OS_MACOS)
    return runOsCommand(QStringLiteral("launchctl"), {QStringLiteral("stop"), QStringLiteral("com.bitvoid.server")}, outputMessage);
#else
    return runLinuxSystemctl(QStringLiteral("stop"), outputMessage);
#endif
}

bool ServiceController::restartService(QString *outputMessage) const {
#ifdef Q_OS_WIN
    const QString wrapper = resolveWindowsServiceWrapperPath();
    if (QFileInfo::exists(wrapper)) {
        const QString status = queryServiceStatus();
        if (status == QStringLiteral("running") || status == QStringLiteral("transitioning")) {
            QString stopOut;
            if (!runOsCommand(wrapper, {QStringLiteral("stop")}, &stopOut)) {
                if (outputMessage) *outputMessage = stopOut;
                return false;
            }
        }
        return runOsCommand(wrapper, {QStringLiteral("start")}, outputMessage);
    }
    QString stopOut;
    stopService(&stopOut);
    return startService(outputMessage);
#elif defined(Q_OS_MACOS)
    const QString domain = QStringLiteral("gui/%1").arg(static_cast<qulonglong>(::getuid()));
    if (runOsCommand(QStringLiteral("launchctl"), {QStringLiteral("kickstart"), QStringLiteral("-k"), domain + QStringLiteral("/com.bitvoid.server")}, outputMessage)) {
        return true;
    }
    QString stopOut;
    stopService(&stopOut);
    return startService(outputMessage);
#else
    if (queryServiceStatus() == QStringLiteral("not-installed")) {
        return startStandaloneBundledServer(outputMessage);
    }
    return runLinuxSystemctl(QStringLiteral("restart"), outputMessage);
#endif
}

QString ServiceController::resolveDefaultLogFilePath() {
    const QByteArray envLogDir = qgetenv("BITVOID_LOG_DIR");
    if (!envLogDir.isEmpty()) {
        return QDir(QString::fromUtf8(envLogDir)).filePath(QStringLiteral("bitvoid-server.log"));
    }
#ifdef Q_OS_WIN
    const QString progData = qEnvironmentVariable("PROGRAMDATA", QStringLiteral("C:/ProgramData"));
    return QDir(progData + QStringLiteral("/BitVoidServer/logs")).filePath(QStringLiteral("bitvoid-server.log"));
#elif defined(Q_OS_MACOS)
    const QString dataDir = QDir::home().filePath(QStringLiteral("Library/Application Support/BitVoidServer"));
    return QDir(dataDir + QStringLiteral("/logs")).filePath(QStringLiteral("bitvoid-server.log"));
#else
    const QByteArray envDataDir = qgetenv("BITVOID_DATA_DIR");
    if (!envDataDir.isEmpty()) {
        return QDir(QString::fromUtf8(envDataDir) + QStringLiteral("/logs")).filePath(QStringLiteral("bitvoid-server.log"));
    }
    const QString sysLog = QStringLiteral("/var/lib/bitvoid-server/logs/bitvoid-server.log");
    if (QFileInfo::exists(sysLog)) return sysLog;
    const QString xdg = QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation);
    return QDir(xdg + QStringLiteral("/bitvoid-server/logs")).filePath(QStringLiteral("bitvoid-server.log"));
#endif
}

QStringList ServiceController::resolveOfflineLogPaths() {
    QStringList paths;
    paths.append(resolveDefaultLogFilePath());
#ifdef Q_OS_WIN
    const QString progData = qEnvironmentVariable("PROGRAMDATA", QStringLiteral("C:/ProgramData"));
    const QString svcLogs = progData + QStringLiteral("/BitVoidServer/service-logs");
    paths.append(QDir(svcLogs).filePath(QStringLiteral("BitVoidServer.err.log")));
    paths.append(QDir(svcLogs).filePath(QStringLiteral("BitVoidServer.out.log")));
    paths.append(QDir(svcLogs).filePath(QStringLiteral("BitVoidServer.wrapper.log")));
#elif defined(Q_OS_MACOS)
    paths.append(QStringLiteral("/tmp/bitvoid-server.stderr.log"));
    paths.append(QStringLiteral("/tmp/bitvoid-server.stdout.log"));
#endif
    return paths;
}

QStringList ServiceController::readOfflineDiskLogs(int maxLines) const {
    const QStringList candidates = resolveOfflineLogPaths();
    QStringList combined;
    const int perFileLimit = qMax(25, maxLines / qMax(1, candidates.size()));

    for (const QString &path : candidates) {
        const QStringList tail = readTailLinesFromFile(path, perFileLimit);
        if (!tail.isEmpty()) {
            combined.append(QStringLiteral("=== %1 ===").arg(QDir::toNativeSeparators(path)));
            combined.append(tail);
            combined.append(QString());
        }
    }

#if !defined(Q_OS_WIN) && !defined(Q_OS_MACOS)
    if (combined.isEmpty()) {
        QString journalOut;
        if (runOsCommand(
                QStringLiteral("journalctl"),
                {QStringLiteral("-u"), QStringLiteral("bitvoid-server.service"), QStringLiteral("-n"), QString::number(qMax(20, maxLines)), QStringLiteral("--no-pager")},
                &journalOut
            ) && !journalOut.trimmed().isEmpty()) {
            combined.append(QStringLiteral("=== systemd journal (bitvoid-server.service) ==="));
            combined.append(journalOut.split(QLatin1Char('\n')));
        }
    }
#endif

    if (combined.isEmpty()) {
        return {
            QStringLiteral("No offline Server log entries found yet."),
            QStringLiteral("Checked: %1").arg(QDir::toNativeSeparators(resolveDefaultLogFilePath()))
        };
    }

    while (!combined.isEmpty() && combined.last().isEmpty()) {
        combined.removeLast();
    }
    return combined;
}
