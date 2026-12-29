// App names while the program runs: a window's name comes from its .desktop file, and those files change under us when
// an app is updated or removed (run through tests/run.sh, which sets a temporary HOME and XDG dirs). A small server
// stands in for Hyprland and says that this test program owns one window.
#include <QDir>
#include <QFile>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <QTest>
#include <sys/socket.h>
#include <sys/un.h>
#include <thread>
#include <unistd.h>

#include "sampler.h"

namespace {
// answers every request with the same text, the way Hyprland answers "j/clients"
class FakeHyprland
{
public:
    FakeHyprland(const QByteArray &path, const QByteArray &reply)
    {
        m_fd = ::socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
        sockaddr_un sa {};
        sa.sun_family = AF_UNIX;
        if (m_fd < 0 || size_t(path.size()) >= sizeof sa.sun_path)
            return;
        memcpy(sa.sun_path, path.constData(), size_t(path.size()));
        if (::bind(m_fd, reinterpret_cast<sockaddr *>(&sa), sizeof sa) < 0 || ::listen(m_fd, 8) < 0)
            return;
        ok = true;
        m_thread = std::thread([this, reply] {
            for (;;) {
                const int c = ::accept(m_fd, nullptr, nullptr);
                if (c < 0)
                    return; // closed by the destructor
                char buf[256];
                if (::read(c, buf, sizeof buf) > 0)
                    (void)!::write(c, reply.constData(), size_t(reply.size()));
                ::close(c);
            }
        });
    }
    ~FakeHyprland()
    {
        ::shutdown(m_fd, SHUT_RDWR);
        if (m_thread.joinable())
            m_thread.join();
        ::close(m_fd);
    }
    bool ok = false;

private:
    int m_fd = -1;
    std::thread m_thread;
};
}

class TestApps : public QObject
{
    Q_OBJECT
    QTemporaryDir m_run;
    QString m_apps;
    std::unique_ptr<FakeHyprland> m_hypr;

    void write(const QString &file, const QByteArray &name)
    {
        QFile f(m_apps + QLatin1Char('/') + file);
        QVERIFY(f.open(QIODevice::WriteOnly | QIODevice::Truncate));
        f.write("[Desktop Entry]\nType=Application\nName=" + name + "\nExec=mm-demo\nStartupWMClass=mm-demo\n");
    }
    // name of the app this test's window belongs to, in the sampler's next reading
    static QString shownName(Sampler &s)
    {
        SnapshotPtr snap;
        const auto c = connect(&s, &Sampler::snapshot, &s, [&](SnapshotPtr p) { snap = p; });
        s.sampleNow();
        disconnect(c);
        for (const Group &g : snap->groups)
            if (g.category == CatApp && g.mainPid == getpid())
                return g.name;
        return QStringLiteral("(no app)");
    }

private slots:
    void initTestCase()
    {
        // refuse to run against a real home: the runner script sets this marker
        QVERIFY2(qEnvironmentVariableIsSet("MM_TEST_OK"), "run through tests/run.sh");
        m_apps = QStandardPaths::writableLocation(QStandardPaths::ApplicationsLocation);
        QVERIFY(m_apps.startsWith(QDir::tempPath()));
        qputenv("XDG_RUNTIME_DIR", QFile::encodeName(m_run.path()));
        qputenv("HYPRLAND_INSTANCE_SIGNATURE", "t");
        QVERIFY(QDir().mkpath(m_run.path() + QStringLiteral("/hypr/t")));
        m_hypr = std::make_unique<FakeHyprland>(QFile::encodeName(m_run.path() + QStringLiteral("/hypr/t/.socket.sock")),
            "[{\"pid\":" + QByteArray::number(getpid()) + ",\"address\":\"0x1\",\"class\":\"mm-demo\",\"title\":\"Demo\",\"mapped\":true}]");
        QVERIFY(m_hypr->ok);
    }
    void init()
    {
        QDir(m_apps).removeRecursively();
        QVERIFY(QDir().mkpath(m_apps));
    }
    void renamedInPlace()
    {
        write(QStringLiteral("demo.desktop"), "Demo test build");
        Sampler s;
        s.start(0);
        QCOMPARE(shownName(s), QStringLiteral("Demo test build"));
        write(QStringLiteral("demo.desktop"), "Demo");
        QCOMPARE(shownName(s), QStringLiteral("Demo"));
    }
    void testCopyRemoved()
    {
        // two entries for the same window class: the first by file name wins until it is deleted
        write(QStringLiteral("a-demo-test.desktop"), "Demo test build");
        write(QStringLiteral("demo.desktop"), "Demo");
        Sampler s;
        s.start(0);
        QCOMPARE(shownName(s), QStringLiteral("Demo test build"));
        QVERIFY(QFile::remove(m_apps + QStringLiteral("/a-demo-test.desktop")));
        QCOMPARE(shownName(s), QStringLiteral("Demo"));
    }
    void folderMadeLater()
    {
        QVERIFY(QDir(m_apps).removeRecursively());
        Sampler s;
        s.start(0);
        QCOMPARE(shownName(s), QStringLiteral("mm-demo"));
        QVERIFY(QDir().mkpath(m_apps));
        write(QStringLiteral("demo.desktop"), "Demo");
        QCOMPARE(shownName(s), QStringLiteral("Demo"));
        // removed and made again, as a program that rewrites the whole folder does
        QVERIFY(QDir(m_apps).removeRecursively());
        QCOMPARE(shownName(s), QStringLiteral("mm-demo"));
        QVERIFY(QDir().mkpath(m_apps));
        write(QStringLiteral("demo.desktop"), "Demo again");
        QCOMPARE(shownName(s), QStringLiteral("Demo again"));
    }
};

QTEST_GUILESS_MAIN(TestApps)
#include "test_apps.moc"
