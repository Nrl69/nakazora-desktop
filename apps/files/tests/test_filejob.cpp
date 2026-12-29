// The job that copies, moves and deletes (src/filejob.h), rule by rule. Started by tests/run.sh, which leaves nothing but
// the test's own folders writable.
#include <KIO/ChmodJob>
#include <KIO/CopyJob>
#include <KJobUiDelegate>
#include <QCryptographicHash>
#include <QDir>
#include <QDirIterator>
#include <QElapsedTimer>
#include <QMap>
#include <QProcess>
#include <QRandomGenerator>
#include <QRegularExpression>
#include <QSignalSpy>
#include <QStandardPaths>
#include <QTest>
#include <QTimer>
#include <QUrl>
#include <atomic>
#include <cerrno>
#include <fcntl.h>
#include <memory>
#include <pwd.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/xattr.h>
#include <thread>
#include <unistd.h>

#include "filejob.h"
#include "unfinished.h"

using Item = FileJob::Item;

namespace
{
QByteArray enc(const QString &p) { return QFile::encodeName(p); }

void write(const QString &path, const QByteArray &data)
{
    QDir().mkpath(QFileInfo(path).absolutePath());
    QFile f(path);
    QVERIFY2(f.open(QIODevice::WriteOnly), qPrintable(path));
    QCOMPARE(f.write(data), data.size());
}
QByteArray read(const QString &path)
{
    QFile f(path);
    return f.open(QIODevice::ReadOnly) ? f.readAll() : QByteArray("<missing>");
}
bool there(const QString &path)
{
    struct stat st;
    return ::lstat(enc(path).constData(), &st) == 0;
}
QByteArray noise(int size) // never the same twice, so nothing can pass for something else
{
    QByteArray b(size, Qt::Uninitialized);
    for (int i = 0; i < size; ++i)
        b[i] = char(QRandomGenerator::global()->bounded(256));
    return b;
}
void setTime(const QString &path, qint64 s, long ns)
{
    const struct timespec t[2] = {{s, ns}, {s, ns}};
    QCOMPARE(::utimensat(AT_FDCWD, enc(path).constData(), t, AT_SYMLINK_NOFOLLOW), 0);
}

// everything in a folder: how it is described -> by its way there. `coarse` leaves out what KDE's copy doesn't bring
QMap<QByteArray, QByteArray> tree(const QString &top, bool coarse = false)
{
    QMap<QByteArray, QByteArray> out;
    std::function<void(const QByteArray &, const QByteArray &)> walk = [&](const QByteArray &path, const QByteArray &rel) {
        struct stat st;
        if (::lstat(path.constData(), &st) != 0)
            return;
        QByteArray d = QByteArray::number(st.st_mode & S_IFMT, 8);
        const QByteArray time = ' ' + QByteArray::number(qint64(st.st_mtim.tv_sec)) + '.' + QByteArray::number(qint64(st.st_mtim.tv_nsec / 100)); // as exactly as NTFS has it
        if (S_ISLNK(st.st_mode)) {
            char to[4096];
            d += " -> " + QByteArray(to, qMax<ssize_t>(0, ::readlink(path.constData(), to, sizeof to)));
            if (!coarse)
                d += time;
        } else if (!S_ISDIR(st.st_mode) || !coarse) {
            d += ' ' + QByteArray::number(st.st_mode & 07777, 8) + time;
            char names[4096];
            const ssize_t n = ::listxattr(path.constData(), names, sizeof names);
            for (const QByteArray &name : QByteArray(names, qMax<ssize_t>(0, n)).split('\0')) {
                char value[4096];
                if (name.startsWith("user."))
                    d += ' ' + name + '=' + QByteArray(value, qMax<ssize_t>(0, ::getxattr(path.constData(), name.constData(), value, sizeof value)));
            }
        }
        if (S_ISREG(st.st_mode))
            d += ' ' + QByteArray::number(qint64(st.st_size)) + ' ' + QCryptographicHash::hash(read(QFile::decodeName(path)), QCryptographicHash::Sha1).toHex();
        out.insert(rel, d);
        if (S_ISDIR(st.st_mode))
            for (const QString &n : QDir(QFile::decodeName(path)).entryList(QDir::AllEntries | QDir::Hidden | QDir::System | QDir::NoDotAndDotDot))
                walk(path + '/' + enc(n), rel + '/' + enc(n));
    };
    walk(enc(top), "");
    return out;
}

int hiddenLeft(const QString &top)
{
    int n = 0;
    QDirIterator it(top, QDir::AllEntries | QDir::Hidden | QDir::System | QDir::NoDotAndDotDot, QDirIterator::Subdirectories);
    while (it.hasNext())
        n += QFileInfo(it.next()).fileName().startsWith(QLatin1String(".starfiles-"));
    return n + int(QDir(QStandardPaths::writableLocation(QStandardPaths::StateLocation) + "/unfinished").entryList(QDir::Files).size());
}

// runs to its end
std::unique_ptr<FileJob> ran(FileJob *job, int stopAfterUs = -1)
{
    job->setAutoDelete(false);
    if (stopAfterUs >= 0)
        QTimer::singleShot(std::chrono::milliseconds(stopAfterUs / 1000), Qt::PreciseTimer, job, [job] { job->kill(KJob::EmitResult); });
    job->exec();
    return std::unique_ptr<FileJob>(job);
}
}

class FileJobTest : public QObject
{
    Q_OBJECT
    QString m_root, m_drive;
    QString path(const QString &rel) const { return m_root + '/' + rel; }
    QString drive(const QString &rel) const { return m_drive + "/fj/" + rel; } // on another file system

    // a bit of everything a folder can hold
    void plant(const QString &top)
    {
        QDir().mkpath(top + "/inner/deeper");
        write(top + "/plain.txt", "plain");
        write(top + "/empty", "");
        write(top + "/.hidden", "hidden");
        write(top + QString::fromUtf8("/日本 “x” #1 %20?.txt"), "odd name");
        write(top + "/new\nline", "nl");
        write(top + "/inner/big.bin", noise(3 * 1024 * 1024 + 17));
        write(top + "/inner/run.sh", "#!/bin/sh\n");
        QCOMPARE(::chmod(enc(top + "/inner/run.sh").constData(), 0751), 0);
        write(top + "/inner/deeper/tagged.txt", "tagged");
        QCOMPARE(::setxattr(enc(top + "/inner/deeper/tagged.txt").constData(), "user.xdg.tags", "red,blue", 8, 0), 0);
        QCOMPARE(::setxattr(enc(top + "/inner/deeper").constData(), "user.xdg.tags", "green", 5, 0), 0);
        QCOMPARE(::chmod(enc(top + "/inner/deeper/tagged.txt").constData(), 0444), 0);
        QFile holes(top + "/inner/holes");
        QVERIFY(holes.open(QIODevice::WriteOnly) && holes.resize(2 * 1024 * 1024) && holes.seek(1024 * 1024) && holes.write("middle") == 6);
        holes.close();
        QCOMPARE(::symlink("plain.txt", enc(top + "/link").constData()), 0);
        QCOMPARE(::symlink("inner", enc(top + "/folder link").constData()), 0);
        QCOMPARE(::symlink("/nowhere/at/all", enc(top + "/dead link").constData()), 0);
        QCOMPARE(::mkfifo(enc(top + "/pipe").constData(), 0640), 0);
        for (int i = 0; i < 40; ++i)
            write(QStringLiteral("%1/many/%2/f%3").arg(top).arg(i % 5).arg(i), noise(100 + i * 50));
        QString deep = top + "/deep";
        for (int i = 0; i < 60; ++i)
            deep += QStringLiteral("/%1").arg(i);
        write(deep + "/end", "end");
        int n = 0;
        const QStringList all = [&] {
            QStringList l;
            QDirIterator it(top, QDir::AllEntries | QDir::Hidden | QDir::System | QDir::NoDotAndDotDot, QDirIterator::Subdirectories);
            while (it.hasNext())
                l.prepend(it.next());
            return l;
        }();
        for (const QString &p : all)
            setTime(p, 1500000000 + ++n * 1000, 123456700 + n);
        QCOMPARE(::chmod(enc(top + "/inner/deeper").constData(), 0555), 0);
        setTime(top, 1400000000, 5);
    }

private Q_SLOTS:
    void initTestCase()
    {
        // whatever goes wrong in here, nothing of the user's can be reached
        const passwd *me = ::getpwuid(::getuid());
        QVERIFY(me);
        QVERIFY2(::access(me->pw_dir, W_OK) != 0 && errno == EROFS, "use tests/run.sh");
        QVERIFY2(::access("/", W_OK) != 0, "use tests/run.sh");
        m_root = qEnvironmentVariable("HOME") + "/fj";
        m_drive = qEnvironmentVariable("STARFILES_TEST_DRIVE");
        QVERIFY(m_root.startsWith("/tmp/") && !m_drive.isEmpty());
        QVERIFY(QDir().mkpath(m_root) && QDir().mkpath(drive("")));
        struct stat a, b;
        QVERIFY(::stat(enc(m_root).constData(), &a) == 0 && ::stat(enc(drive("")).constData(), &b) == 0 && a.st_dev != b.st_dev);
    }

    void init() { QCOMPARE(hiddenLeft(m_root) + hiddenLeft(m_drive), 0); }
    void cleanup()
    {
        QCOMPARE(hiddenLeft(m_root) + hiddenLeft(m_drive), 0);
        QProcess::execute("chmod", {"-R", "u+rwX", m_root, drive("")});
        for (const QString &top : {m_root, drive("")})
            for (const QFileInfo &i : QDir(top).entryInfoList(QDir::AllEntries | QDir::Hidden | QDir::System | QDir::NoDotAndDotDot))
                QProcess::execute("rm", {"-rf", "--one-file-system", "--", i.filePath()});
    }

    void copiesBringEverything_data()
    {
        QTest::addColumn<bool>("fromDrive");
        QTest::addColumn<bool>("toDrive");
        QTest::addColumn<bool>("move");
        for (int i = 0; i < 8; ++i)
            QTest::addRow("%s from %s to %s", i & 4 ? "move" : "copy", i & 1 ? "disk" : "memory", i & 2 ? "disk" : "memory") << bool(i & 1) << bool(i & 2) << bool(i & 4);
    }
    void copiesBringEverything()
    {
        QFETCH(bool, fromDrive);
        QFETCH(bool, toDrive);
        QFETCH(bool, move);
        const QString from = fromDrive ? drive("from/it") : path("from/it"), to = toDrive ? drive("to") : path("to");
        plant(from);
        QDir().mkpath(to);
        const auto before = tree(from);
        QVERIFY(before.size() > 120);
        const auto job = ran(FileJob::transfer({{from, to + "/it", FileJob::Fail, move}}));
        QCOMPARE(job->errorString(), QString());
        QCOMPARE(tree(to + "/it"), before);
        if (move)
            QVERIFY(!there(from));
        else
            QCOMPARE(tree(from), before);
        QCOMPARE(job->done().size(), 1);
        QCOMPARE(job->done().first().clash, FileJob::Fail);
        // KDE's own copy as the judge
        if (!move) {
            QDir().mkpath(path("judge"));
            QVERIFY(QFile::remove(from + "/pipe") && QFile::remove(to + "/it/pipe")); // it stops at one
            auto *kio = KIO::copyAs(QUrl::fromLocalFile(from), QUrl::fromLocalFile(path("judge/it")), KIO::HideProgressInfo);
            QVERIFY2(kio->exec(), qPrintable(kio->errorString()));
            auto ours = tree(to + "/it", true);
            QVERIFY(ours["/inner/deeper/tagged.txt"].contains(" user.xdg.tags=red,blue"));
            ours["/inner/deeper/tagged.txt"].replace(" user.xdg.tags=red,blue", ""); // which it leaves out for a read-only file
            QCOMPARE(ours, tree(path("judge/it"), true));
        }
    }

    void nothingIsWrittenOver()
    {
        write(path("from/a"), "new");
        write(path("from/dir/x"), "new x");
        for (const bool move : {false, true}) {
            for (const FileJob::Clash clash : {FileJob::Fail, FileJob::Merge}) {
                for (const QString &to : {path("to"), drive("to")}) {
                    write(to + "/a", "old");
                    write(to + "/dir/x", "old x");
                    write(to + "/other", "other");
                    QFile::link("nowhere", to + "/dead");
                    QFile::link("other", to + "/link");
                    const auto before = tree(to), source = tree(path("from"));
                    const auto job = ran(FileJob::transfer({{path("from/a"), to + "/a", clash, move}, {path("from/a"), to + "/dead", clash, move}, {path("from/a"), to + "/link", clash, move},
                                                            {path("from/a"), to + "/dir", clash, move}, {path("from/dir"), to + "/a", clash, move}, {path("from/dir"), to + "/dir", clash, move}}));
                    QCOMPARE(job->error(), int(KJob::UserDefinedError));
                    QCOMPARE(job->errorString().count('\n'), 5);
                    QCOMPARE(tree(to), before);
                    QCOMPARE(tree(path("from")), source);
                    QVERIFY(job->done().isEmpty());
                }
            }
        }
    }

    void replacing()
    {
        for (const bool move : {false, true}) {
            for (const QString &to : {path("to"), drive("to")}) {
                write(path("from/a"), "new");
                write(to + "/a", "old, and longer");
                QCOMPARE(::link(enc(to + "/a").constData(), enc(to + "/same").constData()), 0);
                auto job = ran(FileJob::transfer({{path("from/a"), to + "/a", FileJob::Replace, move}}));
                QCOMPARE(job->errorString(), QString());
                QCOMPARE(read(to + "/a"), QByteArray("new"));
                QCOMPARE(read(to + "/same"), QByteArray("old, and longer")); // the old file itself was never written to
                QCOMPARE(there(path("from/a")), !move);
                QVERIFY(job->done().isEmpty()); // it can't be undone

                // a link is replaced, not what it leads to
                write(path("from/a"), "new");
                write(to + "/precious", "precious");
                QFile::remove(to + "/a");
                QFile::link("precious", to + "/a");
                job = ran(FileJob::transfer({{path("from/a"), to + "/a", FileJob::Replace, move}}));
                QCOMPARE(job->errorString(), QString());
                QVERIFY(!QFileInfo(to + "/a").isSymLink());
                QCOMPARE(read(to + "/a"), QByteArray("new"));
                QCOMPARE(read(to + "/precious"), QByteArray("precious"));

                // a link takes the place of a file
                QFile::link("nowhere", path("from/l"));
                job = ran(FileJob::transfer({{path("from/l"), to + "/a", FileJob::Replace, move}}));
                QCOMPARE(job->errorString(), QString());
                QCOMPARE(QFile::symLinkTarget(to + "/a"), to + "/nowhere");
                QFile::remove(path("from/l"));

                // a folder goes into the one that is there; what only that one has stays
                write(path("from/dir/x"), "new x");
                write(path("from/dir/sub/new"), "new");
                write(path("from/dir/sub/y"), "new y");
                write(to + "/dir/x", "old x");
                write(to + "/dir/kept", "kept");
                write(to + "/dir/sub/y", "old y");
                write(to + "/dir/sub/kept", "kept");
                job = ran(FileJob::transfer({{path("from/dir"), to + "/dir", FileJob::Replace, move}}));
                QCOMPARE(job->errorString(), QString());
                QCOMPARE(read(to + "/dir/x") + read(to + "/dir/kept") + read(to + "/dir/sub/new") + read(to + "/dir/sub/y") + read(to + "/dir/sub/kept"), QByteArray("new xkeptnewnew ykept"));
                QCOMPARE(there(path("from/dir")), !move);

                // a file never takes the place of a folder
                write(path("from/dir2"), "file");
                write(to + "/dir2/in", "in");
                job = ran(FileJob::transfer({{path("from/dir2"), to + "/dir2", FileJob::Replace, move}}));
                QVERIFY(job->errorString().contains("a folder with this name is there"));
                QCOMPARE(read(to + "/dir2/in"), QByteArray("in"));
                QCOMPARE(read(path("from/dir2")), QByteArray("file"));

                // a folder in place of a file
                write(path("from/dir3/in"), "in");
                write(to + "/dir3", "file");
                job = ran(FileJob::transfer({{path("from/dir3"), to + "/dir3", FileJob::Replace, move}}));
                QCOMPARE(job->errorString(), QString());
                QCOMPARE(read(to + "/dir3/in"), QByteArray("in"));
                QCOMPARE(there(path("from/dir3")), !move);

                // a link to a folder is a link: it is replaced, and where it led nothing changes
                write(path("from/dir4/in"), "in");
                write(to + "/real/kept", "kept");
                QFile::link("real", to + "/dir4");
                job = ran(FileJob::transfer({{path("from/dir4"), to + "/dir4", FileJob::Replace, move}}));
                QCOMPARE(job->errorString(), QString());
                QVERIFY(!QFileInfo(to + "/dir4").isSymLink());
                QCOMPARE(read(to + "/dir4/in") + read(to + "/real/kept"), QByteArray("inkept"));
                QVERIFY(!there(to + "/real/in"));

                cleanup();
            }
        }
        // KDE's own copy does the same with all of these
        for (const QString &to : {path("ours"), path("theirs")}) {
            write(path("from/dir4/in"), "in");
            write(path("from/file"), "file");
            write(path("from/dir/sub/x"), "new");
            write(to + "/real/kept", "kept");
            write(to + "/dir/sub/x", "old");
            write(to + "/dir/sub/kept", "kept");
            QFile::link("real", to + "/dir4");
            QFile::link("real/kept", to + "/file");
        }
        const auto job = ran(FileJob::transfer({{path("from/dir4"), path("ours/dir4"), FileJob::Replace}, {path("from/file"), path("ours/file"), FileJob::Replace}, {path("from/dir"), path("ours/dir"), FileJob::Replace}}));
        QCOMPARE(job->errorString(), QString());
        auto *kio = KIO::copy({QUrl::fromLocalFile(path("from/dir4")), QUrl::fromLocalFile(path("from/file")), QUrl::fromLocalFile(path("from/dir"))}, QUrl::fromLocalFile(path("theirs")), KIO::HideProgressInfo | KIO::Overwrite);
        QVERIFY2(kio->exec(), qPrintable(kio->errorString()));
        const auto plain = [](QMap<QByteArray, QByteArray> t) { // without the times of what was there
            for (QByteArray &d : t)
                d.replace(QRegularExpression(" \\d+\\.\\d+ ").match(QString::fromLatin1(d)).captured().toLatin1(), " ");
            return t;
        };
        QCOMPARE(plain(tree(path("ours"), true)), plain(tree(path("theirs"), true)));
    }

    void replacingFailsAndTheOldOneStays()
    {
        if (::getuid() == 0)
            QSKIP("not as root");
        for (const bool move : {false, true}) {
            for (const QString &to : {path("to"), drive("to")}) {
                write(path("from/locked"), "locked");
                write(path("from/fine"), "fine");
                QCOMPARE(::chmod(enc(path("from/locked")).constData(), 0), 0);
                write(to + "/locked", "old");
                write(to + "/closed/fine", "old");
                QCOMPARE(::chmod(enc(to + "/closed").constData(), 0555), 0);
                const auto job = ran(FileJob::transfer({{path("from/locked"), to + "/locked", FileJob::Replace, move}, {path("from/fine"), to + "/closed/fine", FileJob::Replace, move}}));
                const bool renamed = move && to == path("to"); // a file nobody may read can still be moved
                QCOMPARE(job->errorString().count("permission"), renamed ? 1 : 2);
                QCOMPARE(read(to + "/locked"), renamed ? QByteArray("<missing>") : QByteArray("old"));
                QCOMPARE(read(to + "/closed/fine"), QByteArray("old"));
                QVERIFY(there(path("from/fine")) && there(path("from/locked")) == !renamed);
                cleanup();
            }
        }
    }

    // One bad file: the others arrive, it is named, and of a move it and its folders stay
    void oneBadFileDoesNotStopTheRest()
    {
        if (::getuid() == 0)
            QSKIP("not as root");
        for (const bool move : {false, true}) {
            for (int i = 0; i < 30; ++i)
                write(path(QStringLiteral("from/it/%1/f%2").arg(i % 3).arg(i)), noise(50));
            write(path("from/it/1/bad"), "bad");
            QCOMPARE(::chmod(enc(path("from/it/1/bad")).constData(), 0), 0);
            const auto before = tree(path("from/it"));
            QDir().mkpath(drive("to"));
            const auto job = ran(FileJob::transfer({{path("from/it"), drive("to/it"), FileJob::Fail, move}}));
            QCOMPARE(job->error(), int(KJob::UserDefinedError));
            QCOMPARE(job->errorString(), QString::fromUtf8("“it/1/bad”: you don't have permission\nEverything else is done."));
            auto arrived = tree(drive("to/it"));
            QCOMPARE(arrived.size(), before.size() - 1);
            QVERIFY(!arrived.contains("/1/bad"));
            QCOMPARE(QDir(path("from/it")).entryList(QDir::Dirs | QDir::NoDotAndDotDot), move ? QStringList{"1"} : (QStringList{"0", "1", "2"}));
            QCOMPARE(QDir(path("from/it/1")).entryList(QDir::Files).size(), move ? 1 : 11);
            // moved back into what stayed
            if (move) {
                QCOMPARE(job->done().first().clash, FileJob::Merge);
                QCOMPARE(::chmod(enc(path("from/it/1/bad")).constData(), 0600), 0);
                const auto back = ran(FileJob::transfer({{drive("to/it"), path("from/it"), job->done().first().clash, true}}));
                QCOMPARE(back->errorString(), QString());
                QCOMPARE(tree(path("from/it")).size(), before.size());
                QVERIFY(!there(drive("to/it")));
            }
            cleanup();
        }
    }

    // While a file is being moved to another drive somebody writes to it: it must not be deleted
    void changedWhileItMoves()
    {
        int seen = 0;
        for (int round = 0; round < 8; ++round) {
            const QByteArray data = noise(24 * 1024 * 1024);
            write(path("from/busy"), data);
            setTime(path("from/busy"), 1500000000, 0);
            QDir().mkpath(drive("to"));
            std::atomic_bool stop{false};
            std::thread writer([&] {
                while (QDir(drive("to")).isEmpty(QDir::Files | QDir::Hidden) && !stop) // (under its hidden name)
                    ::usleep(50);
                QFile f(path("from/busy"));
                if (f.open(QIODevice::ReadWrite | QIODevice::ExistingOnly)) {
                    f.seek(f.size() / 2);
                    f.write("CHANGED");
                }
            });
            const auto job = ran(FileJob::transfer({{path("from/busy"), drive("to/busy"), FileJob::Fail, true}}));
            stop = true;
            writer.join();
            if (there(path("from/busy")) && read(path("from/busy")).contains("CHANGED")) {
                ++seen;
                QVERIFY(job->errorString().contains("changed while"));
            } else {
                QCOMPARE(read(drive("to/busy")).size(), data.size());
            }
            QVERIFY(there(path("from/busy")) || read(drive("to/busy")) == data);
            cleanup();
        }
        QVERIFY(seen > 0);
    }

    void movedOutOfReadOnlyFolders()
    {
        write(path("from/it/closed/a"), "a");
        write(path("from/it/closed/in/b"), "b");
        QCOMPARE(::chmod(enc(path("from/it/closed/in")).constData(), 0555), 0);
        QCOMPARE(::chmod(enc(path("from/it/closed")).constData(), 0555), 0);
        const auto before = tree(path("from/it"));
        QDir().mkpath(drive("to"));
        auto job = ran(FileJob::transfer({{path("from/it"), drive("to/it"), FileJob::Fail, true}}));
        QCOMPARE(job->errorString(), QString());
        QCOMPARE(tree(drive("to/it")), before);
        QVERIFY(!there(path("from/it")));
        // on the same drive too
        QDir().mkpath(drive("again"));
        job = ran(FileJob::transfer({{drive("to/it/closed"), drive("again/closed"), FileJob::Fail, true}}));
        QCOMPARE(job->errorString(), QString());
        QCOMPARE(read(drive("again/closed/in/b")), QByteArray("b"));
        // a drive that is read-only: copied, but not moved
        const QString ro = qEnvironmentVariable("STARFILES_TEST_READONLY");
        QVERIFY(there(ro + "/file"));
        QDir().mkpath(path("to"));
        job = ran(FileJob::transfer({{ro + "/file", path("to/file"), FileJob::Fail, true}}));
        QVERIFY2(job->errorString().contains("read-only"), qPrintable(job->errorString()));
        QVERIFY(there(ro + "/file") && !there(path("to/file")));
        job = ran(FileJob::transfer({{ro + "/file", path("to/file")}, {path("to/file"), ro + "/new"}}));
        QVERIFY2(job->errorString().contains("read-only"), qPrintable(job->errorString()));
        QVERIFY(there(path("to/file")));
    }

    // Stopped at any moment: every file is whole where it is, and nothing is nowhere
    void stoppedAnywhere_data()
    {
        QTest::addColumn<bool>("move");
        QTest::addRow("copy") << false;
        QTest::addRow("move") << true;
    }
    void stoppedAnywhere()
    {
        QFETCH(bool, move);
        int stopped = 0, both = 0;
        for (int round = 0; round < 40; ++round) {
            QMap<QByteArray, QByteArray> all;
            for (int i = 0; i < 60; ++i) {
                const QString rel = QStringLiteral("%1/f%2").arg(i % 6).arg(i);
                write(path("from/it/" + rel), noise(i % 10 == 0 ? 3000000 : 20000));
            }
            const auto before = tree(path("from/it"));
            QDir().mkpath(drive("to"));
            const auto job = ran(FileJob::transfer({{path("from/it"), drive("to/it"), FileJob::Fail, move}}), round * (move ? 1500 : 400));
            stopped += job->error() == KJob::KilledJobError;
            const auto left = tree(path("from/it")), came = tree(drive("to/it"));
            for (auto it = before.cbegin(); it != before.cend(); ++it) {
                if (!it.key().contains("/f"))
                    continue;
                const bool here = left.value(it.key()) == it.value(), gone = came.value(it.key()) == it.value();
                QVERIFY2(here || gone, it.key().constData());
                both += here && gone;
                QVERIFY2(move || here, it.key().constData());
                QVERIFY(gone || !came.contains(it.key())); // never a part of a file
            }
            cleanup();
        }
        qDebug() << "stopped in time:" << stopped << "of 40, files in both places:" << both;
        QVERIFY(stopped > 5);
        QVERIFY(!move || both == 0);
    }

    void fullDrive()
    {
        const QString small = qEnvironmentVariable("STARFILES_TEST_SMALL"); // 8 MB
        // known beforehand: it isn't even begun
        write(path("from/big"), noise(20 * 1024 * 1024));
        for (const bool move : {false, true}) {
            const auto job = ran(FileJob::transfer({{path("from/big"), small + "/big", FileJob::Fail, move}}));
            QVERIFY2(job->errorString().startsWith("There isn't enough room: 20"), qPrintable(job->errorString()));
            QVERIFY(!there(small + "/big") && there(path("from/big")));
        }
        // found out on the way: in memory the smallest file takes a whole page
        for (const bool move : {false, true}) {
            for (int i = 0; i < 4000; ++i)
                write(path(QStringLiteral("from/it/%1/%2").arg(i % 7).arg(i)), QByteArray::number(i).repeated(20));
            const auto before = tree(path("from/it"));
            const auto job = ran(FileJob::transfer({{path("from/it"), small + "/it", FileJob::Fail, move}, {path("from/big"), small + "/big", FileJob::Replace, move}}));
            QVERIFY2(job->errorString().contains("the drive is full") && job->errorString().endsWith("It stopped there."), qPrintable(job->errorString()));
            QCOMPARE(job->errorString().count('\n'), 1);
            const auto left = tree(path("from/it")), came = tree(small + "/it");
            int arrived = 0;
            for (auto it = before.cbegin(); it != before.cend(); ++it) {
                if (it.key().count('/') < 2)
                    continue;
                const bool gone = came.value(it.key()) == it.value();
                arrived += gone;
                QVERIFY(gone || !came.contains(it.key()));
                QCOMPARE(left.value(it.key()) == it.value(), !move || !gone);
            }
            QVERIFY(arrived > 100 && arrived < 4000);
            QVERIFY(there(path("from/big")) && !there(small + "/big"));
            // the old file outlives a new one that has no room
            QCOMPARE(ran(FileJob::erase({small + "/it"}))->errorString(), QString());
            write(small + "/old", "old");
            const auto job2 = ran(FileJob::transfer({{path("from/big"), small + "/old", FileJob::Replace, move}}));
            QVERIFY(job2->errorString().contains("the drive is full"));
            QCOMPARE(read(small + "/old"), QByteArray("old"));
            QCOMPARE(QDir(small).entryList(QDir::AllEntries | QDir::Hidden | QDir::NoDotAndDotDot), QStringList{"old"});
            QFile::remove(small + "/old");
        }
    }

    void intoItself()
    {
        write(path("a/one"), "1");
        write(path("a/b/two"), "2");
        const auto before = tree(path("a"));
        for (const FileJob::Clash clash : {FileJob::Fail, FileJob::Merge, FileJob::Replace}) {
            const auto job = ran(FileJob::transfer({{path("a"), path("a/b/a"), clash, true}, {path("a"), path("a/a"), clash, true}}));
            QCOMPARE(job->errorString().count("into itself"), 2);
            QCOMPARE(tree(path("a")), before);
        }
        // a copy of it in itself holds what was there before
        auto job = ran(FileJob::transfer({{path("a"), path("a/b/a")}}));
        QCOMPARE(job->errorString(), QString());
        QCOMPARE(tree(path("a/b/a")).keys(), before.keys());
        // once more, into that one: refused, it would never end
        for (const bool move : {false, true}) {
            job = ran(FileJob::transfer({{path("a"), path("a/b/a"), FileJob::Replace, move}}));
            QCOMPARE(job->errorString().count("into itself"), 1);
        }
        // onto itself, also by another way
        QFile::link(path("a"), path("way"));
        for (const bool move : {false, true}) {
            job = ran(FileJob::transfer({{path("a/one"), path("a/one"), FileJob::Replace, move}, {path("a/one"), path("way/one"), FileJob::Replace, move}, {path("a/b"), path("way/b"), FileJob::Replace, move}}));
            QCOMPARE(job->errorString().count("the same file"), 3);
            QCOMPARE(read(path("a/one")) + read(path("a/b/two")), QByteArray("12"));
        }
    }

    // ":" on a drive with Windows' rules
    void windowsNames()
    {
        qputenv("STARFILES_WINDOWS_DRIVE", m_drive.toUtf8());
        const auto unset = qScopeGuard([] { qunsetenv("STARFILES_WINDOWS_DRIVE"); });
        write(path("from/Game: One/a:b.txt"), "ab");
        write(path("from/Game: One/sub:/c"), "c");
        QDir().mkpath(drive("to"));
        const QString there1 = drive(QString::fromUtf8("to/Game꞉ One"));
        auto job = ran(FileJob::transfer({{path("from/Game: One"), drive("to/Game: One")}}));
        QCOMPARE(job->errorString(), QString());
        QCOMPARE(read(there1 + QString::fromUtf8("/a꞉b.txt")) + read(there1 + QString::fromUtf8("/sub꞉/c")), QByteArray("abc"));
        QCOMPARE(QDir(drive("to")).entryList(QDir::AllEntries | QDir::NoDotAndDotDot).size(), 1);
        QCOMPARE(job->done().first().to, there1);
        const auto back = ran(FileJob::takeBackCopies(job->done(), 2000000000));
        QVERIFY(back->rest().isEmpty() && !there(there1));
        job = ran(FileJob::transfer({{path("from/Game: One"), drive("to/Game: One"), FileJob::Fail, true}}));
        QVERIFY(!there(path("from/Game: One")) && there(there1));
        QVERIFY(ran(FileJob::makeFolder(drive("to/x:y")))->done().first().to.endsWith(QString::fromUtf8("x꞉y")));
    }

    // A drive that finds "a" when asked for "A"
    void onlyTheCaseChanges()
    {
        if (!qEnvironmentVariableIsSet("STARFILES_TEST_CASELESS"))
            QSKIP("needs a drive that ignores case");
        write(drive("in/note.txt"), "note");
        write(drive("in/dir/x"), "x");
        QVERIFY(there(drive("in/NOTE.txt")));
        auto job = ran(FileJob::transfer({{drive("in/note.txt"), drive("in/Note.txt"), FileJob::Fail, true}, {drive("in/dir"), drive("in/DIR"), FileJob::Fail, true}}));
        QCOMPARE(job->errorString(), QString());
        QCOMPARE(QDir(drive("in")).entryList(QDir::AllEntries | QDir::NoDotAndDotDot, QDir::Name | QDir::IgnoreCase), (QStringList{"DIR", "Note.txt"}));
        QCOMPARE(read(drive("in/Note.txt")) + read(drive("in/DIR/x")), QByteArray("notex"));
        QCOMPARE(job->done().size(), 2);
        // two that only differ in that can't both be there: the second is named, the first stays as it is
        write(path("from/it/A"), "1");
        write(path("from/it/a"), "2");
        job = ran(FileJob::transfer({{path("from/it"), drive("it"), FileJob::Fail, true}}));
        QCOMPARE(job->errorString().count("something with this name"), 1);
        QCOMPARE(QDir(path("from/it")).entryList(QDir::Files).size(), 1);
        QCOMPARE(read(drive("it/A")) + read(path("from/it/" + QDir(path("from/it")).entryList(QDir::Files).first())), QDir(path("from/it")).exists("a") ? QByteArray("12") : QByteArray("21"));
    }

    void deleting()
    {
        write(path("precious/keep"), "keep");
        write(path("it/a/b/c"), "c");
        QFile::link(path("precious"), path("it/a/link"));
        QFile::link(path("precious"), path("link"));
        QCOMPARE(::chmod(enc(path("it/a/b")).constData(), 0555), 0);
        QCOMPARE(::chmod(enc(path("it/a")).constData(), 0), 0);
        auto job = ran(FileJob::erase({path("it"), path("link"), path("not there")}));
        QCOMPARE(job->errorString(), QString());
        QCOMPARE(QDir(m_root).entryList(QDir::AllEntries | QDir::System | QDir::NoDotAndDotDot), QStringList{"precious"});
        QCOMPARE(read(path("precious/keep")), QByteArray("keep"));
        QCOMPARE(job->processedAmount(KJob::Files), job->totalAmount(KJob::Files));
        // another drive mounted in there stays as it is
        const QString inner = qEnvironmentVariable("STARFILES_TEST_INNER"); // ".../outer/inner"
        write(inner + "/keep", "keep");
        write(QFileInfo(inner).path() + "/goes", "goes");
        job = ran(FileJob::erase({QFileInfo(inner).path()}));
        QVERIFY2(job->errorString().contains("a drive is mounted there"), qPrintable(job->errorString()));
        QCOMPARE(read(inner + "/keep"), QByteArray("keep"));
        QVERIFY(!there(QFileInfo(inner).path() + "/goes"));
        for (const QString &bad : {QStringLiteral("/"), QStringLiteral(""), QStringLiteral("relative")})
            QVERIFY(ran(FileJob::erase({bad}))->error() != 0);
    }

    void making()
    {
        auto job = ran(FileJob::makeFolder(path("new")));
        QCOMPARE(job->errorString(), QString());
        struct stat st;
        const mode_t mask = ::umask(0);
        ::umask(mask);
        QVERIFY(::stat(enc(path("new")).constData(), &st) == 0 && (st.st_mode & 0777) == (0777 & ~mask));
        QVERIFY(ran(FileJob::makeFolder(path("new")))->error() != 0);
        QVERIFY(ran(FileJob::makeFile(path("new"), "x"))->error() != 0);
        QCOMPARE(ran(FileJob::makeFile(path("new/f"), "text"))->errorString(), QString());
        QCOMPARE(read(path("new/f")), QByteArray("text"));
        QVERIFY(::stat(enc(path("new/f")).constData(), &st) == 0 && (st.st_mode & 0777) == (0666 & ~mask));
        QVERIFY(ran(FileJob::makeFile(path("new/f"), "other"))->error() != 0);
        QCOMPARE(read(path("new/f")), QByteArray("text"));
        QVERIFY(ran(FileJob::takeBackFolder(path("new")))->errorString().contains("so it stays"));
        QVERIFY(there(path("new/f")));
        QFile::remove(path("new/f"));
        QCOMPARE(ran(FileJob::takeBackFolder(path("new")))->errorString(), QString());
        QVERIFY(!there(path("new")));

        write(path("target"), "t");
        job = ran(FileJob::makeLinks({{path("target"), path("l1")}, {path("target"), path("target")}}));
        QCOMPARE(job->errorString().count("something with this name"), 1);
        QCOMPARE(job->done().size(), 1);
        auto *kio = KIO::linkAs(QUrl::fromLocalFile(path("target")), QUrl::fromLocalFile(path("l2")), KIO::HideProgressInfo);
        QVERIFY(kio->exec());
        char a[4096], b[4096];
        const ssize_t n = ::readlink(enc(path("l1")).constData(), a, sizeof a), m = ::readlink(enc(path("l2")).constData(), b, sizeof b);
        QCOMPARE(QByteArray(a, n), QByteArray(b, m));
        QCOMPARE(ran(FileJob::takeBackLinks(job->done()))->errorString(), QString());
        QVERIFY(!there(path("l1")) && there(path("target")));
        QVERIFY(ran(FileJob::takeBackLinks({{path("target"), path("target")}}))->error() != 0);
        QVERIFY(there(path("target")));
    }

    void permissions()
    {
        for (const QString &top : {path("ours"), path("theirs")}) {
            write(top + "/run", "#!/bin/sh\n");
            write(top + "/sub/text", "text");
            write(top + "/sub/closed/in", "in");
            QCOMPARE(::chmod(enc(top + "/run").constData(), 0744), 0);
            QCOMPARE(::chmod(enc(top + "/sub/text").constData(), 0600), 0);
            QFile::link("/etc/passwd", top + "/link");
        }
        for (const uint mode : {0750u, 0644u, 0777u, 0700u}) {
            for (const bool inside : {false, true}) {
                if (mode == 0644 && inside)
                    continue; // folders nobody can go into: see below
                QCOMPARE(ran(FileJob::setMode(path("ours"), mode, inside))->errorString(), QString());
                auto *kio = KIO::chmod(KFileItemList{KFileItem(QUrl::fromLocalFile(path("theirs")))}, int(mode), 07777, QString(), QString(), inside, KIO::HideProgressInfo);
                QVERIFY2(kio->exec(), qPrintable(kio->errorString()));
                struct stat a, b;
                for (const QString &rel : {"", "/run", "/sub", "/sub/text", "/sub/closed", "/sub/closed/in"}) {
                    QCOMPARE(::chmod(enc(path("ours")).constData(), mode | 0700), 0);
                    QCOMPARE(::chmod(enc(path("theirs")).constData(), mode | 0700), 0);
                    QVERIFY(::stat(enc(path("ours") + rel).constData(), &a) == 0 && ::stat(enc(path("theirs") + rel).constData(), &b) == 0);
                    QVERIFY2(a.st_mode == b.st_mode, qPrintable(rel));
                }
            }
        }
        // folders that can be read but not gone into, one in another
        for (const char *rel : {"ours/sub/closed", "ours/sub", "ours"})
            QCOMPARE(::chmod(enc(path(rel)).constData(), 0644), 0);
        QCOMPARE(ran(FileJob::setMode(path("ours"), 0755, true))->errorString(), QString());
        QVERIFY(there(path("ours/sub/closed/in")));
        // a closed folder is opened first, and one that is closed by it still has everything in it changed
        QCOMPARE(::chmod(enc(path("ours/sub/closed")).constData(), 0), 0);
        QCOMPARE(ran(FileJob::setMode(path("ours"), 0755, true))->errorString(), QString());
        struct stat st;
        QVERIFY(::stat(enc(path("ours/sub/closed/in")).constData(), &st) == 0 && (st.st_mode & 0777) == 0644);
        QCOMPARE(ran(FileJob::setMode(path("ours"), 0600, true))->errorString(), QString());
        QCOMPARE(ran(FileJob::setMode(path("ours"), 0755, false))->errorString(), QString());
        QVERIFY(::stat(enc(path("ours/sub")).constData(), &st) == 0 && (st.st_mode & 0777) == 0600);
        QVERIFY(ran(FileJob::setMode(path("ours/link"), 0777, false))->error() == 0);
        QVERIFY(ran(FileJob::setMode(path("not there"), 0777, false))->error() != 0);
    }

    // Undoing a copy: only what is still a copy goes
    void takingCopiesBack()
    {
        {
            for (const QString &to : {path("to"), drive("to")}) {
                plant(path("from/it"));
                QDir().mkpath(to);
                const qint64 begun = QDateTime::currentSecsSinceEpoch();
                auto copy = ran(FileJob::transfer({{path("from/it"), to + "/it"}, {path("from/it/plain.txt"), to + "/plain.txt"}}));
                QCOMPARE(copy->errorString(), QString());
                const auto before = tree(path("from/it"));
                auto back = ran(FileJob::takeBackCopies(copy->done(), begun));
                QCOMPARE(back->errorString(), QString());
                QVERIFY(back->rest().isEmpty());
                QVERIFY(QDir(to).isEmpty(QDir::AllEntries | QDir::Hidden | QDir::System | QDir::NoDotAndDotDot));
                QCOMPARE(tree(path("from/it")), before);

                // each of these stays, and everything else goes
                copy = ran(FileJob::transfer({{path("from/it"), to + "/it"}}));
                write(to + "/it/plain.txt", "PLAIN"); // changed, as long as before
                write(to + "/it/many/0/added", "added");
                write(path("from/it/many/1/f1"), "the original is another one");
                QVERIFY(QFile::remove(path("from/it/many/2/f2")));
                QVERIFY(QFile::remove(to + "/it/link") && QFile::link("elsewhere", to + "/it/link"));
                back = ran(FileJob::takeBackCopies(copy->done(), begun));
                QCOMPARE(back->rest(), QStringList{to + "/it"});
                QStringList left;
                for (const auto l = tree(to + "/it"); const QByteArray &k : l.keys())
                    if (!l.value(k).startsWith("40000"))
                        left << QString::fromUtf8(k);
                QCOMPARE(left, (QStringList{"/link", "/many/0/added", "/many/1/f1", "/many/2/f2", "/plain.txt"}));
                cleanup();
            }
        }
        // made, copied and changed all within a second: the time says nothing then
        write(path("fresh"), "one");
        const qint64 begun = QDateTime::currentSecsSinceEpoch();
        auto copy = ran(FileJob::transfer({{path("fresh"), path("copy1")}, {path("fresh"), path("copy2")}}));
        write(path("copy1"), "two");
        struct stat st;
        QCOMPARE(::stat(enc(path("fresh")).constData(), &st), 0);
        setTime(path("copy1"), st.st_mtim.tv_sec, st.st_mtim.tv_nsec);
        const auto back = ran(FileJob::takeBackCopies(copy->done(), begun));
        QCOMPARE(back->rest(), QStringList{path("copy1")});
        QVERIFY(read(path("copy1")) == "two" && !there(path("copy2")) && read(path("fresh")) == "one");
    }

    void whatTheCardShows()
    {
        for (int i = 0; i < 5; ++i)
            write(path(QStringLiteral("from/it/f%1").arg(i)), noise(1000 + i));
        QDir().mkpath(drive("to"));
        auto *job = FileJob::transfer({{path("from/it"), drive("to/it")}});
        QStringList files;
        connect(job, &KJob::description, this, [&files](KJob *, const QString &, const QPair<QString, QString> &from) { files << from.second; });
        const auto done = ran(job);
        QCOMPARE(done->totalAmount(KJob::Bytes), 5010ULL);
        QCOMPARE(done->processedAmount(KJob::Bytes), 5010ULL);
        QCOMPARE(done->totalAmount(KJob::Files), 5ULL);
        QCOMPARE(done->processedAmount(KJob::Files), 5ULL);
        QCOMPARE(done->percent(), 100UL);
        QVERIFY(!files.isEmpty() && files.last().contains("/from/it"));
    }

    // A crash in the middle of a big file: nothing with its name is there, and the next start removes what was begun
    void crashInABigFile()
    {
        write(path("from/big"), noise(40 * 1024 * 1024));
        QDir().mkpath(drive("to"));
        auto *job = FileJob::transfer({{path("from/big"), drive("to/big")}});
        job->setAutoDelete(false);
        QSignalSpy ended(job, &KJob::result);
        std::atomic_bool early{false};
        std::thread watch([&] { // the real name appears only when the file is whole
            struct stat st;
            while (::stat(enc(drive("to/big")).constData(), &st) != 0)
                ::usleep(20);
            early = st.st_size != 40 * 1024 * 1024;
        });
        job->start();
        QTRY_COMPARE(ended.size(), 1);
        watch.join();
        QVERIFY(!early && job->error() == 0);
        delete job;
        // what a crash leaves
        const QString half = drive("to/.starfiles-copy-0123456789abcdef"), away = path("no drive/.starfiles-copy-0123456789abcdef");
        write(half, "half");
        const auto note = [](const QString &file) { // of a process that is gone
            write(QStandardPaths::writableLocation(QStandardPaths::StateLocation) + "/unfinished/999999999-" + QString::number(qHash(file)), enc(file) + '\0' + '\0');
        };
        note(half);
        note(away);
        note(drive("to/.starfiles-copy-gone"));
        Unfinished::cleanUp();
        QVERIFY(!there(half) && there(drive("to/big")));
        QCOMPARE(hiddenLeft(m_root), 1); // the one on the drive that isn't there now is kept in mind
        write(away, "half");
        Unfinished::cleanUp();
        QVERIFY(!there(away));
        QCOMPARE(hiddenLeft(m_root), 0);
    }

    // "Readme" and "README" go into a folder on a drive where that is one name: the second doesn't replace the first
    void twoNamesThatAreOneThere()
    {
        if (!qEnvironmentVariableIsSet("STARFILES_TEST_CASELESS"))
            QSKIP("needs a drive that ignores case");
        for (const bool move : {false, true}) {
            write(path("two/it/Readme"), "one");
            write(path("two/it/README"), "two");
            write(path("two/it/sub/x"), "small");
            write(path("two/it/SUB/x"), "LARGE");
            write(path("two/it/notes"), "plain"); // some drives leave out a dot at the end
            write(path("two/it/notes."), "dot");
            write(drive("two/it/readme"), "old");
            auto job = ran(FileJob::transfer({{path("two/it"), drive("two/it"), FileJob::Replace, move}}));
            QCOMPARE(job->errorString().count("something with this name"), 3);
            QStringList all{QString::fromUtf8(read(drive("two/it/readme"))), QString::fromUtf8(read(drive("two/it/sub/x"))), QString::fromUtf8(read(drive("two/it/notes")))};
            for (const QString &rel : {"Readme", "README", "sub/x", "SUB/x", "notes", "notes."})
                if (move && there(path("two/it/") + rel))
                    all << QString::fromUtf8(read(path("two/it/") + rel));
            all.sort();
            if (move)
                QCOMPARE(all, (QStringList{"LARGE", "dot", "one", "plain", "small", "two"}));
            QVERIFY(QDir(path("two")).removeRecursively() && QDir(drive("two")).removeRecursively());
        }
    }

    // One folder that is seen in two places, on two drives by their numbers: a file moved onto itself stays
    void theSameFolderByTwoWays()
    {
        const QString twin = qEnvironmentVariable("STARFILES_TEST_TWIN"); // what `m_drive` shows
        if (twin.isEmpty())
            QSKIP("needs a folder that is mounted in a second place");
        write(drive("tw/dir/f"), "f");
        write(drive("tw/dir/big"), noise(20 * 1024 * 1024));
        write(drive("tw/one"), "one");
        QVERIFY(QFile::link("nowhere", drive("tw/dir/link")));
        const auto before = tree(drive("tw"), true);
        QCOMPARE(tree(twin + "/fj/tw", true), before);
        for (const bool there : {false, true}) {
            const QString a = there ? twin + "/fj/tw" : drive("tw"), b = there ? drive("tw") : twin + "/fj/tw";
            auto job = ran(FileJob::transfer({{a + "/dir", b + "/dir", FileJob::Replace, true}, {a + "/one", b + "/one", FileJob::Replace, true}}));
            QCOMPARE(tree(drive("tw"), true), before);
            QCOMPARE(job->errorString().count("it is the same"), 4);
            QCOMPARE(job->done().size(), 0);
        }
        // with another name it is an ordinary move
        QCOMPARE(ran(FileJob::transfer({{drive("tw/one"), twin + "/fj/tw/two", FileJob::Fail, true}}))->errorString(), QString());
        QVERIFY(!there(drive("tw/one")) && read(drive("tw/two")) == "one");
    }

    // x/a/a goes onto x/a: nothing of it that is still to come is replaced
    void intoTheFolderItIsIn()
    {
        for (const QString &top : {path("fl"), drive("fl")}) {
            for (const bool move : {false, true}) {
                write(top + "/a/a/a/f", "inner");
                write(top + "/a/a/f", "middle");
                write(top + "/a/a/g", "g");
                auto job = ran(FileJob::transfer({{top + "/a/a", top + "/a", FileJob::Replace, move}}));
                QCOMPARE(job->errorString().count("can't go into itself"), 1);
                QCOMPARE(read(top + "/a/g") + read(top + "/a/f"), QByteArray("gmiddle"));
                QCOMPARE(read(top + "/a/a/a/f"), QByteArray("inner"));
                QVERIFY(QDir(top).removeRecursively());
            }
        }
    }

    // A folder takes a file's place, and doesn't arrive as a whole: the old file is still there
    void folderForAFileFails()
    {
        const QString small = qEnvironmentVariable("STARFILES_TEST_SMALL") + "/ff";
        QDir().mkpath(small);
        write(path("ff/data/a"), noise(5 * 1024 * 1024)); // one of them fits
        write(path("ff/data/b"), noise(5 * 1024 * 1024));
        write(small + "/data", "the only old data");
        auto job = ran(FileJob::transfer({{path("ff/data"), small + "/data", FileJob::Replace}}));
        QVERIFY(job->errorString().contains("full"));
        QStringList kept;
        for (const QString &n : QDir(small).entryList(QDir::Files))
            if (read(small + '/' + n) == "the only old data")
                kept << n;
        QCOMPARE(kept, QStringList{"data (recovered)"});
        QVERIFY(job->errorString().contains("data (recovered)"));
        QVERIFY(QDir(small).removeRecursively());
        // nothing of it arrived: as before
        write(path("ff/shut/a"), "a");
        write(path("ff/to/shut"), "old");
        QCOMPARE(::chmod(enc(path("ff/shut")).constData(), 0), 0);
        job = ran(FileJob::transfer({{path("ff/shut"), path("ff/to/shut"), FileJob::Replace}}));
        QCOMPARE(::chmod(enc(path("ff/shut")).constData(), 0755), 0);
        QVERIFY(job->error() != 0);
        QCOMPARE(QDir(path("ff/to")).entryList(QDir::AllEntries | QDir::Hidden | QDir::NoDotAndDotDot), QStringList{"shut"});
        QCOMPARE(read(path("ff/to/shut")), QByteArray("old"));
        QVERIFY(job->replaced().isEmpty() && job->done().isEmpty());
        write(path("ff/bad/a"), "a"); // the folder was there for a moment
        QCOMPARE(::chmod(enc(path("ff/bad/a")).constData(), 0), 0);
        for (const bool move : {false, true}) {
            job = ran(FileJob::transfer({{path("ff/bad"), drive("ff/bad"), FileJob::Replace, move}}));
            QVERIFY(job->error() != 0);
            write(drive("ff/bad"), "old");
            job = ran(FileJob::transfer({{path("ff/bad"), drive("ff/bad"), FileJob::Replace, move}}));
            QVERIFY(job->error() != 0 && there(path("ff/bad/a")));
            QCOMPARE(read(drive("ff/bad")), QByteArray("old"));
            QVERIFY(job->replaced().isEmpty() && job->done().isEmpty());
        }
    }

    // What steps aside gets a hidden name: only when that could be written down, or nobody would find it after a crash
    void nothingStepsAsideUnnoted()
    {
        const QString notes = QStandardPaths::writableLocation(QStandardPaths::StateLocation) + "/unfinished";
        QDir().mkpath(notes);
        write(path("un/data/a"), "a");
        write(path("un/to/data"), "old");
        QCOMPARE(::chmod(enc(notes).constData(), 0500), 0);
        auto job = ran(FileJob::transfer({{path("un/data"), path("un/to/data"), FileJob::Replace}}));
        QCOMPARE(::chmod(enc(notes).constData(), 0700), 0);
        QVERIFY(job->error() != 0);
        QCOMPARE(read(path("un/to/data")), QByteArray("old"));
        QCOMPARE(QDir(path("un/to")).entryList(QDir::AllEntries | QDir::Hidden | QDir::NoDotAndDotDot), QStringList{"data"});
    }

    // A big file that is new in a folder that is merged: after a crash the half of it goes like any other's
    void crashInANewFileOfAMerge()
    {
        const QDir notes(QStandardPaths::writableLocation(QStandardPaths::StateLocation) + "/unfinished");
        write(path("me/it/big"), noise(60 * 1024 * 1024));
        write(drive("me/it/other"), "other");
        QByteArray said;
        std::atomic_bool stop{false};
        std::thread watch([&] {
            while (!stop && said.count('\0') < 2) {
                for (const QString &note : notes.entryList(QDir::Files))
                    said = read(notes.filePath(note));
                ::usleep(20);
            }
        });
        auto job = ran(FileJob::transfer({{path("me/it"), drive("me/it"), FileJob::Replace}}));
        stop = true;
        watch.join();
        QCOMPARE(job->errorString(), QString());
        QCOMPARE(said.split('\0').size(), 3);
        QVERIFY2(said.split('\0').at(1).isEmpty(), said.constData()); // it takes nothing's place
    }

    // The folder a drive is mounted on is there without the drive as well, and empty
    void crashAtTheTopOfADrive()
    {
        const QString top = path("mounted"), half = top + "/.starfiles-copy-0123456789abcdef";
        QDir().mkpath(top);
        write(QStandardPaths::writableLocation(QStandardPaths::StateLocation) + "/unfinished/999999999-1", enc(half) + '\0' + '\0');
        Unfinished::cleanUp(); // not connected
        write(half, "half");
        write(top + "/other", "other");
        Unfinished::cleanUp(); // now it is
        QVERIFY(!there(half) && there(top + "/other"));
        QCOMPARE(hiddenLeft(m_root), 0);
    }

    // A link takes the place of the file it leads to: that would be a link to itself, and the file gone
    void linkToWhatItReplaces()
    {
        for (const bool move : {false, true}) {
            for (const QString &top : {path("li"), drive("li")}) {
                write(top + "/b/dir/notes", "notes");
                write(path("li/a/dir/other"), "other");
                QVERIFY(QFile::link(top + "/b/dir/notes", path("li/a/dir/notes")));
                auto job = ran(FileJob::transfer({{path("li/a/dir"), top + "/b/dir", FileJob::Replace, move}}));
                QCOMPARE(read(top + "/b/dir/notes"), QByteArray("notes"));
                QCOMPARE(read(top + "/b/dir/other"), QByteArray("other"));
                QVERIFY(job->errorString().contains("the same file"));
                QVERIFY(QFileInfo(path("li/a/dir/notes")).isSymLink());
                QVERIFY(QDir(top).removeRecursively());
                QDir(path("li")).removeRecursively();
            }
        }
    }

    // The begun file can't be removed (as when its drive is gone): it stays noted, for the next start
    void whatCantBeRemovedStaysNoted()
    {
        const QString to = path("no/to"), notes = QStandardPaths::writableLocation(QStandardPaths::StateLocation) + "/unfinished";
        write(drive("no/big"), noise(300 * 1024 * 1024));
        QDir().mkpath(to);
        auto *job = FileJob::transfer({{drive("no/big"), to + "/big"}});
        job->setAutoDelete(false);
        QSignalSpy ended(job, &KJob::result);
        job->start();
        for (int i = 0; i < 100000 && hiddenLeft(to) < 2; ++i) // it and its note
            ::usleep(20);
        QCOMPARE(::chmod(enc(to).constData(), 0500), 0);
        job->kill(KJob::EmitResult);
        QTRY_COMPARE(ended.size(), 1);
        delete job;
        QCOMPARE(::chmod(enc(to).constData(), 0755), 0);
        const QStringList left = QDir(to).entryList(QDir::Files | QDir::Hidden), noted = QDir(notes).entryList(QDir::Files);
        QCOMPARE(left.size(), 1);
        QCOMPARE(noted.size(), 1);
        QVERIFY(QFile::rename(notes + '/' + noted.first(), notes + "/999999999-x")); // of a process that is gone
        Unfinished::cleanUp();
        QCOMPARE(hiddenLeft(to), 0);
    }

    // More of them than files can be open at a time
    void deletingVeryMany()
    {
        struct rlimit was;
        QCOMPARE(::getrlimit(RLIMIT_NOFILE, &was), 0);
        const struct rlimit few = {128, was.rlim_max};
        const auto back = qScopeGuard([&was] { ::setrlimit(RLIMIT_NOFILE, &was); });
        QStringList all;
        for (int i = 0; i < 400; ++i)
            write(all.emplace_back(path("vm/" + QString::number(i))), "x");
        QCOMPARE(::setrlimit(RLIMIT_NOFILE, &few), 0);
        auto job = ran(FileJob::erase(all));
        QCOMPARE(job->errorString(), QString());
        QCOMPARE(job->gone().size(), 400);
        QVERIFY(QDir(path("vm")).isEmpty());
    }

    // A drive that is mounted in a folder isn't emptied when the folder moves to another one
    void movingWithADriveInside()
    {
        const QString inner = qEnvironmentVariable("STARFILES_TEST_INNER"), outer = QFileInfo(inner).path();
        write(inner + "/precious", "precious");
        write(outer + "/goes", "goes");
        QDir().mkpath(drive("wd"));
        auto job = ran(FileJob::transfer({{outer, drive("wd/outer"), FileJob::Fail, true}}));
        QCOMPARE(read(inner + "/precious"), QByteArray("precious"));
        QVERIFY(!there(outer + "/goes"));
        QCOMPARE(read(drive("wd/outer/goes")), QByteArray("goes"));
        QVERIFY(job->errorString().contains("a drive is mounted there"));
        QVERIFY(!there(drive("wd/outer/inner")));
        QVERIFY(QFile::remove(inner + "/precious"));
        // copied it comes along
        write(inner + "/precious", "precious");
        QCOMPARE(ran(FileJob::transfer({{outer, drive("wd/copy"), FileJob::Fail}}))->errorString(), QString());
        QCOMPARE(read(drive("wd/copy/inner/precious")), QByteArray("precious"));
        QVERIFY(QFile::remove(inner + "/precious"));
        // a delete that has to leave it leaves the permissions as well
        QCOMPARE(::chmod(enc(outer).constData(), 02555), 0);
        QVERIFY(ran(FileJob::erase({outer}))->error() != 0);
        struct stat st;
        QCOMPARE(::stat(enc(outer).constData(), &st), 0);
        QCOMPARE(::chmod(enc(outer).constData(), 0755), 0);
        QCOMPARE(st.st_mode & 07777, mode_t(02555));
    }

    void saysOnlyWhatIsTrue()
    {
        const QString small = qEnvironmentVariable("STARFILES_TEST_SMALL");
        write(path("tr/dir/a"), noise(6 * 1024 * 1024));
        write(path("tr/dir/b"), noise(6 * 1024 * 1024));
        auto job = ran(FileJob::transfer({{path("tr/dir"), small + "/tr"}}));
        QVERIFY(job->errorString().contains("enough room") && !job->errorString().contains("Everything else"));
        QDir().mkpath(path("tr/to/dir"));
        job = ran(FileJob::transfer({{path("tr/dir"), path("tr/to/dir")}})); // the name is taken: nothing was done
        QVERIFY(job->error() != 0 && !job->errorString().contains("Everything else"));
    }

    // A copy that was changed and given its old time and size again isn't deleted by undoing it; one that only had another
    // name for a while is
    void takingBackCopiesThatLookUntouched()
    {
        for (const QString &top : {path("ct"), drive("ct")}) {
            QDir().mkpath(top);
            QList<FileJob::Item> items;
            for (const QString &n : {"same", "changed", "tagged", "named"}) {
                write(path("cf/" + n), "AAAA");
                setTime(path("cf/" + n), 1500000000, 0);
                items.append({path("cf/" + n), top + '/' + n});
            }
            const qint64 begun = QDateTime::currentSecsSinceEpoch();
            QCOMPARE(ran(FileJob::transfer(items))->errorString(), QString());
            const qint64 ended = QDateTime::currentSecsSinceEpoch();
            QTest::qWait(1100);
            write(top + "/changed", "BBBB");
            setTime(top + "/changed", 1500000000, 0);
            QCOMPARE(::setxattr(enc(top + "/tagged").constData(), "user.xdg.tags", "red", 3, 0), 0);
            QVERIFY(QFile::rename(top + "/named", top + "/other") && QFile::rename(top + "/other", top + "/named"));
            auto job = ran(FileJob::takeBackCopies(items, begun, ended));
            QCOMPARE(job->errorString(), QString());
            QCOMPARE(QDir(top).entryList(QDir::Files), (QStringList{"changed", "tagged"}));
            QCOMPARE(job->rest(), (QStringList{top + "/changed", top + "/tagged"}));
        }
    }

    // A crash while the only copy of something has a hidden name: it gets a name again, whatever has its old one by now
    void crashWhileSomethingIsAside()
    {
        const auto hide = [this](const QString &name, const QByteArray &text) {
            const QString hidden = path("as/.starfiles-copy-" + name);
            Unfinished::aside(enc(hidden), enc(path("as/" + name)));
            write(hidden, text);
        };
        hide("free.txt", "1");
        hide("taken.tar", "2");
        write(path("as/taken.tar"), "new");
        hide("folder", "3");
        QDir().mkpath(path("as/folder"));
        write(path("as/folder (recovered)"), "4");
        hide(".rc", "5");
        write(path("as/.rc"), "new");
        const QByteArray odd = enc(path("as/")) + "\xff\xfe"; // not UTF-8
        QCOMPARE(::mkdir(odd.constData(), 0755), 0);
        const QByteArray inOdd = odd + "/.starfiles-copy-x";
        Unfinished::aside(inOdd, odd + "/x\xff");
        QCOMPARE(::close(::creat(inOdd.constData(), 0644)), 0);
        const QDir notes(QStandardPaths::writableLocation(QStandardPaths::StateLocation) + "/unfinished");
        QCOMPARE(notes.entryList(QDir::Files).size(), 5);
        int n = 0;
        for (const QString &note : notes.entryList(QDir::Files)) // of a process that is gone
            QVERIFY(QFile::rename(notes.filePath(note), notes.filePath("999999999-" + QString::number(++n))));
        Unfinished::cleanUp();
        QCOMPARE(read(path("as/free.txt")) + read(path("as/taken (recovered).tar")) + read(path("as/folder (recovered 2)")) + read(path("as/.rc (recovered)")), QByteArray("1235"));
        QCOMPARE(read(path("as/taken.tar")) + read(path("as/folder (recovered)")) + read(path("as/.rc")), QByteArray("new4new"));
        struct stat st;
        QCOMPARE(::lstat((odd + "/x\xff").constData(), &st), 0);
        QCOMPARE(hiddenLeft(m_root), 0);
        QCOMPARE(::unlink((odd + "/x\xff").constData()), 0);
        QCOMPARE(::rmdir(odd.constData()), 0);
    }

    // The folder gets another name while what was in it is on its way: the originals are left alone, and it says so
    void renamedWhileItMoves()
    {
        QDir().mkpath(drive("rn"));
        write(path("rn/it/sub/a"), "a");
        write(path("rn/it/z/big"), noise(400 * 1024 * 1024));
        write(path("rn/else/a"), "something else");
        setTime(path("rn/it/sub/a"), 1500000000, 0);
        setTime(path("rn/else/a"), 1500000000, 0);
        write(path("rn/else/a"), "a"); // looks the same
        setTime(path("rn/else/a"), 1500000000, 0);
        auto *job = FileJob::transfer({{path("rn/it/sub"), drive("rn/sub"), FileJob::Fail, true}, {path("rn/it/z"), drive("rn/z"), FileJob::Fail, true}});
        job->setAutoDelete(false);
        QSignalSpy ended(job, &KJob::result);
        job->start();
        for (int i = 0; i < 100000 && !there(drive("rn/z")); ++i)
            ::usleep(20);
        QVERIFY(QFile::rename(path("rn/it/sub"), path("rn/it/other")));
        QVERIFY(QFile::link(path("rn/else"), path("rn/it/sub")));
        QTRY_COMPARE_WITH_TIMEOUT(ended.size(), 1, 30000);
        const std::unique_ptr<FileJob> end(job);
        QCOMPARE(read(path("rn/else/a")), QByteArray("a"));
        QCOMPARE(read(path("rn/it/other/a")), QByteArray("a"));
        QVERIFY(job->errorString().contains("the original stays"));
        QVERIFY(!there(path("rn/it/z")));
    }

    // Several at once: in the order given, what an earlier one brought can be replaced by a later one
    void inOrder()
    {
        write(path("1/same"), "first");
        write(path("2/same"), "second");
        QDir().mkpath(drive("to"));
        for (const bool move : {false, true}) {
            const auto job = ran(FileJob::transfer({{path("1/same"), drive("to/same"), FileJob::Fail, move}, {path("2/same"), drive("to/same"), FileJob::Replace, move}}));
            QCOMPARE(job->errorString(), QString());
            QCOMPARE(read(drive("to/same")), QByteArray("second"));
            QFile::remove(drive("to/same"));
        }
        QVERIFY(!there(path("1/same")) && !there(path("2/same")));
    }
};

QTEST_GUILESS_MAIN(FileJobTest)
#include "test_filejob.moc"
