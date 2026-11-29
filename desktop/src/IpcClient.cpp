#include "IpcClient.h"

#include <QDir>
#include <QFileInfo>
#include <QJsonDocument>
#include <QLocalSocket>
#include <QStandardPaths>
#include <QTimer>
#include <memory>

IpcClient::IpcClient(QObject *parent)
    : QObject(parent)
    , m_ipcPath(resolveDefaultIpcPath())
{
}

QString IpcClient::resolveDefaultIpcPath() {
    const QByteArray envPath = qgetenv("AIRMESH_IPC_PATH");
    if (!envPath.isEmpty()) {
        return QString::fromUtf8(envPath);
    }
#ifdef Q_OS_WIN
    return QStringLiteral("\\\\.\\pipe\\airmesh-server-admin");
#elif defined(Q_OS_MACOS)
    const QString dataDir = QDir::home().filePath(QStringLiteral("Library/Application Support/AirMeshServer"));
    return QDir(dataDir).filePath(QStringLiteral("airmesh-admin.sock"));
#else
    const QByteArray envDataDir = qgetenv("AIRMESH_DATA_DIR");
    if (!envDataDir.isEmpty()) {
        return QDir(QString::fromUtf8(envDataDir)).filePath(QStringLiteral("airmesh-admin.sock"));
    }
    const QString xdg = QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation);
    const QString systemSocket = QStringLiteral("/var/lib/airmesh-server/airmesh-admin.sock");
    const QString userSocket = QDir(xdg + QStringLiteral("/airmesh-server")).filePath(QStringLiteral("airmesh-admin.sock"));
    if (QFileInfo::exists(systemSocket)) {
        return systemSocket;
    }
    if (QFileInfo::exists(userSocket)) {
        return userSocket;
    }
    if (QFileInfo::exists(QStringLiteral("/var/lib/airmesh-server"))) {
        return systemSocket;
    }
    return userSocket;
#endif
}

void IpcClient::setIpcPath(const QString &path) {
    if (!path.trimmed().isEmpty()) {
        m_ipcPath = path.trimmed();
        m_hasCustomPath = true;
    }
}

QString IpcClient::ipcPath() const {
    return m_hasCustomPath ? m_ipcPath : resolveDefaultIpcPath();
}

void IpcClient::setAuthToken(const QString &token) {
    m_authToken = token;
}

QString IpcClient::authToken() const {
    return m_authToken;
}

void IpcClient::sendRequest(const QString &method,
                            const QJsonObject &params,
                            ResultCallback callback,
                            int timeoutMs)
{
    const QString targetPath = ipcPath();
    m_ipcPath = targetPath;

    auto *socket = new QLocalSocket(this);
    auto *timer = new QTimer(socket);
    timer->setSingleShot(true);

    auto settled = std::make_shared<bool>(false);
    auto buffer = std::make_shared<QByteArray>();
    const quint64 reqId = m_nextId++;

    QJsonObject finalParams = params;
    // Never leak the credential into method parameters.
    finalParams.remove(QStringLiteral("authToken"));

    QJsonObject payload{
        {QStringLiteral("jsonrpc"), QStringLiteral("2.0")},
        {QStringLiteral("id"), static_cast<qint64>(reqId)},
        {QStringLiteral("method"), method},
        {QStringLiteral("params"), finalParams}
    };
    // The IPC server reads the credential from the JSON-RPC envelope (request level),
    // matching src/ipc/adminIpcClient.js and the airmesh-admin CLI. Sending it inside
    // `params` made every authenticated command fail with
    // "Administrator authentication is required."
    if (!m_authToken.isEmpty()) {
        payload.insert(QStringLiteral("authToken"), m_authToken);
    }

    const QByteArray wire = QJsonDocument(payload).toJson(QJsonDocument::Compact) + '\n';

    auto finish = [socket, timer, settled, callback](bool ok, const QJsonObject &res, const QString &err) {
        if (*settled) return;
        *settled = true;
        timer->stop();
        socket->disconnectFromServer();
        socket->deleteLater();
        if (callback) {
            callback(ok, res, err);
        }
    };

    connect(timer, &QTimer::timeout, socket, [finish]() {
        finish(false, QJsonObject{}, QStringLiteral("Timed out waiting for response from local AirMesh Server IPC."));
    });

    connect(socket, &QLocalSocket::connected, socket, [socket, wire]() {
        socket->write(wire);
        socket->flush();
    });

    connect(socket, &QLocalSocket::readyRead, socket, [socket, buffer, finish]() {
        buffer->append(socket->readAll());
        const int nl = buffer->indexOf('\n');
        if (nl < 0) return;

        const QByteArray line = buffer->left(nl).trimmed();
        QJsonParseError parseError{};
        const QJsonDocument doc = QJsonDocument::fromJson(line, &parseError);
        if (parseError.error != QJsonParseError::NoError || !doc.isObject()) {
            finish(false, QJsonObject{}, QStringLiteral("Invalid JSON-RPC response from local Server."));
            return;
        }
        const QJsonObject obj = doc.object();
        if (obj.contains(QStringLiteral("error")) && obj.value(QStringLiteral("error")).isObject()) {
            const QJsonObject errObj = obj.value(QStringLiteral("error")).toObject();
            const QString msg = errObj.value(QStringLiteral("message")).toString(QStringLiteral("Unknown IPC error"));
            finish(false, errObj, msg);
            return;
        }
        finish(true, obj.value(QStringLiteral("result")).toObject(), QString{});
    });

    connect(socket, &QLocalSocket::errorOccurred, socket, [socket, targetPath, finish](QLocalSocket::LocalSocketError err) {
        if (err == QLocalSocket::PeerClosedError) return;
        if (err == QLocalSocket::ServerNotFoundError || err == QLocalSocket::ConnectionRefusedError) {
            finish(
                false,
                QJsonObject{},
                QStringLiteral(
                    "AirMesh Server background service is not running yet (local IPC endpoint %1 is unavailable). "
                    "Click \"Start Service\" below to start the server."
                ).arg(targetPath)
            );
            return;
        }
        if (err == QLocalSocket::SocketAccessError) {
            finish(
                false,
                QJsonObject{},
                QStringLiteral(
                    "Permission denied connecting to local IPC endpoint %1. "
                    "Run AirMesh Server as Administrator (Windows) or ensure your user has access to the service socket."
                ).arg(targetPath)
            );
            return;
        }
        finish(false, QJsonObject{}, QStringLiteral("Local IPC connection error: %1").arg(socket->errorString()));
    });

    timer->start(timeoutMs);
    // QLocalSocket expects the bare pipe name on Windows ("airmesh-server-admin"), not the full
    // "\\\\.\\pipe\\..." path that the Node server listens on. Passing the full path fails with "Invalid name".
    QString serverName = targetPath;
    const QString pipePrefix = QStringLiteral("\\\\.\\pipe\\");
    if (serverName.startsWith(pipePrefix, Qt::CaseInsensitive)) {
        serverName = serverName.mid(pipePrefix.size());
    }
    socket->connectToServer(serverName);
}
