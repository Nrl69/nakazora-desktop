#include <QDir>
#include <QFileInfo>
#include <QFont>
#include <QGuiApplication>
#include <QIcon>
#include <QQmlApplicationEngine>
#include <QQmlComponent>
#include <QQmlContext>
#include <QQuickItem>
#include <QQuickWindow>
#include <QFile>
#include <QKeySequence>
#include <QPointer>
#include <QProcess>
#include <QQmlExpression>
#include <QQmlContext>
#include <QElapsedTimer>
#include <QSettings>
#include <memory>
#include <atomic>
#include <thread>
#include <chrono>
#include <execinfo.h>
#include <signal.h>
#include <cstdio>
#include <unistd.h>
#include <QTextStream>
#include <QTimer>
#include <malloc.h>
#include <QDragEnterEvent>
#include <QDragMoveEvent>
#include <QDropEvent>
#include <QKeyEvent>
#include <QMimeData>
#include <QWheelEvent>
#include <QMouseEvent>

#include "nameindex.h"
#include "appservice.h"
#include "clockstyle.h"
#include "unfinished.h"
#include "dirmodel.h"
#include "fileops.h"
#include "iconprovider.h"
#include "opener.h"
#include "archivemodel.h"
#include "paintedgrid.h"
#include "paintedphotos.h"
#include "paintedlist.h"
#include "places.h"
#include "portal.h"
#include "thumbs.h"
#include "tags.h"
#include "diskusage.h"
#include <QHash>
#include <QSGRectangleNode>

// Qt's threaded software render loop throws a window's drawing surface away when the compositor hides it (another
// workspace), and on the way back it repaints only what changed since, so the new surface can be empty everywhere
// else: the window then shows black except for items that keep changing. This cover, a full-window rectangle that is
// almost fully transparent (alpha 1), is shown for the one frame after the window comes back. As a changed item in
// front of everything it makes the renderer repaint the whole window behind it; it is hidden again after that frame.
class RedrawCover : public QQuickItem
{
public:
    explicit RedrawCover(QQuickItem *parent) : QQuickItem(parent)
    {
        setFlag(ItemHasContents);
        setVisible(false);
        setZ(1e9);
    }
    void flash()
    {
        if (!parentItem() || !window())
            return;
        setSize(parentItem()->size());
        setVisible(true);
        update();
        // frameSwapped comes from the render thread; hiding happens on the GUI thread after that frame is out
        connect(window(), &QQuickWindow::frameSwapped, this, [this] { setVisible(false); },
                static_cast<Qt::ConnectionType>(Qt::QueuedConnection | Qt::SingleShotConnection));
    }

protected:
    QSGNode *updatePaintNode(QSGNode *old, UpdatePaintNodeData *) override
    {
        auto *n = static_cast<QSGRectangleNode *>(old);
        if (!n) {
            n = window()->createRectangleNode();
            n->setColor(QColor(0, 0, 0, 1));
        }
        n->setRect(boundingRect());
        return n;
    }
};

// Watches every window of the app (main windows, file dialogs, archive windows) and flashes its cover when it is
// shown again after having been hidden.
class RedrawOnShow : public QObject
{
public:
    using QObject::QObject;
    bool eventFilter(QObject *obj, QEvent *e) override
    {
        if (e->type() == QEvent::Expose) {
            if (auto *w = qobject_cast<QQuickWindow *>(obj)) {
                const bool exposed = w->isExposed();
                auto it = m_state.find(w);
                if (it == m_state.end()) {
                    // first sight: the first frame is a full one anyway
                    it = m_state.insert(w, {exposed, nullptr});
                    connect(w, &QObject::destroyed, this, [this, w] { m_state.remove(w); });
                } else {
                    if (exposed && !it->exposed) {
                        if (!it->cover)
                            it->cover = new RedrawCover(w->contentItem());
                        it->cover->flash(); // before QQuickWindow handles the event: its first frame back has it
                    }
                    it->exposed = exposed;
                }
            }
        }
        return false;
    }

private:
    struct State {
        bool exposed = false;
        QPointer<RedrawCover> cover;
    };
    QHash<QQuickWindow *, State> m_state;
};

namespace {
// The icon theme the rest of the desktop uses (GTK setting), unless the platform theme already chose one.
void chooseIconTheme()
{
    if (!QIcon::themeName().isEmpty() && QIcon::themeName() != QLatin1String("hicolor"))
        return;
    QString name = qEnvironmentVariable("STARFILES_ICON_THEME");
    if (name.isEmpty()) {
        QSettings gtk(QDir::homePath() + QStringLiteral("/.config/gtk-3.0/settings.ini"), QSettings::IniFormat);
        name = gtk.value(QStringLiteral("Settings/gtk-icon-theme-name")).toString();
    }
    if (name.isEmpty())
        name = QStringLiteral("Papirus-Dark");
    QIcon::setThemeName(name);
}
}


// Test driver (only when STARFILES_SCRIPT is set): replays a text file of commands through the real input pipeline of an
// offscreen window, so the whole UI can be exercised and photographed without a display.
//   wait ms | move x y | click x y [ctrl|shift|alt] | dblclick x y | rclick x y | press x y | release x y
//   drag x1 y1 x2 y2 [mods] | key Name [mods] | type text | snap file | eval <qml expression> | quit
//   dragin x y /paths... | dragto x y | dragdrop x y: a drag from outside held over the window
//   window main | window last: mouse, keys and snap go to the first window or to the window opened last (eval stays on the first)
class ScriptRunner : public QObject
{
public:
    ScriptRunner(QQuickWindow *w, QQmlEngine *e, const QString &file, QObject *parent, bool quitAtEnd = true)
        : QObject(parent), m_win(w), m_main(w), m_engine(e), m_quitAtEnd(quitAtEnd)
    {
        QFile f(file);
        if (f.open(QIODevice::ReadOnly))
            m_lines = QString::fromUtf8(f.readAll()).split(QLatin1Char('\n'));
        QTimer::singleShot(1200, this, [this] { step(); });
        // test aid: STARFILES_FRAMELOG=file gets the time of every drawn frame ("F ms") and of every `mark name`
        // line of the script ("M ms name"), on one clock, to see how the frames fall after an action
        if (const QByteArray log = qgetenv("STARFILES_FRAMELOG"); !log.isEmpty()) {
            m_frameLog = fopen(log.constData(), "w");
            m_frameClock.start();
            if (m_frameLog)
                connect(w, &QQuickWindow::frameSwapped, this, [this] { fprintf(m_frameLog, "F %lld\n", static_cast<long long>(m_frameClock.elapsed())); }, Qt::DirectConnection);
        }
        if (qEnvironmentVariableIsSet("STARFILES_FPS")) {
            // test aid: once a second, how many frames were drawn and the longest wait between two of them
            struct Stat { QElapsedTimer clock; qint64 last = 0, start = 0, maxGap = 0, slow = 0; int frames = 0; };
            auto st = std::make_shared<Stat>();
            st->clock.start();
            // the event loop is blocked while this is late (delegates being built, a model being rebuilt)
            // a watchdog thread notices a stall and makes the main thread print where it is (STARFILES_FPS only)
            static std::atomic<qint64> beatMs{0};
            static QElapsedTimer *beatClock = &st->clock;
            static pthread_t mainThread = pthread_self();
            struct sigaction sa = {};
            sa.sa_handler = [](int) {
                void *frames[48];
                const int n = backtrace(frames, 48);
                const char head[] = "STALL-STACK\n";
                if (write(2, head, sizeof head - 1) < 0) return;
                backtrace_symbols_fd(frames, n, 2);
            };
            sigaction(SIGUSR1, &sa, nullptr);
            static const int stallMs = qEnvironmentVariableIsSet("STARFILES_STALL_MS") ? qEnvironmentVariableIntValue("STARFILES_STALL_MS") : 150;
            std::thread([] {
                qint64 signalledFor = -1;
                for (;;) {
                    std::this_thread::sleep_for(std::chrono::milliseconds(25));
                    const qint64 last = beatMs.load(), now = beatClock->elapsed();
                    if (last > 0 && now - last > stallMs && signalledFor != last) {
                        signalledFor = last;
                        pthread_kill(mainThread, SIGUSR1);
                    }
                }
            }).detach();
            auto *beat = new QTimer(this);
            auto last = std::make_shared<qint64>(st->clock.elapsed());
            beat->setInterval(5);
            connect(beat, &QTimer::timeout, this, [st, last] {
                const qint64 now = st->clock.elapsed();
                beatMs.store(now);
                if (now - *last > 50)
                    QTextStream(stdout) << "BLOCKED " << (now - *last) << "ms at " << now << Qt::endl;
                *last = now;
            });
            beat->start();
            connect(w, &QQuickWindow::frameSwapped, this, [st] {
                const qint64 now = st->clock.elapsed();
                if (st->last > 0) {
                    st->maxGap = qMax(st->maxGap, now - st->last);
                    if (now - st->last > 33)
                        ++st->slow;
                }
                st->last = now;
                ++st->frames;
                if (now - st->start >= 1000) {
                    QTextStream(stdout) << "FPS frames=" << st->frames << " maxgap=" << st->maxGap << "ms slow(>33ms)=" << st->slow << Qt::endl;
                    st->start = now; st->frames = 0; st->maxGap = 0; st->slow = 0;
                }
            });
        }
    }

private:
    static Qt::KeyboardModifiers mods(const QStringList &a, int from)
    {
        Qt::KeyboardModifiers m;
        for (int i = from; i < a.size(); ++i) {
            if (a[i] == QLatin1String("ctrl")) m |= Qt::ControlModifier;
            if (a[i] == QLatin1String("shift")) m |= Qt::ShiftModifier;
            if (a[i] == QLatin1String("alt")) m |= Qt::AltModifier;
        }
        return m;
    }
    void mouse(const QPointF &p, QEvent::Type type, Qt::MouseButton button, Qt::MouseButtons buttons, Qt::KeyboardModifiers m)
    {
        QMouseEvent ev(type, p, p, p + QPointF(m_win->position()), button, buttons, m);
        ev.setTimestamp(m_clock += 40); // real events carry a time; some input handling relies on it moving forward
        QCoreApplication::sendEvent(m_win, &ev);
        QCoreApplication::processEvents();
    }
    void key(int k, Qt::KeyboardModifiers m, const QString &text)
    {
        QKeyEvent down(QEvent::KeyPress, k, m, text);
        down.setTimestamp(m_clock += 40);
        QCoreApplication::sendEvent(m_win, &down);
        QKeyEvent up(QEvent::KeyRelease, k, m, text);
        up.setTimestamp(m_clock += 40);
        QCoreApplication::sendEvent(m_win, &up);
        QCoreApplication::processEvents();
    }
    void step()
    {
        if (!m_win) { // the window is gone (a test that closes it): nothing more to drive
            if (m_quitAtEnd)
                QCoreApplication::quit();
            return;
        }
        while (m_next < m_lines.size()) {
            const QString line = m_lines.at(m_next++).trimmed();
            if (line.isEmpty() || line.startsWith(QLatin1Char('#')))
                continue;
            const QStringList a = QProcess::splitCommand(line);
            const QString c = a.value(0);
            const QPointF p(a.value(1).toDouble(), a.value(2).toDouble());
            if (c == QLatin1String("wait")) {
                QTimer::singleShot(a.value(1).toInt(), this, [this] { step(); });
                return;
            } else if (c == QLatin1String("mark")) {
                if (m_frameLog) {
                    fprintf(m_frameLog, "M %lld %s\n", static_cast<long long>(m_frameClock.elapsed()), a.value(1).toUtf8().constData());
                    fflush(m_frameLog);
                }
            } else if (c == QLatin1String("move")) {
                // after a `press`, a move carries the held button (a drag done step by step, with waits between)
                mouse(p, QEvent::MouseMove, Qt::NoButton, m_held ? Qt::LeftButton : Qt::NoButton, {});
            } else if (c == QLatin1String("dropfiles")) { // dropfiles x y [copy] /path/a /path/b: a drop from outside
                QList<QUrl> urls;
                Qt::DropAction action = Qt::MoveAction;
                for (int i = 3; i < a.size(); ++i) {
                    if (a[i] == QLatin1String("copy"))
                        action = Qt::CopyAction;
                    else
                        urls << QUrl::fromLocalFile(a[i]);
                }
                auto *md = new QMimeData;
                md->setUrls(urls);
                QDragEnterEvent enter(p.toPoint(), Qt::CopyAction | Qt::MoveAction, md, Qt::LeftButton, {});
                QCoreApplication::sendEvent(m_win, &enter);
                QDragMoveEvent move(p.toPoint(), Qt::CopyAction | Qt::MoveAction, md, Qt::LeftButton, {});
                move.setDropAction(action);
                QCoreApplication::sendEvent(m_win, &move);
                QDropEvent drop(p, Qt::CopyAction | Qt::MoveAction, md, Qt::LeftButton, {});
                drop.setDropAction(action);
                QCoreApplication::sendEvent(m_win, &drop);
                delete md;
                QCoreApplication::processEvents();
            } else if (c == QLatin1String("dragin")) { // dragin x y /path/a ...: an outside drag comes in and stays held
                QList<QUrl> urls;
                for (int i = 3; i < a.size(); ++i)
                    urls << QUrl::fromLocalFile(a[i]);
                delete m_heldDrag;
                m_heldDrag = new QMimeData;
                m_heldDrag->setUrls(urls);
                QDragEnterEvent enter(p, Qt::CopyAction | Qt::MoveAction, m_heldDrag, Qt::LeftButton, {});
                QCoreApplication::sendEvent(m_win, &enter);
                QDragMoveEvent move(p, Qt::CopyAction | Qt::MoveAction, m_heldDrag, Qt::LeftButton, {});
                move.setDropAction(Qt::MoveAction);
                QCoreApplication::sendEvent(m_win, &move);
                QCoreApplication::processEvents();
            } else if (c == QLatin1String("dragto") && m_heldDrag) { // dragto x y: the held drag moves here
                QDragMoveEvent move(p, Qt::CopyAction | Qt::MoveAction, m_heldDrag, Qt::LeftButton, {});
                move.setDropAction(Qt::MoveAction);
                QCoreApplication::sendEvent(m_win, &move);
                QCoreApplication::processEvents();
            } else if (c == QLatin1String("dragdrop") && m_heldDrag) { // dragdrop x y: the held drag is let go here
                QDropEvent drop(p, Qt::CopyAction | Qt::MoveAction, m_heldDrag, Qt::LeftButton, {});
                drop.setDropAction(Qt::MoveAction);
                QCoreApplication::sendEvent(m_win, &drop);
                delete m_heldDrag;
                m_heldDrag = nullptr;
                QCoreApplication::processEvents();
            } else if (c == QLatin1String("rdrag")) { // right button held while moving (a context menu opening must not drag)
                const QPointF q(a.value(3).toDouble(), a.value(4).toDouble());
                mouse(p, QEvent::MouseMove, Qt::NoButton, Qt::NoButton, {});
                mouse(p, QEvent::MouseButtonPress, Qt::RightButton, Qt::RightButton, {});
                for (int i = 1; i <= 12; ++i)
                    mouse(p + (q - p) * (i / 12.0), QEvent::MouseMove, Qt::NoButton, Qt::RightButton, {});
                mouse(q, QEvent::MouseButtonRelease, Qt::RightButton, Qt::NoButton, {});
            } else if (c == QLatin1String("wheel")) { // wheel x y deltaY [steps] [pixels]: a mouse wheel notch is 120; pixels = the pixelDelta that comes with it on Wayland (~10 px)
                const int dy = a.value(3).toInt();
                for (int i = 0; i < qMax(1, a.value(4).toInt()); ++i) {
                    QWheelEvent we(p, p + QPointF(m_win->position()), QPoint(0, a.value(5).toInt()), QPoint(0, dy), Qt::NoButton, {}, Qt::NoScrollPhase, false);
                    we.setTimestamp(m_clock += 40);
                    QCoreApplication::sendEvent(m_win, &we);
                    QCoreApplication::processEvents();
                }
            } else if (c == QLatin1String("resize")) {
                m_win->resize(a.value(1).toInt(), a.value(2).toInt());
                QCoreApplication::processEvents();
            } else if (c == QLatin1String("hold")) { // move with the left button held down
                mouse(p, QEvent::MouseMove, Qt::NoButton, Qt::LeftButton, mods(a, 3));
            } else if (c == QLatin1String("press")) {
                mouse(p, QEvent::MouseButtonPress, Qt::LeftButton, Qt::LeftButton, mods(a, 3));
                m_held = true;
            } else if (c == QLatin1String("release")) {
                mouse(p, QEvent::MouseButtonRelease, Qt::LeftButton, Qt::NoButton, mods(a, 3));
                m_held = false;
            } else if (c == QLatin1String("click") || c == QLatin1String("dblclick")) {
                const auto m = mods(a, 3);
                mouse(p, QEvent::MouseMove, Qt::NoButton, Qt::NoButton, m);
                for (int i = 0; i < (c == QLatin1String("dblclick") ? 2 : 1); ++i) {
                    mouse(p, i == 0 ? QEvent::MouseButtonPress : QEvent::MouseButtonDblClick, Qt::LeftButton, Qt::LeftButton, m);
                    mouse(p, QEvent::MouseButtonRelease, Qt::LeftButton, Qt::NoButton, m);
                }
            } else if (c == QLatin1String("rclick")) {
                mouse(p, QEvent::MouseMove, Qt::NoButton, Qt::NoButton, {});
                mouse(p, QEvent::MouseButtonPress, Qt::RightButton, Qt::RightButton, {});
                mouse(p, QEvent::MouseButtonRelease, Qt::RightButton, Qt::NoButton, {});
            } else if (c == QLatin1String("drag")) {
                const QPointF q(a.value(3).toDouble(), a.value(4).toDouble());
                const auto m = mods(a, 5);
                mouse(p, QEvent::MouseMove, Qt::NoButton, Qt::NoButton, m);
                mouse(p, QEvent::MouseButtonPress, Qt::LeftButton, Qt::LeftButton, m);
                for (int i = 1; i <= 12; ++i)
                    mouse(p + (q - p) * (i / 12.0), QEvent::MouseMove, Qt::NoButton, Qt::LeftButton, m);
                mouse(q, QEvent::MouseButtonRelease, Qt::LeftButton, Qt::NoButton, m);
            } else if (c == QLatin1String("key")) {
                const QKeySequence ks(a.value(1));
                const int k = ks.isEmpty() ? 0 : int(ks[0].key());
                const QString text = a.value(1).size() == 1 ? a.value(1) : QString();
                key(k, mods(a, 2), text);
            } else if (c == QLatin1String("type")) {
                for (const QChar ch : a.value(1)) {
                    const int k = QKeySequence(QString(ch).toUpper())[0].key();
                    key(k, {}, QString(ch));
                }
            } else if (c == QLatin1String("snap")) {
                QCoreApplication::processEvents();
                m_win->grabWindow().save(a.value(1));
            } else if (c == QLatin1String("window")) {
                m_win = m_main;
                if (a.value(1) == QLatin1String("last")) {
                    const auto all = QGuiApplication::topLevelWindows();
                    for (QWindow *tw : all)
                        if (auto *qw = qobject_cast<QQuickWindow *>(tw); qw && qw != m_main && qw->isVisible())
                            m_win = qw;
                }
                QTextStream(stdout) << "WINDOW " << m_win->title() << Qt::endl;
            } else if (c == QLatin1String("eval")) {
                QObject *scope = m_main->findChild<QObject *>(QStringLiteral("browser"));
                QQmlContext *ctxt = scope && qmlContext(scope) ? qmlContext(scope) : m_engine->rootContext();
                QQmlExpression ex(ctxt, scope ? scope : m_main, line.mid(5));
                const QVariant v = ex.evaluate();
                QTextStream(stdout) << "EVAL " << line.mid(5) << " = " << (ex.hasError() ? ex.error().toString() : v.toString()) << Qt::endl;
            } else if (c == QLatin1String("at")) {
                // which item is under this point (topmost that accepts mouse), for debugging hit problems
                QQuickItem *it = m_win->contentItem();
                QPointF lp = p;
                QString chain;
                for (;;) {
                    QQuickItem *child = it->childAt(lp.x(), lp.y());
                    if (!child)
                        break;
                    lp = it->mapToItem(child, lp);
                    it = child;
                    chain += QString::fromLatin1(it->metaObject()->className()) + QLatin1Char('>');
                }
                QTextStream(stdout) << "AT " << p.x() << "," << p.y() << " " << chain << Qt::endl;
            } else if (c == QLatin1String("quit")) {
                QCoreApplication::quit();
                return;
            }
        }
        if (m_quitAtEnd)
            QCoreApplication::quit();
    }

    QPointer<QQuickWindow> m_win;
    QPointer<QQuickWindow> m_main;
    bool m_held = false;
    QQmlEngine *m_engine;
    QStringList m_lines;
    int m_next = 0;
    ulong m_clock = 100000;
    bool m_quitAtEnd = true;
    FILE *m_frameLog = nullptr;
    QElapsedTimer m_frameClock;
    QMimeData *m_heldDrag = nullptr; // dragin..dragdrop
};


// The running application: the file manager window on demand, the file dialogs on request, and the D-Bus services.
// It quits when its last window closes (a copy still running finishes first); a request that arrives while no window is open
// gets 25 s to show one.
class StarApp : public QObject
{
public:
    StarApp(QGuiApplication &app, const QStringList &args, bool background, bool services)
        : m_app(app)
    {
        // never deleted: the OS frees them at exit
        m_ops = new FileOps;
        m_places = new Places;
        m_opener = new Opener;
        connect(m_opener, &Opener::progressJob, m_ops, &FileOps::trackExternal);
        m_opener->setFileOps([ops = m_ops] { return !ops->idle(); }, [ops = m_ops] { return ops->droppedHere(); });
        connect(m_opener, &Opener::renameWanted, m_ops, &FileOps::rename);
        connect(m_opener, &Opener::newWindowRequested, this, [this](const QUrl &folder) { makeMain(folder.isLocalFile() ? folder.toLocalFile() : folder.toString()); });
        // the window used last is the one that asks and tells about file jobs
        connect(&m_app, &QGuiApplication::focusWindowChanged, this, [this](QWindow *w) {
            auto *q = qobject_cast<QQuickWindow *>(w);
            if (!q || q == m_opener->frontWindow())
                return;
            m_opener->setFrontWindow(q);
            disconnect(m_frontCloses); // an archive's window can close before the ones it was opened from
            m_frontCloses = connect(q, &QQuickWindow::closing, this, [this, q] { leaveFront(q); });
        });
        m_previews = new FolderPreviews;
        m_sources = new ThumbSources;
        m_service = new AppService;
        m_portal = new ChooserPortal([this](const QVariantMap &p) { return makeChooser(p); }, this);
        m_opener->setChooserFactory([this](const QVariantMap &p) { return makeChooser(p); });
        m_engine.addImageProvider(QStringLiteral("icon"), new IconProvider);
        m_engine.addImageProvider(QStringLiteral("thumb"), new ThumbProvider);
        QQmlContext *ctx = m_engine.rootContext();
        ctx->setContextProperty(QStringLiteral("Ops"), m_ops);
        ctx->setContextProperty(QStringLiteral("PlacesModel"), m_places);
        ctx->setContextProperty(QStringLiteral("Opener"), m_opener);
        ctx->setContextProperty(QStringLiteral("FolderPreviews"), m_previews);
        ctx->setContextProperty(QStringLiteral("Tags"), Tags::instance());
        ctx->setContextProperty(QStringLiteral("Src"), m_sources);
        ctx->setContextProperty(QStringLiteral("ClockStyle"), ClockStyle::instance());
        m_startPath = args.isEmpty() ? QString() : args.first();

        // hand freed memory (decoded thumbnails, finished listings) back to the system now and then
        auto *trim = new QTimer(this);
        trim->setInterval(15000);
        connect(trim, &QTimer::timeout, this, [] { malloc_trim(0); });
        trim->start();

        m_idle.setSingleShot(true);
        m_idle.setInterval(25000);
        connect(&m_idle, &QTimer::timeout, &m_app, &QCoreApplication::quit);
        // Closing the last window must end the app, not leave it lingering. The short wait lets a file dialog's answer leave over D-Bus.
        connect(&m_app, &QGuiApplication::lastWindowClosed, this, [this] { quitWhenDone(); });
        connect(m_ops, &FileOps::allJobsFinished, this, [this] {
            if (m_quitWhenIdle) {
                m_idle.setInterval(600);
                m_idle.start();
            }
        });

        if (services) {
            m_service->registerFileManager();
            m_portal->registerService();
        }
        connect(m_service, &AppService::openRequested, this, [this](const QUrl &folder, const QUrl &select) { showMain(folder, select); });
        // Starting Nakazora Files again opens one more window (home, or the folder it was started with), like Explorer.
        // Nothing open yet (started in the background for a file dialog): that launch gets the first window.
        connect(m_service, &AppService::launched, this, [this](const QUrl &folder, const QUrl &select) {
            const QUrl archive = !select.isValid() && m_opener->onShare(folder) ? folder : select;
            if (archive.isValid() && m_opener->extractsOnOpen(archive)) {
                showArchive(archive);
                return;
            }
            if (m_mains.isEmpty()) {
                showMain(folder, select);
                return;
            }
            const QUrl u = select.isValid() ? select : folder;
            makeMain(!u.isValid() ? QDir::homePath() : u.isLocalFile() ? u.toLocalFile() : u.toString());
        });
        connect(m_service, &AppService::showProperties, this, [this](const QUrl &url) {
            showMain(QUrl(), QUrl());
            if (QQuickWindow *w = mainWindow())
                QMetaObject::invokeMethod(w, "showPropertiesFor", Q_ARG(QVariant, url));
        });
        if (background)
            m_idle.start(); // nothing to show until a request comes in
        else if (!showArchives(args))
            showMain(QUrl(), QUrl());
    }

    QQmlApplicationEngine &engine() { return m_engine; }
    // the file manager window used last (there can be several: Ctrl+N)
    QQuickWindow *mainWindow() const
    {
        if (m_mains.contains(m_opener->frontWindow()))
            return m_opener->frontWindow();
        return m_mains.isEmpty() ? nullptr : m_mains.last();
    }

private:
    void quitWhenDone()
    {
        if (m_ops->idle()) {
            m_idle.setInterval(600);
            m_idle.start();
        } else {
            m_quitWhenIdle = true;
        }
    }

    // Started with files from another app: true when all of them are archives, which then show in their own windows
    bool showArchives(const QStringList &args)
    {
        QList<QUrl> archives;
        for (const QString &a : args) {
            const QUrl u = a.startsWith(QLatin1Char('/')) ? QUrl::fromLocalFile(a) : QUrl::fromUserInput(a);
            // (on a share the name alone decides: nothing would show until it answered)
            if (!u.isLocalFile() || (!m_opener->onShare(u) && !QFileInfo(u.toLocalFile()).isFile()) || !m_opener->extractsOnOpen(u))
                return false;
            archives << u;
        }
        for (const QUrl &u : std::as_const(archives))
            showArchive(u);
        return !archives.isEmpty();
    }

    // An archive another app hands over (Nakazora Files is the default app for them): our archive window. It belongs to a
    // file manager window, which shows its progress cards and questions; with none open, one opens on its folder.
    void showArchive(const QUrl &archive)
    {
        if (!mainWindow())
            showMain(QUrl::fromLocalFile(QFileInfo(archive.toLocalFile()).absolutePath()), archive);
        if (QQuickWindow *w = mainWindow())
            QMetaObject::invokeMethod(w, "openArchiveFromOutside", Q_ARG(QVariant, archive));
    }

    void showMain(const QUrl &folderIn, const QUrl &selectIn)
    {
        QUrl folder = folderIn, select = selectIn;
        // a request to show a "folder" that is really a file (a browser's "show in folder" does this) opens the folder it is in and selects it
        // (on a share the window finds that out)
        if (!select.isValid() && folder.isLocalFile() && !m_opener->onShare(folder) && QFileInfo(folder.toLocalFile()).isFile()) {
            select = folder;
            folder = QUrl::fromLocalFile(QFileInfo(select.toLocalFile()).absolutePath());
        }
        m_idle.stop();
        m_quitWhenIdle = false;
        if (QQuickWindow *w = mainWindow()) {
            QMetaObject::invokeMethod(w, "openFromOutside", Q_ARG(QVariant, folder), Q_ARG(QVariant, select));
            return;
        }
        QString start;
        if (select.isValid())
            start = select.isLocalFile() ? select.toLocalFile() : select.toString();
        else if (folder.isValid())
            start = folder.isLocalFile() ? folder.toLocalFile() : folder.toString();
        // only the very first window starts where the command line said
        if (start.isEmpty() && m_windowsShown == 0)
            start = m_startPath;
        if (!makeMain(start))
            QCoreApplication::exit(1);
    }

    // A file manager window with a folder model of its own, so several windows browse independently.
    // `start`: the folder (or file to select) it opens with; empty = home, or the tabs of last time.
    QQuickWindow *makeMain(const QString &start)
    {
        m_idle.stop();
        m_quitWhenIdle = false;
        auto *ctx = new QQmlContext(m_engine.rootContext());
        auto *dir = new DirModel(ctx);
        connect(m_ops, &FileOps::allJobsFinished, dir, &DirModel::reload);
        connect(m_ops, &FileOps::leaving, dir, &DirModel::hideTemporarily);
        ctx->setContextProperty(QStringLiteral("Dir"), dir);
        ctx->setContextProperty(QStringLiteral("Usage"), new DiskUsage(ctx)); // each window scans on its own
        ctx->setContextProperty(QStringLiteral("StartPath"), start);
        QQmlComponent comp(&m_engine, QStringLiteral("StarFiles"), QStringLiteral("Main"));
        QObject *obj = comp.create(ctx);
        auto *win = qobject_cast<QQuickWindow *>(obj);
        if (!win) {
            qWarning() << "window failed:" << comp.errorString();
            delete obj;
            delete ctx;
            return nullptr;
        }
        ctx->setParent(win);
        win->setProperty("objectName", QStringLiteral("mainWindow"));
        m_mains.append(win);
        m_opener->setFrontWindow(win);
        if (m_windowsShown++ > 0 && qEnvironmentVariableIsSet("STARFILES_SCRIPT_REOPEN"))
            new ScriptRunner(win, &m_engine, qEnvironmentVariable("STARFILES_SCRIPT_REOPEN"), win, false);
        // a closed window is destroyed (its folder model with it), so an idle Nakazora Files holds no UI memory
        connect(win, &QQuickWindow::closing, this, [this, win] {
            m_mains.removeOne(win);
            leaveFront(win);
            QTimer::singleShot(0, win, [win] { win->deleteLater(); });
        });
        // Its archive windows go with it, destroyed rather than closed: Qt then never says that the last window
        // closed, and Nakazora Files would stay running with nothing on screen
        connect(win, &QObject::destroyed, this, [this] {
            QTimer::singleShot(0, this, [this] { // what belongs to it is destroyed right after this signal
                const auto left = QGuiApplication::topLevelWindows();
                if (std::none_of(left.cbegin(), left.cend(), [](const QWindow *w) { return w->isVisible(); }))
                    quitWhenDone();
            });
        });
        return win;
    }

    // a window that closes hands "the window used last" back to a file manager window that is still open
    void leaveFront(QQuickWindow *win)
    {
        if (m_opener->frontWindow() == win)
            m_opener->setFrontWindow(m_mains.isEmpty() ? nullptr : m_mains.last());
    }

    QQuickWindow *makeChooser(const QVariantMap &params)
    {
        m_idle.stop();
        m_quitWhenIdle = false;
        auto *ctx = new QQmlContext(m_engine.rootContext());
        auto *dir = new DirModel(ctx); // a model of its own: the dialog browses independently of the main window
        ctx->setContextProperty(QStringLiteral("Dir"), dir);
        ctx->setContextProperty(QStringLiteral("Usage"), new DiskUsage(ctx)); // Browser.qml has the disk usage view (unused here)
        ctx->setContextProperty(QStringLiteral("ChooserArgs"), params);
        QQmlComponent comp(&m_engine, QStringLiteral("StarFiles"), QStringLiteral("Chooser"));
        QObject *obj = comp.create(ctx);
        auto *win = qobject_cast<QQuickWindow *>(obj);
        if (!win) {
            qWarning() << "file dialog failed:" << comp.errorString();
            delete obj;
            delete ctx;
            return nullptr;
        }
        ctx->setParent(win);
        connect(win, &QQuickWindow::closing, this, [this, win] { leaveFront(win); });
        if (qEnvironmentVariableIsSet("STARFILES_CHOOSER_SCRIPT"))
            new ScriptRunner(win, &m_engine, qEnvironmentVariable("STARFILES_CHOOSER_SCRIPT"), win, false);
        return win;
    }

    QGuiApplication &m_app;
    QQmlApplicationEngine m_engine;
    FileOps *m_ops;
    Places *m_places;
    Opener *m_opener;
    FolderPreviews *m_previews;
    ThumbSources *m_sources;
    AppService *m_service;
    ChooserPortal *m_portal;
    QList<QQuickWindow *> m_mains;
    QString m_startPath;
    QMetaObject::Connection m_frontCloses;
    QTimer m_idle;
    bool m_quitWhenIdle = false;
    int m_windowsShown = 0;
};

int main(int argc, char **argv)
{
    for (int i = 1; i < argc; ++i)
        if (qstrcmp(argv[i], "--version") == 0) {
            puts("starfiles " NAKAZORA_VERSION);
            return 0;
        }
    // names first: the helper that reads a slow drive's names keeps them in the same cache folder
    QCoreApplication::setApplicationName(QStringLiteral("starfiles"));
    QCoreApplication::setOrganizationName(QStringLiteral("star"));
    if (int code = 0; NameIndex::ranAsHelper(argc, argv, &code))
        return code;
    // thumbnail and KIO threads each get a malloc arena of their own by default, and each keeps what it freed: two are enough
    mallopt(M_ARENA_MAX, 2);
    QGuiApplication app(argc, argv);
    app.setDesktopFileName(QStringLiteral("starfiles"));
    app.setQuitOnLastWindowClosed(false);
    app.setWindowIcon(QIcon::fromTheme(QStringLiteral("starfiles"), QIcon::fromTheme(QStringLiteral("system-file-manager"))));

    // The file views paint themselves with a QPainter straight into the window (paintedview.h), which only software
    // drawing offers; it also needs no video memory. (A session can set QSG_RHI_BACKEND for every Qt app, so software
    // has to be asked for here.)
    QQuickWindow::setGraphicsApi(QSGRendererInterface::Software);
    app.installEventFilter(new RedrawOnShow(&app));
    qmlRegisterType<PaintedGrid>("StarViews", 1, 0, "PaintedGrid");
    qmlRegisterType<PaintedPhotos>("StarViews", 1, 0, "PaintedPhotos");
    qmlRegisterType<PaintedList>("StarViews", 1, 0, "PaintedList");
    qmlRegisterType<ArchiveModel>("StarViews", 1, 0, "ArchiveModel");

    QStringList args = app.arguments().mid(1);
    // --portal: started by D-Bus for a file dialog or "show in folder": no window until the request arrives
    const bool background = args.removeOne(QStringLiteral("--portal"));
    args = AppService::absolute(args);
    const bool noInstance = qEnvironmentVariableIsSet("STARFILES_NO_SINGLE_INSTANCE");
    if (!noInstance && !AppService::becomeOnlyInstance(args, !background))
        return 0;

    chooseIconTheme();
    QFont font(QStringLiteral("Adwaita Sans"), 10);
    font.setStyleHint(QFont::SansSerif);
    app.setFont(font);

    aside([] {
        Unfinished::cleanUp();
        return true;
    });
    auto *star = new StarApp(app, args, background, !noInstance);

    // headless checks: STARFILES_SNAPSHOT=/path.png grabs the window after STARFILES_SNAPSHOT_DELAY ms and quits
    if (qEnvironmentVariableIsSet("STARFILES_SNAPSHOT")) {
        const QString file = qEnvironmentVariable("STARFILES_SNAPSHOT");
        const int delay = qEnvironmentVariableIntValue("STARFILES_SNAPSHOT_DELAY");
        QTimer::singleShot(delay > 0 ? delay : 1500, &app, [star, file] {
            if (star->mainWindow())
                star->mainWindow()->grabWindow().save(file);
            QCoreApplication::quit();
        });
    }
    if (qEnvironmentVariableIsSet("STARFILES_SCRIPT") && star->mainWindow())
        new ScriptRunner(star->mainWindow(), &star->engine(), qEnvironmentVariable("STARFILES_SCRIPT"), &app, !qEnvironmentVariableIsSet("STARFILES_NOQUIT"));
    return app.exec();
}
