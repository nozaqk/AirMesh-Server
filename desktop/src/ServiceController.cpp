#include "ServiceController.h"

#include <QByteArray>
#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QFileDevice>
#include <QFileInfo>
#include <QElapsedTimer>
#include <QLocalSocket>
#include <QProcess>
#include <QProcessEnvironment>
#include <QRandomGenerator>
#include <QStandardPaths>
#include <QTextStream>
#include <QThread>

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

bool ServiceController::runOsCommand(const QString &program, const QStringList &args, QString *out,
                                     int timeoutMs) const {
    QProcess proc;
    proc.setProcessChannelMode(QProcess::MergedChannels);
    proc.start(program, args);
    if (!proc.waitForFinished(timeoutMs)) {
        proc.kill();
        proc.waitForFinished(2000);
        if (out) *out = QStringLiteral("Timed out after %1s waiting for %2").arg(timeoutMs / 1000).arg(program);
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
    const QString configured = qEnvironmentVariable("AIRMESH_SERVICE_WRAPPER");
    if (!configured.trimmed().isEmpty()) {
        return configured.trimmed();
    }
#ifdef Q_OS_WIN
    const QString appDir = QCoreApplication::applicationDirPath();
    const QString relativeCandidate = QDir::cleanPath(QDir(appDir).filePath(QStringLiteral("../AirMeshServer.exe")));
    if (QFileInfo::exists(relativeCandidate)) {
        return relativeCandidate;
    }
    const QString progFiles = qEnvironmentVariable("ProgramFiles", QStringLiteral("C:/Program Files"));
    const QStringList fallbacks = {
        QDir(progFiles + QStringLiteral("/AirMesh Server")).filePath(QStringLiteral("AirMeshServer.exe")),
        QDir(progFiles + QStringLiteral("/AirMesh Server")).filePath(QStringLiteral("AirMeshServer.exe"))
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
    const QStringList unitArgs = {action, QStringLiteral("airmesh-server.service")};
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

    QString dataDir = qEnvironmentVariable("AIRMESH_DATA_DIR");
    if (dataDir.trimmed().isEmpty()) {
        const QString xdg = QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation);
        dataDir = QDir(xdg).filePath(QStringLiteral("airmesh-server"));
    }
    QDir().mkpath(dataDir);
    QFile::setPermissions(dataDir, QFileDevice::ReadOwner | QFileDevice::WriteOwner | QFileDevice::ExeOwner);

    const QString envPath = QDir(dataDir).filePath(QStringLiteral("server.env"));
    if (!QFileInfo::exists(envPath)) {
        QFile envFile(envPath);
        if (envFile.open(QIODevice::WriteOnly | QIODevice::Text | QIODevice::Truncate)) {
            QTextStream ts(&envFile);
            ts << "AIRMESH_TOKEN_SECRET=" << generateRandomBase64Secret() << "\n"
               << "AIRMESH_HOST=0.0.0.0\n"
               << "AIRMESH_PORT=8787\n"
               << "AIRMESH_DISPLAY_NAME=AirMesh Local Server\n"
               << "AIRMESH_USE_OS_DATA_DIR=true\n"
               << "AIRMESH_DATA_DIR=" << dataDir << "\n"
               << "AIRMESH_DEPLOYMENT_MODE=self-hosted\n"
               << "AIRMESH_NETWORK_MODE=lan\n";
            envFile.close();
            envFile.setPermissions(QFileDevice::ReadOwner | QFileDevice::WriteOwner);
        }
    }

    QProcess proc;
    proc.setProgram(nodeBin);
    proc.setArguments({serverEntry});
    proc.setWorkingDirectory(serverDir);
    QProcessEnvironment env = QProcessEnvironment::systemEnvironment();
    env.insert(QStringLiteral("AIRMESH_USE_OS_DATA_DIR"), QStringLiteral("true"));
    env.insert(QStringLiteral("AIRMESH_DATA_DIR"), dataDir);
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
    if (runOsCommand(QStringLiteral("sc.exe"), {QStringLiteral("query"), QStringLiteral("AirMeshServer")}, &out)) {
        if (out.contains(QStringLiteral("RUNNING"), Qt::CaseInsensitive)) return QStringLiteral("running");
        if (out.contains(QStringLiteral("STOPPED"), Qt::CaseInsensitive)) return QStringLiteral("stopped");
        return QStringLiteral("transitioning");
    }
    return QStringLiteral("not-installed");
#elif defined(Q_OS_MACOS)
    if (runOsCommand(QStringLiteral("launchctl"), {QStringLiteral("list")}, &out)) {
        const QStringList lines = out.split(QLatin1Char('\n'));
        for (const QString &line : lines) {
            if (!line.trimmed().endsWith(QStringLiteral("com.airmesh.server"))) continue;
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
    if (runOsCommand(QStringLiteral("systemctl"), {QStringLiteral("is-active"), QStringLiteral("airmesh-server.service")}, &out)) {
        return QStringLiteral("running");
    }
    if (out.contains(QStringLiteral("inactive")) || out.contains(QStringLiteral("failed")) || out.contains(QStringLiteral("activating"))) {
        return out.trimmed();
    }
    return QStringLiteral("not-installed");
#endif
}

#ifdef Q_OS_WIN
bool ServiceController::waitForLocalIpc(int timeoutMs) const {
    // The Windows IPC endpoint is a named pipe, not a filesystem entry, so probe it by
    // connecting. QLocalSocket wants the bare pipe name (see IpcClient::sendRequest).
    QElapsedTimer timer;
    timer.start();
    while (timer.elapsed() < timeoutMs) {
        QLocalSocket probe;
        probe.connectToServer(QStringLiteral("airmesh-server-admin"));
        if (probe.waitForConnected(500)) {
            probe.disconnectFromServer();
            return true;
        }
        QThread::msleep(250);
    }
    return false;
}

bool ServiceController::runInstallScript(const QString &installScript, const QString &installRoot,
                                        QString *outputMessage, const QString *previousOutput) const {
    QString detail;
    const bool ok = runOsCommand(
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
        &detail,
        180000  // service reinstall: stop, delete, re-create, start and wait for readiness
    );
    if (outputMessage) {
        // Keep the original start failure visible when the repair itself also fails.
        *outputMessage = ok || !previousOutput || previousOutput->trimmed().isEmpty()
            ? detail
            : QStringLiteral("%1 | %2").arg(*previousOutput, detail);
    }
    return ok;
}
#endif

bool ServiceController::startService(QString *outputMessage) const {
    const QString currentStatus = queryServiceStatus();
    if (currentStatus == QStringLiteral("running")) {
        if (outputMessage) *outputMessage = QStringLiteral("Service is already running.");
        return true;
    }

#ifdef Q_OS_WIN
    // Resolve the install root from the executable location. Nothing below calls
    // QFileInfo::exists() on a declared-but-uninitialised QString: QString()
    // normalises to an empty string, while a null QString would abort in Qt 6.
    const QString appDir = QCoreApplication::applicationDirPath();
    const QString installRoot = QDir::cleanPath(QDir(appDir).filePath(QStringLiteral("..")));
    const QString installScript = QDir(installRoot).filePath(QStringLiteral("packaging/windows/install-service.ps1"));
    const QString wrapper = QDir(installRoot).filePath(QStringLiteral("AirMeshServer.exe"));
    const bool scriptAvailable = QFileInfo::exists(installScript);
    const bool wrapperAvailable = QFileInfo::exists(wrapper);
    const bool registered = currentStatus != QStringLiteral("not-installed");

    // A plain "wrapper start" only repairs a healthy registration. When the service is
    // absent, or registered but unable to start, (re)install it: that recreates the SCM
    // entry, re-validates the bundled runtime, rewrites a damaged configuration, and
    // writes diagnostics. Without this, one failed start leaves "Start Service"
    // permanently broken with only a generic IPC error.
    if (scriptAvailable && !registered) {
        return runInstallScript(installScript, installRoot, outputMessage);
    }

    QString startOutput;
    const bool started = wrapperAvailable
        ? runOsCommand(wrapper, {QStringLiteral("start")}, &startOutput, 120000)
        : runOsCommand(QStringLiteral("sc.exe"), {QStringLiteral("start"), QStringLiteral("AirMeshServer")}, &startOutput);

    if (started && waitForLocalIpc(15000)) {
        if (outputMessage) *outputMessage = startOutput;
        return true;
    }

    if (scriptAvailable) {
        // The service would not start from its existing registration; repair it once and
        // keep the original failure in the message when the repair also fails.
        return runInstallScript(installScript, installRoot, outputMessage, &startOutput);
    }

    if (outputMessage) *outputMessage = startOutput;
    return false;
#elif defined(Q_OS_MACOS)
    const QString domain = QStringLiteral("gui/%1").arg(static_cast<qulonglong>(::getuid()));
    if (currentStatus == QStringLiteral("not-installed")) {
        const QString appDir = QCoreApplication::applicationDirPath();
        const QString plistTemplate = QDir::cleanPath(QDir(appDir).filePath(QStringLiteral("../Resources/com.airmesh.server.plist")));
        const QString bundleRoot = QDir::cleanPath(QDir(appDir).filePath(QStringLiteral("../..")));
        if (QFileInfo::exists(plistTemplate)) {
            QFile srcFile(plistTemplate);
            if (srcFile.open(QIODevice::ReadOnly | QIODevice::Text)) {
                QString plistContent = QString::fromUtf8(srcFile.readAll());
                srcFile.close();
                plistContent.replace(QStringLiteral("/Applications/AirMesh Server.app"), bundleRoot);
                plistContent.replace(QStringLiteral("/Applications/AirMesh Server.app"), bundleRoot);
                const QString launchAgentsDir = QDir::home().filePath(QStringLiteral("Library/LaunchAgents"));
                QDir().mkpath(launchAgentsDir);
                const QString plistDest = QDir(launchAgentsDir).filePath(QStringLiteral("com.airmesh.server.plist"));
                QFile dstFile(plistDest);
                if (dstFile.open(QIODevice::WriteOnly | QIODevice::Text | QIODevice::Truncate)) {
                    dstFile.write(plistContent.toUtf8());
                    dstFile.close();
                    dstFile.setPermissions(QFileDevice::ReadOwner | QFileDevice::WriteOwner);
                    QString ignored;
                    runOsCommand(QStringLiteral("launchctl"), {QStringLiteral("bootout"), domain, plistDest}, &ignored);
                    runOsCommand(QStringLiteral("launchctl"), {QStringLiteral("bootstrap"), domain, plistDest}, outputMessage);
                    runOsCommand(QStringLiteral("launchctl"), {QStringLiteral("enable"), domain + QStringLiteral("/com.airmesh.server")}, &ignored);
                }
            }
        }
    }
    if (runOsCommand(QStringLiteral("launchctl"), {QStringLiteral("kickstart"), QStringLiteral("-k"), domain + QStringLiteral("/com.airmesh.server")}, outputMessage)) {
        return true;
    }
    return runOsCommand(QStringLiteral("launchctl"), {QStringLiteral("start"), QStringLiteral("com.airmesh.server")}, outputMessage);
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
        return runOsCommand(wrapper, {QStringLiteral("stop")}, outputMessage, 60000);
    }
    return runOsCommand(QStringLiteral("sc.exe"), {QStringLiteral("stop"), QStringLiteral("AirMeshServer")}, outputMessage);
#elif defined(Q_OS_MACOS)
    return runOsCommand(QStringLiteral("launchctl"), {QStringLiteral("stop"), QStringLiteral("com.airmesh.server")}, outputMessage);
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
            if (!runOsCommand(wrapper, {QStringLiteral("stop")}, &stopOut, 60000)) {
                if (outputMessage) *outputMessage = stopOut;
                return false;
            }
        }
        return runOsCommand(wrapper, {QStringLiteral("start")}, outputMessage, 120000);
    }
    QString stopOut;
    stopService(&stopOut);
    return startService(outputMessage);
#elif defined(Q_OS_MACOS)
    const QString domain = QStringLiteral("gui/%1").arg(static_cast<qulonglong>(::getuid()));
    if (runOsCommand(QStringLiteral("launchctl"), {QStringLiteral("kickstart"), QStringLiteral("-k"), domain + QStringLiteral("/com.airmesh.server")}, outputMessage)) {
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
    const QByteArray envLogDir = qgetenv("AIRMESH_LOG_DIR");
    if (!envLogDir.isEmpty()) {
        return QDir(QString::fromUtf8(envLogDir)).filePath(QStringLiteral("airmesh-server.log"));
    }
#ifdef Q_OS_WIN
    const QString progData = qEnvironmentVariable("PROGRAMDATA", QStringLiteral("C:/ProgramData"));
    return QDir(progData + QStringLiteral("/AirMeshServer/logs")).filePath(QStringLiteral("airmesh-server.log"));
#elif defined(Q_OS_MACOS)
    const QString dataDir = QDir::home().filePath(QStringLiteral("Library/Application Support/AirMeshServer"));
    return QDir(dataDir + QStringLiteral("/logs")).filePath(QStringLiteral("airmesh-server.log"));
#else
    const QByteArray envDataDir = qgetenv("AIRMESH_DATA_DIR");
    if (!envDataDir.isEmpty()) {
        return QDir(QString::fromUtf8(envDataDir) + QStringLiteral("/logs")).filePath(QStringLiteral("airmesh-server.log"));
    }
    const QString sysLog = QStringLiteral("/var/lib/airmesh-server/logs/airmesh-server.log");
    if (QFileInfo::exists(sysLog)) return sysLog;
    const QString xdg = QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation);
    return QDir(xdg + QStringLiteral("/airmesh-server/logs")).filePath(QStringLiteral("airmesh-server.log"));
#endif
}

QStringList ServiceController::resolveOfflineLogPaths() {
    QStringList paths;
    paths.append(resolveDefaultLogFilePath());
#ifdef Q_OS_WIN
    const QString progData = qEnvironmentVariable("PROGRAMDATA", QStringLiteral("C:/ProgramData"));
    const QString svcLogs = progData + QStringLiteral("/AirMeshServer/service-logs");
    paths.append(QDir(svcLogs).filePath(QStringLiteral("AirMeshServer.err.log")));
    paths.append(QDir(svcLogs).filePath(QStringLiteral("AirMeshServer.out.log")));
    paths.append(QDir(svcLogs).filePath(QStringLiteral("AirMeshServer.wrapper.log")));
    paths.append(QDir(svcLogs).filePath(QStringLiteral("install-service.log")));
    paths.append(QDir(progData + QStringLiteral("/AirMeshServer/logs")).filePath(QStringLiteral("installer-service.log")));
#elif defined(Q_OS_MACOS)
    paths.append(QStringLiteral("/tmp/airmesh-server.stderr.log"));
    paths.append(QStringLiteral("/tmp/airmesh-server.stdout.log"));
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

#ifdef Q_OS_WIN
    if (combined.isEmpty()) {
        for (const QString &action : {QStringLiteral("qc"), QStringLiteral("queryex")}) {
            QString diagnostic;
            runOsCommand(QStringLiteral("sc.exe"), {action, QStringLiteral("AirMeshServer")}, &diagnostic);
            if (!diagnostic.isEmpty()) {
                combined.append(QStringLiteral("=== sc.exe %1 AirMeshServer ===").arg(action));
                combined.append(diagnostic.split(QLatin1Char('\n')));
            }
        }
    }
#elif !defined(Q_OS_MACOS)
    if (combined.isEmpty()) {
        QString journalOut;
        if (runOsCommand(
                QStringLiteral("journalctl"),
                {QStringLiteral("-u"), QStringLiteral("airmesh-server.service"), QStringLiteral("-n"), QString::number(qMax(20, maxLines)), QStringLiteral("--no-pager")},
                &journalOut
            ) && !journalOut.trimmed().isEmpty()) {
            combined.append(QStringLiteral("=== systemd journal (airmesh-server.service) ==="));
            combined.append(journalOut.split(QLatin1Char('\n')));
        }
    }
#endif

    if (combined.isEmpty()) {
        QStringList message;
        message.append(QStringLiteral("No offline Server log entries found yet."));
        message.append(QStringLiteral("Checked:"));
        for (const QString &path : candidates) {
            message.append(QStringLiteral("  %1").arg(QDir::toNativeSeparators(path)));
        }
        return message;
    }

    while (!combined.isEmpty() && combined.last().isEmpty()) {
        combined.removeLast();
    }
    return combined;
}
