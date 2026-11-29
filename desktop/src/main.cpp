#include <QApplication>
#include <QFile>
#include <QIcon>
#include <QMenu>
#include <QQmlApplicationEngine>
#include <QQmlComponent>
#include <QQmlContext>
#include <QQuickStyle>
#include <QStyle>
#include <QSystemTrayIcon>
#include <QWindow>

#include <QQmlEngine>

#include "DashboardBackend.h"
#include "ThemeTokens.h"

namespace {

// Loads every screen from the bundled resources. Used by --self-test so the *shipped*
// binary can prove it is able to construct its own UI, which the old offscreen test
// (loading files from the source tree) could not do.
int runSelfTest(QQmlApplicationEngine &engine) {
    const QStringList screens = {
        QStringLiteral("Main.qml"),
        QStringLiteral("FirstRunSetupDialog.qml"),
        QStringLiteral("components/AppButton.qml"),
        QStringLiteral("components/LabeledField.qml"),
        QStringLiteral("components/NavRail.qml"),
        QStringLiteral("components/StatCard.qml"),
        QStringLiteral("components/StatusBadge.qml"),
        QStringLiteral("components/SectionHeader.qml"),
        QStringLiteral("components/Icon.qml"),
        QStringLiteral("views/OverviewView.qml"),
        QStringLiteral("views/NodesView.qml"),
        QStringLiteral("views/DevicesSessionsView.qml"),
        QStringLiteral("views/NetworkView.qml"),
        QStringLiteral("views/ActivityLogsView.qml"),
        QStringLiteral("views/SecurityView.qml"),
        QStringLiteral("views/BackupsDatabaseView.qml"),
        QStringLiteral("views/SettingsUpdatesView.qml")
    };

    int failures = 0;
    for (const QString &screen : screens) {
        QQmlComponent component(&engine,
            QUrl(QStringLiteral("qrc:/qt/qml/AirMeshDesktop/qml/") + screen));
        if (!component.isReady()) {
            qCritical().noquote() << "FAIL" << screen << component.errorString();
            failures++;
            continue;
        }
        QObject *object = component.create();
        if (!object) {
            qCritical().noquote() << "FAIL (create)" << screen << component.errorString();
            failures++;
            continue;
        }
        delete object;
        qInfo().noquote() << "ok" << screen;
    }

    if (failures > 0) {
        qCritical() << failures << "screen(s) failed to load";
        return 1;
    }
    qInfo() << "all screens loaded from the bundled resources";
    return 0;
}

} // namespace

int main(int argc, char *argv[]) {
    QApplication app(argc, argv);
    app.setOrganizationName(QStringLiteral("AirMesh"));
    app.setApplicationName(QStringLiteral("AirMesh Server"));
    app.setApplicationVersion(QStringLiteral("1.3.5"));

    const QIcon bundledIcon(QStringLiteral(":/icons/app-icon.png"));
    if (!bundledIcon.isNull()) {
        app.setWindowIcon(bundledIcon);
    }

    // Closing the dashboard window must NOT stop the background AirMesh Server service.
    app.setQuitOnLastWindowClosed(true);

    QQuickStyle::setStyle(QStringLiteral("Basic"));

    DashboardBackend backend;
    QQmlApplicationEngine engine;
    engine.rootContext()->setContextProperty(QStringLiteral("backend"), &backend);

    // Design tokens are compiled into the binary by scripts/generate-theme-header.js, so
    // there is no runtime file lookup that can silently fail and leave every screen unable
    // to bind. theme.js remains the single source of truth.
    engine.rootContext()->setContextProperty(QStringLiteral("theme"), ThemeTokens::toVariantMap());

    const QUrl url(QStringLiteral("qrc:/qt/qml/AirMeshDesktop/qml/Main.qml"));
    QObject::connect(
        &engine,
        &QQmlApplicationEngine::objectCreationFailed,
        &app,
        []() { QCoreApplication::exit(-1); },
        Qt::QueuedConnection
    );

    // Surface load failures instead of vanishing: without this the process starts, fails to
    // create a window and exits, which looks exactly like "the app does not open".
    QObject::connect(
        &engine,
        &QQmlApplicationEngine::warnings,
        &app,
        [](const QList<QQmlError> &warnings) {
            for (const QQmlError &warning : warnings) {
                qWarning("QML: %s", qPrintable(warning.toString()));
            }
        }
    );

    if (app.arguments().contains(QStringLiteral("--self-test"))) {
        // Flush and write a file as well as stderr: the packaged-binary check runs this
        // inside CI, where step logs are not always retrievable, and an empty capture
        // would otherwise make the failure impossible to diagnose.
        const int rc = runSelfTest(engine);
        QFile report(QStringLiteral("airmesh-selftest.log"));
        if (report.open(QIODevice::WriteOnly | QIODevice::Text)) {
            report.write(QStringLiteral("self-test exit=%1\n").arg(rc).toUtf8());
        }
        return rc;
    }

    engine.load(url);

    if (engine.rootObjects().isEmpty()) {
        qCritical("AirMesh Server failed to create its main window. This is a bug; "
                  "please report it with the messages above.");
        return 1;
    }

    // Optional native system tray menu when the desktop environment supports tray icons.
    // Skipped entirely under --self-test and in offscreen/CI runs.
    const bool trayWanted = QSystemTrayIcon::isSystemTrayAvailable()
                            && !engine.rootObjects().isEmpty()
                            && !qEnvironmentVariableIsSet("QT_QPA_PLATFORM");
    if (trayWanted) {
        auto *mainWindow = qobject_cast<QWindow *>(engine.rootObjects().first());
        auto *tray = new QSystemTrayIcon(&app);
        QIcon trayIcon = app.windowIcon();
        if (trayIcon.isNull() && app.style()) {
            trayIcon = app.style()->standardIcon(QStyle::SP_ComputerIcon);
        }
        if (!trayIcon.isNull()) {
            tray->setIcon(trayIcon);
        }
        tray->setToolTip(QStringLiteral("AirMesh Server (Background Service Independent)"));
        auto *menu = new QMenu();
        menu->addAction(QStringLiteral("Show AirMesh Server"), [mainWindow]() {
            if (mainWindow) {
                mainWindow->show();
                mainWindow->raise();
                mainWindow->requestActivate();
            }
        });
        menu->addAction(QStringLiteral("Refresh Metrics"), [&backend]() {
            backend.refreshAll();
        });
        menu->addSeparator();
        menu->addAction(QStringLiteral("Close AirMesh Server (Keep Server Running)"), &app, &QCoreApplication::quit);
        tray->setContextMenu(menu);
        tray->show();
    }

    return app.exec();
}
