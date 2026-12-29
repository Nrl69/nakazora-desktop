#include <QDir>
#include <QFontDatabase>
#include <QGuiApplication>
#include <QIcon>
#include <QKeyEvent>
#include <QMouseEvent>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQmlEngine>
#include <QQmlExpression>
#include <QQuickStyle>
#include <QQuickWindow>
#include <QSettings>
#include <QTextStream>
#include <QThread>
#include <QTimer>
#include <cstdio>
#include <malloc.h>

#include "actions.h"
#include "graph.h"
#include "history.h"
#include "iconprovider.h"
#include "perfdata.h"
#include "processmodel.h"
#include "sampler.h"
#include "services.h"
#include "startup.h"

Q_DECLARE_METATYPE(SnapshotPtr)

// Connects the sampling thread to whatever page is showing. Only the visible page's model is rebuilt on each sample;
// the others get the latest sample when they are opened.
class Controller : public QObject
{
    Q_OBJECT
    Q_PROPERTY(int intervalMs READ intervalMs WRITE setIntervalMs NOTIFY intervalChanged)
    Q_PROPERTY(QString page READ page WRITE setPage NOTIFY pageChanged)
    Q_PROPERTY(bool gpuAvailable READ gpuAvailable CONSTANT)
    Q_PROPERTY(bool netAvailable READ netAvailable CONSTANT)

public:
    Controller(Sampler *sampler, ProcessModel *procs, ProcessModel *details, ProcessModel *users, PerfData *perf, History *history, QObject *parent)
        : QObject(parent), m_sampler(sampler), m_procs(procs), m_details(details), m_users(users), m_perf(perf), m_history(history)
    {
    }
    int intervalMs() const { return m_interval; }
    void setIntervalMs(int ms)
    {
        if (ms == m_interval)
            return;
        m_interval = ms;
        m_perf->setIntervalMs(ms);
        QMetaObject::invokeMethod(m_sampler, "setInterval", Qt::QueuedConnection, Q_ARG(int, ms));
        emit intervalChanged();
    }
    QString page() const { return m_page; }
    void setPage(const QString &p)
    {
        if (p == m_page)
            return;
        auto isTable = [](const QString &page) {
            return page == QLatin1String("processes") || page == QLatin1String("details") || page == QLatin1String("users");
        };
        const bool wasTable = isTable(m_page);
        m_page = p;
        m_perf->setActive(p == QLatin1String("performance"));
        const bool table = isTable(p);
        m_sampler->setDetailed(table); // atomic flag, read by the sampler thread
        if (table && !wasTable)
            refreshNow(); // the last snapshot was a light one (no memory or users): take a full one now
        else if (m_last)
            feed(m_last);
        emit pageChanged();
    }
    bool gpuAvailable() const { return m_sampler->gpuAvailable(); }
    bool netAvailable() const { return m_sampler->netAvailable(); }
    Q_INVOKABLE void refreshNow() { QMetaObject::invokeMethod(m_sampler, "sampleNow", Qt::QueuedConnection); }

    void onSnapshot(const SnapshotPtr &snap)
    {
        m_last = snap;
        m_history->addLive(*snap);
        feed(snap);
    }

signals:
    void intervalChanged();
    void pageChanged();

private:
    void feed(const SnapshotPtr &snap)
    {
        m_perf->setSnapshot(snap); // header percentages are on every table page
        if (m_page == QLatin1String("processes"))
            m_procs->setSnapshot(snap);
        else if (m_page == QLatin1String("details"))
            m_details->setSnapshot(snap);
        else if (m_page == QLatin1String("users"))
            m_users->setSnapshot(snap);
    }
    Sampler *m_sampler;
    ProcessModel *m_procs, *m_details, *m_users;
    PerfData *m_perf;
    History *m_history;
    SnapshotPtr m_last;
    int m_interval = 1000;
    QString m_page = QStringLiteral("processes");
};

namespace {
void chooseIconTheme()
{
    if (!QIcon::themeName().isEmpty() && QIcon::themeName() != QLatin1String("hicolor"))
        return;
    QSettings gtk(QDir::homePath() + QStringLiteral("/.config/gtk-3.0/settings.ini"), QSettings::IniFormat);
    QString name = gtk.value(QStringLiteral("Settings/gtk-icon-theme-name")).toString();
    if (name.isEmpty())
        name = QStringLiteral("Papirus-Dark");
    QIcon::setThemeName(name);
}

// Test driver (only with MM_SCRIPT set): replays commands through an offscreen window so pages can be checked and
// photographed without a display.   wait ms | click x y | rclick x y | dblclick x y | key Name | type text |
// snap file | eval <qml expression on the root item> | quit
class ScriptRunner : public QObject
{
public:
    ScriptRunner(QQuickWindow *w, QQmlEngine *e, const QString &file, QObject *parent)
        : QObject(parent), m_win(w), m_engine(e)
    {
        QFile f(file);
        if (f.open(QIODevice::ReadOnly | QIODevice::Text))
            m_lines = QString::fromUtf8(f.readAll()).split(QLatin1Char('\n'));
        QTimer::singleShot(0, this, [this] { next(); });
    }

private:
    void mouse(QEvent::Type t, QPointF pos, Qt::MouseButton b)
    {
        QMouseEvent ev(t, pos, pos, m_win->mapToGlobal(pos), b, t == QEvent::MouseButtonRelease ? Qt::NoButton : b, Qt::NoModifier);
        QCoreApplication::sendEvent(m_win, &ev);
    }
    void next()
    {
        while (m_pos < m_lines.size()) {
            const QString line = m_lines[m_pos++].trimmed();
            if (line.isEmpty() || line.startsWith(QLatin1Char('#')))
                continue;
            const QString cmd = line.section(QLatin1Char(' '), 0, 0);
            const QString rest = line.section(QLatin1Char(' '), 1);
            const QStringList a = rest.split(QLatin1Char(' '), Qt::SkipEmptyParts);
            if (cmd == QLatin1String("wait")) {
                QTimer::singleShot(rest.toInt(), this, [this] { next(); });
                return;
            } else if (cmd == QLatin1String("click") || cmd == QLatin1String("rclick") || cmd == QLatin1String("dblclick")) {
                const QPointF p(a.value(0).toDouble(), a.value(1).toDouble());
                const Qt::MouseButton b = cmd == QLatin1String("rclick") ? Qt::RightButton : Qt::LeftButton;
                mouse(QEvent::MouseMove, p, Qt::NoButton);
                mouse(QEvent::MouseButtonPress, p, b);
                mouse(QEvent::MouseButtonRelease, p, b);
                if (cmd == QLatin1String("dblclick")) {
                    mouse(QEvent::MouseButtonDblClick, p, b);
                    mouse(QEvent::MouseButtonRelease, p, b);
                }
            } else if (cmd == QLatin1String("key")) {
                const QKeySequence seq(rest);
                if (!seq.isEmpty()) {
                    const QKeyCombination kc = seq[0];
                    QKeyEvent press(QEvent::KeyPress, kc.key(), kc.keyboardModifiers());
                    QKeyEvent release(QEvent::KeyRelease, kc.key(), kc.keyboardModifiers());
                    QCoreApplication::sendEvent(m_win, &press);
                    QCoreApplication::sendEvent(m_win, &release);
                }
            } else if (cmd == QLatin1String("type")) {
                for (const QChar c : rest) {
                    QKeyEvent press(QEvent::KeyPress, 0, Qt::NoModifier, QString(c));
                    QCoreApplication::sendEvent(m_win, &press);
                }
            } else if (cmd == QLatin1String("snap")) {
                m_win->grabWindow().save(rest);
            } else if (cmd == QLatin1String("eval")) {
                QQmlExpression expr(qmlContext(m_win), m_win, rest);
                const QVariant v = expr.evaluate();
                QTextStream(stdout) << "eval: " << v.toString() << (expr.hasError() ? QStringLiteral(" ERROR ") + expr.error().toString() : QString()) << Qt::endl;
            } else if (cmd == QLatin1String("quit")) {
                QCoreApplication::quit();
                return;
            }
        }
        QCoreApplication::quit();
    }
    QQuickWindow *m_win;
    QQmlEngine *m_engine;
    QStringList m_lines;
    int m_pos = 0;
};
}

int main(int argc, char **argv)
{
    for (int i = 1; i < argc; ++i)
        if (qstrcmp(argv[i], "--version") == 0) {
            puts("nakazora-monitor " NAKAZORA_VERSION);
            return 0;
        }
    mallopt(M_ARENA_MAX, 2);
    for (int i = 1; i < argc; ++i)
        if (qstrcmp(argv[i], "--record") == 0) {
            // run by the systemd user timer: add app usage to the history file and exit, no window
            QCoreApplication app(argc, argv);
            app.setApplicationName(QStringLiteral("nakazora-monitor"));
            return History::recordOnce() ? 0 : 1;
        }

    QGuiApplication app(argc, argv);
    app.setApplicationName(QStringLiteral("nakazora-monitor"));
    app.setOrganizationName(QStringLiteral("nakazora"));
    app.setApplicationDisplayName(QStringLiteral("Nakazora Monitor"));
    app.setApplicationVersion(QStringLiteral(NAKAZORA_VERSION));
    app.setDesktopFileName(QStringLiteral("nakazora-monitor"));
    // software drawing: the app is mostly text and small graphs; it needs no video memory and keeps the graphics driver
    // libraries out of its memory (a session can set QSG_RHI_BACKEND for every Qt app, so software is asked for here)
    QQuickWindow::setGraphicsApi(QSGRendererInterface::Software);
    QQuickStyle::setStyle(QStringLiteral("Basic"));
    for (const char *f : {"selawk", "selawksb", "selawkb", "selawkl"})
        QFontDatabase::addApplicationFont(QStringLiteral(":/fonts/%1.ttf").arg(QLatin1String(f)));
    QFont font(QStringLiteral("Selawik"));
    font.setPixelSize(14);
    font.setHintingPreference(QFont::PreferNoHinting);
    app.setFont(font);
    chooseIconTheme();
    QIcon icon;
    for (int size : {16, 32, 48, 256}) icon.addFile(QStringLiteral(":/icon-%1.png").arg(size), QSize(size, size));
    app.setWindowIcon(icon);

    qRegisterMetaType<SnapshotPtr>("SnapshotPtr");
    // own URI: a file inside the NakazoraMonitor module importing that same module crashes the QML type loader
    qmlRegisterType<LineGraph>("NakazoraMonitor.Graph", 1, 0, "LineGraph");

    QSettings settings;
    const int interval = settings.value(QStringLiteral("updateSpeed"), 1000).toInt();

    auto *thread = new QThread(&app);
    thread->setObjectName(QStringLiteral("sampler"));
    auto *sampler = new Sampler;
    sampler->moveToThread(thread);
    QObject::connect(thread, &QThread::finished, sampler, &QObject::deleteLater);
    thread->start(QThread::LowPriority);

    auto *procs = new ProcessModel(&app);
    auto *details = new ProcessModel(&app);
    details->setMode(ProcessModel::Details);
    auto *users = new ProcessModel(&app);
    users->setMode(ProcessModel::Users);
    auto *perf = new PerfData(sampler, &app);
    perf->setIntervalMs(interval);
    auto *actions = new Actions(&app);
    auto *history = new History(&app);
    auto *startup = new StartupApps(&app);
    auto *services = new Services(&app);
    auto *controller = new Controller(sampler, procs, details, users, perf, history, &app);
    controller->setIntervalMs(interval);
    QObject::connect(sampler, &Sampler::snapshot, controller, &Controller::onSnapshot, Qt::QueuedConnection);
    // a process ended through the app: look again at once instead of waiting for the next tick
    QObject::connect(actions, &Actions::processEnded, controller, &Controller::refreshNow);

    QQmlApplicationEngine engine;
    engine.addImageProvider(QStringLiteral("icon"), new IconProvider);
    QQmlContext *ctx = engine.rootContext();
    ctx->setContextProperty(QStringLiteral("processModel"), procs);
    ctx->setContextProperty(QStringLiteral("detailsModel"), details);
    ctx->setContextProperty(QStringLiteral("usersModel"), users);
    ctx->setContextProperty(QStringLiteral("perf"), perf);
    ctx->setContextProperty(QStringLiteral("actions"), actions);
    ctx->setContextProperty(QStringLiteral("controller"), controller);
    ctx->setContextProperty(QStringLiteral("history"), history);
    ctx->setContextProperty(QStringLiteral("startupApps"), startup);
    ctx->setContextProperty(QStringLiteral("services"), services);
    engine.loadFromModule("NakazoraMonitor", "Main");
    if (engine.rootObjects().isEmpty()) {
        thread->quit();
        thread->wait();
        return 1;
    }
    auto *win = qobject_cast<QQuickWindow *>(engine.rootObjects().first());

    QMetaObject::invokeMethod(sampler, "start", Qt::QueuedConnection, Q_ARG(int, interval > 0 ? interval : 0));

    // headless checks: MM_SNAPSHOT=/path.png grabs the window after MM_SNAPSHOT_DELAY ms and quits
    if (win && qEnvironmentVariableIsSet("MM_SNAPSHOT")) {
        const QString file = qEnvironmentVariable("MM_SNAPSHOT");
        const int delay = qEnvironmentVariableIntValue("MM_SNAPSHOT_DELAY");
        QTimer::singleShot(delay > 0 ? delay : 2500, &app, [win, file] {
            win->grabWindow().save(file);
            QCoreApplication::quit();
        });
    }
    if (win && qEnvironmentVariableIsSet("MM_SCRIPT"))
        new ScriptRunner(win, &engine, qEnvironmentVariable("MM_SCRIPT"), &app);

    const int rc = app.exec();
    thread->quit();
    thread->wait();
    return rc;
}

#include "main.moc"
