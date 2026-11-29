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

#include <QFile>
#include <QJSEngine>
#include <QQmlEngine>
#include <QTextStream>

#include "DashboardBackend.h"

int main(int argc, char *argv[]) {
    QApplication app(argc, argv);
    app.setOrganizationName(QStringLiteral("AirMesh"));
    app.setApplicationName(QStringLiteral("AirMesh Server"));
    app.setApplicationVersion(QStringLiteral("1.3.4"));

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

    // Design tokens. QQmlComponent parses QML, not JavaScript, so the token file is
    // evaluated with QJSEngine and the resulting object exposed as `theme`.
    QJSEngine themeEngine;
    QFile themeFile(QStringLiteral(":/qt/qml/AirMeshDesktop/qml/theme.js"));
    if (!themeFile.open(QIODevice::ReadOnly | QIODevice::Text)) {
        qWarning("Could not open the bundled theme tokens.");
    } else {
        const QString themeSource = QString::fromUtf8(themeFile.readAll());
        themeFile.close();
        QJSValue tokens = themeEngine.evaluate(themeSource, QStringLiteral("theme.js"));
        if (tokens.isError()) {
            qWarning("theme.js failed: %s", qPrintable(tokens.toString()));
        } else {
            engine.rootContext()->setContextProperty(QStringLiteral("theme"), tokens.toVariant());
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
