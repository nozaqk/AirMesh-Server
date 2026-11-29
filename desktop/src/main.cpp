#include <QApplication>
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

#include <QFile>
#include <QTextStream>

#include "DashboardBackend.h"

int main(int argc, char *argv[]) {
    QApplication app(argc, argv);
    app.setOrganizationName(QStringLiteral("AirMesh"));
    app.setApplicationName(QStringLiteral("AirMesh Server"));
    app.setApplicationVersion(QStringLiteral("1.3.0"));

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

    // Design tokens. Registered as a context property rather than a QML singleton so the
    // theme is available before any component is created.
    QQmlComponent themeComponent(&engine, QUrl(QStringLiteral("qrc:/qt/qml/AirMeshDesktop/qml/theme.js")));
    if (themeComponent.isReady()) {
        if (QObject *theme = themeComponent.create()) {
            engine.rootContext()->setContextProperty(QStringLiteral("theme"), theme);
        }
    }

    const QUrl url(QStringLiteral("qrc:/qt/qml/AirMeshDesktop/qml/Main.qml"));
    QObject::connect(
        &engine,
        &QQmlApplicationEngine::objectCreationFailed,
        &app,
        []() { QCoreApplication::exit(-1); },
        Qt::QueuedConnection
    );
    engine.load(url);

    // Optional native system tray menu when desktop environment supports system tray icons.
    if (QSystemTrayIcon::isSystemTrayAvailable() && !engine.rootObjects().isEmpty()) {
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
