// Nakazora View: a light viewer for pictures, videos and songs, opened by Space in Nakazora Files and as the default app for
// pictures and videos. One process serves every window request (D-Bus org.starfiles.StarView); after its window is
// closed it waits 25 s, hidden, so the next look opens at once, then quits.
#include "editor.h"
#include "lrc.h"
#include "mpvitem.h"
#include "picture.h"

#include <QCollator>
#include <QCommandLineParser>
#include <QDBusConnection>
#include <QDBusConnectionInterface>
#include <QDBusMessage>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QGuiApplication>
#include <QMimeDatabase>
#include <QPointer>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQuickWindow>
#include <QSettings>
#include <QThreadPool>
#include <QTimer>
#include <QUrl>
#include <QVariantMap>
#include <QKeyEvent>
#include <QMouseEvent>
#include <QProcess>
#include <QQmlExpression>
#include <QTextStream>
#include <QWheelEvent>
#include <algorithm>
#include <cmath>
#include <utility>
#include <cstdio>

namespace {
const QString kService = QStringLiteral("org.starfiles.StarView");
// a list handed over is cut to this many around the opened file (an argument list has a size limit)
constexpr int kListMax = 20000;

QString kindOf(const QString &path)
{
    static QMimeDatabase db;
    const QString mime = db.mimeTypeForFile(path, QMimeDatabase::MatchExtension).name();
    if (mime.startsWith(QLatin1String("image/")))
        return QStringLiteral("image");
    if (mime.startsWith(QLatin1String("video/")))
        return QStringLiteral("video");
    if (mime.startsWith(QLatin1String("audio/")))
        return QStringLiteral("audio");
    return {};
}
}

// What the window shows: the list of files to step through and the one open now.
class Viewer : public QObject
{
    Q_OBJECT
    Q_CLASSINFO("D-Bus Interface", "org.starfiles.StarView")
    Q_PROPERTY(QStringList files READ files NOTIFY filesChanged)
    Q_PROPERTY(int index READ index NOTIFY currentChanged)
    Q_PROPERTY(QString current READ current NOTIFY currentChanged)
    Q_PROPERTY(QString kind READ kind NOTIFY currentChanged)
    Q_PROPERTY(QString name READ name NOTIFY currentChanged)
    Q_PROPERTY(QVariantList lyrics READ lyrics NOTIFY lyricsChanged)
    Q_PROPERTY(int volume READ volume WRITE setVolume NOTIFY volumeChanged)
    Q_PROPERTY(QString saveTo READ saveTo NOTIFY filesChanged)
    Q_PROPERTY(bool foreign READ foreign NOTIFY currentChanged) // the open file is another app's, see OpenFrom
    Q_PROPERTY(bool locked MEMBER m_locked NOTIFY lockedChanged) // an edit isn't saved yet: no other file is opened over it
public:
    explicit Viewer(QObject *parent = nullptr) : QObject(parent)
    {
        m_quit.setSingleShot(true);
        m_quit.setInterval(25000);
        // exit, not quit: quit asks the window to close first, and the window only hides when asked
        connect(&m_quit, &QTimer::timeout, qApp, [] { QCoreApplication::exit(0); });
        m_volume = QSettings().value(QStringLiteral("volume"), 80).toInt();
    }
    QStringList files() const { return m_files; }
    int index() const { return m_index; }
    QString current() const { return m_index >= 0 && m_index < m_files.size() ? m_files.at(m_index) : QString(); }
    QString kind() const { return kindOf(current()); }
    QString name() const { return QFileInfo(current()).fileName(); }
    QString saveTo() const { return m_saveTo; }
    bool foreign() const { return !m_saveTo.isEmpty() && QFileInfo(current()).absolutePath() != m_saveTo; }
    QVariantList lyrics() const { return m_lyrics; }
    int volume() const { return m_volume; }
    void setVolume(int v)
    {
        if (v == m_volume)
            return;
        m_volume = v;
        QSettings().setValue(QStringLiteral("volume"), v);
        Q_EMIT volumeChanged();
    }

    Q_INVOKABLE void step(int delta)
    {
        if (m_files.isEmpty())
            return;
        const int next = qBound(0, m_index + delta, int(m_files.size()) - 1);
        if (next != m_index)
            setIndex(next);
    }
    // the next file the person is likely to step to (for decoding ahead)
    Q_INVOKABLE QString neighbour(int delta) const
    {
        const int i = m_index + delta;
        return i >= 0 && i < m_files.size() ? m_files.at(i) : QString();
    }
    // an edited copy was saved beside the open file, or in its place: it is shown now
    Q_INVOKABLE void showSaved(const QString &path, bool replaced)
    {
        ++m_listGen; // a listing still on its way doesn't know it
        const int i = qMax(0, m_index);
        if (replaced && i < m_files.size())
            m_files[i] = path;
        else
            m_files.insert(qMin(i + 1, int(m_files.size())), path);
        Q_EMIT filesChanged();
        setIndex(int(m_files.indexOf(path)));
    }
    Q_INVOKABLE void closed()
    {
        ++m_listGen; // a listing still on its way would open the file again, with no window
        Q_EMIT stopRequested();
        m_quit.start();
    }
    // Hyprland tells every window that it is maximized, and maximizes it for real when the program asks to end that. Qt's
    // show, showNormal and showFullScreen all ask for it, so only the full screen state is changed here.
    Q_INVOKABLE void setFullScreen(QQuickWindow *window, bool on)
    {
        window->setWindowStates(window->windowStates().setFlag(Qt::WindowFullScreen, on));
    }
    // where the first video of a request starts, once
    Q_INVOKABLE double takeStart() { return std::exchange(m_at, 0); }
    // another app's file, copied to where that app wants it
    Q_INVOKABLE void saveCopy()
    {
        if (!foreign() || m_copying)
            return;
        m_copying = true;
        QPointer<Viewer> self(this);
        QThreadPool::globalInstance()->start([self, file = current(), folder = m_saveTo] {
            QString error;
            const QString made = Editor::copyInto(file, folder, &error);
            QMetaObject::invokeMethod(qApp, [self, made, error] {
                if (!self)
                    return;
                self->m_copying = false;
                Q_EMIT self->copied(made, error);
            }, Qt::QueuedConnection);
        });
    }
    // the file shown in Nakazora Files (or whatever file manager answers FileManager1)
    Q_INVOKABLE void showInFolder()
    {
        if (foreign())
            return;
        QDBusMessage m = QDBusMessage::createMethodCall(QStringLiteral("org.freedesktop.FileManager1"), QStringLiteral("/org/freedesktop/FileManager1"),
                                                        QStringLiteral("org.freedesktop.FileManager1"), QStringLiteral("ShowItems"));
        m << QStringList{QUrl::fromLocalFile(current()).toString()} << QString();
        QDBusConnection::sessionBus().asyncCall(m);
    }

public Q_SLOTS:
    // from Nakazora Files (or a second start): the files to step through and the one to show (-1: the first one; if there is
    // only one, those of its folder are stepped through)
    Q_SCRIPTABLE void Open(const QStringList &paths, int index) { OpenFrom(paths, index, QString(), 0); }
    // from an app that shows files of its own, which nobody is meant to find where they lie: only these are stepped
    // through, copies and edited copies go into the folder `saveTo`, and the files themselves are never changed. A video
    // that is shown first starts at `at` seconds.
    Q_SCRIPTABLE void OpenFrom(const QStringList &paths, int index, const QString &saveTo, double at)
    {
        m_quit.stop();
        if (m_locked) {
            Q_EMIT raiseRequested();
            Q_EMIT openRefused();
            return;
        }
        m_saveTo = saveTo.isEmpty() ? QString() : QDir::cleanPath(QDir::current().absoluteFilePath(saveTo));
        m_at = std::isfinite(at) ? qMax(0.0, at) : 0;
        ++m_listGen; // a listing still on its way is of what was open before
        if (paths.size() == 1 && index < 0 && saveTo.isEmpty())
            openOne(paths.first());
        else
            setList(paths, index);
        Q_EMIT raiseRequested();
    }
    // is a file from this folder among those that are open: Nakazora Files removes what it unpacked only when none is
    Q_SCRIPTABLE bool Shows(const QString &folder) const
    {
        return !m_quit.isActive() && std::any_of(m_files.cbegin(), m_files.cend(), [inside = folder + QLatin1Char('/')](const QString &f) { return f.startsWith(inside); });
    }

Q_SIGNALS:
    void filesChanged();
    void currentChanged();
    void lyricsChanged();
    void volumeChanged();
    void raiseRequested();
    void stopRequested();
    void lockedChanged();
    void openRefused();
    void copied(const QString &path, const QString &error);

private:
    void setList(const QStringList &paths, int index)
    {
        m_files = paths;
        Q_EMIT filesChanged();
        setIndex(qBound(0, index, int(paths.size()) - 1));
    }
    // one file: shown at once, its folder's pictures/videos/songs are listed meanwhile for the arrows
    void openOne(const QString &pathIn)
    {
        const QString path = QFileInfo(pathIn).absoluteFilePath();
        setList({path}, 0);
        const int gen = ++m_listGen;
        QPointer<Viewer> self(this);
        QThreadPool::globalInstance()->start([self, path, gen] {
            const QDir dir = QFileInfo(path).absoluteDir();
            const QString want = kindOf(path) == QLatin1String("image") ? QStringLiteral("image") : QString();
            QStringList list;
            for (const QFileInfo &fi : dir.entryInfoList(QDir::Files | QDir::NoDotAndDotDot)) {
                const QString k = kindOf(fi.fileName());
                // a picture steps through pictures; a video or song through videos and songs
                if (k.isEmpty() || (want.isEmpty() ? k == QLatin1String("image") : k != want))
                    continue;
                list.append(fi.absoluteFilePath());
            }
            QCollator c;
            c.setNumericMode(true);
            c.setCaseSensitivity(Qt::CaseInsensitive);
            std::sort(list.begin(), list.end(), [&c](const QString &a, const QString &b) { return c.compare(QFileInfo(a).fileName(), QFileInfo(b).fileName()) < 0; });
            QMetaObject::invokeMethod(qApp, [self, list, path, gen] {
                if (!self || gen != self->m_listGen || self->current() != path)
                    return;
                const int i = list.indexOf(path);
                if (i < 0)
                    return;
                self->m_files = list;
                self->m_index = i;
                Q_EMIT self->filesChanged();
                Q_EMIT self->currentChanged();
            }, Qt::QueuedConnection);
        });
    }
    void setIndex(int i)
    {
        m_index = i;
        Q_EMIT currentChanged();
        loadLyrics();
    }
    void loadLyrics()
    {
        m_lyrics.clear();
        Q_EMIT lyricsChanged();
        if (kind() != QLatin1String("audio"))
            return;
        const QFileInfo fi(current());
        const QString lrc = fi.absolutePath() + QLatin1Char('/') + fi.completeBaseName() + QStringLiteral(".lrc");
        const QString song = current();
        QPointer<Viewer> self(this);
        QThreadPool::globalInstance()->start([self, lrc, song] {
            QFile f(lrc);
            if (!f.open(QIODevice::ReadOnly) || f.size() > (1 << 20))
                return;
            QVariantList out;
            for (const Lrc::Line &l : Lrc::parse(QString::fromUtf8(f.readAll())))
                out.append(QVariantMap{{QStringLiteral("t"), l.time}, {QStringLiteral("text"), l.text}});
            QMetaObject::invokeMethod(qApp, [self, out, song] {
                if (self && self->current() == song) {
                    self->m_lyrics = out;
                    Q_EMIT self->lyricsChanged();
                }
            }, Qt::QueuedConnection);
        });
    }

    QStringList m_files;
    int m_index = -1;
    int m_listGen = 0;
    QString m_saveTo;
    double m_at = 0;
    bool m_copying = false;
    QVariantList m_lyrics;
    int m_volume = 80;
    bool m_locked = false;
    QTimer m_quit;
};

// Test driver (STARVIEW_SCRIPT=file): one command a line: wait ms, eval js (scope = the window), snap file.png,
// key Qt-key-name, click x y, dblclick x y, down x y, up x y, wheel x y delta, move x y, quit. For headless checks only.
class Script : public QObject
{
public:
    Script(QQmlApplicationEngine *engine, const QString &file) : m_engine(engine)
    {
        QFile f(file);
        if (f.open(QIODevice::ReadOnly))
            m_lines = QString::fromUtf8(f.readAll()).split(QLatin1Char('\n'));
        QTimer::singleShot(300, this, [this] { step(); });
    }

private:
    QQuickWindow *win() const { return qobject_cast<QQuickWindow *>(m_engine->rootObjects().value(0)); }
    void mouse(QEvent::Type type, const QPointF &p, Qt::MouseButtons buttons)
    {
        QMouseEvent ev(type, p, p, p, type == QEvent::MouseMove ? Qt::NoButton : Qt::LeftButton, buttons, {});
        ev.setTimestamp(m_clock += 40);
        QCoreApplication::sendEvent(win(), &ev);
    }
    void step()
    {
        while (m_next < m_lines.size()) {
            const QString line = m_lines.at(m_next++).trimmed();
            if (line.isEmpty() || line.startsWith(QLatin1Char('#')))
                continue;
            const QStringList a = QProcess::splitCommand(line);
            const QString c = a.value(0);
            const QPointF p(a.value(1).toDouble(), a.value(2).toDouble());
            QQuickWindow *w = win();
            if (c == QLatin1String("wait")) {
                QTimer::singleShot(a.value(1).toInt(), this, [this] { step(); });
                return;
            } else if (c == QLatin1String("quit")) {
                QCoreApplication::exit(0);
                return;
            } else if (!w) {
                continue;
            } else if (c == QLatin1String("eval")) {
                QQmlExpression ex(qmlContext(w), w, line.mid(5));
                const QVariant v = ex.evaluate();
                QTextStream(stdout) << "EVAL " << line.mid(5) << " = " << (ex.hasError() ? ex.error().toString() : v.toString()) << Qt::endl;
            } else if (c == QLatin1String("snap")) {
                w->grabWindow().save(a.value(1));
            } else if (c == QLatin1String("key")) {
                const QKeyCombination both = QKeySequence::fromString(a.value(1))[0];
                QKeyEvent down(QEvent::KeyPress, both.key(), both.keyboardModifiers()), up(QEvent::KeyRelease, both.key(), both.keyboardModifiers());
                QCoreApplication::sendEvent(w, &down);
                QCoreApplication::sendEvent(w, &up);
            } else if (c == QLatin1String("click") || c == QLatin1String("dblclick")) {
                mouse(QEvent::MouseButtonPress, p, Qt::LeftButton);
                mouse(QEvent::MouseButtonRelease, p, Qt::NoButton);
                // sendEvent never makes a double-click by itself, so send the one a real second press brings
                if (c == QLatin1String("dblclick")) {
                    mouse(QEvent::MouseButtonPress, p, Qt::LeftButton);
                    mouse(QEvent::MouseButtonDblClick, p, Qt::LeftButton);
                    mouse(QEvent::MouseButtonRelease, p, Qt::NoButton);
                }
            } else if (c == QLatin1String("down")) {
                m_held = Qt::LeftButton;
                mouse(QEvent::MouseButtonPress, p, m_held);
            } else if (c == QLatin1String("up")) {
                m_held = Qt::NoButton;
                mouse(QEvent::MouseButtonRelease, p, m_held);
            } else if (c == QLatin1String("move")) {
                mouse(QEvent::MouseMove, p, m_held);
            } else if (c == QLatin1String("wheel")) {
                QWheelEvent ev(p, p, QPoint(), QPoint(0, a.value(3).toInt()), Qt::NoButton, {}, Qt::NoScrollPhase, false);
                QCoreApplication::sendEvent(w, &ev);
            }
            QCoreApplication::processEvents();
        }
    }
    QQmlApplicationEngine *m_engine;
    QStringList m_lines;
    int m_next = 0;
    Qt::MouseButtons m_held;
    ulong m_clock = 1000;
};

int main(int argc, char **argv)
{
    for (int i = 1; i < argc; ++i)
        if (qstrcmp(argv[i], "--version") == 0) {
            puts("starview " NAKAZORA_VERSION);
            return 0;
        }
    // drawn without the graphics card, like Nakazora Files (no video memory; frames are painted straight into the window)
    QQuickWindow::setGraphicsApi(QSGRendererInterface::Software);
    QGuiApplication app(argc, argv);
    app.setApplicationName(QStringLiteral("starview"));
    app.setOrganizationName(QStringLiteral("starfiles"));
    app.setDesktopFileName(QStringLiteral("starview"));
    app.setQuitOnLastWindowClosed(false);

    QCommandLineParser args;
    args.addHelpOption(); // other apps look in it for the options they need
    args.addOption({QStringLiteral("index"), QStringLiteral("Which of the files to show first. Without it a file given alone brings those of its folder."), QStringLiteral("n"), QStringLiteral("-1")});
    args.addOption({QStringLiteral("save-to"), QStringLiteral("The files belong to another app: only they are stepped through, they are never changed, and copies go into this folder."), QStringLiteral("folder")});
    args.addOption({QStringLiteral("at"), QStringLiteral("Where the first video starts."), QStringLiteral("seconds"), QStringLiteral("0")});
    args.addPositionalArgument(QStringLiteral("files"), QStringLiteral("Pictures, videos or songs (paths or file: URLs)."));
    args.process(app);
    QStringList paths;
    for (const QString &a : args.positionalArguments()) {
        const QUrl u(a);
        paths.append(u.isLocalFile() ? u.toLocalFile() : a);
        if (paths.size() >= kListMax)
            break;
    }
    const int index = args.value(QStringLiteral("index")).toInt();
    const double at = args.value(QStringLiteral("at")).toDouble();
    const bool foreign = args.isSet(QStringLiteral("save-to"));
    const QString saveTo = foreign ? QDir::current().absoluteFilePath(args.value(QStringLiteral("save-to"))) : QString(); // before it goes to another process
    if (foreign && args.value(QStringLiteral("save-to")).isEmpty()) {
        QTextStream(stderr) << "starview: --save-to needs a folder" << Qt::endl; // without one the files could be changed
        return 2;
    }

    QDBusConnection bus = QDBusConnection::sessionBus();
    if (bus.isConnected() && !bus.registerService(kService)) {
        // already running: that one shows it
        if (paths.isEmpty())
            return 0;
        QDBusMessage m = QDBusMessage::createMethodCall(kService, QStringLiteral("/"), kService, foreign || at > 0 ? QStringLiteral("OpenFrom") : QStringLiteral("Open"));
        m << paths << index;
        if (foreign || at > 0)
            m << saveTo << at;
        const QDBusMessage reply = bus.call(m, QDBus::Block, 5000);
        if (reply.type() != QDBusMessage::ErrorMessage)
            return 0;
        QTextStream(stderr) << "starview: the Nakazora View that is running didn't take the files: " << reply.errorMessage() << Qt::endl;
        return 1;
    }

    Viewer viewer;
    bus.registerObject(QStringLiteral("/"), &viewer, QDBusConnection::ExportScriptableSlots);
    qmlRegisterType<PictureItem>("StarView", 1, 0, "PictureView");
    qmlRegisterType<MpvItem>("StarView", 1, 0, "MediaView");
    qmlRegisterType<StripView>("StarView", 1, 0, "StripView");
    Editor editor;
    QQmlApplicationEngine engine;
    engine.rootContext()->setContextProperty(QStringLiteral("Viewer"), &viewer);
    engine.rootContext()->setContextProperty(QStringLiteral("Editor"), &editor);
    engine.loadFromModule("StarView", "LookWindow"); // not "Viewer": a QML type of that name would hide the context property
    if (engine.rootObjects().isEmpty())
        return 1;
    std::unique_ptr<Script> script;
    if (qEnvironmentVariableIsSet("STARVIEW_SCRIPT"))
        script = std::make_unique<Script>(&engine, qEnvironmentVariable("STARVIEW_SCRIPT"));
    if (!paths.isEmpty())
        viewer.OpenFrom(paths, index, saveTo, at);
    else
        QTimer::singleShot(0, &viewer, &Viewer::closed); // nothing to show: wait for a request, then quit
    return app.exec();
}

#include "main.moc"
