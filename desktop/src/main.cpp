#include <QApplication>
#include <QDir>
#include <QFile>
#include <QIcon>
#include <QMenu>
#include <QQmlApplicationEngine>
#include <QQmlComponent>
#include <QQmlContext>
#include <QQuickStyle>
#include <QQuickWindow>
#include <QStyle>
#include <QSystemTrayIcon>
#include <QTimer>
#include <QWindow>

#include <QQmlEngine>

#include "DashboardBackend.h"
#include "ThemeTokens.h"

namespace {

// Where the self-test leaves its verdict. The desktop binary is a GUI-subsystem
// executable: on Windows it has no console at all, so stdout capture in CI comes back
// empty even when the run succeeded. A file next to the binary is the reliable channel.
QString selfTestReportPath() {
    return QDir(QCoreApplication::applicationDirPath())
        .filePath(QStringLiteral("airmesh-selftest.log"));
}

// Loads every screen from the bundled resources. Used by --self-test so the *shipped*
// binary can prove it is able to construct its own UI, which the old offscreen test
// (loading files from the source tree) could not do.
void writeSelfTestReport(const QStringList &lines) {
    QFile report(selfTestReportPath());
    if (report.open(QIODevice::WriteOnly | QIODevice::Text | QIODevice::Truncate)) {
        report.write(lines.join(QLatin1Char('\n')).toUtf8());
        report.write("\n");
    }
}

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

    QStringList report;
    int failures = 0;
    for (const QString &screen : screens) {
        QQmlComponent component(&engine,
            QUrl(QStringLiteral("qrc:/qt/qml/AirMeshDesktop/qml/") + screen));
        if (!component.isReady()) {
            const QString line = QStringLiteral("FAIL %1 %2").arg(screen, component.errorString());
            qCritical().noquote() << line;
            report << line;
            failures++;
            continue;
        }
        QObject *object = component.create();
        if (!object) {
            const QString line = QStringLiteral("FAIL (create) %1 %2").arg(screen, component.errorString());
            qCritical().noquote() << line;
            report << line;
            failures++;
            continue;
        }
        delete object;
        const QString line = QStringLiteral("ok %1").arg(screen);
        qInfo().noquote() << line;
        report << line;
    }

    if (failures > 0) {
        report << QStringLiteral("self-test: FAIL %1 screen(s) failed to load").arg(failures);
        writeSelfTestReport(report);
        qCritical() << failures << "screen(s) failed to load";
        return 1;
    }
    report << QStringLiteral("self-test: PASS all screens loaded from the bundled resources");
    writeSelfTestReport(report);
    qInfo() << "all screens loaded from the bundled resources";
    return 0;
}

} // namespace

int main(int argc, char *argv[]) {
    QApplication app(argc, argv);
    app.setOrganizationName(QStringLiteral("AirMesh"));
    app.setApplicationName(QStringLiteral("AirMesh Server"));
    app.setApplicationVersion(QStringLiteral("1.3.8"));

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

    // Development/CI helper: render a screen and write it to a PNG. Used to review layout
    // changes without a display. Never reachable from normal launch.
    const QStringList args = app.arguments();
    const int shotFlag = args.indexOf(QStringLiteral("--screenshot"));
    if (shotFlag >= 0 && shotFlag + 1 < args.size()) {
        const QString target = args.at(shotFlag + 1);
        const int tabFlag = args.indexOf(QStringLiteral("--screenshot-tab"));
        if (tabFlag >= 0 && tabFlag + 1 < args.size()) {
            engine.rootContext()->setContextProperty(QStringLiteral("previewTab"),
                                                     args.at(tabFlag + 1).toInt());
            // A dashboard shot needs data; without it every screen renders its empty state
            // and the review tells you nothing about layout.
            backend.loadDemoState();
            if (args.contains(QStringLiteral("--screenshot-rail"))) {
                engine.rootContext()->setContextProperty(QStringLiteral("previewRail"), true);
            }
        } else {
            engine.rootContext()->setContextProperty(QStringLiteral("previewTab"), -1);
            backend.loadDemoState(true);
        }
        engine.load(url);
        if (engine.rootObjects().isEmpty()) {
            qCritical("screenshot: window creation failed");
            return 1;
        }
        auto *window = qobject_cast<QQuickWindow *>(engine.rootObjects().first());
        if (window) {
            // Offscreen surfaces still need a real size, and swapping tabs re-runs layout,
            // so wait for a frame after the switch before grabbing.
            window->resize(1360, 880);
            window->show();
        }
        QTimer::singleShot(2200, &app, [window, target]() {
            if (!window) { QCoreApplication::exit(1); return; }
            const QImage image = window->grabWindow();
            const bool saved = image.save(target);
            qInfo().noquote() << "screenshot" << (saved ? "written to" : "FAILED for")
                              << target << image.size();
            QCoreApplication::exit(saved ? 0 : 1);
        });
        return app.exec();
    }

    if (app.arguments().contains(QStringLiteral("--self-test"))) {
        // runSelfTest() writes airmesh-selftest.log next to the binary and returns the
        // verdict; CI and the release pipeline read that file, never stdout.
        return runSelfTest(engine);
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
