// Runs the file operations and the folder model against a scratch tree. Must be started with HOME and the XDG_*
// variables pointing at a scratch folder (tests/run.sh does it), so the trash and caches of the real user are never touched.
#include <KConfig>
#include <KConfigGroup>
#include <KIO/CopyJob>
#include <KIO/RestoreJob>
#include <KIO/ListJob>
#include <KFileItem>
#include <QDir>
#include <QMimeData>
#include <QPainter>
#include <QImage>
#include <QClipboard>
#include <QProcess>
#include <QFile>
#include <QGuiApplication>
#include <QDirIterator>
#include <QDBusConnection>
#include <QRegularExpression>
#include <atomic>
#include <thread>
#include <QJSEngine>
#include <QScopeGuard>
#include <functional>
#include <memory>
#include <QSet>
#include <QSignalSpy>
#include <QStandardPaths>
#include <QStorageInfo>
#include <QTemporaryDir>
#include <QtTest>

#include "trashbin.h"
#include "dirmodel.h"
#include "fileops.h"
#include "places.h"
#include "archiveeditjob.h"
#include "unfinished.h"
#include "appservice.h"
#include "compressjob.h"
#include "extractjob.h"
#include "nameindex.h"
#include "opener.h"
#include "tags.h"
#include "foldersizes.h"
#include "viewer/lrc.h"
#include "convertjob.h"
#include "diskusage.h"
#include "treemap.h"
#include "paintedphotos.h"
#include "thumbstore.h"
#include <KApplicationTrader>
#include <KCoreDirLister>
#include <QCryptographicHash>
#include <sys/stat.h>
#include <cerrno>
#include <unistd.h>

namespace {
void write(const QString &path, const QByteArray &data)
{
    QDir().mkpath(QFileInfo(path).absolutePath());
    QFile f(path);
    QVERIFY2(f.open(QIODevice::WriteOnly), qPrintable(path));
    f.write(data);
}
QByteArray read(const QString &path)
{
    QFile f(path);
    return f.open(QIODevice::ReadOnly) ? f.readAll() : QByteArray("<missing>");
}
}

// waits without a pause
static bool soon(const std::function<bool()> &is)
{
    QElapsedTimer t;
    t.start();
    while (!is() && t.elapsed() < 10000)
        QCoreApplication::processEvents();
    return is();
}

// stands in for a running Nakazora View: keeps what it was asked to show
class StarViewStandIn : public QObject
{
    Q_OBJECT
    Q_CLASSINFO("D-Bus Interface", "org.starfiles.StarView")
public:
    QStringList paths;
    int index = -9;
    bool shows = false;
    QString asked;
public Q_SLOTS:
    Q_SCRIPTABLE void Open(const QStringList &p, int i)
    {
        paths = p;
        index = i;
    }
    Q_SCRIPTABLE bool Shows(const QString &folder)
    {
        asked = folder;
        return shows;
    }
};

class FileOpsTest : public QObject
{
    Q_OBJECT
    QTemporaryDir m_tmp;
    QString root() const { return m_tmp.path(); }
    QUrl url(const QString &rel) const { return QUrl::fromLocalFile(root() + QLatin1Char('/') + rel); }
    QString path(const QString &rel) const { return root() + QLatin1Char('/') + rel; }

private Q_SLOTS:
    void initTestCase()
    {
        QVERIFY(m_tmp.isValid());
        QVERIFY2(qEnvironmentVariable("HOME").contains(QLatin1String("scratch")) || qEnvironmentVariableIsSet("STARFILES_TEST_OK"),
                 "refusing to run against a real home folder; use tests/run.sh");
        // Emptying the bin empties the bins of all drives. No test may start while one of a real drive is in reach
        // (a failure here keeps every other test from running).
        QVERIFY2(qEnvironmentVariableIsSet("STARFILES_BINS_ONLY"), "use tests/run.sh");
        const QList<QStorageInfo> drives = QStorageInfo::mountedVolumes();
        QVERIFY(!drives.isEmpty());
        for (const QStorageInfo &d : drives)
            for (const QString &bin : {QStringLiteral("/.Trash"), QStringLiteral("/.Trash-%1").arg(getuid())})
                QVERIFY2(!QFileInfo::exists(d.rootPath() + bin), qPrintable(QStringLiteral("a real recycle bin is in reach: %1%2; use tests/run.sh").arg(d.rootPath(), bin)));
    }

    void copyAndMove()
    {
        FileOps ops;
        write(path("a/one.txt"), "1");
        write(path("a/two.txt"), "2");
        QDir().mkpath(path("dest"));
        ops.copyTo({url("a/one.txt"), url("a/two.txt")}, url("dest"));
        QTRY_VERIFY(ops.idle());
        QCOMPARE(read(path("dest/one.txt")), QByteArray("1"));
        QVERIFY(QFile::exists(path("a/one.txt"))); // a copy leaves the original
        QDir().mkpath(path("dest2"));
        ops.moveTo({url("a/two.txt")}, url("dest2"));
        QTRY_VERIFY(ops.idle());
        QCOMPARE(read(path("dest2/two.txt")), QByteArray("2"));
        QVERIFY(!QFile::exists(path("a/two.txt")));
    }

    void conflictReplaceSkipKeepBoth()
    {
        FileOps ops;
        QSignalSpy conflicts(&ops, &FileOps::conflict);
        write(path("src/f1.txt"), "new1");
        write(path("src/f2.txt"), "new2");
        write(path("src/f3.txt"), "new3");
        write(path("dst/f1.txt"), "old1");
        write(path("dst/f2.txt"), "old2");
        write(path("dst/f3.txt"), "old3");
        ops.copyTo({url("src/f1.txt"), url("src/f2.txt"), url("src/f3.txt")}, url("dst"));
        // nothing is touched until each clash is answered
        QCOMPARE(conflicts.count(), 1);
        QCOMPARE(read(path("dst/f1.txt")), QByteArray("old1"));
        QVERIFY(!ops.idle());
        ops.resolveConflict(FileOps::Replace, false);
        QCOMPARE(conflicts.count(), 2);
        ops.resolveConflict(FileOps::Skip, false);
        QCOMPARE(conflicts.count(), 3);
        ops.resolveConflict(FileOps::KeepBoth, false);
        QTRY_VERIFY(ops.idle());
        QCOMPARE(read(path("dst/f1.txt")), QByteArray("new1")); // replaced
        QCOMPARE(read(path("dst/f2.txt")), QByteArray("old2")); // skipped
        QCOMPARE(read(path("dst/f3.txt")), QByteArray("old3")); // kept
        QCOMPARE(read(path("dst/f3 (copy).txt")), QByteArray("new3")); // ...and the new one beside it
    }

    void conflictApplyToAllAndCancel()
    {
        FileOps ops;
        QSignalSpy conflicts(&ops, &FileOps::conflict);
        write(path("s2/a.txt"), "A");
        write(path("s2/b.txt"), "B");
        write(path("d2/a.txt"), "oldA");
        write(path("d2/b.txt"), "oldB");
        ops.copyTo({url("s2/a.txt"), url("s2/b.txt")}, url("d2"));
        ops.resolveConflict(FileOps::Skip, true); // "do this for all"
        QCOMPARE(conflicts.count(), 1);
        QTRY_VERIFY(ops.idle());
        QCOMPARE(read(path("d2/a.txt")), QByteArray("oldA"));
        QCOMPARE(read(path("d2/b.txt")), QByteArray("oldB"));
        // cancelling a question leaves everything as it was
        ops.copyTo({url("s2/a.txt"), url("s2/b.txt")}, url("d2"));
        ops.cancelConflict();
        QVERIFY(ops.idle());
        QCOMPARE(read(path("d2/a.txt")), QByteArray("oldA"));
    }

    void progressCardNumbers()
    {
        // what the progress card shows: the numbers come from the real job
        qputenv("STARFILES_JOB_CARD_DELAY", "0");
        qputenv("STARFILES_JOB_CHANGE_MS", "0");
        FileOps ops;
        QVariantMap seen;
        connect(&ops, &FileOps::jobsChanged, this, [&] {
            const QVariantList l = ops.jobs();
            if (!l.isEmpty()) {
                const QVariantMap m = l.first().toMap();
                for (auto it = m.begin(); it != m.end(); ++it)
                    if (!it.value().toString().isEmpty())
                        seen[it.key()] = it.value();
            }
        });
        QDir().mkpath(path("pc/src"));
        for (int i = 0; i < 4; ++i)
            write(path(QStringLiteral("pc/src/f%1.bin").arg(i)), QByteArray(64 * 1024 * 1024, char('a' + i)));
        // a fast disk can finish before progress is reported: try again into a new folder (up to 4 times)
        for (int attempt = 0; attempt < 4 && !seen.contains(QStringLiteral("bytes")); ++attempt) {
            const QString dst = QStringLiteral("pc/dst%1").arg(attempt);
            QDir().mkpath(path(dst));
            ops.copyTo({url("pc/src")}, url(dst));
            QTRY_VERIFY(ops.idle());
            QTest::qWait(250); // the last throttled update
        }
        qDebug() << "card fields seen:" << seen;
        QVERIFY(seen.contains(QStringLiteral("title")));
        QVERIFY(seen.contains(QStringLiteral("bytes")));   // "x MB of y MB"
        QVERIFY(seen.contains(QStringLiteral("current"))); // the file being copied
        QVERIFY(seen.contains(QStringLiteral("files")));   // "n of m items"
        qunsetenv("STARFILES_JOB_CARD_DELAY");
        qunsetenv("STARFILES_JOB_CHANGE_MS");
    }

    void folderMergeNestedClash()
    {
        // Replacing a folder with a same-named folder merges them. What happens to a file of the same name inside is
        // decided here and shown to the user in the dialog, so it has to be known:
        FileOps ops;
        write(path("mg/dst/A/x.txt"), "old");
        write(path("mg/dst/A/keep.txt"), "keep");
        write(path("mg/src/A/x.txt"), "new");
        write(path("mg/src/A/extra.txt"), "extra");
        QSignalSpy conflicts(&ops, &FileOps::conflict);
        ops.copyTo({url("mg/src/A")}, url("mg/dst"));
        QCOMPARE(conflicts.count(), 1);
        ops.resolveConflict(FileOps::Replace, false);
        QTRY_VERIFY(ops.idle());
        QCOMPARE(read(path("mg/dst/A/keep.txt")), QByteArray("keep"));   // files only in the destination stay
        QCOMPARE(read(path("mg/dst/A/extra.txt")), QByteArray("extra")); // files only in the source are added
        qDebug() << "same-named file inside after Replace/merge:" << read(path("mg/dst/A/x.txt"));
        // Keep both must never touch the existing folder
        write(path("mg2/dst/B/x.txt"), "old");
        write(path("mg2/src/B/x.txt"), "new");
        ops.copyTo({url("mg2/src/B")}, url("mg2/dst"));
        ops.resolveConflict(FileOps::KeepBoth, false);
        QTRY_VERIFY(ops.idle());
        QCOMPARE(read(path("mg2/dst/B/x.txt")), QByteArray("old"));
        QCOMPARE(read(path("mg2/dst/B (copy)/x.txt")), QByteArray("new"));
    }

    void clashAppearingAfterTheCheckIsNotOverwritten()
    {
        // The check for same-named files only sees local destinations, and a file can appear right after it. The copy
        // must then fail or ask, never silently replace what is there.
        FileOps ops;
        QSignalSpy failed(&ops, &FileOps::failed);
        QSignalSpy conflicts(&ops, &FileOps::conflict);
        write(path("race/src/f.txt"), "NEW");
        QDir().mkpath(path("race/dst"));
        ops.copyTo({url("race/src/f.txt")}, url("race/dst")); // the check saw nothing there...
        write(path("race/dst/f.txt"), "EXISTING");           // ...and now there is a file
        QTRY_VERIFY(ops.idle());
        qDebug() << "result:" << read(path("race/dst/f.txt")) << "failed signals:" << failed.count() << "conflict questions:" << conflicts.count();
        QVERIFY2(read(path("race/dst/f.txt")) == QByteArray("EXISTING") || failed.count() > 0 || conflicts.count() > 0,
                 "the existing file was replaced silently");
    }

    void pasteIntoSameFolderMakesACopy()
    {
        FileOps ops;
        write(path("same/doc.txt"), "x");
        ops.copyTo({url("same/doc.txt")}, url("same"));
        QTRY_VERIFY(ops.idle());
        QCOMPARE(read(path("same/doc.txt")), QByteArray("x"));
        QCOMPARE(read(path("same/doc (copy).txt")), QByteArray("x"));
    }

    void cannotMoveFolderIntoItself()
    {
        FileOps ops;
        QSignalSpy failed(&ops, &FileOps::failed);
        QDir().mkpath(path("fold/sub"));
        ops.moveTo({url("fold")}, url("fold/sub"));
        QCOMPARE(failed.count(), 1);
        QVERIFY(QFileInfo(path("fold/sub")).isDir());
    }

    void renameAndNewFolder()
    {
        FileOps ops;
        QSignalSpy created(&ops, &FileOps::created);
        QSignalSpy failed(&ops, &FileOps::failed);
        write(path("r/old.txt"), "o");
        write(path("r/taken.txt"), "t");
        ops.rename(url("r/old.txt"), "new.txt");
        QTRY_VERIFY(ops.idle());
        QVERIFY(QFile::exists(path("r/new.txt")));
        QVERIFY(!QFile::exists(path("r/old.txt")));
        QCOMPARE(created.count(), 1);
        ops.rename(url("r/new.txt"), "taken.txt"); // would overwrite: refused
        QCOMPARE(failed.count(), 1);
        QVERIFY(QFile::exists(path("r/new.txt")));
        ops.rename(url("r/new.txt"), "bad/name"); // slash: refused
        QCOMPARE(failed.count(), 2);
        ops.newFolder(url("r"), "New folder");
        QTRY_VERIFY(ops.idle());
        ops.newFolder(url("r"), "New folder"); // second one gets a number, nothing is overwritten
        QTRY_VERIFY(ops.idle());
        QVERIFY(QFileInfo(path("r/New folder")).isDir());
        QVERIFY(QFileInfo(path("r/New folder (2)")).isDir());
    }

    // Copying, moving and the rest on a network drive that takes its time: the window goes on
    void filesOnASlowDriveDontHoldTheWindow()
    {
        const QString slow = qEnvironmentVariable("STARFILES_TEST_SLOW");
        if (slow.isEmpty())
            QSKIP("needs a slow drive");
        qputenv("STARFILES_SHARE", QFile::encodeName(slow));
        const auto unset = qScopeGuard([] { qunsetenv("STARFILES_SHARE"); });
        FileOps ops;
        QSignalSpy failed(&ops, &FileOps::failed), created(&ops, &FileOps::created), conflicts(&ops, &FileOps::conflict);
        QElapsedTimer clock;
        qint64 last = 0, longest = 0;
        QTimer beat;
        connect(&beat, &QTimer::timeout, this, [&] {
            longest = qMax(longest, clock.elapsed() - last);
            last = clock.elapsed();
        });
        clock.start();
        beat.start(5);
        QStringList held;
        const auto during = [&](const char *what, const std::function<void()> &call, const QString &appears, const QString &goes = {}) {
            longest = 0;
            last = clock.elapsed();
            call();
            longest = qMax(longest, clock.elapsed() - last);
            // (looked at on a thread: asking the drive here would be what holds this up)
            const bool ended = QTest::qWaitFor([&] {
                if (!ops.idle())
                    return false;
                auto look = aside([appears, goes] { return (appears.isEmpty() || QFileInfo::exists(appears)) && (goes.isEmpty() || !QFileInfo::exists(goes)); });
                return QTest::qWaitFor([&] { return look.isFinished(); }, 60000) && look.result();
            }, 60000);
            qInfo("%s: %s, the window waited %lld ms at most", what, ended ? "ended" : "NO END", (long long)longest);
            if (longest > 90 || !ended)
                held << QString::fromLatin1(what);
        };
        const auto at = [&](const QString &name) { return slow + QLatin1Char('/') + name; };
        const auto far = [&](const QString &name) { return QUrl::fromLocalFile(at(name)); };
        write(path("sl/dir/a.txt"), "a");
        write(path("sl/dir/sub/b.txt"), "b");
        write(at("in/one.txt"), "one");
        write(at("up/box/two.txt"), "two");
        during("copying there", [&] { ops.copyTo({url("sl/dir")}, far("in")); }, at("in/dir/sub/b.txt"));
        during("undoing that", [&] { ops.undo(); }, {}, at("in/dir"));
        during("doing it again", [&] { ops.redo(); }, at("in/dir/sub/b.txt"));
        during("moving from there", [&] { ops.moveTo({far("in/dir")}, url("sl")); QTRY_COMPARE(conflicts.size(), 1); ops.resolveConflict(FileOps::KeepBoth, false); }, path("sl/dir (copy)/sub/b.txt"), at("in/dir"));
        during("renaming", [&] { ops.rename(far("in/one.txt"), "1.txt"); }, at("in/1.txt"), at("in/one.txt"));
        during("a new folder", [&] { ops.newFolder(far("in"), "new"); }, at("in/new"));
        during("a new file", [&] { ops.newFile(far("in"), "new.txt"); }, at("in/new.txt"));
        during("a copy beside it", [&] { ops.duplicate({far("in/1.txt")}); }, at("in/1 (copy).txt"));
        during("copies of one here and one there", [&] { ops.duplicate({url("sl/dir (copy)"), far("in/new.txt")}); }, at("in/new (copy).txt"));
        during("a shortcut", [&] { ops.makeShortcuts({far("in/1.txt")}, far("in/new")); }, at("in/new/1.txt"));
        during("moving out of a folder", [&] { ops.moveOutOfFolders({far("up/box")}, far("up")); }, at("up/two.txt"));
        during("deleting", [&] { ops.remove({far("in/new"), far("in/1.txt")}); }, {}, at("in/new"));
        QCOMPARE(held, QStringList());
    }

    // Undone one after the other, and done again: after each step everything is as it was at that point
    void everyStepIsUndoneAndDoneAgain()
    {
        FileOps ops;
        QSignalSpy failed(&ops, &FileOps::failed);
        const bool far = qEnvironmentVariableIsSet("STARFILES_TEST_DRIVE");
        const QString elsewhere = far ? drive("us") : path("us far");
        write(path("us/dir/a.txt"), "a");
        write(path("us/dir/sub/b.txt"), "b");
        write(path("us/one.txt"), "one");
        write(path("us/two.txt"), "two");
        QDir().mkpath(path("us/to"));
        QDir().mkpath(elsewhere);
        const auto state = [&] {
            QStringList out;
            for (const QString &top : {path("us"), elsewhere}) {
                QDirIterator it(top, QDir::AllEntries | QDir::NoDotAndDotDot | QDir::Hidden | QDir::System, QDirIterator::Subdirectories);
                while (it.hasNext()) {
                    const QFileInfo i(it.next());
                    out << i.filePath() + (i.isSymLink() ? " -> " + i.symLinkTarget() : i.isDir() ? QStringLiteral("/") : ": " + QString::fromUtf8(read(i.filePath())));
                }
            }
            out.sort();
            return out;
        };
        QStringList names;
        QList<QStringList> states{state()};
        const auto step = [&](const QString &undoText, const std::function<void()> &what) {
            what();
            QVERIFY(QTest::qWaitFor([&] { return ops.idle(); }));
            QCOMPARE(ops.undoText(), undoText);
            names << undoText;
            states << state();
            QVERIFY(states.last() != states.at(states.size() - 2));
        };
        step("copying", [&] { ops.copyTo({url("us/dir"), url("us/one.txt")}, url("us/to")); });
        step("moving", [&] { ops.moveTo({url("us/two.txt"), url("us/to/dir")}, url("us/dir")); });
        step("moving", [&] { ops.moveTo({url("us/dir"), url("us/one.txt")}, QUrl::fromLocalFile(elsewhere)); });
        step("renaming", [&] { ops.rename(QUrl::fromLocalFile(elsewhere + "/dir"), "folder"); });
        step("creating a folder", [&] { ops.newFolder(url("us"), "new"); });
        step("creating a file", [&] { ops.newFile(url("us/new"), "new.txt"); });
        step("copying", [&] { ops.duplicate({QUrl::fromLocalFile(elsewhere + "/folder"), url("us/to/one.txt")}); });
        step("making a shortcut", [&] { ops.makeShortcuts({url("us/to/one.txt"), url("us/new")}, url("us")); });
        step("renaming", [&] { ops.renameMany({url("us/to/one.txt"), url("us/to/one (copy).txt")}, url("us/to/one.txt"), "Trip"); });
        step("moving to the recycle bin", [&] { ops.trash({url("us/to"), QUrl::fromLocalFile(elsewhere + "/folder")}); });
        for (int round = 0; round < 2; ++round) {
            for (qsizetype i = states.size() - 2; i >= 0; --i) {
                QCOMPARE(ops.undoText(), names.at(i));
                ops.undo();
                QTRY_VERIFY(ops.idle());
                QCOMPARE(state(), states.at(i));
            }
            QVERIFY(ops.canRedo());
            for (qsizetype i = 1; i < states.size(); ++i) {
                ops.redo();
                QTRY_VERIFY(ops.idle());
                QCOMPARE(state(), states.at(i));
            }
            QVERIFY(!ops.canRedo());
        }
        QCOMPARE(failed.size(), 0);
    }

    // Undoing a copy never deletes work: what was changed since goes to the bin
    void undoneCopiesThatWereChangedAreBinned()
    {
        FileOps ops;
        QSignalSpy failed(&ops, &FileOps::failed), toast(&ops, &FileOps::toast);
        write(path("uc/dir/a.txt"), "a");
        write(path("uc/dir/b.txt"), "b");
        write(path("uc/one.txt"), "one");
        write(path("uc/two.txt"), "two");
        QDir().mkpath(path("uc/to"));
        ops.copyTo({url("uc/dir"), url("uc/one.txt"), url("uc/two.txt")}, url("uc/to"));
        QTRY_VERIFY(ops.idle());
        write(path("uc/to/dir/b.txt"), "B!");
        write(path("uc/to/dir/mine.txt"), "mine");
        QVERIFY(QFile::remove(path("uc/two.txt"))); // the copy is all there is now
        ops.undo();
        QTRY_VERIFY(ops.idle());
        QVERIFY(QDir(path("uc/to")).isEmpty());
        QVERIFY(inBin(path("uc/to/one.txt")).isEmpty()); // still a copy: deleted
        QCOMPARE(read(TrashBin::pathOf(inBin(path("uc/to/two.txt")))), QByteArray("two"));
        const QString dir = TrashBin::pathOf(inBin(path("uc/to/dir")));
        QCOMPARE(QDir(dir).entryList(QDir::Files), (QStringList{"b.txt", "mine.txt"}));
        QCOMPARE(read(dir + "/b.txt"), QByteArray("B!"));
        QCOMPARE(failed.size(), 0);
        QVERIFY(toast.last().at(0).toString().contains("2 items went to the recycle bin"));
        QVERIFY(ops.canRedo());
    }

    // What was replaced since isn't what an older step brought there: undoing leaves the new one alone
    void undoAfterReplacing()
    {
        FileOps ops;
        QSignalSpy failed(&ops, &FileOps::failed);
        const auto old = [this](const QString &rel, const QByteArray &text) {
            write(path(rel), text);
            QFile f(path(rel));
            QVERIFY(f.open(QIODevice::ReadWrite) && f.setFileTime(QDateTime::fromSecsSinceEpoch(1500000000), QFileDevice::FileModificationTime));
        };
        const auto replace = [&](const QList<QUrl> &urls, const QUrl &to, bool move) {
            move ? ops.moveTo(urls, to) : ops.copyTo(urls, to);
            ops.resolveConflict(FileOps::Replace, true);
            QTRY_VERIFY(ops.idle());
        };
        old("ar/card/shot", "VERSION-ONE");
        old("ar/first/shot", "VERSION-NUL");
        old("ar/other/shot", "VERSION-TWO");
        QDir().mkpath(path("ar/dest"));
        ops.copyTo({url("ar/card/shot")}, url("ar/dest"));
        QTRY_VERIFY(ops.idle());
        ops.newFolder(url("ar"), "new");
        QTRY_VERIFY(ops.idle());
        ops.undo();
        QTRY_VERIFY(ops.idle());
        QVERIFY(ops.canUndo() && ops.canRedo());
        replace({url("ar/other/shot")}, url("ar/dest"), true);
        QCOMPARE(read(path("ar/dest/shot")), QByteArray("VERSION-TWO"));
        QVERIFY(!ops.canUndo());
        QVERIFY(!ops.canRedo()); // something new was done
        // the same with a move before it
        QVERIFY(QFile::remove(path("ar/dest/shot")));
        ops.moveTo({url("ar/first/shot")}, url("ar/dest"));
        QTRY_VERIFY(ops.idle());
        replace({url("ar/card/shot")}, url("ar/dest"), false);
        QVERIFY(!ops.canUndo());
        // two of one move for the same place: the second replaced the first
        old("ar/a/x", "from a");
        old("ar/b/x", "from b");
        replace({url("ar/a/x"), url("ar/b/x")}, url("ar/dest"), true);
        QCOMPARE(read(path("ar/dest/x")), QByteArray("from b"));
        QVERIFY(!ops.canUndo());
        // inside a folder that was copied before: what isn't its copy goes to the bin
        old("ar/set/shot", "VERSION-ONE");
        old("ar/set/else", "else");
        old("ar/late/shot", "VERSION-TWO");
        ops.copyTo({url("ar/set")}, url("ar/dest"));
        QTRY_VERIFY(ops.idle());
        QTest::qWait(1100);
        replace({url("ar/late/shot")}, url("ar/dest/set"), true);
        ops.undo();
        QTRY_VERIFY(ops.idle());
        QVERIFY(!QFileInfo::exists(path("ar/dest/set")));
        const QString kept = TrashBin::pathOf(inBin(path("ar/dest/set")));
        QCOMPARE(QDir(kept).entryList(QDir::Files), QStringList{"shot"});
        QCOMPARE(read(kept + "/shot"), QByteArray("VERSION-TWO"));
        QCOMPARE(failed.size(), 0);
    }

    // The bin gives a name again when it is free: a step only takes out what it put in
    void undoWithAnotherItemInTheBin()
    {
        FileOps ops;
        QSignalSpy failed(&ops, &FileOps::failed);
        write(path("ub/p1/report.txt"), "one");
        write(path("ub/p2/report.txt"), "two");
        ops.trash({url("ub/p1/report.txt")});
        QTRY_VERIFY(ops.idle());
        ops.emptyTrash();
        QTRY_VERIFY(ops.idle());
        ops.trash({url("ub/p2/report.txt")});
        QTRY_VERIFY(ops.idle());
        QCOMPARE(failed.size(), 0);
        write(path("ub/p2/report.txt"), "new");
        ops.undo(); // its name is taken
        QTRY_VERIFY(ops.idle());
        QCOMPARE(failed.size(), 1);
        ops.undo(); // still
        QTRY_VERIFY(ops.idle());
        QCOMPARE(failed.size(), 2);
        ops.undo(); // the older one: that isn't in the bin any more
        QTRY_VERIFY(ops.idle());
        QCOMPARE(failed.size(), 3);
        QVERIFY(!QFileInfo::exists(path("ub/p1/report.txt")));
        QCOMPARE(read(TrashBin::pathOf(inBin(path("ub/p2/report.txt")))), QByteArray("two"));
    }

    // While a step is being done again no other one is undone or done again
    void redoWaitsForRedo()
    {
        FileOps ops;
        QSignalSpy failed(&ops, &FileOps::failed);
        const QString far = drive("rw");
        QDir().mkpath(far);
        write(path("rw/keep"), "keep");
        write(path("rw/dir/big"), QByteArray(150 * 1024 * 1024, 'b'));
        ops.rename(url("rw/keep"), "kept");
        QTRY_VERIFY(ops.idle());
        ops.moveTo({url("rw/dir")}, QUrl::fromLocalFile(far));
        QTRY_VERIFY(ops.idle());
        ops.rename(QUrl::fromLocalFile(far + "/dir/big"), "bigger");
        QTRY_VERIFY(ops.idle());
        ops.undo();
        QTRY_VERIFY(ops.idle());
        ops.undo();
        QTRY_VERIFY(ops.idle());
        ops.redo();
        QVERIFY(!ops.idle());
        QVERIFY(!ops.canRedo() && !ops.canUndo());
        ops.redo();
        ops.undo();
        QTRY_VERIFY(ops.idle());
        QVERIFY(QFileInfo::exists(path("rw/kept")) && QFileInfo::exists(far + "/dir/big"));
        QVERIFY(ops.canRedo() && ops.canUndo());
        ops.redo();
        QTRY_VERIFY(ops.idle());
        QVERIFY(QFileInfo::exists(far + "/dir/bigger"));
        QCOMPARE(failed.size(), 0);
        for (int i = 0; i < 3; ++i) {
            ops.undo();
            QTRY_VERIFY(ops.idle());
        }
        QVERIFY(QFileInfo::exists(path("rw/keep")) && QFileInfo::exists(path("rw/dir/big")));
        QVERIFY(!ops.canUndo());
    }

    // An undo or redo that could do nothing at all can be tried once more when the reason is gone
    void failedUndoIsTriedAgain()
    {
        FileOps ops;
        QSignalSpy failed(&ops, &FileOps::failed);
        write(path("ta/a/x"), "x");
        write(path("ta/older"), "o");
        QDir().mkpath(path("ta/b"));
        ops.rename(url("ta/older"), "newer");
        QTRY_VERIFY(ops.idle());
        ops.moveTo({url("ta/a/x")}, url("ta/b"));
        QTRY_VERIFY(ops.idle());
        write(path("ta/a/x"), "in the way");
        ops.undo();
        QTRY_VERIFY(ops.idle());
        QCOMPARE(failed.size(), 1);
        QCOMPARE(ops.undoText(), QStringLiteral("moving"));
        QVERIFY(QFile::remove(path("ta/a/x")));
        ops.undo();
        QTRY_VERIFY(ops.idle());
        QCOMPARE(read(path("ta/a/x")), QByteArray("x"));
        write(path("ta/b/x"), "in the way");
        ops.redo();
        QTRY_VERIFY(ops.idle());
        QCOMPARE(failed.size(), 2);
        QVERIFY(ops.canRedo());
        QVERIFY(QFile::remove(path("ta/b/x")));
        ops.redo();
        QTRY_VERIFY(ops.idle());
        QCOMPARE(read(path("ta/b/x")), QByteArray("x"));
        // it doesn't stand in the way of the older ones for good
        write(path("ta/a/x"), "in the way");
        for (int i = 0; i < 2; ++i) {
            ops.undo();
            QTRY_VERIFY(ops.idle());
        }
        QCOMPARE(ops.undoText(), QStringLiteral("renaming"));
    }

    // A new file on a drive that has no bin
    void undoNewFileWithoutABin()
    {
        FileOps ops;
        QSignalSpy failed(&ops, &FileOps::failed);
        const QString small = qEnvironmentVariable("STARFILES_TEST_SMALL");
        if (small.isEmpty())
            QSKIP("needs a drive without a bin");
        ops.newFile(QUrl::fromLocalFile(small), "new.txt");
        QTRY_VERIFY(ops.idle());
        ops.undo();
        QTRY_VERIFY(ops.idle());
        QVERIFY(!QFileInfo::exists(small + "/new.txt"));
        QCOMPARE(failed.size(), 0);
        ops.redo();
        QTRY_VERIFY(ops.idle());
        QVERIFY(QFileInfo::exists(small + "/new.txt"));
        write(small + "/new.txt", "mine");
        ops.undo();
        QTRY_VERIFY(ops.idle());
        QCOMPARE(failed.size(), 1);
        QVERIFY(failed.at(0).at(1).toString().contains("recycle bin"));
        QCOMPARE(read(small + "/new.txt"), QByteArray("mine"));
        QVERIFY(QFile::remove(small + "/new.txt"));
    }

    // Moving things out of the bin is cancelled: what comes after them stays there too
    void cancelledMovingOut()
    {
        FileOps ops;
        QDir().mkpath(path("cm/to"));
        QList<QUrl> urls;
        for (int i = 0; i < 1500; ++i) {
            write(path("cm/from/" + QString::number(i)), "x");
            urls.append(url("cm/from/" + QString::number(i)));
        }
        write(path("cm/from/taken"), "binned");
        urls.append(url("cm/from/taken"));
        ops.trash(urls);
        QTRY_VERIFY(ops.idle());
        write(path("cm/to/taken"), "there");
        QHash<QString, QUrl> byPath;
        for (const TrashBin::Bin &b : TrashBin::bins())
            for (const FileItem &i : TrashBin::list(b))
                byPath.insert(i.remote->origin, i.remote->url);
        QList<QUrl> binned;
        for (const QUrl &u : std::as_const(urls))
            binned.append(byPath.value(u.toLocalFile()));
        QVERIFY(!binned.contains(QUrl()));
        QSignalSpy conflicts(&ops, &FileOps::conflict);
        ops.moveTo(binned, url("cm/to"));
        QTRY_COMPARE(conflicts.size(), 1);
        ops.resolveConflict(FileOps::Replace, true);
        for (int id = 0; id < 100000; ++id)
            ops.cancelJob(id);
        QTRY_VERIFY(ops.idle());
        const qsizetype out = QDir(path("cm/to")).entryList(QDir::Files).size() - 1;
        qInfo("%lld of 1500 were out", (long long)out);
        QVERIFY(out < 1500);
        QCOMPARE(read(path("cm/to/taken")), QByteArray("there"));
        QCOMPARE(read(TrashBin::pathOf(binned.last())), QByteArray("binned"));
    }

    // Folders to be emptied: one move doesn't take the other's away, and one that isn't started leaves none behind
    void emptiedFoldersOfTwoMoves()
    {
        FileOps ops;
        QSignalSpy conflicts(&ops, &FileOps::conflict), finished(&ops, &FileOps::allJobsFinished);
        write(path("em/one/a"), "1");
        write(path("em/one/taken"), "1");
        write(path("em/two/b"), "2");
        write(path("em/taken"), "there");
        ops.moveOutOfFolders({url("em/one")}, url("em"));
        QCOMPARE(conflicts.size(), 1);
        ops.moveOutOfFolders({url("em/two")}, url("em")); // refused: a question is open
        QVERIFY(QFile::remove(path("em/two/b"))); // empty, but not by that
        ops.resolveConflict(FileOps::Replace, false);
        QTRY_VERIFY(ops.idle());
        QVERIFY(!QFileInfo::exists(path("em/one")));
        QVERIFY(QFileInfo::exists(path("em/two")));
        QCOMPARE(read(path("em/taken")), QByteArray("1"));
        // on a share: finished means that the folder is gone too
        qputenv("STARFILES_SHARE", QFile::encodeName(path("em")));
        const auto unset = qScopeGuard([] { qunsetenv("STARFILES_SHARE"); });
        write(path("em/three/c"), "3");
        QList<bool> there;
        connect(&ops, &FileOps::allJobsFinished, this, [&] { there << QFileInfo::exists(path("em/three")); });
        ops.moveOutOfFolders({url("em/three")}, url("em"));
        QTRY_VERIFY(!there.isEmpty());
        QCOMPARE(there, QList<bool>{false});
    }

    // "Replace all" was said of the files that were there: two of the moved ones for one place are a new question
    void replaceAllIsNotForTheMovedOnes()
    {
        FileOps ops;
        QSignalSpy conflicts(&ops, &FileOps::conflict);
        write(path("ra/a/x"), "from a");
        write(path("ra/b/x"), "b");
        write(path("ra/b/y"), "from b");
        write(path("ra/to/x"), "old");
        write(path("ra/to/y"), "old");
        ops.moveTo({url("ra/a/x"), url("ra/b/x"), url("ra/b/y")}, url("ra/to"));
        QCOMPARE(conflicts.size(), 1);
        ops.resolveConflict(FileOps::Replace, true);
        QCOMPARE(conflicts.size(), 2);
        QCOMPARE(conflicts.last().first().toMap().value("dstSize").toInt(), 6); // the one that comes from "a"
        ops.resolveConflict(FileOps::Skip, false);
        QTRY_VERIFY(ops.idle());
        QCOMPARE(conflicts.size(), 2);
        QCOMPARE(read(path("ra/to/x")) + read(path("ra/to/y")) + read(path("ra/b/x")), QByteArray("from afrom bb"));
    }

    // A drive can take "Shot" for "shot": what replaced the one replaced the other
    void undoAfterReplacingInAnotherCase()
    {
        FileOps ops;
        write(path("oc/one/Shot"), "one");
        write(path("oc/two/shot"), "two");
        QDir().mkpath(path("oc/to"));
        ops.moveTo({url("oc/one/Shot")}, url("oc/to"));
        QTRY_VERIFY(ops.idle());
        write(path("oc/to/shot"), "old");
        ops.moveTo({url("oc/two/shot")}, url("oc/to"));
        ops.resolveConflict(FileOps::Replace, false);
        QTRY_VERIFY(ops.idle());
        QVERIFY(!ops.canUndo());
    }

    // The replaced file was brought by a copy that is still running
    void replacedWhileItsCopyRuns()
    {
        FileOps ops;
        write(path("wr/first/x"), "one");
        for (int i = 0; i < 20000; ++i)
            write(path("wr/many/" + QString::number(i)), "m");
        write(path("wr/other/x"), "two");
        QDir().mkpath(path("wr/to"));
        ops.moveTo({url("wr/other/x")}, url("wr")); // (something older)
        QTRY_VERIFY(ops.idle());
        ops.copyTo({url("wr/first/x"), url("wr/many")}, url("wr/to"));
        QVERIFY(soon([&] { return QFileInfo::exists(path("wr/to/many")); }));
        QCOMPARE(read(path("wr/to/x")), QByteArray("one"));
        ops.moveTo({url("wr/x")}, url("wr/to"));
        ops.resolveConflict(FileOps::Replace, false);
        QVERIFY(soon([&] { return !QFileInfo::exists(path("wr/x")); }));
        if (ops.idle() || QDir(path("wr/to/many")).count() > 19000)
            QSKIP("the copy was too fast");
        QTRY_VERIFY_WITH_TIMEOUT(ops.idle(), 30000);
        ops.undo();
        QTRY_VERIFY_WITH_TIMEOUT(ops.idle(), 30000);
        QVERIFY(!QFileInfo::exists(path("wr/to/many")));
        QCOMPARE(read(path("wr/to/x")), QByteArray("two"));
    }

    // It ends as well when everything was skipped
    void nothingToDoEnds()
    {
        FileOps ops;
        QSignalSpy finished(&ops, &FileOps::allJobsFinished), conflicts(&ops, &FileOps::conflict);
        write(path("nt/x"), "x");
        write(path("nt/a/x"), "a");
        ops.moveTo({url("nt/a/x")}, url("nt"));
        QCOMPARE(conflicts.size(), 1);
        ops.resolveConflict(FileOps::Skip, false);
        QVERIFY(ops.idle());
        QCOMPARE(finished.size(), 1);
        qputenv("STARFILES_SHARE", QFile::encodeName(path("nt")));
        const auto unset = qScopeGuard([] { qunsetenv("STARFILES_SHARE"); });
        ops.moveTo({url("nt/x")}, url("nt"));
        QVERIFY(!ops.idle());
        QTRY_VERIFY(ops.idle());
        QTRY_COMPARE(finished.size(), 2);
    }

    // What an undo couldn't do stays to be undone, what it did can be done again
    void halfAnUndo()
    {
        FileOps ops;
        QSignalSpy failed(&ops, &FileOps::failed);
        write(path("hu/a/x"), "x");
        write(path("hu/a/y"), "y");
        QDir().mkpath(path("hu/b"));
        ops.moveTo({url("hu/a/x"), url("hu/a/y")}, url("hu/b"));
        QTRY_VERIFY(ops.idle());
        write(path("hu/a/y"), "in the way");
        ops.undo();
        QTRY_VERIFY(ops.idle());
        QCOMPARE(failed.size(), 1);
        QCOMPARE(read(path("hu/a/x")), QByteArray("x"));
        QVERIFY(ops.canUndo() && ops.canRedo());
        QVERIFY(QFile::remove(path("hu/a/y")));
        ops.undo();
        QTRY_VERIFY(ops.idle());
        QCOMPARE(read(path("hu/a/x")) + read(path("hu/a/y")), QByteArray("xy"));
        QVERIFY(!ops.canUndo());
        for (int i = 0; i < 2; ++i) {
            ops.redo();
            QTRY_VERIFY(ops.idle());
        }
        QCOMPARE(read(path("hu/b/x")) + read(path("hu/b/y")), QByteArray("xy"));
        // a changed copy where there is no bin: it stays, and nothing was undone
        const QString small = qEnvironmentVariable("STARFILES_TEST_SMALL");
        if (small.isEmpty())
            QSKIP("needs a drive without a bin");
        ops.copyTo({url("hu/b/x")}, QUrl::fromLocalFile(small));
        QTRY_VERIFY(ops.idle());
        write(small + "/x", "changed");
        ops.undo();
        QTRY_VERIFY(ops.idle());
        QCOMPARE(read(small + "/x"), QByteArray("changed"));
        QVERIFY(!ops.canRedo());
        QCOMPARE(ops.undoText(), QStringLiteral("copying"));
        QVERIFY(QFile::remove(small + "/x"));
    }

    // Something new was done before the undo was at its end: there is nothing to do again after that
    void newWhileUndoing()
    {
        FileOps ops;
        for (int i = 0; i < 20000; ++i)
            write(path("nu/many/" + QString::number(i)), "m");
        QDir().mkpath(path("nu/to"));
        ops.copyTo({url("nu/many")}, url("nu/to"));
        QTRY_VERIFY_WITH_TIMEOUT(ops.idle(), 30000);
        ops.undo();
        ops.newFolder(url("nu"), "new");
        QVERIFY(soon([&] { return ops.undoText() == "creating a folder"; }));
        if (ops.idle())
            QSKIP("the undo was too fast");
        QTRY_VERIFY_WITH_TIMEOUT(ops.idle(), 30000);
        QVERIFY(ops.canUndo() && !ops.canRedo());
        QVERIFY(!QFileInfo::exists(path("nu/to/many")));
    }

    // A folder is merged into another: one file is replaced, then one of its folders fails with nothing in it yet
    void undoAfterHalfAMerge()
    {
        for (const QString &top : {QStringLiteral("hm"), QStringLiteral("hm2")}) { // (drives list a folder in the order it was filled, or the other way)
            FileOps ops;
            const auto at = [&top](const char *rel) { return top + QLatin1String(rel); };
            write(path(at("/first/photos/a.jpg")), "first");
            write(path(at("/first/photos/sub")), "a file");
            if (top == "hm")
                write(path(at("/other/photos/a.jpg")), "second");
            write(path(at("/other/photos/sub/b.jpg")), "b");
            write(path(at("/other/photos/a.jpg")), "second");
            QDir().mkpath(path(at("/to")));
            ops.moveTo({url(at("/first/photos"))}, url(at("/to")));
            QTRY_VERIFY(ops.idle());
            const QByteArray shut = QFile::encodeName(path(at("/other/photos/sub")));
            QCOMPARE(::chmod(shut.constData(), 0), 0);
            ops.copyTo({url(at("/other/photos"))}, url(at("/to")));
            ops.resolveConflict(FileOps::Replace, false);
            QTRY_VERIFY(ops.idle());
            QCOMPARE(::chmod(shut.constData(), 0755), 0);
            QCOMPARE(read(path(at("/to/photos/a.jpg"))) + read(path(at("/to/photos/sub"))), QByteArray("seconda file"));
            QVERIFY(!ops.canUndo());
        }
    }

    // Something was replaced, and binned and taken out again after that, all while another job ran
    void outOfTheBinWhileAJobRuns()
    {
        struct Endless : KJob {
            void start() override {}
            void end() { emitResult(); }
        };
        FileOps ops;
        auto *endless = new Endless;
        ops.trackExternal(endless, "endless");
        write(path("ob/from/x"), "new");
        write(path("ob/to/x"), "old");
        ops.copyTo({url("ob/from/x")}, url("ob/to"));
        ops.resolveConflict(FileOps::Replace, false);
        QTRY_COMPARE(read(path("ob/to/x")), QByteArray("new"));
        ops.trash({url("ob/to/x")});
        QTRY_COMPARE(ops.undoText(), QStringLiteral("moving to the recycle bin"));
        QUrl binned;
        for (const TrashBin::Bin &b : TrashBin::bins())
            for (const FileItem &i : TrashBin::list(b))
                if (i.remote->origin == path("ob/to/x"))
                    binned = i.remote->url;
        ops.moveTo({binned}, url("ob/to"));
        QTRY_COMPARE(read(path("ob/to/x")), QByteArray("new"));
        QTRY_COMPARE(ops.undoText(), QStringLiteral("moving out of the recycle bin"));
        endless->end();
        QTRY_VERIFY(ops.idle());
    }

    // A folder on its way back from another drive, and one file of it can't come: that one can be undone later
    void halfAFolderBack()
    {
        if (!qEnvironmentVariableIsSet("STARFILES_TEST_DRIVE"))
            QSKIP("needs a second drive");
        FileOps ops;
        write(path("hb/p/a"), "a");
        write(path("hb/p/b"), "b");
        QDir().mkpath(drive("hb"));
        ops.newFolder(url("hb"), "older");
        QTRY_VERIFY(ops.idle());
        ops.moveTo({url("hb/p")}, QUrl::fromLocalFile(drive("hb")));
        QTRY_VERIFY(ops.idle());
        QVERIFY(!QFileInfo::exists(path("hb/p")));
        const QByteArray shut = QFile::encodeName(drive("hb/p/b"));
        QCOMPARE(::chmod(shut.constData(), 0), 0);
        ops.undo();
        QTRY_VERIFY(ops.idle());
        QCOMPARE(read(path("hb/p/a")), QByteArray("a"));
        QCOMPARE(::chmod(shut.constData(), 0644), 0);
        QCOMPARE(ops.undoText(), QStringLiteral("moving"));
        ops.undo();
        QTRY_VERIFY(ops.idle());
        QCOMPARE(read(path("hb/p/a")) + read(path("hb/p/b")), QByteArray("ab"));
        QVERIFY(!QFileInfo::exists(drive("hb/p")));
        QCOMPARE(ops.undoText(), QStringLiteral("creating a folder"));
        ops.redo(); // in one go
        QTRY_VERIFY(ops.idle());
        QCOMPARE(read(drive("hb/p/a")) + read(drive("hb/p/b")), QByteArray("ab"));
        QVERIFY(!ops.canRedo());
        ops.undo();
        QTRY_VERIFY(ops.idle());
        QCOMPARE(read(path("hb/p/a")) + read(path("hb/p/b")), QByteArray("ab"));
        QVERIFY(QDir(drive("hb")).removeRecursively());
    }

    // What a redo couldn't do stays to be done again, and all of it is one step to undo in the end
    void halfARedo()
    {
        FileOps ops;
        write(path("hr/a/x"), "x");
        write(path("hr/a/y"), "y");
        QDir().mkpath(path("hr/b"));
        ops.moveTo({url("hr/a/x"), url("hr/a/y")}, url("hr/b"));
        QTRY_VERIFY(ops.idle());
        ops.undo();
        QTRY_VERIFY(ops.idle());
        write(path("hr/b/y"), "in the way");
        ops.redo();
        QTRY_VERIFY(ops.idle());
        QCOMPARE(read(path("hr/b/x")), QByteArray("x"));
        QVERIFY(ops.canRedo() && ops.canUndo());
        QVERIFY(QFile::remove(path("hr/b/y")));
        ops.redo();
        QTRY_VERIFY(ops.idle());
        QCOMPARE(read(path("hr/b/y")), QByteArray("y"));
        QVERIFY(!ops.canRedo());
        ops.undo();
        QTRY_VERIFY(ops.idle());
        QCOMPARE(read(path("hr/a/x")) + read(path("hr/a/y")), QByteArray("xy"));
        QVERIFY(!ops.canUndo());
    }

    // Stopped, the permissions are no reason for an error, and the name stays too
    void permissionsStopped()
    {
        FileOps ops;
        Opener opener;
        QPointer<KJob> job;
        connect(&opener, &Opener::progressJob, this, [&](KJob *j, const QString &title) { job = j; ops.trackExternal(j, title); });
        connect(&opener, &Opener::renameWanted, &ops, &FileOps::rename);
        QSignalSpy changed(&opener, &Opener::permissionsChanged);
        for (int i = 0; i < 20000; ++i)
            write(path("ps/dir/" + QString::number(i)), "m");
        opener.setPermissions(url("ps/dir"), 0700, true, "renamed");
        QVERIFY(job);
        job->kill(KJob::EmitResult);
        QTRY_VERIFY(ops.idle());
        QCOMPARE(changed.size(), 0);
        QVERIFY(QFileInfo::exists(path("ps/dir")) && !QFileInfo::exists(path("ps/renamed")));
    }

    // Properties: the name changes when the permissions are set, whether its window is still there or not
    void permissionsThenName()
    {
        FileOps ops;
        Opener opener;
        connect(&opener, &Opener::progressJob, &ops, &FileOps::trackExternal);
        connect(&opener, &Opener::renameWanted, &ops, &FileOps::rename);
        QSignalSpy finished(&ops, &FileOps::allJobsFinished);
        write(path("pn/dir/in"), "in");
        opener.setPermissions(url("pn/dir"), 0700, true, "renamed");
        QVERIFY(!ops.idle());
        QTRY_VERIFY(ops.idle());
        struct stat st;
        QVERIFY(::stat(QFile::encodeName(path("pn/renamed/in")).constData(), &st) == 0 && (st.st_mode & 0777) == 0600);
        QVERIFY(!QFileInfo::exists(path("pn/dir")));
        QCOMPARE(finished.size(), 1);
    }

    // A folder's name is taken by a link to a folder: the question doesn't promise to put the files in there
    void clashWithALink()
    {
        FileOps ops;
        QSignalSpy conflicts(&ops, &FileOps::conflict);
        write(path("cl2/from/dir/new.txt"), "new");
        write(path("cl2/real/old.txt"), "old");
        QDir().mkpath(path("cl2/to"));
        QVERIFY(QFile::link(path("cl2/real"), path("cl2/to/dir")));
        ops.copyTo({url("cl2/from/dir")}, url("cl2/to"));
        QCOMPARE(conflicts.size(), 1);
        QCOMPARE(conflicts.at(0).at(0).toMap().value("isDir").toBool(), false);
        ops.resolveConflict(FileOps::Replace, false);
        QTRY_VERIFY(ops.idle());
        QVERIFY(!QFileInfo(path("cl2/to/dir")).isSymLink());
        QCOMPARE(QDir(path("cl2/to/dir")).entryList(QDir::Files), QStringList{"new.txt"});
        QCOMPARE(QDir(path("cl2/real")).entryList(QDir::Files), QStringList{"old.txt"});
    }

    void renameSeveralNumbersThemAndUndoesInOneStep()
    {
        FileOps ops;
        write(path("many/b.jpg"), "b");
        write(path("many/a.png"), "a");
        write(path("many/c.tar.gz"), "c");
        write(path("many/Trip (2).jpg"), "taken"); // not selected: b.jpg must not replace it, the number is skipped
        QDir().mkpath(path("many/folder.v2"));
        const QList<QUrl> sel = {url("many/a.png"), url("many/b.jpg"), url("many/c.tar.gz"), url("many/folder.v2")};
        ops.renameMany(sel, url("many/b.jpg"), QStringLiteral("Trip.jpg"));
        QTRY_VERIFY(ops.idle());
        QCOMPARE(read(path("many/Trip (1).png")), QByteArray("a"));
        QCOMPARE(read(path("many/Trip (2).jpg")), QByteArray("taken"));
        QCOMPARE(read(path("many/Trip (3).jpg")), QByteArray("b"));
        QCOMPARE(read(path("many/Trip (4).tar.gz")), QByteArray("c"));
        QVERIFY2(QFileInfo(path("many/Trip (5)")).isDir(), qPrintable(QDir(path("many")).entryList().join(QLatin1Char('|'))));
        QVERIFY(!QFile::exists(path("many/a.png")));
        QTRY_VERIFY(ops.canUndo());
        ops.undo();
        QTRY_VERIFY(QFile::exists(path("many/a.png")));
        QTRY_VERIFY(QFile::exists(path("many/b.jpg")));
        QTRY_VERIFY(QFile::exists(path("many/c.tar.gz")));
        QTRY_VERIFY(QFileInfo(path("many/folder.v2")).isDir());
        QCOMPARE(read(path("many/Trip (2).jpg")), QByteArray("taken"));
    }

    void duplicateAndShortcut()
    {
        FileOps ops;
        write(path("dup/note.txt"), "n");
        write(path("dup/sub/in.txt"), "i");
        ops.duplicate({url("dup/note.txt"), url("dup/sub")});
        QTRY_VERIFY(ops.idle());
        QCOMPARE(read(path("dup/note (copy).txt")), QByteArray("n"));
        QCOMPARE(read(path("dup/sub (copy)/in.txt")), QByteArray("i"));
        ops.duplicate({url("dup/note.txt")});
        QTRY_VERIFY(ops.idle());
        QCOMPARE(read(path("dup/note (copy 2).txt")), QByteArray("n"));

        ops.makeShortcuts({url("dup/note.txt"), url("dup/sub")}, url("dup"));
        QTRY_VERIFY(ops.idle());
        QVERIFY(QFileInfo(path("dup/note (shortcut).txt")).isSymLink());
        QCOMPARE(QFileInfo(path("dup/note (shortcut).txt")).symLinkTarget(), path("dup/note.txt"));
        QVERIFY(QFileInfo(path("dup/sub (shortcut)")).isSymLink());
        QDir().mkpath(path("dup/elsewhere"));
        ops.makeShortcuts({url("dup/note.txt")}, url("dup/elsewhere"));
        QTRY_VERIFY(ops.idle());
        QCOMPARE(read(path("dup/elsewhere/note.txt")), QByteArray("n")); // read through the link
        QVERIFY(QFileInfo(path("dup/elsewhere/note.txt")).isSymLink());
    }

    void pasteACopiedPicture()
    {
        FileOps ops;
        QDir().mkpath(path("pic"));
        QImage img(8, 6, QImage::Format_RGB32);
        img.fill(Qt::red);
        auto *md = new QMimeData;
        md->setImageData(img);
        QGuiApplication::clipboard()->setMimeData(md);
        QVERIFY(ops.clipboardHasImage());
        QVERIFY(!ops.clipboardHasFiles());
        ops.paste(url("pic"));
        QTRY_VERIFY(ops.idle());
        const QImage back(path("pic/Pasted image.png"));
        QCOMPARE(back.size(), QSize(8, 6));
        QCOMPARE(back.pixelColor(3, 3), QColor(Qt::red));
        ops.paste(url("pic"));
        QTRY_VERIFY(ops.idle());
        QVERIFY(QFile::exists(path("pic/Pasted image (2).png")));
    }

    void trashUndoRestore()
    {
        FileOps ops;
        write(path("t/gone.txt"), "bye");
        ops.trash({url("t/gone.txt")});
        QTRY_VERIFY(ops.idle());
        QVERIFY(!QFile::exists(path("t/gone.txt")));
        const QString trashFiles = QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation) + QStringLiteral("/Trash/files");
        QVERIFY2(QFile::exists(trashFiles + QStringLiteral("/gone.txt")), qPrintable(trashFiles));
        QVERIFY(ops.canUndo());
        ops.undo();
        QTRY_VERIFY(QFile::exists(path("t/gone.txt")));
        QCOMPARE(read(path("t/gone.txt")), QByteArray("bye"));
    }

    void moveOutOfFoldersEmptiesAndBins()
    {
        write(path("mo/A/one.txt"), "1");
        write(path("mo/A/two.txt"), "2");
        write(path("mo/B/three.txt"), "3");
        write(path("mo/C/C/same.txt"), "4"); // a "C" inside "C" can't go up, its folder would be replaced
        QDir().mkpath(path("mo/D"));         // nothing inside: left alone, not binned
        FileOps ops;
        ops.moveOutOfFolders({url("mo/A"), url("mo/B"), url("mo/C"), url("mo/D")}, url("mo"));
        QTRY_VERIFY(QFile::exists(path("mo/three.txt")));
        QTRY_VERIFY(QFile::exists(path("mo/one.txt")) && QFile::exists(path("mo/two.txt")));
        QTRY_VERIFY(!QDir(path("mo/A")).exists()); // emptied folders went to the bin
        QTRY_VERIFY(!QDir(path("mo/B")).exists());
        QTRY_VERIFY(ops.idle());
        QVERIFY(QFile::exists(path("mo/C/C/same.txt")));
        QVERIFY(QDir(path("mo/D")).exists());
    }

    void moveOutWithSameNamesInSeveralFolders()
    {
        // the files of several folders can share a name; the disk can't tell until the first is moved, so the transfer has to
        write(path("sn/A/cover.jpg"), "a");
        write(path("sn/B/cover.jpg"), "b");
        write(path("sn/C/cover.jpg"), "c");
        write(path("sn/A/only.jpg"), "o");
        FileOps ops;
        int asked = 0;
        connect(&ops, &FileOps::conflict, &ops, [&](const QVariantMap &) { ++asked; ops.resolveConflict(FileOps::KeepBoth, true); });
        ops.moveOutOfFolders({url("sn/A"), url("sn/B"), url("sn/C")}, url("sn"));
        QTRY_VERIFY(!QDir(path("sn/A")).exists() && !QDir(path("sn/B")).exists() && !QDir(path("sn/C")).exists());
        QTRY_VERIFY(ops.idle());
        QVERIFY(asked >= 1);
        QStringList names = QDir(path("sn")).entryList(QDir::Files, QDir::Name);
        QCOMPARE(names.size(), 4); // nothing lost: three covers (two renamed) and only.jpg
        QVERIFY(names.contains(QStringLiteral("only.jpg")));
    }

    void pinsAreKept()
    {
        write(path("pn/file.txt"), "x");
        {
            Places places;
            places.pin({url("pn/file.txt"), url("pn")});
            QVERIFY(places.isPinned(url("pn/file.txt")));
        }
        Places again; // a new run reads them back
        const auto unpin = qScopeGuard([&] { again.unpin({url("pn/file.txt"), url("pn")}); }); // the other tests share the settings
        QVERIFY(again.isPinned(url("pn/file.txt")));
        QVERIFY(again.isPinned(url("pn")));
        again.unpin({url("pn")});
        QVERIFY(!again.isPinned(url("pn")));
        QVERIFY(again.isPinned(url("pn/file.txt")));
    }

    void trashThenRestoreFromBin()
    {
        FileOps ops;
        write(path("t2/keep.txt"), "keep");
        ops.trash({url("t2/keep.txt")});
        QTRY_VERIFY(ops.idle());
        QVERIFY(!QFile::exists(path("t2/keep.txt")));
        // the bin's own URLs (trash:/0-keep.txt) come from listing it, like the real window does
        DirModel bin;
        bin.open(QUrl(QStringLiteral("trash:/")));
        QTRY_VERIFY(!bin.loading());
        QUrl inBin;
        for (int i = 0; i < bin.rowCount(); ++i)
            if (bin.data(bin.index(i), DirModel::NameRole).toString() == QLatin1String("keep.txt"))
                inBin = bin.urlAt(i);
        QVERIFY(inBin.isValid());
        ops.restore({inBin});
        QTRY_VERIFY(ops.idle());
        QTRY_VERIFY(QFile::exists(path("t2/keep.txt")));
        // empty what is left in this private bin: only ever the scratch one
        ops.emptyTrash();
        QTRY_VERIFY(ops.idle());
    }

    void permanentDelete()
    {
        FileOps ops;
        write(path("del/x/y.txt"), "y");
        ops.remove({url("del/x")});
        QTRY_VERIFY(ops.idle());
        QVERIFY(!QFile::exists(path("del/x")));
    }

    void clipboardCutCopyPaste()
    {
        FileOps ops;
        write(path("cb/a.txt"), "a");
        write(path("cb/b.txt"), "b");
        QDir().mkpath(path("cb/target"));
        ops.copyToClipboard({url("cb/a.txt")});
        QVERIFY(ops.clipboardHasFiles());
        QVERIFY(!ops.clipboardIsCut());
        ops.paste(url("cb/target"));
        QTRY_VERIFY(ops.idle());
        QVERIFY(QFile::exists(path("cb/target/a.txt")));
        QVERIFY(QFile::exists(path("cb/a.txt")));
        ops.cutToClipboard({url("cb/b.txt")});
        QVERIFY(ops.clipboardIsCut());
        ops.paste(url("cb/target"));
        QTRY_VERIFY(ops.idle());
        QVERIFY(QFile::exists(path("cb/target/b.txt")));
        QVERIFY(!QFile::exists(path("cb/b.txt")));
        QVERIFY(!ops.clipboardHasFiles()); // a cut can be pasted once
    }

    // sets a file's "date modified" to noon, this many days ago (noon: midnight can't move it to another day mid-test)
    static void setDay(const QString &file, int daysAgo)
    {
        QFile f(file);
        QVERIFY(f.open(QIODevice::ReadWrite));
        QVERIFY(f.setFileTime(QDateTime(QDate::currentDate().addDays(-daysAgo), QTime(12, 0)), QFileDevice::FileModificationTime));
    }

    void dirModelGroupsByDate()
    {
        write(path("g/today-b.txt"), "1");
        write(path("g/today-a.txt"), "22");
        write(path("g/yesterday.txt"), "3");
        write(path("g/old-2.txt"), "4");
        write(path("g/old-1.txt"), "5");
        setDay(path("g/today-b.txt"), 0);
        setDay(path("g/today-a.txt"), 0);
        setDay(path("g/yesterday.txt"), 1);
        setDay(path("g/old-2.txt"), 40);
        setDay(path("g/old-1.txt"), 40);
        DirModel dir;
        dir.open(url("g"));
        QTRY_VERIFY(!dir.loading());
        QTRY_COMPARE(dir.rowCount(), 5);
        auto name = [&](int row) { return dir.data(dir.index(row), DirModel::NameRole).toString(); };
        QVERIFY(dir.groups().isEmpty());
        QCOMPARE(name(0), QStringLiteral("old-1.txt")); // by name while not grouped

        QSignalSpy toggled(&dir, &DirModel::groupToggled);
        dir.setGroupByDate(true);
        QCOMPARE(dir.rowCount(), 5);
        QCOMPARE(dir.groups().size(), 3);
        // the newest day first; inside a day the chosen order (name)
        QCOMPARE(dir.groups().at(0).title, QStringLiteral("Today"));
        QCOMPARE(dir.groups().at(1).title, QStringLiteral("Yesterday"));
        QCOMPARE(dir.groups().at(2).title, QLocale().toString(QDate::currentDate().addDays(-40), QStringLiteral("d MMMM yyyy")));
        QCOMPARE(name(0), QStringLiteral("today-a.txt"));
        QCOMPARE(name(1), QStringLiteral("today-b.txt"));
        QCOMPARE(name(2), QStringLiteral("yesterday.txt"));
        QCOMPARE(name(3), QStringLiteral("old-1.txt"));
        QCOMPARE(name(4), QStringLiteral("old-2.txt"));
        QCOMPARE(dir.groups().at(0).first, 0);
        QCOMPARE(dir.groups().at(0).count, 2);
        QCOMPARE(dir.groups().at(1).first, 2);
        QCOMPARE(dir.groups().at(2).first, 3);
        QCOMPARE(dir.groups().at(2).total, 2);

        // folding a day: its items leave the list and can't stay selected (Delete must not reach what isn't shown)
        dir.selectRange(0, 2, false);
        QCOMPARE(dir.selectedCount(), 3);
        dir.toggleGroup(0);
        QCOMPARE(toggled.count(), 1);
        QCOMPARE(dir.rowCount(), 3);
        QCOMPARE(dir.groups().size(), 3);
        QVERIFY(dir.groups().at(0).folded);
        QCOMPARE(dir.groups().at(0).count, 0);
        QCOMPARE(dir.groups().at(0).total, 2);
        QCOMPARE(dir.groups().at(1).first, 0);
        QCOMPARE(name(0), QStringLiteral("yesterday.txt"));
        QCOMPARE(dir.selectedCount(), 1);
        QCOMPARE(dir.selectedUrls(), QList<QUrl>{url("g/yesterday.txt")});
        dir.selectAll();
        QCOMPARE(dir.selectedCount(), 3);
        QVERIFY(!dir.selectedUrls().contains(url("g/today-a.txt")));
        dir.invertSelection();
        QCOMPARE(dir.selectedCount(), 0);

        // a file that appears in a folded day is counted but not listed
        write(path("g/today-c.txt"), "6");
        QTRY_COMPARE(dir.groups().at(0).total, 3);
        QCOMPARE(dir.rowCount(), 3);
        // ... unless it is the one about to be selected (a new folder waiting for its name): its day opens
        write(path("g/today-d.txt"), "7");
        dir.selectWhenAppears(url("g/today-d.txt"));
        QTRY_COMPARE(dir.rowCount(), 7);
        QVERIFY(!dir.groups().at(0).folded);
        QCOMPARE(dir.selectedUrls(), QList<QUrl>{url("g/today-d.txt")});

        // sorted by date with the oldest first, the days turn round too
        dir.toggleGroup(2);
        QCOMPARE(dir.rowCount(), 5);
        dir.toggleGroup(2);
        QCOMPARE(dir.rowCount(), 7);
        dir.setSortKey(DirModel::SortDate);
        QCOMPARE(dir.groups().at(0).title, QLocale().toString(QDate::currentDate().addDays(-40), QStringLiteral("d MMMM yyyy")));
        QCOMPARE(dir.groups().at(2).title, QStringLiteral("Today"));
        dir.setSortDescending(true);
        QCOMPARE(dir.groups().at(0).title, QStringLiteral("Today"));
        dir.setSortDescending(false);
        dir.setSortKey(DirModel::SortName);

        // folders are grouped by their own date, first inside their day
        QDir().mkpath(path("g/zdir"));
        QTRY_COMPARE(dir.rowCount(), 8);
        QCOMPARE(name(0), QStringLiteral("zdir"));
        QCOMPARE(dir.groups().at(0).count, 5);

        // a tab keeps its folded days; another folder starts with all of them open
        dir.toggleGroup(1);
        const QVariantMap state = dir.saveState();
        write(path("g-other/one.txt"), "1");
        setDay(path("g-other/one.txt"), 1);
        dir.open(url("g-other"));
        QTRY_VERIFY(!dir.loading());
        QTRY_COMPARE(dir.rowCount(), 1);
        QCOMPARE(dir.groups().size(), 1);
        QVERIFY(!dir.groups().at(0).folded); // "Yesterday" was folded in the folder left behind
        dir.restoreState(state);
        QTRY_VERIFY(!dir.loading());
        QTRY_COMPARE(dir.groups().size(), 3);
        QVERIFY(dir.groups().at(1).folded);
        QCOMPARE(dir.rowCount(), 7);

        dir.setGroupByDate(false);
        QVERIFY(dir.groups().isEmpty());
        QCOMPARE(dir.rowCount(), 8);
        QCOMPARE(name(0), QStringLiteral("zdir"));
        QCOMPARE(name(1), QStringLiteral("old-1.txt"));
    }

    // Typing in the search box searches every subfolder: the same matches as walking the tree by hand (hidden ones
    // only when shown, symlinked folders not followed, nothing from the folder itself, which the list already has)
    void deepSearchFindsNestedMatches()
    {
        const QString base = path("ds");
        write(path("ds/top-match.txt"), "x");            // in the folder itself: not a search result
        write(path("ds/a/match-1.txt"), "12345");
        write(path("ds/a/b/c/MATCH-deep.log"), "x");
        write(path("ds/a/b/other.txt"), "x");
        write(path("ds/a/.hid/match-in-hidden.txt"), "x");
        write(path("ds/a/.match-dot"), "x");
        write(path("ds/z/\u00dcmlaut-match-\u00e9.txt"), "x");
        QDir().mkpath(path("ds/a/match-dir"));
        write(path("ds/elsewhere/match-behind-link.txt"), "x");
        QVERIFY(::symlink(path("ds/elsewhere").toLocal8Bit().constData(), path("ds/a/linked-match").toLocal8Bit().constData()) == 0);
        QVERIFY(::symlink("missing-target", path("ds/a/broken-match").toLocal8Bit().constData()) == 0);
        for (int i = 0; i < 300; ++i) // enough folders that several walkers share the work
            write(path(QStringLiteral("ds/many/d%1/f%2.txt").arg(i / 10).arg(i)), "x");
        write(path("ds/many/d7/match-many.txt"), "x");

        auto expected = [&](bool hidden) {
            QSet<QString> out;
            QList<QString> todo{base};
            while (!todo.isEmpty()) {
                const QString dir = todo.takeLast();
                QDir::Filters f = QDir::AllEntries | QDir::NoDotAndDotDot | QDir::System;
                if (hidden)
                    f |= QDir::Hidden;
                for (const QFileInfo &fi : QDir(dir).entryInfoList(f)) {
                    if (fi.isDir() && !fi.isSymLink())
                        todo.append(fi.filePath());
                    if (dir != base && fi.fileName().contains(QStringLiteral("match"), Qt::CaseInsensitive))
                        out.insert(fi.filePath().mid(base.size() + 1));
                }
            }
            return out;
        };
        auto found = [&](DirModel &dir) {
            QSet<QString> out;
            for (int i = 0; i < dir.rowCount(); ++i) {
                const QString p = dir.data(dir.index(i), DirModel::UrlRole).toUrl().toLocalFile();
                if (p != path("ds/top-match.txt"))
                    out.insert(p.mid(base.size() + 1));
            }
            return out;
        };
        for (const bool hidden : {false, true}) {
            DirModel dir;
            dir.setShowHidden(hidden);
            dir.open(url("ds"));
            QTRY_VERIFY(!dir.loading());
            dir.setFilter(QStringLiteral("match"));
            QTRY_COMPARE_WITH_TIMEOUT(found(dir), expected(hidden), 10000);
            QTRY_VERIFY(!dir.searching());
            QCOMPARE(found(dir), expected(hidden)); // nothing extra arrived at the end
            const int row = dir.rowOf(url("ds/a/match-1.txt"));
            QVERIFY(row >= 0);
            QCOMPARE(dir.data(dir.index(row), DirModel::SizeRole).toLongLong(), 5LL);
            const int linkRow = dir.rowOf(url("ds/a/linked-match"));
            QVERIFY(linkRow >= 0);
            QVERIFY(dir.data(dir.index(linkRow), DirModel::IsDirRole).toBool()); // a link to a folder reads as one
        }
    }

    // Our own "Compress": every kind packs and unpacks to the same bytes; a password locks zip and 7z; a split 7z
    // (which bsdtar can't read) is unpacked by the second try with 7z.
    void compressRoundTrip()
    {
        Opener opener;
        QSignalSpy packed(&opener, &Opener::compressFinished);
        QSignalSpy unpacked(&opener, &Opener::extractFinished);
        QSignalSpy locked(&opener, &Opener::passwordNeeded);
        QByteArray big(3 * 1024 * 1024, Qt::Uninitialized); // doesn't compress: a 1 MB split gives several parts
        quint32 x = 12345;
        for (char &c : big) {
            x = x * 1664525u + 1013904223u;
            c = char(x >> 24);
        }
        const QHash<QString, QByteArray> files{{QStringLiteral("cz/in/plain.txt"), "hello"}, {QStringLiteral("cz/in/empty"), ""},
            {QStringLiteral("cz/in/sub/deep/\u00fc-\u65e5\u672c.txt"), "unicode"}, {QStringLiteral("cz/in/-dash.txt"), "dash"},
            {QStringLiteral("cz/in/big.bin"), big}, {QStringLiteral("cz/-loose.txt"), "loose"}};
        for (auto it = files.begin(); it != files.end(); ++it)
            write(path(it.key()), it.value());
        const QList<QUrl> items{url("cz/in"), url("cz/-loose.txt")};
        auto same = [&](const QString &dest) {
            for (auto it = files.begin(); it != files.end(); ++it) {
                QFile f(path(dest) + QLatin1Char('/') + it.key().mid(3));
                if (!f.open(QIODevice::ReadOnly) || f.readAll() != it.value())
                    return false;
            }
            return true;
        };
        const QVariantList formats = opener.compressFormats();
        QVERIFY(!formats.isEmpty());
        int n = 0;
        for (const QVariant &v : formats) {
            const QVariantMap f = v.toMap();
            const QString suffix = f.value(QStringLiteral("suffix")).toString();
            for (const bool withPassword : {false, true}) {
                if (withPassword && !f.value(QStringLiteral("lockable")).toBool())
                    continue;
                const QString name = opener.freeArchiveName(items, suffix);
                QCOMPARE(name, QStringLiteral("cz")); // several items: named after their folder, and still free
                packed.clear();
                opener.compress(items, name, f.value(QStringLiteral("format")).toInt(), 1, withPassword ? QStringLiteral("s3cret pw") : QString(), 0);
                QTRY_COMPARE_WITH_TIMEOUT(packed.size(), 1, 60000);
                QVERIFY2(packed.at(0).at(0).toBool(), qPrintable(packed.at(0).at(2).toString()));
                const QString archive = packed.at(0).at(1).toString();
                QCOMPARE(archive, path("cz/cz") + suffix);
                QCOMPARE(opener.freeArchiveName(items, suffix), QStringLiteral("cz (2)")); // taken now
                const QString dest = QStringLiteral("cz-out-%1").arg(++n);
                unpacked.clear();
                locked.clear();
                opener.extractArchive(archive, path(dest), false);
                if (withPassword) {
                    QTRY_COMPARE_WITH_TIMEOUT(locked.size(), 1, 60000); // asks instead of unpacking
                    QVERIFY(!same(dest));
                    opener.extractArchive(archive, path(dest), false, QStringLiteral("wrong"));
                    QTRY_COMPARE_WITH_TIMEOUT(locked.size(), 2, 60000);
                    opener.extractArchive(archive, path(dest), false, QStringLiteral("s3cret pw"));
                }
                QTRY_COMPARE_WITH_TIMEOUT(unpacked.size(), 1, 60000);
                QVERIFY2(unpacked.at(0).at(0).toBool(), qPrintable(suffix + QLatin1Char(' ') + unpacked.at(0).at(3).toString()));
                QVERIFY2(same(dest), qPrintable(suffix));
                QVERIFY(QFile::remove(archive));
            }
        }
        // split into 1 MB parts
        for (const QVariant &v : formats) {
            const QVariantMap f = v.toMap();
            if (f.value(QStringLiteral("suffix")).toString() != QLatin1String(".7z"))
                continue;
            packed.clear();
            opener.compress(items, QStringLiteral("parts"), f.value(QStringLiteral("format")).toInt(), 0, QString(), 1);
            QTRY_COMPARE_WITH_TIMEOUT(packed.size(), 1, 60000);
            QVERIFY2(packed.at(0).at(0).toBool(), qPrintable(packed.at(0).at(2).toString()));
            QCOMPARE(packed.at(0).at(1).toString(), path("cz/parts.7z.001"));
            QVERIFY(QFile::exists(path("cz/parts.7z.003")));
            QVERIFY(!QFile::exists(path("cz/parts.7z")));
            unpacked.clear();
            opener.extractArchive(path("cz/parts.7z.001"), path("cz-out-parts"), false);
            QTRY_COMPARE_WITH_TIMEOUT(unpacked.size(), 1, 60000);
            QVERIFY2(unpacked.at(0).at(0).toBool(), qPrintable(unpacked.at(0).at(3).toString()));
            QVERIFY(same(QStringLiteral("cz-out-parts")));
        }
        // a name that is taken makes nothing and says so
        write(path("cz/taken.zip"), "not an archive");
        packed.clear();
        opener.compress(items, QStringLiteral("taken"), 0, 1, QString(), 0);
        QTRY_COMPARE(packed.size(), 1);
        QVERIFY(!packed.at(0).at(0).toBool());
        QFile kept(path("cz/taken.zip"));
        QVERIFY(kept.open(QIODevice::ReadOnly));
        QCOMPARE(kept.readAll(), QByteArray("not an archive"));
    }

    // Compress never takes more than what was chosen and never removes a file it didn't write.
    void compressKeepsItsHandsOffOtherFiles()
    {
        Opener opener;
        QSignalSpy packed(&opener, &Opener::compressFinished);
        QSignalSpy unpacked(&opener, &Opener::extractFinished);
        // names the tools would read as patterns, list files or switches: each is just a name
        const QStringList chosen{QStringLiteral("a?.txt"), QStringLiteral("s*r.txt"), QStringLiteral("@list"), QStringLiteral("-C"), QStringLiteral("d[1]")};
        for (const QString &n : {QStringLiteral("a?.txt"), QStringLiteral("ab.txt"), QStringLiteral("s*r.txt"), QStringLiteral("star.txt"),
                                 QStringLiteral("@list"), QStringLiteral("list"), QStringLiteral("-C"), QStringLiteral("d[1]/x.txt"), QStringLiteral("d1/y.txt")})
            write(path(QStringLiteral("ck/") + n), n.toUtf8());
        QList<QUrl> items;
        for (const QString &n : chosen)
            items << QUrl::fromLocalFile(path(QStringLiteral("ck/") + n));
        const QVariantList formats = opener.compressFormats();
        int n = 0;
        for (const QVariant &v : formats) {
            const QVariantMap f = v.toMap();
            const QString suffix = f.value(QStringLiteral("suffix")).toString();
            packed.clear();
            opener.compress(items, QStringLiteral("[odd] na*me?"), f.value(QStringLiteral("format")).toInt(), 1, QString(), 0);
            QTRY_COMPARE_WITH_TIMEOUT(packed.size(), 1, 60000);
            QVERIFY2(packed.at(0).at(0).toBool(), qPrintable(suffix + QLatin1Char(' ') + packed.at(0).at(2).toString()));
            const QString dest = path(QStringLiteral("ck-out-%1").arg(++n));
            unpacked.clear();
            opener.extractArchive(packed.at(0).at(1).toString(), dest, false);
            QTRY_COMPARE_WITH_TIMEOUT(unpacked.size(), 1, 60000);
            QVERIFY2(unpacked.at(0).at(0).toBool(), qPrintable(suffix + QLatin1Char(' ') + unpacked.at(0).at(3).toString()));
            QStringList got;
            QDirIterator it(dest, QDir::Files | QDir::Hidden, QDirIterator::Subdirectories);
            while (it.hasNext())
                got << QDir(dest).relativeFilePath(it.next());
            got.sort();
            QStringList want{QStringLiteral("-C"), QStringLiteral("@list"), QStringLiteral("a?.txt"), QStringLiteral("d[1]/x.txt"), QStringLiteral("s*r.txt")};
            want.sort();
            QVERIFY2(got == want, qPrintable(suffix + QStringLiteral(": ") + got.join(QLatin1Char(' '))));
        }
        // links inside a folder are stored as links, never walked through (one that points up would never end)
        write(path("ck/linked/real.txt"), "real");
        QVERIFY(QFile::link(QStringLiteral(".."), path("ck/linked/up")));
        QVERIFY(QFile::link(QStringLiteral("real.txt"), path("ck/linked/alias")));
        for (const QVariant &v : formats) {
            const QVariantMap f = v.toMap();
            const QString suffix = f.value(QStringLiteral("suffix")).toString();
            packed.clear();
            opener.compress({QUrl::fromLocalFile(path("ck/linked"))}, QStringLiteral("links"), f.value(QStringLiteral("format")).toInt(), 1, QString(), 0);
            QTRY_COMPARE_WITH_TIMEOUT(packed.size(), 1, 60000);
            QVERIFY2(packed.at(0).at(0).toBool(), qPrintable(suffix + QLatin1Char(' ') + packed.at(0).at(2).toString()));
            const QString dest = path(QStringLiteral("ck-out-%1").arg(++n));
            unpacked.clear();
            opener.extractArchive(packed.at(0).at(1).toString(), dest, false);
            QTRY_COMPARE_WITH_TIMEOUT(unpacked.size(), 1, 60000);
            QVERIFY2(unpacked.at(0).at(0).toBool(), qPrintable(suffix + QLatin1Char(' ') + unpacked.at(0).at(3).toString()));
            QVERIFY2(QFileInfo(dest + QStringLiteral("/linked/up")).isSymLink(), qPrintable(suffix));
            QCOMPARE(QFileInfo(dest + QStringLiteral("/linked/up")).symLinkTarget(), QFileInfo(dest).absoluteFilePath());
            QCOMPARE(QFile::symLinkTarget(dest + QStringLiteral("/linked/alias")), dest + QStringLiteral("/linked/real.txt"));
            QVERIFY2(!QFile::exists(dest + QStringLiteral("/linked/up/linked/real.txt")) || QFileInfo(dest + QStringLiteral("/linked/up")).isSymLink(), qPrintable(suffix));
            QStringList got;
            QDirIterator it(dest, QDir::AllEntries | QDir::NoDotAndDotDot | QDir::Hidden, QDirIterator::Subdirectories); // doesn't follow links
            while (it.hasNext())
                got << QDir(dest).relativeFilePath(it.next());
            QCOMPARE(got.size(), 4); // linked, linked/real.txt, linked/up, linked/alias
        }
        // a chosen item that is itself a link (a folder that lives on another drive): the tar kinds pack what it
        // points to; zip and 7z, which could only store the link, say so and make nothing
        write(path("ck/far/away/inside.txt"), "inside");
        QVERIFY(QFile::link(path("ck/far/away"), path("ck/shortcut")));
        for (const QVariant &v : formats) {
            const QVariantMap f = v.toMap();
            const QString suffix = f.value(QStringLiteral("suffix")).toString();
            packed.clear();
            opener.compress({QUrl::fromLocalFile(path("ck/shortcut"))}, QStringLiteral("viaLink"), f.value(QStringLiteral("format")).toInt(), 1, QString(), 0);
            QTRY_COMPARE_WITH_TIMEOUT(packed.size(), 1, 60000);
            if (f.value(QStringLiteral("lockable")).toBool()) { // zip, 7z
                QVERIFY2(!packed.at(0).at(0).toBool(), qPrintable(suffix));
                QVERIFY2(!QFile::exists(path("ck/viaLink") + suffix), qPrintable(suffix));
                continue;
            }
            QVERIFY2(packed.at(0).at(0).toBool(), qPrintable(suffix + QLatin1Char(' ') + packed.at(0).at(2).toString()));
            const QString dest = path(QStringLiteral("ck-out-%1").arg(++n));
            unpacked.clear();
            opener.extractArchive(packed.at(0).at(1).toString(), dest, false);
            QTRY_COMPARE_WITH_TIMEOUT(unpacked.size(), 1, 60000);
            QFile inside(dest + QStringLiteral("/shortcut/inside.txt"));
            QVERIFY2(inside.open(QIODevice::ReadOnly) && inside.readAll() == "inside", qPrintable(suffix));
            QVERIFY2(!QFileInfo(dest + QStringLiteral("/shortcut")).isSymLink(), qPrintable(suffix));
        }
        // a split archive whose first part's name is taken: nothing is made, and the file that was there stays
        write(path("ck/old.7z.001"), "an older part");
        write(path("ck/later.7z.003"), "a stray part");
        for (const QString &name : {QStringLiteral("old"), QStringLiteral("later")}) {
            packed.clear();
            opener.compress(items, name, int(CompressJob::SevenZ), 0, QString(), 1);
            QTRY_COMPARE_WITH_TIMEOUT(packed.size(), 1, 60000);
            QVERIFY2(!packed.at(0).at(0).toBool(), qPrintable(name));
        }
        QFile part(path("ck/old.7z.001"));
        QVERIFY(part.open(QIODevice::ReadOnly));
        QCOMPARE(part.readAll(), QByteArray("an older part"));
        QFile stray(path("ck/later.7z.003"));
        QVERIFY(stray.open(QIODevice::ReadOnly));
        QCOMPARE(stray.readAll(), QByteArray("a stray part"));
        QVERIFY(!QFile::exists(path("ck/later.7z.001")));
        // the same name asked for twice in a row: one archive, made by the first; the second says the name is taken
        packed.clear();
        opener.compress(items, QStringLiteral("twice"), int(CompressJob::Zip), 1, QString(), 0);
        opener.compress({QUrl::fromLocalFile(path("ck/star.txt"))}, QStringLiteral("twice"), int(CompressJob::Zip), 1, QString(), 0);
        QTRY_COMPARE_WITH_TIMEOUT(packed.size(), 2, 60000);
        QCOMPARE(int(packed.at(0).at(0).toBool()) + int(packed.at(1).at(0).toBool()), 1);
        unpacked.clear();
        opener.extractArchive(path("ck/twice.zip"), path("ck-out-twice"), false);
        QTRY_COMPARE_WITH_TIMEOUT(unpacked.size(), 1, 60000);
        QVERIFY(QFile::exists(path("ck-out-twice/a?.txt")));
        QVERIFY(!QFile::exists(path("ck-out-twice/star.txt")));
        // stopped while the tool is at work: what it wrote goes, a file that merely looks like a part stays
        QByteArray big(24 * 1024 * 1024, Qt::Uninitialized);
        quint32 x = 99;
        for (char &c : big) {
            x = x * 1664525u + 1013904223u;
            c = char(x >> 24);
        }
        write(path("ck/slow/big.bin"), big);
        write(path("ck/stop.tar.xz.001"), "not mine");
        auto *job = new CompressJob({path("ck/slow")}, path("ck/stop.tar.xz"), CompressJob::TarXz);
        job->setLevel(3);
        QSignalSpy done(job, &KJob::result);
        job->start();
        QTRY_VERIFY_WITH_TIMEOUT(QFile::exists(path("ck/stop.tar.xz")), 30000);
        QVERIFY(done.isEmpty()); // still packing
        QVERIFY(job->kill(KJob::EmitResult));
        QVERIFY(!QFile::exists(path("ck/stop.tar.xz")));
        QVERIFY(QFile::exists(path("ck/stop.tar.xz.001")));
        // stopped before the tool even started (still counting): nothing of anyone's is touched
        write(path("ck/early.zip.001"), "not mine either");
        auto *early = new CompressJob({path("ck/slow")}, path("ck/early.zip"), CompressJob::Zip);
        early->setSplitMb(1);
        early->start();
        QVERIFY(early->kill(KJob::EmitResult));
        QTest::qWait(300);
        QVERIFY(QFile::exists(path("ck/early.zip.001")));
        QVERIFY(!QFile::exists(path("ck/early.zip")));
    }

    // A zip packed the way Windows packs big files (Deflate64) is one bsdtar can't unpack: it leaves files as long
    // as the real ones with nothing in them. The second try with 7z must not keep those, and a file that was in
    // the folder before stays as it was.
    void zipBsdtarCantUnpackComesOutRight()
    {
        if (QStandardPaths::findExecutable(QStringLiteral("7z")).isEmpty())
            QSKIP("7z is not installed");
        QByteArray text;
        for (int i = 0; i < 200000; ++i)
            text += QByteArray::number(i) + '\n';
        write(path("d64/in/nums.txt"), text);
        write(path("d64/in/sub/more.txt"), text + "more");
        write(path("d64/in/kept.txt"), "from the archive");
        QProcess pack;
        pack.setWorkingDirectory(path("d64/in"));
        pack.start(QStringLiteral("7z"), {QStringLiteral("a"), QStringLiteral("-tzip"), QStringLiteral("-mm=Deflate64"), QStringLiteral("-bd"),
                                          QStringLiteral("-bso0"), QStringLiteral("-bsp0"), path("d64/win.zip"), QStringLiteral("nums.txt"),
                                          QStringLiteral("sub"), QStringLiteral("kept.txt")});
        QVERIFY(pack.waitForFinished(60000));
        QCOMPARE(pack.exitCode(), 0);
        auto read = [](const QString &file) {
            QFile f(file);
            return f.open(QIODevice::ReadOnly) ? f.readAll() : QByteArray("<unreadable>");
        };
        Opener opener;
        QSignalSpy unpacked(&opener, &Opener::extractFinished);
        write(path("d64/out/kept.txt"), "mine, older");
        QTest::qWait(60); // older than this run by more than the grain of the clock files are stamped with
        opener.extractArchive(path("d64/win.zip"), path("d64/out"), false);
        QTRY_COMPARE_WITH_TIMEOUT(unpacked.size(), 1, 60000);
        QVERIFY2(unpacked.at(0).at(0).toBool(), qPrintable(unpacked.at(0).at(3).toString()));
        QVERIFY(read(path("d64/out/nums.txt")) == text);
        QVERIFY(read(path("d64/out/sub/more.txt")) == text + "more");
        QCOMPARE(read(path("d64/out/kept.txt")), QByteArray("mine, older"));
        // the archive window: a file opened from inside is the real one too
        QSignalSpy listed(&opener, &Opener::archiveRead);
        QSignalSpy pulled(&opener, &Opener::pulledOut);
        opener.readArchive(path("d64/win.zip"));
        QTRY_COMPARE_WITH_TIMEOUT(listed.size(), 1, 30000);
        opener.pullOut(path("d64/win.zip"), {QStringLiteral("sub/more.txt")}, QStringLiteral("t1"));
        QTRY_COMPARE_WITH_TIMEOUT(pulled.size(), 1, 60000);
        QVERIFY2(pulled.at(0).at(2).toString().isEmpty(), qPrintable(pulled.at(0).at(2).toString()));
        const QList<QUrl> urls = pulled.at(0).at(1).value<QList<QUrl>>();
        QCOMPARE(urls.size(), 1);
        QVERIFY(read(urls.first().toLocalFile()) == text + "more");
        opener.forgetArchive(path("d64/win.zip"));
    }

    // One file squeezed on its own (no archive around it): bsdtar refuses these, 7z reads them. The window shows the
    // file that is inside, and it can be opened from there.
    void singleCompressedFile_data()
    {
        QTest::addColumn<QString>("tool");
        QTest::addColumn<QString>("suffix");
        for (const auto &[tool, suffix] : {std::pair("gzip", ".gz"), std::pair("xz", ".xz"), std::pair("zstd", ".zst"), std::pair("bzip2", ".bz2")})
            QTest::newRow(tool) << QString::fromLatin1(tool) << QString::fromLatin1(suffix);
    }
    void singleCompressedFile()
    {
        QFETCH(QString, tool);
        QFETCH(QString, suffix);
        if (QStandardPaths::findExecutable(tool).isEmpty() || !ExtractJob::canUnlock())
            QSKIP("the tool or 7z is not installed");
        const QString dir = QStringLiteral("single-") + tool;
        const QByteArray text = QByteArray("a line of a log\n").repeated(500);
        write(path(dir + "/my notes.txt"), text);
        QCOMPARE(QProcess::execute(tool, {QStringLiteral("-q"), path(dir + "/my notes.txt")}), 0);
        const QString file = path(dir + "/my notes.txt") + suffix;
        QVERIFY(QFile::exists(file));
        Opener opener;
        QSignalSpy listed(&opener, &Opener::archiveRead);
        QSignalSpy locked(&opener, &Opener::archiveLocked);
        QSignalSpy pulled(&opener, &Opener::pulledOut);
        opener.readArchive(file);
        QTRY_COMPARE_WITH_TIMEOUT(listed.size(), 1, 30000);
        QVERIFY2(listed.at(0).at(2).toString().isEmpty(), qPrintable(listed.at(0).at(2).toString()));
        const QVariantList rows = opener.archiveFolder(file, QString());
        QCOMPARE(rows.size(), 1);
        QCOMPARE(rows.first().toMap().value(QStringLiteral("name")).toString(), QStringLiteral("my notes.txt"));
        opener.pullOut(file, {QStringLiteral("my notes.txt")}, QStringLiteral("t"));
        QTRY_COMPARE_WITH_TIMEOUT(pulled.size(), 1, 60000);
        QVERIFY2(pulled.at(0).at(2).toString().isEmpty(), qPrintable(pulled.at(0).at(2).toString()));
        QCOMPARE(read(pulled.at(0).at(1).value<QList<QUrl>>().first().toLocalFile()), text);
        opener.forgetArchive(file);
        // Text that bsdtar takes for a list of files (its "mtree" format): it then names a file "hello" that isn't there
        write(path(dir + "/short.txt"), "hello\n");
        QCOMPARE(QProcess::execute(tool, {QStringLiteral("-q"), path(dir + "/short.txt")}), 0);
        const QString shortFile = path(dir + "/short.txt") + suffix;
        listed.clear();
        opener.readArchive(shortFile);
        QTRY_COMPARE_WITH_TIMEOUT(listed.size(), 1, 30000);
        const QVariantList shortRows = opener.archiveFolder(shortFile, QString());
        QCOMPARE(shortRows.size(), 1);
        QCOMPARE(shortRows.first().toMap().value(QStringLiteral("name")).toString(), QStringLiteral("short.txt"));
        // the size where the format keeps it; never a made-up "0 bytes"
        const bool sized = tool == QLatin1String("gzip") || tool == QLatin1String("xz");
        QCOMPARE(shortRows.first().toMap().value(QStringLiteral("size")).toString(), sized ? QStringLiteral("6 bytes") : QString());
        QCOMPARE(listed.at(0).at(1).toString().contains(QStringLiteral("bytes")), sized);
        // the extract dialog and the Space preview list the same, with the archive's window open and without
        QSignalSpy brief(&opener, &Opener::archiveListed);
        for (const bool open : {true, false}) {
            if (!open)
                opener.forgetArchive(shortFile);
            brief.clear();
            opener.listArchive(shortFile);
            QTRY_COMPARE_WITH_TIMEOUT(brief.size(), 1, 30000);
            QCOMPARE(brief.at(0).at(2).toInt(), 1);
            QCOMPARE(brief.at(0).at(1).toList().first().toMap().value(QStringLiteral("name")).toString(), QStringLiteral("short.txt"));
            QVERIFY2(brief.at(0).at(4).toString().isEmpty(), qPrintable(brief.at(0).at(4).toString()));
        }
        QVERIFY(!opener.arcFiles(shortFile)); // nothing is kept once no window shows it
        listed.clear();
        // a file that only calls itself one still says it can't be read, and asks for no password
        write(path(dir + "/fake") + suffix, "not compressed at all");
        opener.readArchive(path(dir + "/fake") + suffix);
        QTRY_COMPARE_WITH_TIMEOUT(listed.size(), 1, 30000);
        QVERIFY(!listed.at(0).at(2).toString().isEmpty());
        QCOMPARE(locked.size(), 0);
        opener.forgetArchive(path(dir + "/fake") + suffix);
    }

    // Nakazora Files as the default app for archives: a double click must still open our own window. Handing the file to
    // "the default app" would only start Nakazora Files again. An app the user chose for a type keeps it.
    void archiveDefaultIsOurs()
    {
        const QString apps = QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation) + QStringLiteral("/applications/");
        for (const char *id : {"starfiles", "someoneelse"})
            write(apps + QLatin1String(id) + QStringLiteral(".desktop"),
                  QByteArray("[Desktop Entry]\nType=Application\nName=") + id + "\nExec=true %U\nMimeType=application/x-7z-compressed;application/x-tar;\n");
        write(QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation) + QStringLiteral("/mimeapps.list"),
              "[Default Applications]\napplication/x-7z-compressed=starfiles.desktop\napplication/x-tar=someoneelse.desktop\n");
        // the other tests see the apps they saw before
        const auto undo = qScopeGuard([&] {
            QFile::remove(apps + QStringLiteral("starfiles.desktop"));
            QFile::remove(apps + QStringLiteral("someoneelse.desktop"));
            QFile::remove(QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation) + QStringLiteral("/mimeapps.list"));
            QProcess::execute(QStringLiteral("kbuildsycoca6"), {QStringLiteral("--noincremental")});
        });
        QCOMPARE(QProcess::execute(QStringLiteral("kbuildsycoca6"), {QStringLiteral("--noincremental")}), 0);
        write(path("ours/a.7z"), QByteArray::fromHex("377abcaf271c0004"));
        write(path("ours/a.tar"), "x");
        QCOMPARE(KApplicationTrader::preferredService(QStringLiteral("application/x-7z-compressed"))->desktopEntryName(), QStringLiteral("starfiles"));
        Opener opener;
        QVERIFY(opener.extractsOnOpen(url("ours/a.7z")));
        QVERIFY(!opener.extractsOnOpen(url("ours/a.tar")));
    }

    // A picture or video whose app is Nakazora View is handed to it with the others of its folder, in the order shown; one
    // the user chose another app for still opens there
    void starViewOnlyForItsOwnTypes()
    {
        const QString apps = QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation) + QStringLiteral("/applications/");
        for (const char *id : {"starview", "someoneelse"})
            write(apps + QLatin1String(id) + QStringLiteral(".desktop"),
                  QByteArray("[Desktop Entry]\nType=Application\nName=") + id + "\nExec=true %U\nMimeType=image/png;video/mp4;\n");
        write(QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation) + QStringLiteral("/mimeapps.list"),
              "[Default Applications]\nimage/png=starview.desktop\nvideo/mp4=someoneelse.desktop\n");
        const auto undo = qScopeGuard([&] {
            QFile::remove(apps + QStringLiteral("starview.desktop"));
            QFile::remove(apps + QStringLiteral("someoneelse.desktop"));
            QFile::remove(QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation) + QStringLiteral("/mimeapps.list"));
            QProcess::execute(QStringLiteral("kbuildsycoca6"), {QStringLiteral("--noincremental")});
        });
        QCOMPARE(QProcess::execute(QStringLiteral("kbuildsycoca6"), {QStringLiteral("--noincremental")}), 0);
        Opener opener;
        // a program that has just looked at the list of apps notices a new one only after 1.5 s
        QTRY_VERIFY(opener.opensInStarView(QStringLiteral("image/png")));
        QVERIFY(!opener.opensInStarView(QStringLiteral("video/mp4")));
        QVERIFY(!opener.opensInStarView(QString()));
    }

    // A cut or hidden folder is faded as one picture: its parts lie over each other and must not show through
    void aFadedFolderIsOnePicture()
    {
        const auto painted = [](qreal opacity, qreal scale) {
            QImage i(QSize(140, 120) * scale, QImage::Format_ARGB32_Premultiplied);
            i.setDevicePixelRatio(scale);
            i.fill(Qt::black);
            QPainter p(&i);
            p.translate(10, 10);
            p.setOpacity(opacity);
            QImage card(60, 40, QImage::Format_RGB32);
            card.fill(Qt::cyan);
            Paint::drawFolder(&p, QRectF(4, 6, 100, 78), {{QRectF(20, 14, 64, 44), -8, card}, {QRectF(34, 16, 64, 44), 8, card}});
            return i;
        };
        for (const qreal scale : {1.0, 1.5, 2.0}) {
            const QImage full = painted(1, scale), faded = painted(0.4, scale);
            int off = 0;
            for (int y = 0; y < full.height(); ++y)
                for (int x = 0; x < full.width(); ++x) {
                    const QColor f = full.pixelColor(x, y), g = faded.pixelColor(x, y);
                    off = qMax(off, qMax(qAbs(g.red() - qRound(f.red() * 0.4)), qMax(qAbs(g.green() - qRound(f.green() * 0.4)), qAbs(g.blue() - qRound(f.blue() * 0.4)))));
                }
            QVERIFY2(off <= 3, qPrintable(QStringLiteral("at scale %1 a colour is off by %2").arg(scale).arg(off)));
        }
    }

    // Several files that are opened together reach Nakazora View as one list, and all of them get into the list of recent files;
    // of a list that was only looked at none does. -1: one file, Nakazora View lists its folder itself
    void starViewGetsTheWholeList()
    {
        StarViewStandIn viewer;
        QDBusConnection bus = QDBusConnection::sessionBus();
        QVERIFY(bus.registerObject(QStringLiteral("/"), &viewer, QDBusConnection::ExportScriptableSlots));
        QVERIFY(bus.registerService(QStringLiteral("org.starfiles.StarView")));
        const auto undo = qScopeGuard([&] {
            bus.unregisterService(QStringLiteral("org.starfiles.StarView"));
            bus.unregisterObject(QStringLiteral("/"));
        });
        // nothing in the folder for temporary files gets into that list, and the test's files are in it: elsewhere meanwhile
        const QByteArray temporary = qgetenv("TMPDIR");
        qputenv("TMPDIR", QFile::encodeName(path(QStringLiteral("elsewhere"))));
        const auto back = qScopeGuard([&] { qputenv("TMPDIR", temporary); });
        QStringList files;
        for (const char *name : {"looked.png", "c.png", "b.png", "a.png"})
            write(files.emplaceBack(path(QStringLiteral("together/") + QLatin1String(name))), "p");
        const auto recent = [] {
            QFile f(QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation) + QStringLiteral("/recently-used.xbel"));
            return f.open(QIODevice::ReadOnly) ? f.readAll() : QByteArray();
        };
        Opener opener;
        opener.lookWith({files.at(0)}, -1, QStringLiteral("t"));
        QTRY_COMPARE(viewer.paths, QStringList{files.at(0)});
        QCOMPARE(viewer.index, -1);
        const QStringList three = files.mid(1);
        opener.lookWith(three, 0, QStringLiteral("t"), 3);
        QTRY_COMPARE(viewer.paths, three);
        QCOMPARE(viewer.index, 0);
        for (const QString &file : three)
            QTRY_VERIFY2(recent().contains(QFile::encodeName(file)), qPrintable(file));
        QVERIFY(!recent().contains("looked.png"));
    }

    // Nakazora View goes through the folder as it is shown: from Z to A as well, pictures and videos mixed, without the songs
    // when they are not asked for
    void dirModelLookListUpsideDown()
    {
        write(path("lookdown/bb.mp3"), "s");
        write(path("lookdown/a.jpg"), "j");
        write(path("lookdown/b.mp4"), "v");
        write(path("lookdown/c.png"), "p");
        DirModel dir;
        dir.open(url("lookdown"));
        QTRY_VERIFY(!dir.loading());
        QTRY_COMPARE(dir.rowCount(), 4);
        dir.setSortDescending(true);
        QTRY_COMPARE(dir.data(dir.index(0), DirModel::NameRole).toString(), QStringLiteral("c.png"));
        const QStringList seen{QStringLiteral("image"), QStringLiteral("video")};
        const QVariantMap look = dir.lookList(2, 2000, seen); // c.png, bb.mp3, b.mp4, a.jpg
        QCOMPARE(look.value(QStringLiteral("paths")).toStringList(), (QStringList{path("lookdown/c.png"), path("lookdown/b.mp4"), path("lookdown/a.jpg")}));
        QCOMPARE(look.value(QStringLiteral("index")).toInt(), 1);
        QCOMPARE(dir.lookList(1, 2000, {QStringLiteral("audio")}).value(QStringLiteral("paths")).toStringList(), QStringList{path("lookdown/bb.mp3")});
        QVERIFY(dir.lookList(1, 2000, seen).isEmpty());
    }

    // Changing an archive from its window: delete, rename and add inside zip, 7z and plain tar. Every change either
    // lands whole or leaves the archive byte for byte as it was, and nothing is left lying beside it.
    void archiveEditInside()
    {
        if (!ArchiveEditJob::available() || QStandardPaths::findExecutable(QStringLiteral("bsdtar")).isEmpty())
            QSKIP("7z or bsdtar is not installed");
        for (const char *f : {"top/a.txt", "top/a?.txt", "top/ab.txt", "top/deep/d.txt", "other/o.txt", "root.txt"})
            write(path(QStringLiteral("ed/in/") + QLatin1String(f)), QByteArray("old ") + f);
        write(path("ed/new/n1.txt"), "n1");
        write(path("ed/new/d.txt"), "replaced");
        write(path("ed/new/folder/in/n2.txt"), "n2");
        QVERIFY(QFile::link(QStringLiteral("in/n2.txt"), path("ed/new/folder/rel")));
        write(path("ed/extra/in/x.txt"), "x");
        write(path("ed/clash/other"), "a file called like a folder");
        auto read = [](const QString &file) {
            QFile f(file);
            return f.open(QIODevice::ReadOnly) ? f.readAll() : QByteArray("<unreadable>");
        };
        auto run = [&](const QString &program, const QStringList &args, const QString &cwd) {
            QProcess p;
            p.setWorkingDirectory(cwd);
            p.start(program, args);
            return p.waitForFinished(60000) && p.exitCode() == 0;
        };
        QVERIFY(run(QStringLiteral("7z"), {QStringLiteral("a"), QStringLiteral("-tzip"), QStringLiteral("-bso0"), QStringLiteral("-bsp0"), path("ed/a.zip"), QStringLiteral("in")}, path("ed")));
        QVERIFY(run(QStringLiteral("7z"), {QStringLiteral("a"), QStringLiteral("-t7z"), QStringLiteral("-bso0"), QStringLiteral("-bsp0"), path("ed/a.7z"), QStringLiteral("in")}, path("ed")));
        QVERIFY(run(QStringLiteral("bsdtar"), {QStringLiteral("-cf"), path("ed/a.tar"), QStringLiteral("in")}, path("ed")));
        // a zip whose folders have no entries of their own
        QVERIFY(run(QStringLiteral("7z"), {QStringLiteral("a"), QStringLiteral("-tzip"), QStringLiteral("-spd"), QStringLiteral("-bso0"), QStringLiteral("-bsp0"), path("ed/bare.zip"),
                                           QStringLiteral("in/top/a.txt"), QStringLiteral("in/top/a?.txt"), QStringLiteral("in/top/ab.txt"), QStringLiteral("in/top/deep/d.txt"),
                                           QStringLiteral("in/other/o.txt"), QStringLiteral("in/root.txt")}, path("ed")));
        Opener opener;
        QSignalSpy listed(&opener, &Opener::archiveRead);
        QSignalSpy edited(&opener, &Opener::archiveEdited);
        QSignalSpy asks(&opener, &Opener::archiveAddAsks);
        QSignalSpy unpacked(&opener, &Opener::extractFinished);
        int n = 0;
        for (const QString &name : {QStringLiteral("a.zip"), QStringLiteral("a.7z"), QStringLiteral("a.tar"), QStringLiteral("bare.zip")}) {
            const QString arc = path(QStringLiteral("ed/") + name);
            const QByteArray what = name.toUtf8();
            listed.clear();
            opener.readArchive(arc);
            QTRY_COMPARE_WITH_TIMEOUT(listed.size(), 1, 30000);
            QVERIFY2(opener.archiveEditable(arc), what);
            // one change, awaited: its result, and when it worked the fresh list
            auto change = [&](const std::function<void()> &call, bool expectOk) {
                edited.clear();
                listed.clear();
                call();
                if (!QTest::qWaitFor([&] { return edited.size() == 1; }, 60000))
                    return false;
                if (edited.at(0).at(1).toBool() != expectOk) {
                    qWarning() << what << "said" << edited.at(0).at(2).toString();
                    return false;
                }
                return !expectOk || QTest::qWaitFor([&] { return listed.size() == 1; }, 30000);
            };
            // delete: exactly the one named, although its name reads like a pattern
            QVERIFY2(change([&] { opener.archiveDelete(arc, {QStringLiteral("in/top/a?.txt")}); }, true), what);
            QVERIFY2(!opener.archiveHas(arc, QStringLiteral("in/top/a?.txt")), what);
            QVERIFY2(opener.archiveHas(arc, QStringLiteral("in/top/ab.txt")) && opener.archiveHas(arc, QStringLiteral("in/top/a.txt")), what);
            // rename a folder: everything below it moves
            QVERIFY2(change([&] { opener.archiveRename(arc, QStringLiteral("in/top"), QStringLiteral("new top")); }, true), what);
            QVERIFY2(opener.archiveHas(arc, QStringLiteral("in/new top/deep/d.txt")) && !opener.archiveHas(arc, QStringLiteral("in/top")), what);
            // a name that is taken is refused, and nothing changes
            QFile before(arc);
            QVERIFY(before.open(QIODevice::ReadOnly));
            const QByteArray bytes = before.readAll();
            before.close();
            QVERIFY2(change([&] { opener.archiveRename(arc, QStringLiteral("in/root.txt"), QStringLiteral("other")); }, false), what);
            QVERIFY2(change([&] { opener.archiveRename(arc, QStringLiteral("in/root.txt"), QStringLiteral("a/b")); }, false), what);
            // a file where the archive has a folder
            QVERIFY2(change([&] { opener.archiveAdd(arc, QStringLiteral("in"), {url("ed/clash/other")}, true); }, false), what);
            // adding what is partly there asks first
            const QList<QUrl> items{url("ed/new/n1.txt"), url("ed/new/folder"), url("ed/new/d.txt")};
            asks.clear();
            edited.clear();
            opener.archiveAdd(arc, QStringLiteral("in/new top/deep"), items, false);
            QTRY_COMPARE_WITH_TIMEOUT(asks.size(), 1, 30000);
            QCOMPARE(asks.at(0).at(3).toInt(), 1);
            QVERIFY(edited.isEmpty());
            QVERIFY2(read(arc) == bytes, what); // not one byte changed so far
            QVERIFY2(change([&] { opener.archiveAdd(arc, QStringLiteral("in/new top/deep"), items, true); }, true), what);
            // an item called like an entry at the top ("in") goes into a folder without touching that entry
            QVERIFY2(change([&] { opener.archiveAdd(arc, QStringLiteral("in/other"), {url("ed/extra/in")}, false); }, true), what);
            // and at the top
            QVERIFY2(change([&] { opener.archiveAdd(arc, QString(), {url("ed/new/n1.txt")}, false); }, true), what);
            const QString dest = path(QStringLiteral("ed-out-%1").arg(++n));
            unpacked.clear();
            opener.extractArchive(arc, dest, false);
            QTRY_COMPARE_WITH_TIMEOUT(unpacked.size(), 1, 60000);
            QVERIFY2(unpacked.at(0).at(0).toBool(), qPrintable(name + QLatin1Char(' ') + unpacked.at(0).at(3).toString()));
            QStringList got;
            QDirIterator it(dest, QDir::Files | QDir::Hidden | QDir::System, QDirIterator::Subdirectories);
            while (it.hasNext())
                got << QDir(dest).relativeFilePath(it.next());
            got.sort();
            QStringList want{QStringLiteral("in/new top/a.txt"), QStringLiteral("in/new top/ab.txt"), QStringLiteral("in/new top/deep/d.txt"),
                             QStringLiteral("in/new top/deep/n1.txt"), QStringLiteral("in/new top/deep/folder/in/n2.txt"), QStringLiteral("in/new top/deep/folder/rel"),
                             QStringLiteral("in/other/o.txt"), QStringLiteral("in/other/in/x.txt"), QStringLiteral("in/root.txt"), QStringLiteral("n1.txt")};
            want.sort();
            QVERIFY2(got == want, qPrintable(name + QStringLiteral(": ") + got.join(QStringLiteral(" | "))));
            QCOMPARE(read(dest + QStringLiteral("/in/new top/deep/d.txt")), QByteArray("replaced"));
            QCOMPARE(read(dest + QStringLiteral("/in/new top/a.txt")), QByteArray("old top/a.txt"));
            QCOMPARE(read(dest + QStringLiteral("/in/other/in/x.txt")), QByteArray("x"));
            QCOMPARE(read(dest + QStringLiteral("/in/root.txt")), QByteArray("old root.txt"));
            QVERIFY2(QFileInfo(dest + QStringLiteral("/in/new top/deep/folder/rel")).isSymLink(), what);
            // several changes of which one can't be done: the archive stays byte for byte what it was
            QVERIFY(before.open(QIODevice::ReadOnly));
            const QByteArray now = before.readAll();
            before.close();
            // a job deletes itself after its result, unless told not to: it is still asked for its error below
            const auto job = std::make_unique<ArchiveEditJob>(arc);
            job->setAutoDelete(false);
            job->remove({QStringLiteral("in/root.txt")});
            job->add(path("ed/new"), {QStringLiteral("there is no such file")});
            QSignalSpy done(job.get(), &KJob::result);
            job->start();
            QTRY_COMPARE_WITH_TIMEOUT(done.size(), 1, 60000);
            QVERIFY2(job->error() != 0, what);
            QVERIFY2(read(arc) == now, what);
            opener.forgetArchive(arc);
        }
        // nothing left beside the archives: no hidden copy, no work file of 7z's
        const QStringList left = QDir(path("ed")).entryList(QDir::AllEntries | QDir::NoDotAndDotDot | QDir::Hidden, QDir::Name);
        for (const QString &entry : left)
            QVERIFY2(!entry.startsWith(QLatin1String(".starfiles-edit")) && !entry.endsWith(QLatin1String(".tmp")), qPrintable(entry));
        // read-only kinds: a packed tar, a document that is a zip inside, one part of a split archive
        QVERIFY(run(QStringLiteral("bsdtar"), {QStringLiteral("-czf"), path("ed/ro.tar.gz"), QStringLiteral("in")}, path("ed")));
        QVERIFY(QFile::copy(path("ed/a.zip"), path("ed/ro.docx")));
        QVERIFY(QFile::copy(path("ed/a.zip"), path("ed/ro.zip.001")));
        for (const QString &name : {QStringLiteral("ro.tar.gz"), QStringLiteral("ro.docx"), QStringLiteral("ro.zip.001")}) {
            const QString arc = path(QStringLiteral("ed/") + name);
            listed.clear();
            opener.readArchive(arc);
            QTRY_COMPARE_WITH_TIMEOUT(listed.size(), 1, 30000);
            QVERIFY2(!opener.archiveEditable(arc), qPrintable(name));
            const QByteArray bytes = read(arc);
            edited.clear();
            opener.archiveDelete(arc, {QStringLiteral("in/root.txt")});
            QTRY_COMPARE(edited.size(), 1);
            QVERIFY2(!edited.at(0).at(1).toBool(), qPrintable(name));
            QVERIFY2(read(arc) == bytes, qPrintable(name));
            opener.forgetArchive(arc);
        }
    }

    // Whatever goes wrong while an archive is changed, it stays byte for byte what it was. (7z, when it writes to the
    // archive itself, removes it before the new one gets its name, so a drive that drops out right there takes the
    // archive with it.) A stand-in for 7z does the change and then leaves things the way such a failure does.
    void archiveEditNeverLosesTheArchive()
    {
        const QString real = QStandardPaths::findExecutable(QStringLiteral("7z"));
        if (real.isEmpty() || QStandardPaths::findExecutable(QStringLiteral("bsdtar")).isEmpty())
            QSKIP("7z or bsdtar is not installed");
        write(path("lose/bin/7z"), "#!/bin/sh\n"
              "'" + QFile::encodeName(real) + "' \"$@\" || exit\n"
              "made=; while [ \"$1\" != -- ]; do case $1 in '-u!'*) made=${1#-u!};; esac; shift; done\n"
              "[ \"$made\" ] && [ \"$AT\" = second ] && exit 0\n" // several changes: only the last one goes wrong
              "[ \"$made\" ] || made=$2\n"
              "dir=${2%/*}\n"
              "case $LOSE in\n"
              "fails) mv \"$made\" \"$made.tmp\"; echo 'cannot move the file' >&2; exit 2;;\n"
              "waits) : > \"$dir/../ready\"; exec sleep 20;;\n"
              "gone) rm \"$dir/a.zip\";;\n"
              "refused) chmod 555 \"$dir\";;\n"
              "esac\n");
        QVERIFY(QFile::setPermissions(path("lose/bin/7z"), QFile::ReadOwner | QFile::WriteOwner | QFile::ExeOwner));
        for (const char *f : {"one", "two", "three"})
            write(path(QStringLiteral("lose/src/%1.txt").arg(QLatin1String(f))), f);
        QVERIFY(QDir().mkpath(path("lose/at")));
        const QString ready = path("lose/ready");
        auto read = [](const QString &file) {
            QFile f(file);
            return f.open(QIODevice::ReadOnly) ? f.readAll() : QByteArray("<unreadable>");
        };
        auto entries = [](const QString &archive) {
            QProcess p;
            p.start(QStringLiteral("bsdtar"), {QStringLiteral("-tf"), archive});
            p.waitForFinished(30000);
            QStringList l = QString::fromUtf8(p.readAllStandardOutput()).split(QLatin1Char('\n'), Qt::SkipEmptyParts);
            l.sort();
            return l;
        };
        auto beside = [&] { return QDir(path("lose/at")).entryList(QDir::AllEntries | QDir::NoDotAndDotDot | QDir::Hidden, QDir::Name); };
        auto pack = [&](const QString &type, const QString &name) {
            QProcess p;
            p.setWorkingDirectory(path("lose/src"));
            p.start(real, {QStringLiteral("a"), QStringLiteral("-t") + type, QStringLiteral("-bso0"), QStringLiteral("-bsp0"), path("lose/pack.") + type, QStringLiteral("one.txt"), QStringLiteral("two.txt")});
            p.waitForFinished(30000);
            QFile::remove(path("lose/at/") + name);
            return QFile::rename(path("lose/pack.") + type, path("lose/at/") + name);
        };
        const QByteArray oldPath = qgetenv("PATH");
        const auto restore = qScopeGuard([&] {
            qputenv("PATH", oldPath);
            qunsetenv("LOSE");
            qunsetenv("AT");
            QFile::setPermissions(path("lose/at"), QFile::ReadOwner | QFile::WriteOwner | QFile::ExeOwner);
        });
        qputenv("PATH", QFile::encodeName(path("lose/bin")) + ':' + oldPath);
        const QString arc = path("lose/at/a.zip");
        const QStringList alone{QStringLiteral("a.zip")};
        auto jobFor = [](const QString &archive) {
            auto job = std::make_unique<ArchiveEditJob>(archive);
            job->setAutoDelete(false);
            return job;
        };
        auto ran = [](KJob *job) {
            QSignalSpy done(job, &KJob::result);
            job->start();
            return QTest::qWaitFor([&] { return done.size() == 1; }, 30000);
        };
        for (const bool several : {false, true}) {
            const QByteArray what = several ? "several changes" : "one change";
            qputenv("AT", several ? "second" : "first");
            auto changing = [&] {
                auto job = jobFor(arc);
                job->remove({QStringLiteral("one.txt")});
                if (several)
                    job->add(path("lose/src"), {QStringLiteral("three.txt")});
                return job;
            };
            QVERIFY(pack(QStringLiteral("zip"), alone.first()));
            const QByteArray was = read(arc);
            // the tool fails at its last step
            qputenv("LOSE", "fails");
            auto job = changing();
            QVERIFY(ran(job.get()));
            QVERIFY2(job->error() != 0, what);
            QVERIFY2(read(arc) == was, what);
            QVERIFY2(beside() == alone, qPrintable(beside().join(QLatin1Char(' '))));
            // cancelled when it had just finished its work
            qputenv("LOSE", "waits");
            QFile::remove(ready);
            job = changing();
            QSignalSpy done(job.get(), &KJob::result);
            job->start();
            QTRY_VERIFY_WITH_TIMEOUT(QFile::exists(ready), 30000);
            QVERIFY2(job->kill(KJob::EmitResult), what);
            QCOMPARE(done.size(), 1);
            QCOMPARE(job->error(), int(KJob::KilledJobError));
            QVERIFY2(read(arc) == was, what);
            QVERIFY2(beside() == alone, qPrintable(beside().join(QLatin1Char(' '))));
            // the new file can't take the archive's place (nor be removed: the folder became read-only)
            qputenv("LOSE", "refused");
            job = changing();
            QVERIFY(ran(job.get()));
            QVERIFY(QFile::setPermissions(path("lose/at"), QFile::ReadOwner | QFile::WriteOwner | QFile::ExeOwner));
            QVERIFY2(job->error() != 0, what);
            QVERIFY2(read(arc) == was, what);
            for (const QString &f : beside())
                if (f != alone.first())
                    QFile::remove(path("lose/at/") + f);
            // the archive was deleted meanwhile: it doesn't come back
            qputenv("LOSE", "gone");
            job = changing();
            QVERIFY(ran(job.get()));
            QVERIFY2(job->error() != 0, what);
            QVERIFY2(beside().isEmpty(), qPrintable(beside().join(QLatin1Char(' '))));
            qunsetenv("LOSE");
        }
        // one of the files to add can't be read: all or nothing
        QVERIFY(pack(QStringLiteral("zip"), alone.first()));
        QVERIFY(QFile::setPermissions(arc, QFile::ReadOwner | QFile::WriteOwner));
        const QByteArray was = read(arc);
        auto job = jobFor(arc);
        job->add(path("lose/src"), {QStringLiteral("three.txt"), QStringLiteral("no such file")});
        QVERIFY(ran(job.get()));
        QVERIFY(job->error() != 0);
        QVERIFY(read(arc) == was);
        QCOMPARE(beside(), alone);
        // and a change that works leaves who may read the archive as it was
        job = jobFor(arc);
        job->add(path("lose/src"), {QStringLiteral("three.txt")});
        QVERIFY(ran(job.get()));
        QVERIFY2(job->error() == 0, qPrintable(job->errorText()));
        QCOMPARE(entries(arc), (QStringList{QStringLiteral("one.txt"), QStringLiteral("three.txt"), QStringLiteral("two.txt")}));
        QCOMPARE(QFileInfo(arc).permissions() & (QFile::ReadGroup | QFile::ReadOther), QFile::Permissions());
        // a name that is as long as names can be
        const QString longest = QString(251, QLatin1Char('n')) + QStringLiteral(".zip");
        QVERIFY(pack(QStringLiteral("zip"), longest));
        job = jobFor(path("lose/at/") + longest);
        job->remove({QStringLiteral("one.txt")});
        job->add(path("lose/src"), {QStringLiteral("three.txt")});
        QVERIFY(ran(job.get()));
        QVERIFY2(job->error() == 0, qPrintable(job->errorText()));
        QCOMPARE(entries(path("lose/at/") + longest), (QStringList{QStringLiteral("three.txt"), QStringLiteral("two.txt")}));
        // 7z adds ".7z" to a name without an ending, and drops a dot at the end: the archive next door was changed
        for (const QString &name : {QStringLiteral("backup"), QStringLiteral("backup.")}) {
            const QString neighbour = name + (name.endsWith(QLatin1Char('.')) ? QStringLiteral("7z") : QStringLiteral(".7z"));
            for (const QString &f : beside())
                QFile::remove(path("lose/at/") + f);
            QVERIFY(pack(QStringLiteral("zip"), name));
            QVERIFY(pack(QStringLiteral("7z"), neighbour));
            const QByteArray next = read(path("lose/at/") + neighbour);
            job = jobFor(path("lose/at/") + name);
            job->remove({QStringLiteral("one.txt")});
            QVERIFY(ran(job.get()));
            QVERIFY2(job->error() == 0, qPrintable(job->errorText()));
            QVERIFY2(read(path("lose/at/") + neighbour) == next, qPrintable(name));
            QCOMPARE(entries(path("lose/at/") + name), QStringList{QStringLiteral("two.txt")});
            QCOMPARE(beside(), (QStringList{name, neighbour}));
        }
    }

    // an archive opened through a link: the real one is changed, and the link stays one
    void archiveEditThroughALink()
    {
        if (QStandardPaths::findExecutable(QStringLiteral("7z")).isEmpty())
            QSKIP("7z is not installed");
        write(path("alink/src/one.txt"), "1");
        write(path("alink/src/two.txt"), "2");
        QVERIFY(QDir().mkpath(path("alink/real")));
        QVERIFY(QDir().mkpath(path("alink/links")));
        QProcess p;
        p.setWorkingDirectory(path("alink/src"));
        p.start(QStringLiteral("7z"), {QStringLiteral("a"), QStringLiteral("-bso0"), QStringLiteral("-bsp0"), path("alink/real/a.zip"), QStringLiteral("one.txt"), QStringLiteral("two.txt")});
        QVERIFY(p.waitForFinished(30000));
        QVERIFY(QFile::setPermissions(path("alink/real/a.zip"), QFile::ReadOwner | QFile::WriteOwner));
        QVERIFY(QFile::link(path("alink/real/a.zip"), path("alink/links/far.zip")));
        QVERIFY(QFile::link(QStringLiteral("far.zip"), path("alink/links/near.zip"))); // a link to the link
        const auto run = [](ArchiveEditJob *job) {
            QSignalSpy done(job, &KJob::result);
            job->setAutoDelete(false);
            job->start();
            const bool ended = QTest::qWaitFor([&] { return done.size() == 1; }, 30000);
            return ended ? job->errorText() : QStringLiteral("no end");
        };
        ArchiveEditJob job(path("alink/links/near.zip"));
        job.remove({QStringLiteral("one.txt")});
        QCOMPARE(run(&job), QString());
        p.start(QStringLiteral("bsdtar"), {QStringLiteral("-tf"), path("alink/real/a.zip")});
        QVERIFY(p.waitForFinished(30000));
        QCOMPARE(p.readAllStandardOutput(), QByteArray("two.txt\n"));
        QCOMPARE(QFileInfo(path("alink/links/near.zip")).symLinkTarget(), path("alink/links/far.zip"));
        QCOMPARE(QFileInfo(path("alink/links/far.zip")).symLinkTarget(), path("alink/real/a.zip"));
        QCOMPARE(QDir(path("alink/links")).entryList(QDir::AllEntries | QDir::System | QDir::Hidden | QDir::NoDotAndDotDot).size(), 2);
        QCOMPARE(QDir(path("alink/real")).entryList(QDir::AllEntries | QDir::System | QDir::Hidden | QDir::NoDotAndDotDot).size(), 1);
        QCOMPARE(QFileInfo(path("alink/real/a.zip")).permissions() & (QFile::ReadGroup | QFile::ReadOther), QFile::Permissions());
        // it leads nowhere
        QVERIFY(QFile::remove(path("alink/real/a.zip")));
        ArchiveEditJob gone(path("alink/links/near.zip"));
        gone.remove({QStringLiteral("two.txt")});
        QVERIFY(!run(&gone).isEmpty());
        QVERIFY(QFileInfo(path("alink/links/near.zip")).isSymLink());
    }

    // what a crash in the middle of a change leaves is put right by the next start
    void unfinishedFilesAreCleanedUp()
    {
        const QString notes = QStandardPaths::writableLocation(QStandardPaths::StateLocation) + QStringLiteral("/unfinished");
        QDir(notes).removeRecursively(); // what earlier tests left on purpose
        const auto noted = [&] { return QDir(notes).entryList(QDir::Files); };
        // as if another run of the program had made the notes: it is gone, and so is its number
        const auto crashed = [&](const char *number) {
            const QString own = QString::number(QCoreApplication::applicationPid()) + QLatin1Char('-');
            for (const QString &n : noted())
                if (n.startsWith(own))
                    QVERIFY(QFile::rename(notes + QLatin1Char('/') + n, notes + QLatin1Char('/') + QLatin1String(number) + n.mid(own.size() - 1)));
        };
        const QString half = path("uf/.starfiles-edit-0000000a.zip"), full = path("uf/.starfiles-edit-0000000b.zip"), running = path("uf/.starfiles-edit-0000000c.zip");
        write(path("uf/a.zip"), "the archive");
        write(half, "half");
        write(half + QStringLiteral(".tmp"), "7z's own");
        Unfinished::add(half, path("uf/a.zip"));
        write(full, "whole");
        Unfinished::add(full, path("uf/b.zip")); // the drive had taken the old one away already
        Unfinished::whole(full);
        write(path("uf/important.txt"), "mine");
        Unfinished::add(path("uf/important.txt"), path("uf/a.zip")); // not a name of ours: never touched
        Unfinished::add(path("uf/away/.starfiles-edit-0000000d.zip"), path("uf/away/x.zip")); // a drive that isn't connected
        crashed("999999999");
        write(running, "at work");
        Unfinished::add(running, path("uf/a.zip"));
        QCOMPARE(noted().size(), 5);
        Unfinished::cleanUp();
        QCOMPARE(read(path("uf/a.zip")), QByteArray("the archive"));
        QCOMPARE(read(path("uf/b.zip")), QByteArray("whole"));
        QCOMPARE(read(path("uf/important.txt")), QByteArray("mine"));
        QStringList left = QDir(path("uf")).entryList(QDir::Files | QDir::Hidden, QDir::Name);
        QCOMPARE(left, (QStringList{QStringLiteral(".starfiles-edit-0000000c.zip"), QStringLiteral("a.zip"), QStringLiteral("b.zip"), QStringLiteral("important.txt")}));
        QCOMPARE(noted().size(), 2);
        Unfinished::done(running);
        QCOMPARE(noted().size(), 1); // the drive that is away
        write(path("uf/away/x.zip"), "x");
        write(path("uf/away/.starfiles-edit-0000000d.zip"), "half");
        Unfinished::cleanUp();
        QCOMPARE(QDir(path("uf/away")).entryList(QDir::Files | QDir::Hidden), QStringList{QStringLiteral("x.zip")});
        QVERIFY(noted().isEmpty());
    }

    void unfinishedWhileAnArchiveIsChanged()
    {
        if (QStandardPaths::findExecutable(QStringLiteral("7z")).isEmpty())
            QSKIP("7z is not installed");
        const QString notes = QStandardPaths::writableLocation(QStandardPaths::StateLocation) + QStringLiteral("/unfinished");
        QDir(notes).removeRecursively(); // what earlier tests left on purpose
        write(path("uw/one.txt"), "1");
        QProcess p;
        p.setWorkingDirectory(path("uw"));
        p.start(QStringLiteral("7z"), {QStringLiteral("a"), QStringLiteral("-bso0"), QStringLiteral("-bsp0"), path("uw/a.zip"), QStringLiteral("one.txt")});
        QVERIFY(p.waitForFinished(30000));
        for (const bool stopped : {false, true}) {
            auto *job = new ArchiveEditJob(path("uw/a.zip"));
            job->rename({QStringLiteral("one.txt"), QStringLiteral("two.txt")});
            QSignalSpy done(job, &KJob::result);
            job->start();
            QCOMPARE(QDir(notes).entryList(QDir::Files).size(), 1);
            if (stopped)
                job->kill(KJob::EmitResult);
            QTRY_COMPARE(done.size(), 1);
            QVERIFY(QDir(notes).entryList(QDir::Files).isEmpty());
        }
    }

    // Unpacking, packing and changing on a network drive: the same results, and what is stopped there ends by itself
    // and leaves nothing behind
    void archiveJobsOnShare()
    {
        if (!CompressJob::available(CompressJob::Zip))
            QSKIP("7z is not installed");
        qputenv("STARFILES_SHARE", QFile::encodeName(path("afar")));
        const auto unset = qScopeGuard([] { qunsetenv("STARFILES_SHARE"); });
        QByteArray text;
        for (int i = 0; i < 200000; ++i)
            text += QByteArray::number(i) + '\n';
        write(path("afar/in/nums.txt"), text);
        write(path("afar/in/sub/more.txt"), text + "more");
        write(path("afar/in/kept.txt"), "from the archive");
        const auto list = [this](const QString &dir) {
            return QDir(path(dir)).entryList(QDir::AllEntries | QDir::Hidden | QDir::System | QDir::NoDotAndDotDot, QDir::Name);
        };
        Opener opener;
        QSignalSpy packed(&opener, &Opener::compressFinished), unpacked(&opener, &Opener::extractFinished), listed(&opener, &Opener::archiveRead),
            pulled(&opener, &Opener::pulledOut), edited(&opener, &Opener::archiveEdited), asks(&opener, &Opener::archiveAddAsks), tested(&opener, &Opener::archiveTested);
        const QList<QUrl> items{url("afar/in/nums.txt"), url("afar/in/sub"), url("afar/in/kept.txt")};
        // packed, and once more under the same name
        opener.compress(items, QStringLiteral("a"), int(CompressJob::Zip), 1, QString(), 0);
        opener.compress(items, QStringLiteral("a"), int(CompressJob::Zip), 1, QString(), 0);
        QTRY_COMPARE_WITH_TIMEOUT(packed.size(), 2, 60000);
        QCOMPARE(int(packed.at(0).at(0).toBool()) + int(packed.at(1).at(0).toBool()), 1);
        QVERIFY(QFile::rename(path("afar/in/a.zip"), path("afar/a.zip")));
        // bsdtar can't read this kind: what it leaves behind goes before 7z tries
        QProcess pack;
        pack.setWorkingDirectory(path("afar/in"));
        pack.start(QStringLiteral("7z"), {QStringLiteral("a"), QStringLiteral("-tzip"), QStringLiteral("-mm=Deflate64"), QStringLiteral("-bso0"), QStringLiteral("-bsp0"), path("afar/win.zip"),
                                          QStringLiteral("nums.txt"), QStringLiteral("sub"), QStringLiteral("kept.txt")});
        QVERIFY(pack.waitForFinished(60000));
        for (const char *arc : {"a", "win"}) {
            const QString out = QStringLiteral("afar/out-") + QLatin1String(arc);
            write(path(out + QStringLiteral("/kept.txt")), "mine, older");
            QTest::qWait(60);
            unpacked.clear();
            opener.extractArchive(path(QStringLiteral("afar/%1.zip").arg(QLatin1String(arc))), path(out), false);
            QTRY_COMPARE_WITH_TIMEOUT(unpacked.size(), 1, 60000);
            QVERIFY2(unpacked.at(0).at(0).toBool(), qPrintable(unpacked.at(0).at(3).toString()));
            QVERIFY(read(path(out + QStringLiteral("/nums.txt"))) == text);
            QVERIFY(read(path(out + QStringLiteral("/sub/more.txt"))) == text + "more");
            QCOMPARE(read(path(out + QStringLiteral("/kept.txt"))), QByteArray("mine, older"));
        }
        // its window: something taken out, changed, taken out again; an item added over one that is there
        const QString zip = path("afar/a.zip");
        const auto pull = [&](const QString &inner) {
            pulled.clear();
            opener.pullOut(zip, {inner}, QStringLiteral("t"));
            const bool came = QTest::qWaitFor([&] { return pulled.size() == 1; }, 60000);
            const QList<QUrl> urls = came ? pulled.at(0).at(1).value<QList<QUrl>>() : QList<QUrl>();
            return urls.isEmpty() ? QByteArray("nothing came") : read(urls.first().toLocalFile());
        };
        opener.readArchive(zip);
        QTRY_COMPARE_WITH_TIMEOUT(listed.size(), 1, 30000);
        QCOMPARE(pull(QStringLiteral("kept.txt")), QByteArray("from the archive"));
        write(path("afar/new/kept.txt"), "FROM THE ARCHIVE"); // as long as the first one
        opener.archiveAdd(zip, QString(), {url("afar/new/kept.txt")}, false);
        QTRY_COMPARE_WITH_TIMEOUT(asks.size(), 1, 30000);
        QCOMPARE(edited.size(), 0);
        opener.archiveAdd(zip, QString(), {url("afar/new/kept.txt")}, true);
        QTRY_COMPARE_WITH_TIMEOUT(edited.size(), 1, 60000);
        QVERIFY2(edited.at(0).at(1).toBool(), qPrintable(edited.at(0).at(2).toString()));
        QTRY_COMPARE_WITH_TIMEOUT(listed.size(), 2, 30000);
        QCOMPARE(pull(QStringLiteral("kept.txt")), QByteArray("FROM THE ARCHIVE"));
        edited.clear();
        opener.archiveAdd(zip, QString(), {url("afar/not there")}, true);
        QTRY_COMPARE_WITH_TIMEOUT(edited.size(), 1, 60000);
        QVERIFY(!edited.at(0).at(1).toBool());
        opener.testArchive(zip);
        QTRY_COMPARE_WITH_TIMEOUT(tested.size(), 1, 60000);
        QVERIFY(tested.at(0).at(1).toBool());
        opener.forgetArchive(zip);

        // stopped in the middle
        QByteArray big(24 * 1024 * 1024, Qt::Uninitialized);
        quint32 x = 99;
        for (char &c : big) {
            x = x * 1664525u + 1013904223u;
            c = char(x >> 24);
        }
        write(path("afar/slow/big.bin"), big);
        const auto stop = [](KJob *job, const std::function<bool()> &underWay) {
            QSignalSpy done(job, &KJob::result);
            job->setAutoDelete(false);
            job->start();
            if (!QTest::qWaitFor([&] { return underWay() || !done.isEmpty(); }, 30000) || !done.isEmpty())
                return QStringLiteral("it was not stopped in the middle");
            job->kill(KJob::EmitResult);
            if (!QTest::qWaitFor([&] { return done.size() == 1; }, 30000))
                return QStringLiteral("it did not end");
            QTest::qWait(50);
            return done.size() == 1 && job->error() == KJob::KilledJobError ? QString() : QStringLiteral("error %1: %2").arg(job->error()).arg(job->errorText());
        };
        CompressJob packing({path("afar/slow")}, path("afar/stop.tar.xz"), CompressJob::TarXz);
        packing.setLevel(3);
        QCOMPARE(stop(&packing, [&] { return QFile::exists(path("afar/stop.tar.xz")); }), QString());
        QVERIFY(!QFile::exists(path("afar/stop.tar.xz")));
        CompressJob early({path("afar/slow")}, path("afar/stop.zip"), CompressJob::Zip);
        QCOMPARE(stop(&early, [] { return true; }), QString());
        QTest::qWait(300);
        QVERIFY(!QFile::exists(path("afar/stop.zip")));
        ArchiveEditJob changing(zip);
        const QByteArray was = read(zip);
        QStringList before = list(QStringLiteral("afar"));
        changing.add(path("afar/slow"), {QStringLiteral("big.bin")});
        QCOMPARE(stop(&changing, [&] { return list(QStringLiteral("afar")).size() > before.size(); }), QString());
        QCOMPARE(list(QStringLiteral("afar")), before);
        QVERIFY(read(zip) == was);
        QCOMPARE(QProcess::execute(QStringLiteral("7z"), {QStringLiteral("a"), QStringLiteral("-mx=9"), QStringLiteral("-bso0"), QStringLiteral("-bsp0"), path("afar/big.7z"), path("afar/slow")}), 0);
        QVERIFY(QDir().mkpath(path("afar/stopped")));
        ExtractJob unpacking(path("afar/big.7z"), path("afar/stopped"));
        QCOMPARE(stop(&unpacking, [] { return true; }), QString());
        QTest::qWait(300);
        QVERIFY(list(QStringLiteral("afar/stopped")).isEmpty());
        ExtractJob later(path("afar/big.7z"), path("afar/stopped"));
        QCOMPARE(stop(&later, [&] { return !list(QStringLiteral("afar/stopped")).isEmpty(); }), QString());
    }

    // STARFILES_TEST_SLOW: a folder on a drive that takes about 300 ms for every answer. Whatever is done with archives
    // there, the window goes on.
    void archivesOnASlowDriveDontHoldTheWindow()
    {
        const QString slow = qEnvironmentVariable("STARFILES_TEST_SLOW");
        if (slow.isEmpty())
            QSKIP("needs a slow drive");
        qputenv("STARFILES_SHARE", QFile::encodeName(slow));
        const auto unset = qScopeGuard([] { qunsetenv("STARFILES_SHARE"); });
        QElapsedTimer clock;
        qint64 last = 0, longest = 0;
        QTimer beat;
        connect(&beat, &QTimer::timeout, this, [&] {
            const qint64 now = clock.elapsed();
            longest = qMax(longest, now - last);
            last = now;
        });
        clock.start();
        beat.start(5);
        QStringList held;
        const auto during = [&](const char *what, const std::function<void()> &call, const std::function<bool()> &done) {
            longest = 0;
            last = clock.elapsed();
            call();
            const bool ended = QTest::qWaitFor(done, 120000);
            longest = qMax(longest, clock.elapsed() - last);
            qInfo("%s: %s, the window waited %lld ms at most", what, ended ? "ended" : "NO END", (long long)longest);
            if (longest > 150 || !ended)
                held << QString::fromLatin1(what);
        };
        const auto at = [&](const QString &name) { return slow + QLatin1Char('/') + name; };
        const auto far = [&](const QString &name) { return QUrl::fromLocalFile(at(name)); };
        write(at(QStringLiteral("in/one.txt")), "one");
        write(at(QStringLiteral("in/two.txt")), "two");
        auto opener = std::make_unique<Opener>();
        QSignalSpy packed(opener.get(), &Opener::compressFinished), unpacked(opener.get(), &Opener::extractFinished), listed(opener.get(), &Opener::archiveRead),
            pulled(opener.get(), &Opener::pulledOut), edited(opener.get(), &Opener::archiveEdited), tested(opener.get(), &Opener::archiveTested);
        const QString zip = at(QStringLiteral("in/a.zip"));
        during("packing", [&] { opener->compress({far(QStringLiteral("in/one.txt")), far(QStringLiteral("in/two.txt"))}, QStringLiteral("a"), int(CompressJob::Zip), 1, QString(), 0); }, [&] { return packed.size() == 1; });
        QVERIFY(packed.at(0).at(0).toBool());
        during("unpacking", [&] { opener->extractArchive(zip, at(QStringLiteral("out")), false); }, [&] { return unpacked.size() == 1; });
        QVERIFY(unpacked.at(0).at(0).toBool());
        during("opening", [&] { opener->readArchive(zip); }, [&] { return listed.size() == 1; });
        during("taking out", [&] { opener->pullOut(zip, {QStringLiteral("one.txt")}, QStringLiteral("t")); }, [&] { return pulled.size() == 1; });
        during("adding", [&] { opener->archiveAdd(zip, QString(), {far(QStringLiteral("in/two.txt"))}, true); }, [&] { return edited.size() == 1 && listed.size() == 2; });
        during("renaming", [&] { opener->archiveRename(zip, QStringLiteral("one.txt"), QStringLiteral("1.txt")); }, [&] { return edited.size() == 2 && listed.size() == 3; });
        during("testing", [&] { opener->testArchive(zip); }, [&] { return tested.size() == 1; });
        during("the menu", [&] { opener->extraActions({url("in/none.txt"), far(QStringLiteral("in/a.zip"))}, QString()); }, [] { return true; });
        for (const int wait : {0, 400, 1500}) {
            auto *job = new CompressJob({at(QStringLiteral("in/one.txt"))}, at(QStringLiteral("in/s%1.zip").arg(wait)), CompressJob::Zip);
            QSignalSpy done(job, &KJob::result);
            job->start();
            QTest::qWait(wait);
            during("stopping packing", [&] { job->kill(KJob::EmitResult); }, [&] { return done.size() == 1; });
            auto *out = new ExtractJob(zip, at(QStringLiteral("out")));
            QSignalSpy outDone(out, &KJob::result);
            out->start();
            QTest::qWait(wait);
            during("stopping unpacking", [&] { out->kill(KJob::EmitResult); }, [&] { return outDone.size() == 1; });
            auto *edit = new ArchiveEditJob(zip);
            edit->remove({QStringLiteral("two.txt")});
            QSignalSpy editDone(edit, &KJob::result);
            edit->start();
            QTest::qWait(wait);
            during("stopping a change", [&] { edit->kill(KJob::EmitResult); }, [&] { return editDone.size() == 1; });
        }
        QCOMPARE(held, QStringList());
    }

    // a name typed in a terminal is a file or folder there, whatever it looks like; addresses stay addresses
    void namesFromTheCommandLine()
    {
        const QString before = QDir::currentPath(), here = path("cl/");
        QVERIFY(QDir().mkpath(here) && QDir::setCurrent(here));
        const auto back = qScopeGuard([&] { QDir::setCurrent(before); });
        QCOMPARE(AppService::absolute({QStringLiteral("note.txt"), QStringLiteral("a:b"), QStringLiteral("./x/../y"), QStringLiteral("/etc"), QStringLiteral("~/Music"),
                                       QStringLiteral("trash:/"), QStringLiteral("file:///tmp"), QStringLiteral("smb://nas/x"), QStringLiteral("www.example.com")}),
                 (QStringList{here + QStringLiteral("note.txt"), here + QStringLiteral("a:b"), here + QStringLiteral("y"), QStringLiteral("/etc"), QStringLiteral("~/Music"),
                              QStringLiteral("trash:/"), QStringLiteral("file:///tmp"), QStringLiteral("smb://nas/x"), here + QStringLiteral("www.example.com")}));
    }

    // A change writes a new file, which knows nothing of the old one's tags: they are carried over, those of other apps
    // too. When that can't be done, nothing is changed.
    void archiveEditKeepsTheTags()
    {
        const QString real = QStandardPaths::findExecutable(QStringLiteral("7z"));
        if (real.isEmpty())
            QSKIP("7z is not installed");
        for (const char *f : {"one", "two", "three"})
            write(path(QStringLiteral("keep/src/%1.txt").arg(QLatin1String(f))), f);
        QVERIFY(QDir().mkpath(path("keep/at")));
        const QString arc = path("keep/at/a.zip");
        auto pack = [&] {
            QFile::remove(arc);
            QProcess p;
            p.setWorkingDirectory(path("keep/src"));
            p.start(real, {QStringLiteral("a"), QStringLiteral("-bso0"), QStringLiteral("-bsp0"), arc, QStringLiteral("one.txt"), QStringLiteral("two.txt")});
            return p.waitForFinished(30000) && p.exitCode() == 0;
        };
        auto read = [&] {
            QFile f(arc);
            return f.open(QIODevice::ReadOnly) ? f.readAll() : QByteArray("<unreadable>");
        };
        // answers with the error, if any
        auto change = [&](bool several) {
            ArchiveEditJob job(arc);
            job.setAutoDelete(false);
            job.remove({QStringLiteral("one.txt")});
            if (several)
                job.add(path("keep/src"), {QStringLiteral("three.txt")});
            QSignalSpy done(&job, &KJob::result);
            job.start();
            return QTest::qWaitFor([&] { return done.size() == 1; }, 30000) ? job.errorText() : QStringLiteral("no answer");
        };
        const QStringList tags{QStringLiteral("Work"), QStringLiteral("Red")};
        const QStringList alone{QStringLiteral("a.zip")};
        auto beside = [&] { return QDir(path("keep/at")).entryList(QDir::AllEntries | QDir::NoDotAndDotDot | QDir::Hidden); };
        for (const bool several : {false, true}) {
            QVERIFY(pack());
            if (const int err = Tags::writeTo(arc, tags); err == ENOTSUP || err == EOPNOTSUPP)
                QSKIP("this file system keeps no user extended attributes");
            const QByteArray was = read();
            QCOMPARE(change(several), QString());
            QVERIFY(read() != was);
            QCOMPARE(Tags::readFrom(arc), tags);
        }
        // one that may not be written itself: it takes no tags once it has the old one's permissions
        QVERIFY(pack());
        QCOMPARE(Tags::writeTo(arc, tags), 0);
        QVERIFY(QFile::setPermissions(arc, QFile::ReadOwner));
        QCOMPARE(change(false), QString());
        QCOMPARE(Tags::readFrom(arc), tags);
        QVERIFY(!(QFileInfo(arc).permissions() & QFile::WriteOwner));
        // one without tags gets none
        QVERIFY(pack());
        QCOMPARE(change(false), QString());
        int err = 0;
        QCOMPARE(Tags::readFrom(arc, &err), QStringList());
        QCOMPARE(err, ENODATA);
        // the new file refuses them (this stand-in for 7z leaves it read-only)
        write(path("keep/bin/7z"), "#!/bin/sh\n"
              "'" + QFile::encodeName(real) + "' \"$@\" || exit\n"
              "for a; do case $a in '-u!'*) chmod 444 \"${a#-u!}\";; esac; done\n");
        QVERIFY(QFile::setPermissions(path("keep/bin/7z"), QFile::ReadOwner | QFile::WriteOwner | QFile::ExeOwner));
        const QByteArray oldPath = qgetenv("PATH");
        const auto restore = qScopeGuard([&] { qputenv("PATH", oldPath); });
        qputenv("PATH", QFile::encodeName(path("keep/bin")) + ':' + oldPath);
        QVERIFY(pack());
        QCOMPARE(Tags::writeTo(arc, tags), 0);
        const QByteArray was = read();
        QVERIFY(!change(false).isEmpty());
        QVERIFY(read() == was);
        QCOMPARE(Tags::readFrom(arc), tags);
        QCOMPARE(beside(), alone);
    }

    // "Search everywhere": the name index is built from the drives it is told about, and a search reads it instead
    // of walking. Hidden things and what lies in caches and bins stay out; a file that is gone since the index was
    // built is no result.
    void nameIndexSearchEverywhere()
    {
        write(path("ix/a/docs/Report-Final.TXT"), "x");
        write(path("ix/a/docs/deep/x/REPORT2.md"), "x");
        write(path("ix/a/.hidden/report3.txt"), "x");
        write(path("ix/a/node_modules/pkg/report4.js"), "x");
        write(path("ix/a/music/song.mp3"), "x");
        write(path("ix/b/\u00dcber-Report.txt"), "x");
        write(path("ix/b/\u00fcber small.txt"), "x");
        for (int i = 0; i < 300; ++i) // enough folders that several walkers share the work
            write(path(QStringLiteral("ix/b/many/d%1/f%2.txt").arg(i / 10).arg(i)), "x");
        qputenv("STARFILES_INDEX_ROOTS", QFile::encodeName(path("ix/a")) + ':' + QFile::encodeName(path("ix/b")));
        const auto unset = qScopeGuard([] { qunsetenv("STARFILES_INDEX_ROOTS"); });
        const std::atomic_bool go{false};
        QCOMPARE(NameIndex::roots().size(), 2);
        QCOMPARE(NameIndex::builtAt(path("ix/a")), 0);
        NameIndex::refresh(0, false, go);
        QVERIFY(NameIndex::builtAt(path("ix/a")) > 0 && NameIndex::builtAt(path("ix/b")) > 0);
        auto search = [&](const QString &needle, bool hidden, int limit = 1000) {
            QStringList out;
            const int n = NameIndex::search(needle, hidden, limit, go, [&](const QByteArray &p) { out << QFile::decodeName(p).mid(path("ix/").size()); });
            if (n != out.size())
                out << QStringLiteral("<count %1>").arg(n);
            out.sort();
            return out;
        };
        QCOMPARE(search(QStringLiteral("report"), false),
                 (QStringList{QStringLiteral("a/docs/Report-Final.TXT"), QStringLiteral("a/docs/deep/x/REPORT2.md"), QStringLiteral("b/\u00dcber-Report.txt")}));
        QCOMPARE(search(QStringLiteral("REPort"), true),
                 (QStringList{QStringLiteral("a/.hidden/report3.txt"), QStringLiteral("a/docs/Report-Final.TXT"), QStringLiteral("a/docs/deep/x/REPORT2.md"),
                              QStringLiteral("b/\u00dcber-Report.txt")}));
        // a folder is found by its own name, once; what is inside a "node_modules" is not indexed, the folder is
        QCOMPARE(search(QStringLiteral("deep"), false), QStringList{QStringLiteral("a/docs/deep")});
        QCOMPARE(search(QStringLiteral("node_mod"), false), QStringList{QStringLiteral("a/node_modules")});
        QCOMPARE(search(QStringLiteral("report4"), true), QStringList());
        // letters beyond A-Z: as typed, all small or all capital
        QCOMPARE(search(QStringLiteral("\u00dcBER"), false), (QStringList{QStringLiteral("b/\u00dcber-Report.txt"), QStringLiteral("b/\u00fcber small.txt")}));
        QCOMPARE(search(QStringLiteral("f1"), false, 7).size(), 7); // no more than asked for
        QCOMPARE(search(QStringLiteral("f29"), false).size(), 11);  // f29, f290..f299
        QCOMPARE(search(QStringLiteral("a/docs"), false), QStringList()); // a name never holds a "/"
        // a drive with more hits than the limit doesn't keep the other one out: each gets its share
        qputenv("STARFILES_INDEX_ROOTS", QFile::encodeName(path("ix/b")) + ':' + QFile::encodeName(path("ix/a")));
        bool more = false;
        QStringList shared;
        QCOMPARE(NameIndex::search(QStringLiteral("t"), false, 4, go, [&](const QByteArray &p) { shared << QFile::decodeName(p).mid(path("ix/").size()); }, &more), 4);
        QVERIFY2(shared.filter(QRegularExpression(QStringLiteral("^a/"))).size() == 2 && shared.filter(QRegularExpression(QStringLiteral("^b/"))).size() == 2, qPrintable(shared.join(QLatin1Char(' '))));
        QVERIFY(more);
        more = false;
        NameIndex::search(QStringLiteral("song"), false, 4, go, [](const QByteArray &) {}, &more);
        QVERIFY(!more);
        qputenv("STARFILES_INDEX_ROOTS", QFile::encodeName(path("ix/a")) + ':' + QFile::encodeName(path("ix/b")));
        // through the file view: the folder shown is music, the results come from both drives
        DirModel dir;
        dir.open(url("ix/a/music"));
        QTRY_COMPARE(dir.rowCount(), 1);
        auto shown = [&] {
            QStringList out;
            for (int i = 0; i < dir.rowCount(); ++i)
                out << dir.data(dir.index(i), DirModel::UrlRole).toUrl().toLocalFile().mid(path("ix/").size());
            out.sort();
            return out;
        };
        QVERIFY(QFile::remove(path("ix/a/docs/deep/x/REPORT2.md"))); // gone, but still in the index
        dir.setEverywhere(true);
        dir.setFilter(QStringLiteral("report"));
        const QStringList want{QStringLiteral("a/docs/Report-Final.TXT"), QStringLiteral("b/\u00dcber-Report.txt")};
        QTRY_VERIFY2_WITH_TIMEOUT(shown() == want && !dir.searching(), qPrintable(shown().join(QLatin1Char(' '))), 20000);
        // the folder's own item is found too, and only once
        dir.setFilter(QStringLiteral("song"));
        QTRY_VERIFY2_WITH_TIMEOUT(shown() == QStringList{QStringLiteral("a/music/song.mp3")} && !dir.searching(), qPrintable(shown().join(QLatin1Char(' '))), 20000);
        // back to the plain search below the folder: nothing from elsewhere
        dir.setEverywhere(false);
        dir.setFilter(QStringLiteral("report"));
        QTest::qWait(600);
        QVERIFY2(shown().isEmpty() && !dir.searching(), qPrintable(shown().join(QLatin1Char(' '))));
    }

    void dirModelListsSortsFiltersAndSelects()
    {
        write(path("m/b.txt"), "bbbb");
        write(path("m/a10.txt"), "a");
        write(path("m/a2.txt"), "aa");
        write(path("m/.hidden"), "h");
        QDir().mkpath(path("m/zdir"));
        DirModel dir;
        dir.open(url("m"));
        QTRY_VERIFY(!dir.loading());
        QTRY_COMPARE(dir.rowCount(), 4); // hidden file not shown
        auto name = [&](int row) { return dir.data(dir.index(row), DirModel::NameRole).toString(); };
        QCOMPARE(name(0), QStringLiteral("zdir")); // folders first
        QCOMPARE(name(1), QStringLiteral("a2.txt")); // natural order: 2 before 10
        QCOMPARE(name(2), QStringLiteral("a10.txt"));
        QCOMPARE(name(3), QStringLiteral("b.txt"));
        dir.setShowHidden(true);
        QCOMPARE(dir.rowCount(), 5);
        dir.setShowHidden(false);
        dir.setFilter(QStringLiteral("a1"));
        QCOMPARE(dir.rowCount(), 1);
        dir.setFilter(QString());
        dir.setSortKey(DirModel::SortSize);
        QCOMPARE(name(1), QStringLiteral("a10.txt")); // smallest file first
        dir.setSortDescending(true);
        QCOMPARE(name(1), QStringLiteral("b.txt"));
        dir.selectRange(1, 2, false);
        QCOMPARE(dir.selectedCount(), 2);
        dir.toggle(1);
        QCOMPARE(dir.selectedCount(), 1);
        dir.invertSelection();
        QCOMPARE(dir.selectedCount(), 3);
        dir.clearSelection();
        QCOMPARE(dir.selectedCount(), 0);
        // history
        dir.open(url("m/zdir"));
        QVERIFY(dir.canBack());
        dir.back();
        QCOMPARE(dir.url(), url("m"));
        QVERIFY(dir.canForward());
    }

    // Files the list leaves out (hidden ones, and what the save window's type filter leaves out) change as often as
    // the others: a browser writes its unfinished download beside them. They are no rows, so nothing moves.
    void changesToFilesNotShown_data()
    {
        QTest::addColumn<int>("sortKey");
        QTest::newRow("by name") << int(DirModel::SortName);
        QTest::newRow("by date") << int(DirModel::SortDate);
        QTest::newRow("by size") << int(DirModel::SortSize);
        QTest::newRow("by type") << int(DirModel::SortType);
    }
    void changesToFilesNotShown()
    {
        QFETCH(int, sortKey);
        const QString d = QStringLiteral("unseen%1").arg(sortKey);
        for (const char *n : {"a.txt", "b.txt", "c.txt", "download.zip.part", ".state", ".zz"})
            write(path(d + QLatin1Char('/') + QLatin1String(n)), "x");
        for (const char *n : {"a.txt", "b.txt", "c.txt", "download.zip.part", ".state", ".zz"}) { // no date tells them apart
            QFile f(path(d + QLatin1Char('/') + QLatin1String(n)));
            QVERIFY(f.open(QIODevice::ReadWrite));
            QVERIFY(f.setFileTime(QDateTime(QDate(2026, 1, 2), QTime(3, 4)), QFileDevice::FileModificationTime));
        }
        DirModel dir;
        dir.setSortKey(sortKey);
        dir.setTypeFilter({QStringLiteral("*.txt")}, {});
        dir.open(url(d));
        QTRY_COMPARE(dir.rowCount(), 3);
        QTest::qWait(500); // the folder watch is set up just after the listing
        const auto shown = [&] {
            QStringList l;
            for (int r = 0; r < dir.rowCount(); ++r)
                l << dir.data(dir.index(r), DirModel::NameRole).toString();
            l.sort();
            return l.join(QLatin1Char(' '));
        };
        const auto rights = [&](const char *n) { // a change that leaves size and date as they are
            return QFile::setPermissions(path(d + QLatin1Char('/') + QLatin1String(n)), QFile::ReadOwner | QFile::WriteOwner);
        };
        QVERIFY(rights("download.zip.part"));
        QVERIFY(rights(".state"));
        QTest::qWait(700);
        QCOMPARE(shown(), QStringLiteral("a.txt b.txt c.txt"));
        write(path(d + QStringLiteral("/download.zip.part")), "much more of it");
        write(path(d + QStringLiteral("/.state")), "more");
        QTest::qWait(700);
        QCOMPARE(shown(), QStringLiteral("a.txt b.txt c.txt"));
        // one goes away, one gets a name that is shown, and one that is shown gets a name that isn't
        QVERIFY(QFile::remove(path(d + QStringLiteral("/.zz"))));
        QVERIFY(QFile::rename(path(d + QStringLiteral("/download.zip.part")), path(d + QStringLiteral("/download.txt"))));
        QVERIFY(QFile::rename(path(d + QStringLiteral("/b.txt")), path(d + QStringLiteral("/.b.txt"))));
        QTRY_COMPARE(shown(), QStringLiteral("a.txt c.txt download.txt"));
        // sorted another way since the file was last shown
        dir.setTypeFilter({}, {});
        dir.setTypeFilter({QStringLiteral("*.txt")}, {});
        dir.setSortKey(sortKey == DirModel::SortType ? DirModel::SortName : DirModel::SortType);
        write(path(d + QStringLiteral("/.b.txt")), "changed");
        write(path(d + QStringLiteral("/new.part")), "new");
        QTest::qWait(700);
        QCOMPARE(shown(), QStringLiteral("a.txt c.txt download.txt"));
    }

    void dirModelFollowsChangesOnDisk()
    {
        QDir().mkpath(path("live"));
        write(path("live/one.txt"), "1");
        DirModel dir;
        dir.open(url("live"));
        QTRY_COMPARE(dir.rowCount(), 1);
        QTest::qWait(500); // the folder watch is set up just after the listing; a file made in that instant isn't an event
        write(path("live/two.txt"), "2");
        QTRY_COMPARE(dir.rowCount(), 2);
        QFile::remove(path("live/one.txt"));
        QTRY_COMPARE(dir.rowCount(), 1);
        // the folder's own item (KIO reports it when something inside changes) must not show up as a row
        QTest::qWait(1000);
        QCOMPARE(dir.rowCount(), 1);
        QCOMPARE(dir.data(dir.index(0), DirModel::NameRole).toString(), QStringLiteral("two.txt"));
    }

    void dirModelRenameOnDisk()
    {
        QDir().mkpath(path("ren"));
        write(path("ren/a.txt"), "1");
        write(path("ren/b.txt"), "2");
        write(path("ren/c.txt"), "3");
        DirModel dir;
        dir.open(url("ren"));
        QTRY_COMPARE(dir.rowCount(), 3);
        QTest::qWait(500);
        // the app's own rename (a KIO job): the list must keep 3 rows, each with its name, and grow no blank rows
        FileOps ops;
        ops.rename(url("ren/a.txt"), QStringLiteral("z.iso"));
        QTRY_VERIFY(ops.idle());
        QTest::qWait(1000);
        QCOMPARE(dir.rowCount(), 3);
        QStringList names;
        for (int i = 0; i < dir.rowCount(); ++i)
            names << dir.data(dir.index(i), DirModel::NameRole).toString();
        names.sort();
        QCOMPARE(names, (QStringList{QStringLiteral("b.txt"), QStringLiteral("c.txt"), QStringLiteral("z.iso")}));
    }

    void dirModelTypeFilterAndState()
    {
        write(path("tf/a.png"), "p");
        write(path("tf/b.jpg"), "j");
        write(path("tf/c.txt"), "t");
        QDir().mkpath(path("tf/folder"));
        DirModel dir;
        dir.open(url("tf"));
        QTRY_COMPARE(dir.rowCount(), 4);
        dir.setTypeFilter({QStringLiteral("*.png")}, {});
        QCOMPARE(dir.rowCount(), 2); // the folder stays, only the png of the files
        dir.setTypeFilter({}, {QStringLiteral("image/jpeg")});
        QCOMPARE(dir.rowCount(), 2); // by MIME type
        dir.setTypeFilter({}, {});
        QCOMPARE(dir.rowCount(), 4);
        dir.setFoldersOnly(true);
        QCOMPARE(dir.rowCount(), 1);
        dir.setFoldersOnly(false);
        // a tab's state: where it is and where back/forward lead
        dir.open(url("tf/folder"));
        const QVariantMap st = dir.saveState();
        DirModel other;
        other.restoreState(st);
        QCOMPARE(other.url(), url("tf/folder"));
        QVERIFY(other.canBack());
        other.back();
        QCOMPARE(other.url(), url("tf"));
    }

    void serviceMenusAndArchiveActions()
    {
        // a service menu that another program installed shows up for matching files
        const QString sm = QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation) + QStringLiteral("/kio/servicemenus");
        QDir().mkpath(sm);
        QFile f(sm + QStringLiteral("/test.desktop"));
        QVERIFY(f.open(QIODevice::WriteOnly));
        f.write("[Desktop Entry]\nType=Service\nMimeType=text/plain;\nActions=doIt;skipMe;\nX-KDE-ServiceTypes=KonqPopupMenu/Plugin\n\n"
                "[Desktop Action doIt]\nName=Do the test thing\nIcon=edit-copy\nExec=/bin/true %F\n\n"
                "[Desktop Action skipMe]\nName=Another one\nExec=/bin/true %F\n");
        f.close();
        write(path("sm/a.txt"), "x");
        write(path("sm/b.png"), "x");
        Opener opener;
        auto texts = [&](const QList<QUrl> &urls, const QString &mime) {
            QStringList t;
            for (const QVariant &v : opener.extraActions(urls, mime))
                t << v.toMap().value(QStringLiteral("text")).toString();
            return t;
        };
        const QStringList forText = texts({url("sm/a.txt")}, QStringLiteral("text/plain"));
        qDebug() << "actions for a text file:" << forText;
        QVERIFY(forText.contains(QStringLiteral("Do the test thing")));
        QVERIFY(forText.contains(QStringLiteral("Another one")));
        QVERIFY(!texts({url("sm/b.png")}, QStringLiteral("image/png")).contains(QStringLiteral("Do the test thing"))); // other types don't get it
        // archives get the extract entries, everything gets Compress
        if (!QStandardPaths::findExecutable(QStringLiteral("xarchiver")).isEmpty()) {
            write(path("sm/x.zip"), "PK");
            QProcess::execute(QStringLiteral("zip"), {QStringLiteral("-q"), path("sm/real.zip"), path("sm/a.txt")});
            const QStringList forZip = texts({url("sm/real.zip")}, QStringLiteral("application/zip"));
            qDebug() << "actions for a zip:" << forZip;
            QVERIFY(forZip.contains(QStringLiteral("Extract here")));
            QVERIFY(forZip.contains(QStringLiteral("Compress…")));
            QVERIFY(!forText.contains(QStringLiteral("Extract here")));
        }
    }

    void changePermissions()
    {
        write(path("perm/f.txt"), "x");
        QFile::setPermissions(path("perm/f.txt"), QFileDevice::ReadOwner | QFileDevice::WriteOwner);
        Opener opener;
        QCOMPARE(opener.permissionsOf(url("perm/f.txt")), 0600);
        QSignalSpy done(&opener, &Opener::permissionsChanged);
        opener.setPermissions(url("perm/f.txt"), 0750, false);
        QTRY_COMPARE(done.count(), 1);
        QVERIFY(done.first().first().toBool());
        QCOMPARE(opener.permissionsOf(url("perm/f.txt")), 0750);
        // a folder with everything inside
        write(path("perm/dir/sub/g.txt"), "x");
        QSignalSpy done2(&opener, &Opener::permissionsChanged);
        opener.setPermissions(url("perm/dir"), 0700, true);
        QTRY_COMPARE(done2.count(), 1);
        qDebug() << "recursive:" << QString::number(opener.permissionsOf(url("perm/dir/sub/g.txt")), 8) << QString::number(opener.permissionsOf(url("perm/dir/sub")), 8) << QString::number(opener.permissionsOf(url("perm/dir")), 8);
        // like chmod +X: folders get the new bits, files inside don't gain the run bit
        QCOMPARE(opener.permissionsOf(url("perm/dir/sub/g.txt")), 0600);
        QCOMPARE(opener.permissionsOf(url("perm/dir/sub")), 0700);
    }

    // colour tags go into user.xdg.tags and leave other tags (set by other apps) alone
    void tagsKeepOtherTags()
    {
        write(path("tg/a.txt"), "a");
        if (const int err = Tags::writeTo(path("tg/a.txt"), {QStringLiteral("Work")}); err == ENOTSUP || err == EOPNOTSUPP)
            QSKIP("this file system keeps no user extended attributes");
        Tags::instance()->setTag({url("tg/a.txt")}, QStringLiteral("Red"), true);
        QTRY_COMPARE(Tags::readFrom(path("tg/a.txt")), (QStringList{QStringLiteral("Work"), QStringLiteral("Red")}));
        Tags::instance()->setTag({url("tg/a.txt")}, QStringLiteral("Blue"), true);
        QTRY_COMPARE(Tags::readFrom(path("tg/a.txt")).size(), 3);
        Tags::instance()->setTag({url("tg/a.txt")}, QStringLiteral("Red"), false);
        QTRY_COMPARE(Tags::readFrom(path("tg/a.txt")), (QStringList{QStringLiteral("Work"), QStringLiteral("Blue")}));
        Tags::instance()->clearColours({url("tg/a.txt")});
        QTRY_COMPARE(Tags::readFrom(path("tg/a.txt")), QStringList{QStringLiteral("Work")});
        Tags::instance()->setTag({url("tg/a.txt")}, QStringLiteral("Work"), false);
        QTRY_VERIFY(Tags::readFrom(path("tg/a.txt")).isEmpty());
    }

    void dirModelTagFilter()
    {
        write(path("tagf/red.txt"), "r");
        write(path("tagf/plain.txt"), "p");
        write(path("tagf/blue.txt"), "b");
        if (const int err = Tags::writeTo(path("tagf/red.txt"), {QStringLiteral("Red")}); err == ENOTSUP || err == EOPNOTSUPP)
            QSKIP("this file system keeps no user extended attributes");
        Tags::writeTo(path("tagf/blue.txt"), {QStringLiteral("x"), QStringLiteral("Blue")});
        DirModel dir;
        dir.open(url("tagf"));
        QTRY_VERIFY(!dir.loading());
        QTRY_COMPARE(dir.rowCount(), 3);
        dir.setTagFilter(QStringLiteral("Red"));
        QTRY_COMPARE(dir.rowCount(), 1);
        QCOMPARE(dir.data(dir.index(0), DirModel::NameRole).toString(), QStringLiteral("red.txt"));
        dir.setTagFilter(QStringLiteral("Blue"));
        QTRY_COMPARE(dir.rowCount(), 1);
        QCOMPARE(dir.data(dir.index(0), DirModel::TagsRole).toStringList(), (QStringList{QStringLiteral("x"), QStringLiteral("Blue")}));
        dir.setTagFilter(QString());
        QTRY_COMPARE(dir.rowCount(), 3);
    }

    // Nakazora View steps through the pictures, videos and songs of the folder in the view's order; other files and folders are left out
    void dirModelLookList()
    {
        write(path("look/a.jpg"), "j");
        write(path("look/b.txt"), "t");
        write(path("look/c.mp4"), "v");
        write(path("look/d.png"), "p");
        write(path("look/e.mp3"), "s");
        QVERIFY(QDir().mkpath(path("look/f.jpg"))); // a folder named like a picture
        DirModel dir;
        dir.open(url("look"));
        QTRY_VERIFY(!dir.loading());
        QTRY_COMPARE(dir.rowCount(), 6);
        auto rowNamed = [&](const QString &name) {
            for (int r = 0; r < dir.rowCount(); ++r)
                if (dir.data(dir.index(r), DirModel::NameRole).toString() == name)
                    return r;
            return -1;
        };
        QVariantMap look = dir.lookList(rowNamed(QStringLiteral("d.png")), 2000);
        QStringList names;
        for (const QString &p : look.value(QStringLiteral("paths")).toStringList())
            names.append(p.section(QLatin1Char('/'), -1));
        QCOMPARE(names, (QStringList{QStringLiteral("a.jpg"), QStringLiteral("c.mp4"), QStringLiteral("d.png"), QStringLiteral("e.mp3")}));
        QCOMPARE(look.value(QStringLiteral("index")).toInt(), 2);
        QCOMPARE(look.value(QStringLiteral("paths")).toStringList().first(), path("look/a.jpg"));
        // at most `max`, kept around the chosen one
        look = dir.lookList(rowNamed(QStringLiteral("e.mp3")), 2);
        QCOMPARE(look.value(QStringLiteral("paths")).toStringList().size(), 2);
        QCOMPARE(look.value(QStringLiteral("index")).toInt(), 1);
        QVERIFY(look.value(QStringLiteral("paths")).toStringList().last().endsWith(QLatin1String("/e.mp3")));
        // a text file or a folder: nothing (the built-in quick look shows it)
        QVERIFY(dir.lookList(rowNamed(QStringLiteral("b.txt")), 2000).isEmpty());
        QVERIFY(dir.lookList(rowNamed(QStringLiteral("f.jpg")), 2000).isEmpty());
    }

    // a converted copy gets a free name and never replaces a file; a failed one leaves nothing behind
    void convertNeverOverwrites()
    {
        if (!ConvertJob::available(QStringLiteral("jpg")))
            QSKIP("ImageMagick is not installed");
        QDir().mkpath(path("conv"));
        QImage img(40, 30, QImage::Format_ARGB32);
        img.fill(QColor(200, 40, 40, 128));
        QVERIFY(img.save(path("conv/pic.png")));
        write(path("conv/pic (converted).jpg"), "keep me");
        QCOMPARE(ConvertJob::outputFor(path("conv/pic.png"), QStringLiteral("jpg")), path("conv/pic (converted 2).jpg"));
        const auto job = std::make_unique<ConvertJob>(QStringList{path("conv/pic.png")}, QStringLiteral("jpg"));
        job->setAutoDelete(false); // still asked for its error after its result
        QSignalSpy done(job.get(), &KJob::result);
        job->start();
        QTRY_COMPARE_WITH_TIMEOUT(done.count(), 1, 15000);
        QCOMPARE(job->error(), 0);
        QCOMPARE(QImage(path("conv/pic (converted 2).jpg")).size(), QSize(40, 30));
        QFile kept(path("conv/pic (converted).jpg"));
        QVERIFY(kept.open(QIODevice::ReadOnly));
        QCOMPARE(kept.readAll(), QByteArray("keep me"));
        // not a picture at all: an error naming the file, and no half-made copy
        write(path("conv/broken.png"), "not a picture");
        const auto bad = std::make_unique<ConvertJob>(QStringList{path("conv/broken.png")}, QStringLiteral("webp"));
        bad->setAutoDelete(false);
        QSignalSpy badDone(bad.get(), &KJob::result);
        bad->start();
        QTRY_COMPARE_WITH_TIMEOUT(badDone.count(), 1, 15000);
        QVERIFY(bad->error() != 0);
        QVERIFY(bad->errorText().contains(QLatin1String("broken.png")));
        QVERIFY(!QFileInfo::exists(path("conv/broken (converted).webp")));
    }

    // the treemap fills the area exactly, areas in proportion, nothing overlapping
    void treemapLayout()
    {
        const QList<double> sizes{6, 6, 4, 3, 2, 2, 1, 0};
        const QRectF area(0, 0, 600, 400);
        const QList<QRectF> rects = Treemap::layout(sizes, area);
        QCOMPARE(rects.size(), sizes.size());
        double sum = 0;
        for (int i = 0; i < 7; ++i) {
            QVERIFY(area.adjusted(-0.01, -0.01, 0.01, 0.01).contains(rects[i]));
            QVERIFY(qAbs(rects[i].width() * rects[i].height() - sizes[i] / 24.0 * 240000) < 1.0);
            sum += rects[i].width() * rects[i].height();
            for (int j = 0; j < i; ++j)
                QVERIFY(rects[i].intersected(rects[j]).width() * rects[i].intersected(rects[j]).height() < 0.01);
        }
        QVERIFY(qAbs(sum - 240000) < 1.0);
        QCOMPARE(rects[7].width() * rects[7].height(), 0.0);
        // squarified: the two biggest are not thin slivers
        QVERIFY(qMax(rects[0].width(), rects[0].height()) / qMin(rects[0].width(), rects[0].height()) < 3);
    }

    // sizes summed up the tree, a second name of a file once; copies found by content, a hard link is no copy
    void diskUsageAndDuplicates()
    {
        write(path("du/a/one.bin"), QByteArray(100000, 'a'));
        write(path("du/a/deep/two.bin"), QByteArray(300000, 'b'));
        write(path("du/b/copy-of-two.bin"), QByteArray(300000, 'b'));
        write(path("du/b/almost.bin"), QByteArray(299999, 'b') + "c"); // same size and start, other end
        write(path("du/c.txt"), "x");
        QVERIFY(::link(QFile::encodeName(path("du/a/one.bin")).constData(), QFile::encodeName(path("du/b/one-again.bin")).constData()) == 0);
        std::atomic_bool stop{false};
        auto tree = DiskUsage::scanTree(path("du"), stop);
        QVERIFY(tree);
        QCOMPARE(tree->files, qint64(5)); // one.bin's second name is not counted
        qint64 subtotal = 0;
        for (const auto &d : tree->dirs) {
            subtotal += d->size;
            // one.bin (100000) counts in a or in b, whichever the drive lists first
            if (d->name == QLatin1String("a"))
                QVERIFY(d->size >= 300000);
            if (d->name == QLatin1String("b"))
                QVERIFY(d->size >= 600000);
        }
        QVERIFY(subtotal >= 1000000 && subtotal < 1100000); // once, not twice
        QVERIFY(tree->size >= subtotal);
        qint64 wasted = 0;
        const QVariantList groups = DiskUsage::duplicates(path("du"), stop, &wasted);
        QCOMPARE(groups.size(), 1);
        const QVariantList files = groups[0].toMap().value(QStringLiteral("files")).toList();
        QCOMPARE(files.size(), 2);
        QStringList names;
        for (const QVariant &f : files)
            names.append(f.toMap().value(QStringLiteral("path")).toString().section(QLatin1Char('/'), -1));
        names.sort();
        QCOMPARE(names, (QStringList{QStringLiteral("copy-of-two.bin"), QStringLiteral("two.bin")}));
        QCOMPARE(wasted, qint64(300000));
        // checked again before the bin: a changed copy is left alone, the one kept is never sent
        DiskUsage usage;
        const QVariantMap first = files[0].toMap(), second = files[1].toMap();
        QSignalSpy checked(&usage, &DiskUsage::trashChecked);
        const QString goes = second.value(QStringLiteral("path")).toString(), keep = first.value(QStringLiteral("path")).toString();
        usage.checkBeforeTrash({QVariantMap{{QStringLiteral("path"), goes}, {QStringLiteral("size"), 300000}, {QStringLiteral("mtime"), second.value(QStringLiteral("mtime"))},
                                            {QStringLiteral("keep"), keep}, {QStringLiteral("keepMtime"), first.value(QStringLiteral("mtime"))}},
                                QVariantMap{{QStringLiteral("path"), keep}, {QStringLiteral("size"), 300000}, {QStringLiteral("mtime"), first.value(QStringLiteral("mtime"))},
                                            {QStringLiteral("keep"), keep}, {QStringLiteral("keepMtime"), first.value(QStringLiteral("mtime"))}}},
                               QStringLiteral("t1"));
        QTRY_COMPARE(checked.count(), 1);
        QCOMPARE(checked[0][1].value<QList<QUrl>>(), QList<QUrl>{QUrl::fromLocalFile(goes)});
        QCOMPARE(checked[0][2].toInt(), 1);
        write(goes, QByteArray(300001, 'b')); // changed since the search
        usage.checkBeforeTrash({QVariantMap{{QStringLiteral("path"), goes}, {QStringLiteral("size"), 300000}, {QStringLiteral("mtime"), second.value(QStringLiteral("mtime"))},
                                            {QStringLiteral("keep"), keep}, {QStringLiteral("keepMtime"), first.value(QStringLiteral("mtime"))}}},
                               QStringLiteral("t2"));
        QTRY_COMPARE(checked.count(), 2);
        QVERIFY(checked[1][1].value<QList<QUrl>>().isEmpty());
    }

    // full rows exactly as wide as the view, every picture at its own shape, the last row not stretched, a panorama alone
    void photoRows()
    {
        const QList<qreal> aspects{1.5, 0.67, 1.0, 1.78, 1.5, 0.75, 1.33, 7.0, 1.5, 1.0, 0.8};
        const qreal width = 900, height = 150, gap = 4;
        QList<QList<int>> lines;
        const QList<QRectF> r = PaintedPhotos::justify(aspects, width, height, gap, &lines);
        QCOMPARE(r.size(), aspects.size());
        QVERIFY(lines.size() >= 3);
        QList<int> seen;
        for (int li = 0; li < lines.size(); ++li) {
            const QList<int> &items = lines[li];
            const bool lastLine = li == lines.size() - 1;
            QCOMPARE(r[items.first()].x(), 0.0);
            for (int j = 0; j < items.size(); ++j) {
                const int k = items[j];
                seen.append(k);
                QCOMPARE(r[k].y(), r[items.first()].y());
                QCOMPARE(r[k].height(), r[items.first()].height());
                if (j > 0) {
                    QCOMPARE(r[k].x(), r[items[j - 1]].right() + gap);
                    QVERIFY(k > items[j - 1]); // left to right in their own order
                }
                // its shape kept to within the rounding of the height to whole pixels
                QVERIFY2(qAbs(r[k].width() - aspects[k] * r[k].height()) <= qMax(2.5, aspects[k] * 0.5 + 1), qPrintable(QString::number(k)));
            }
            if (!lastLine)
                QCOMPARE(r[items.last()].right(), width); // every full line reaches the right edge
            else {
                QCOMPARE(r[items.first()].height(), height);
                QVERIFY(r[items.last()].right() < width);
            }
            if (li > 0)
                QCOMPARE(r[items.first()].y(), r[lines[li - 1].first()].bottom() + gap);
        }
        std::sort(seen.begin(), seen.end());
        QCOMPARE(seen.size(), aspects.size());
        QCOMPARE(seen.last(), int(aspects.size()) - 1);
        // the 7:1 panorama has its line alone, as wide as the view
        bool alone = false;
        for (const QList<int> &items : std::as_const(lines))
            alone |= items == QList<int>{7};
        QVERIFY(alone);
        QCOMPARE(r[7].width(), width);
    }

    // a big folder followed by our own watch, its changes patched in, ends up listing exactly what a fresh listing
    // shows, in every order; a renamed selected file stays selected; too many changes at once fall back to a listing
    void watchedFolderMatchesFresh()
    {
        const QString dir = path("wf");
        QDir().mkpath(dir + "/sub");
        for (int i = 0; i < 300; ++i) {
            write(dir + QStringLiteral("/f%1.txt").arg(i, 3, 10, QLatin1Char('0')), QByteArray(i * 37 % 5000, 'x'));
            QFile f(dir + QStringLiteral("/f%1.txt").arg(i, 3, 10, QLatin1Char('0')));
            QVERIFY(f.open(QIODevice::ReadWrite));
            f.setFileTime(QDateTime::currentDateTime().addSecs(-(i * 7919 % 100000)), QFileDevice::FileModificationTime);
        }
        write(dir + "/.hidden", "h");
        QVERIFY(QFile::link(dir + "/f001.txt", dir + "/link-to-f001"));
        QVERIFY(QFile::link(dir + "/nowhere", dir + "/dead"));
        qputenv("STARFILES_BIG_FOLDER", "100");
        const auto rows = [](const DirModel &m) {
            QStringList out;
            for (int r = 0; r < m.rowCount(); ++r) {
                const QModelIndex i = m.index(r);
                out.append(QStringLiteral("%1|%2|%3|%4|%5|%6").arg(i.data(DirModel::NameRole).toString()).arg(i.data(DirModel::IsDirRole).toBool())
                               .arg(i.data(DirModel::SizeRole).toLongLong()).arg(i.data(DirModel::ModifiedRole).toDateTime().toSecsSinceEpoch())
                               .arg(i.data(DirModel::IsLinkRole).toBool()).arg(i.data(DirModel::HiddenRole).toBool()));
            }
            return out;
        };
        const auto fresh = [&](int key, bool desc) {
            qputenv("STARFILES_BIG_FOLDER", "1000000000"); // KIO's way, sorted here
            DirModel f;
            f.setShowHidden(true);
            f.setSortKey(key);
            f.setSortDescending(desc);
            f.open(QUrl::fromLocalFile(dir));
            [&] { QTRY_VERIFY_WITH_TIMEOUT(!f.loading() && !f.watching(), 10000); }();
            QTest::qWait(300);
            qputenv("STARFILES_BIG_FOLDER", "100");
            return rows(f);
        };
        DirModel m;
        m.setShowHidden(true);
        m.open(QUrl::fromLocalFile(dir));
        QTRY_VERIFY_WITH_TIMEOUT(!m.loading() && m.rowCount() == 304, 10000);
        QTRY_VERIFY_WITH_TIMEOUT(m.watching(), 5000);

        // a selected file renamed by another program keeps its selection
        const int sel = m.rowOf(QUrl::fromLocalFile(dir + "/f010.txt"));
        QVERIFY(sel >= 0);
        m.selectOnly(sel);
        QVERIFY(QFile::rename(dir + "/f010.txt", dir + "/renamed-010.txt"));
        QTRY_VERIFY_WITH_TIMEOUT(m.rowOf(QUrl::fromLocalFile(dir + "/renamed-010.txt")) >= 0, 5000);
        QVERIFY(m.isSelected(m.rowOf(QUrl::fromLocalFile(dir + "/renamed-010.txt"))));
        QCOMPARE(m.selectedCount(), 1);

        // a mixed burst: new, gone, renamed, grown, touched
        for (int i = 0; i < 40; ++i)
            write(dir + QStringLiteral("/new%1.dat").arg(i), QByteArray(i * 91, 'n'));
        for (int i = 20; i < 50; ++i)
            QVERIFY(QFile::remove(dir + QStringLiteral("/f%1.txt").arg(i, 3, 10, QLatin1Char('0'))));
        for (int i = 50; i < 90; ++i)
            QVERIFY(QFile::rename(dir + QStringLiteral("/f%1.txt").arg(i, 3, 10, QLatin1Char('0')), dir + QStringLiteral("/g%1.txt").arg(i)));
        for (int i = 100; i < 120; ++i) {
            QFile f(dir + QStringLiteral("/f%1.txt").arg(i, 3, 10, QLatin1Char('0')));
            QVERIFY(f.open(QIODevice::Append));
            f.write(QByteArray(777, 'y'));
        }
        for (int i = 120; i < 130; ++i) {
            QFile f(dir + QStringLiteral("/f%1.txt").arg(i, 3, 10, QLatin1Char('0')));
            QVERIFY(f.open(QIODevice::ReadWrite));
            f.setFileTime(QDateTime::currentDateTime().addDays(-400), QFileDevice::FileModificationTime);
        }
        QTRY_VERIFY_WITH_TIMEOUT(m.rowCount() == 304 + 40 - 30, 5000);
        QTest::qWait(500);
        QVERIFY(m.watching());
        for (int key : {DirModel::SortName, DirModel::SortDate, DirModel::SortSize, DirModel::SortType}) {
            for (bool desc : {false, true}) {
                m.setSortKey(key);
                m.setSortDescending(desc);
                QTest::qWait(400); // sorted on the thread (100 items count as big here)
                const QStringList want = fresh(key, desc);
                QCOMPARE(rows(m), want);
            }
        }
        // back to name order, then patched while sorted that way
        m.setSortKey(DirModel::SortName);
        m.setSortDescending(false);
        QTest::qWait(400);
        for (int i = 0; i < 10; ++i)
            write(dir + QStringLiteral("/late%1.txt").arg(i), "late");
        QTRY_VERIFY_WITH_TIMEOUT(m.rowCount() == 324, 5000);
        QCOMPARE(rows(m), fresh(DirModel::SortName, false));

        // more than a batch takes: one full listing instead, same result
        for (int i = 0; i < 400; ++i)
            write(dir + QStringLiteral("/burst%1").arg(i), "b");
        QTRY_VERIFY_WITH_TIMEOUT(m.rowCount() == 724, 10000);
        QTest::qWait(500);
        QCOMPARE(rows(m), fresh(DirModel::SortName, false));
        qunsetenv("STARFILES_BIG_FOLDER");
    }

    // the folder as our own reading shows it, next to KDE's lister on the same folder
    void ownListerMatchesKio_data()
    {
        QTest::addColumn<QUrl>("where");
        const QString d = path("own/all");
        write(d + "/plain.txt", "12345");
        write(d + "/picture.JPG", "x");
        write(d + "/no ending", "");
        write(d + "/a#b?c%20d&e.txt", "odd");
        write(d + "/two\nlines.txt", "nl");
        write(d + QString::fromUtf8("/\xd8\xb9\xd8\xb1\xd8\xa8\xd9\x8a \xe6\x97\xa5\xe6\x9c\xac.txt"), "utf8");
        write(d + "/.dot", "hidden");
        write(d + "/named-in-list.txt", "hidden by the list");
        write(d + "/.hidden", "named-in-list.txt\nnot-there.txt\n");
        write(d + "/folder/inside.txt", "1");
        write(d + "/file.with.folder.name.d/x", "1");
        QVERIFY(QDir().mkpath(d + "/locked"));
        QVERIFY(QFile::setPermissions(d + "/locked", QFileDevice::ReadOwner));
        QVERIFY(QFile::link(d + "/folder", d + "/to-folder"));
        QVERIFY(QFile::link(d + "/plain.txt", d + "/to-file"));
        QVERIFY(QFile::link(d + "/nowhere-at-all", d + "/dangling"));
        QVERIFY(QFile::link(d + "/loop", d + "/loop"));
        QCOMPARE(mkfifo(QFile::encodeName(d + "/pipe").constData(), 0600), 0);
        const QByteArray raw = QFile::encodeName(d) + "/not-utf8-\xff.txt";
        FILE *f = fopen(raw.constData(), "w");
        QVERIFY(f);
        fclose(f);
        QTest::newRow("folder") << QUrl::fromLocalFile(d);
        QTest::newRow("folder, slash at the end") << QUrl::fromLocalFile(d + "/");
        QTest::newRow("through a link") << QUrl::fromLocalFile(d + "/to-folder");
        QTest::newRow("/") << QUrl::fromLocalFile("/");
        QTest::newRow("/usr/share") << QUrl::fromLocalFile("/usr/share");
        QTest::newRow("/etc") << QUrl::fromLocalFile("/etc");
        // what isn't a folder of this computer comes from KIO's workers
        FileOps ops;
        write(path("own/bin/thrown.txt"), "away");
        write(path("own/bin/dir/thrown2.txt"), "away");
        ops.trash({url("own/bin/thrown.txt"), url("own/bin/dir")});
        QTRY_VERIFY_WITH_TIMEOUT(ops.idle(), 20000);
        QTest::newRow("trash") << QUrl("trash:/");
        QUrl binned = inBin(path("own/bin/dir"));
        QTest::newRow("folder in the trash") << binned;
        if (!QStandardPaths::findExecutable("bsdtar").isEmpty()) {
            QProcess::execute("bsdtar", {"-cf", path("own/t.tar"), "-C", d, "plain.txt", "folder", "a#b?c%20d&e.txt", ".dot", "to-file"});
            QTest::newRow("tar") << QUrl("tar:" + path("own/t.tar") + "/");
        }
    }

    void ownListerMatchesKio()
    {
        QFETCH(QUrl, where);
        KCoreDirLister kio;
        kio.setAutoErrorHandlingEnabled(false);
        kio.setShowHiddenFiles(true);
        QSignalSpy done(&kio, &KCoreDirLister::completed);
        kio.openUrl(where);
        QTRY_VERIFY_WITH_TIMEOUT(done.count() > 0, 20000);
        const auto line = [](const QString &name, const QUrl &u, const QString &p, bool dir, qint64 size, qint64 secs, bool link, bool hidden, const QString &origin) {
            return QStringLiteral("%1|%2|%3|dir %4|%5|%6|link %7|hidden %8|%9").arg(name, u.toString(QUrl::FullyEncoded), p).arg(dir)
                .arg(dir ? 0 : size).arg(secs).arg(link).arg(hidden).arg(origin);
        };
        QStringList theirs;
        for (const KFileItem &i : kio.items())
            theirs << line(i.text(), i.url(), i.localPath().isEmpty() ? i.url().toString() : i.localPath(), i.isDir(), qint64(i.size()),
                           i.time(KFileItem::ModificationTime).toSecsSinceEpoch(), i.isLink(), i.isHidden(),
                           where.scheme() == QLatin1String("trash") ? i.entry().stringValue(KIO::UDSEntry::UDS_EXTRA) : QString());
        DirModel m;
        m.setShowHidden(true);
        m.open(where);
        QTRY_VERIFY_WITH_TIMEOUT(!m.loading(), 20000);
        QStringList ours;
        for (int r = 0; r < m.rowCount(); ++r) {
            const QModelIndex i = m.index(r);
            const QUrl u = i.data(DirModel::UrlRole).toUrl();
            ours << line(i.data(DirModel::NameRole).toString(), u, i.data(DirModel::PathRole).toString(), i.data(DirModel::IsDirRole).toBool(),
                         i.data(DirModel::SizeRole).toLongLong(), i.data(DirModel::ModifiedRole).toDateTime().toSecsSinceEpoch(),
                         i.data(DirModel::IsLinkRole).toBool(), i.data(DirModel::HiddenRole).toBool(), i.data(DirModel::OriginRole).toString());
            QCOMPARE(m.urlAt(r), u);
            QCOMPARE(m.rowOf(u), r);
        }
        theirs.sort();
        ours.sort();
        QVERIFY(!ours.isEmpty());
        for (int k = 0; k < qMin(ours.size(), theirs.size()); ++k)
            QCOMPARE(ours.at(k), theirs.at(k));
        QCOMPARE(ours.size(), theirs.size());
    }

    void ownListerFollows()
    {
        const QString d = path("follow/here");
        for (const char *n : {"a.txt", "b.txt", "c.txt", "d.txt"})
            write(d + QLatin1Char('/') + QLatin1String(n), "1");
        const QByteArray raw = QFile::encodeName(d) + "/raw-\xff.txt";
        FILE *f = fopen(raw.constData(), "w");
        QVERIFY(f);
        fclose(f);
        DirModel m;
        QSignalSpy errors(&m, &DirModel::error);
        m.open(QUrl::fromLocalFile(d));
        QTRY_COMPARE(m.rowCount(), 5);
        const auto names = [&m] {
            QStringList out;
            for (int r = 0; r < m.rowCount(); ++r)
                out << m.index(r).data(DirModel::NameRole).toString();
            return out;
        };
        const auto row = [&](const char *n) { return m.rowOf(QUrl::fromLocalFile(d + QLatin1Char('/') + QLatin1String(n))); };
        QSignalSpy replaced(&m, &DirModel::listReplaced);

        // new, grown, gone
        write(d + "/e.txt", "1");
        QTRY_VERIFY(row("e.txt") >= 0);
        write(d + "/e.txt", "12345");
        QTRY_COMPARE(m.index(row("e.txt")).data(DirModel::SizeRole).toLongLong(), 5);
        QVERIFY(QFile::remove(d + "/e.txt"));
        QTRY_VERIFY(row("e.txt") < 0);

        // renamed twice within one batch, over a name that was there: the selection goes along, no name is left behind
        m.selectOnly(row("a.txt"));
        QCOMPARE(::rename(QFile::encodeName(d + "/a.txt").constData(), QFile::encodeName(d + "/b.txt").constData()), 0);
        QCOMPARE(::rename(QFile::encodeName(d + "/b.txt").constData(), QFile::encodeName(d + "/z.txt").constData()), 0);
        QTRY_VERIFY(row("z.txt") >= 0 && row("a.txt") < 0 && row("b.txt") < 0);
        QCOMPARE(m.selectedUrls(), QList<QUrl>{QUrl::fromLocalFile(d + "/z.txt")});

        // a name that isn't UTF-8 stays when it changes
        f = fopen(raw.constData(), "w");
        QVERIFY(f);
        fputs("more", f);
        fclose(f);
        const auto rawRow = [&] {
            for (int r = 0; r < m.rowCount(); ++r)
                if (m.index(r).data(DirModel::NameRole).toString().startsWith("raw-"))
                    return r;
            return -1;
        };
        QTRY_VERIFY(rawRow() >= 0 && m.index(rawRow()).data(DirModel::SizeRole).toLongLong() == 4);

        // read again: the selection and the rows stay as they are
        m.reload();
        QTest::qWait(300);
        QCOMPARE(m.selectedCount(), 1);
        QCOMPARE(replaced.count(), 0);

        // names listed in .hidden go and come back
        write(d + "/.hidden", "c.txt\n");
        QTRY_VERIFY(row("c.txt") < 0);
        QVERIFY(row("d.txt") >= 0);
        QVERIFY(QFile::remove(d + "/.hidden"));
        QTRY_VERIFY(row("c.txt") >= 0);

        // more at once than is looked at one by one
        for (int i = 0; i < 400; ++i)
            write(d + QStringLiteral("/many%1.txt").arg(i), "m");
        QTRY_COMPARE(m.rowCount(), 404);
        for (int i = 0; i < 400; ++i)
            QFile::remove(d + QStringLiteral("/many%1.txt").arg(i));
        QTRY_COMPARE(m.rowCount(), 4);
        QCOMPARE(m.selectedCount(), 1);

        // the folder is replaced by another of the same name, then goes away, then is back
        QVERIFY(QDir().rename(d, path("follow/before")));
        write(d + "/new.txt", "n");
        QTRY_VERIFY(names() == QStringList{"new.txt"} || errors.count() > 0);
        if (errors.count() > 0) // seen in the moment without a folder
            m.reload();
        QTRY_COMPARE(names(), QStringList{"new.txt"});
        errors.clear();
        QVERIFY(QDir(d).removeRecursively());
        QTRY_COMPARE(errors.count(), 1);
        QCOMPARE(m.rowCount(), 0);
        write(d + "/again.txt", "n");
        m.reload();
        QTRY_COMPARE(names(), QStringList{"again.txt"});
        write(d + "/again2.txt", "n");
        QTRY_COMPARE(m.rowCount(), 2);
    }

    // a folder that can't be read for a moment (a share that is down; here a link that leads to itself) is tried again
    // on its own, also after F5 said that it can't be read
    void ownListerRecovers()
    {
        const QString d = path("down/share");
        write(d + "/a.txt", "1");
        DirModel m;
        QSignalSpy errors(&m, &DirModel::error);
        m.open(QUrl::fromLocalFile(d));
        QTRY_COMPARE(m.rowCount(), 1);
        QVERIFY(QDir().rename(d, path("down/away")));
        QVERIFY(QFile::link(d, d)); // ELOOP
        QTest::qWait(400);
        QCOMPARE(m.rowCount(), 1);
        errors.clear();
        m.reload();
        QTRY_COMPARE(errors.count(), 1); // asked for: it says so
        QCOMPARE(m.rowCount(), 1);
        QVERIFY(QFile::remove(d));
        QVERIFY(QDir().rename(path("down/away"), d));
        write(d + "/b.txt", "2");
        QTRY_COMPARE_WITH_TIMEOUT(m.rowCount(), 2, 8000);
        QCOMPARE(errors.count(), 1);

        // the same when it can't be read at the first try
        QVERIFY(QDir().rename(d, path("down/away")));
        QVERIFY(QFile::link(d, d));
        DirWatch w;
        QSignalSpy failed(&w, &DirWatch::failed);
        QSignalSpy listed(&w, &DirWatch::listed);
        w.open(d);
        QTRY_COMPARE(failed.count(), 1);
        QVERIFY(QFile::remove(d));
        QVERIFY(QDir().rename(path("down/away"), d));
        QTRY_COMPARE_WITH_TIMEOUT(listed.count(), 1, 8000);
        QCOMPARE(listed.at(0).at(0).value<QList<FileItem>>().size(), 2);
        QCOMPARE(failed.count(), 1);
    }

    // a folder on a share is opened without asking the share first; one that turns out not to be there leaves
    // everything as it was
    void openOnShare()
    {
        qputenv("STARFILES_SHARE", QFile::encodeName(path("far")));
        const auto unset = qScopeGuard([] { qunsetenv("STARFILES_SHARE"); });
        write(path("near/n.txt"), "n");
        write(path("far/a.txt"), "a");
        QDir().mkpath(path("far/sub"));
        DirModel m;
        QSignalSpy errors(&m, &DirModel::error);
        m.open(url("near"));
        QTRY_VERIFY(!m.loading());
        m.open(url("far/sub"));
        QTRY_VERIFY(!m.loading());
        m.back();
        QTRY_VERIFY(!m.loading());
        QVERIFY(m.canForward() && !m.canBack());
        for (const char *no : {"far/not-there", "far/a.txt"}) {
            errors.clear();
            m.open(url(QLatin1String(no)));
            QCOMPARE(errors.count(), 0); // nothing was looked up here and now
            QTRY_COMPARE(errors.count(), 1);
            QCOMPARE(m.url(), url("near"));
            QTRY_COMPARE(m.rowCount(), 1);
            QVERIFY(m.canForward() && !m.canBack());
        }
        m.open(url("far"));
        QTRY_COMPARE(m.rowCount(), 2);
        QVERIFY(m.canBack());

        // new items and names there: looked up aside
        FileOps ops;
        QSignalSpy created(&ops, &FileOps::created);
        QSignalSpy failed(&ops, &FileOps::failed);
        ops.newFolder(url("far"), "sub");
        QVERIFY(!QFile::exists(path("far/sub (2)")));
        QTRY_COMPARE(created.count(), 1);
        QVERIFY(QFileInfo(path("far/sub (2)")).isDir());
        QTRY_VERIFY(ops.idle());
        QSignalSpy toast(&ops, &FileOps::toast);
        ops.newFile(url("far"), "a.txt");
        ops.newFile(url("far"), "a.txt"); // pressed again before the share answered: one file, and it says so
        QCOMPARE(toast.count(), 1);
        QTRY_COMPARE(created.count(), 2);
        QTest::qWait(300);
        QCOMPARE(created.count(), 2);
        QCOMPARE(failed.count(), 0);
        QCOMPARE(read(path("far/a.txt")), QByteArray("a"));
        ops.rename(url("far/a.txt"), "a (2).txt");
        QCOMPARE(failed.count(), 0);
        QTRY_COMPARE(failed.count(), 1);
        ops.rename(url("far/a.txt"), "z.txt");
        QTRY_COMPARE(created.count(), 3);
        QCOMPARE(read(path("far/z.txt")), QByteArray("a"));
    }

    // what the window asks about an item: answered at once for a disk of this computer, and for a share only when it
    // answers, without waiting for it
    void askWithoutWaiting()
    {
        qputenv("STARFILES_SHARE", QFile::encodeName(path("slow")));
        const auto unset = qScopeGuard([] { qunsetenv("STARFILES_SHARE"); });
        QTemporaryDir other;
        const QUrl near = QUrl::fromLocalFile(other.filePath(QStringLiteral("t.txt")));
        write(near.toLocalFile(), "near");
        write(path("slow/t.txt"), "far");
        write(path("slow/t.zip"), "taken");
        QVERIFY(QFile::setPermissions(path("slow/t.txt"), QFile::ReadOwner | QFile::WriteOwner));
        Opener opener;
        QJSEngine js;
        auto asker = std::make_unique<QObject>();
        QJSEngine::setObjectOwnership(asker.get(), QJSEngine::CppOwnership);
        js.newQObject(asker.get());
        js.globalObject().setProperty(QStringLiteral("got"), js.newArray());
        const QJSValue then = js.evaluate(QStringLiteral("(x => { got.push(x) })"));
        const auto count = [&] { return js.evaluate(QStringLiteral("got.length")).toInt(); };
        const auto last = [&](const char *what) { return js.evaluate(QStringLiteral("got[got.length - 1]") + QLatin1String(what)); };

        opener.look(near, asker.get(), then);
        QCOMPARE(count(), 1);
        QVERIFY(last(".exists").toBool() && last(".isFile").toBool());
        opener.look(url("slow/t.txt"), asker.get(), then);
        QCOMPARE(count(), 1);
        QTRY_COMPARE(count(), 2);
        QVERIFY(last(".isFile").toBool());
        opener.look(url("slow"), asker.get(), then);
        QTRY_COMPARE(count(), 3);
        QVERIFY(last(".exists").toBool() && !last(".isFile").toBool());
        opener.look(url("slow/none/x.txt"), asker.get(), then);
        QTRY_COMPARE(count(), 4);
        QVERIFY(!last(".exists").toBool() && !last(".folderExists").toBool());
        opener.look(url("slow/x.txt"), asker.get(), then);
        QTRY_COMPARE(count(), 5);
        QVERIFY(!last(".exists").toBool() && last(".folderExists").toBool());

        opener.details(url("slow/t.txt"), asker.get(), then);
        QCOMPARE(count(), 5);
        QTRY_COMPARE(count(), 6);
        QCOMPARE(last(".permBits").toInt(), 0600);
        QCOMPARE(last(".size").toInt(), 3);
        // the same words as for a disk of this computer
        QVERIFY(QFile::link(path("slow/t.txt"), path("slow/link.txt")));
        QDir().mkpath(path("slow/dir"));
        for (const char *what : {"slow/t.txt", "slow/link.txt", "slow/dir"}) {
            const int before = count();
            opener.details(url(QLatin1String(what)), asker.get(), then);
            QTRY_COMPARE(count(), before + 1);
            const QVariantMap far = last("").toVariant().toMap(), here = Opener::info(url(QLatin1String(what)));
            for (const char *key : {"name", "path", "isDir", "type", "iconName", "isLocal", "isTrash", "owner", "group", "permissions", "linkTarget"})
                QVERIFY2(far.value(QLatin1String(key)) == here.value(QLatin1String(key)),
                         qPrintable(QStringLiteral("%1 %2: %3 / %4").arg(QLatin1String(what), QLatin1String(key), far.value(QLatin1String(key)).toString(), here.value(QLatin1String(key)).toString())));
            QCOMPARE(far.value(QStringLiteral("size")).toLongLong(), here.value(QStringLiteral("size")).toLongLong());
        }
        js.evaluate(QStringLiteral("got.length = 6"));
        opener.startOfText(url("slow/t.txt"), 100, asker.get(), then);
        QTRY_COMPARE(count(), 7);
        QCOMPARE(last("").toString(), QStringLiteral("far"));
        opener.suggestArchiveName({url("slow/t.txt")}, QStringLiteral(".zip"), asker.get(), then);
        QTRY_COMPARE(count(), 8);
        QCOMPARE(last("").toString(), QStringLiteral("t (2)"));

        // new permissions, there too
        QSignalSpy changed(&opener, &Opener::permissionsChanged);
        opener.setPermissions(url("slow/t.txt"), 0640, false);
        QTRY_COMPARE(changed.count(), 1);
        QVERIFY(changed.at(0).at(0).toBool());
        QCOMPARE(Opener::permissionsOf(url("slow/t.txt")), 0640);

        // the window is gone when the answer comes: nobody is told
        opener.look(url("slow/t.txt"), asker.get(), then);
        asker.reset();
        QTest::qWait(300);
        QCOMPARE(count(), 8);
    }

    // an archive on a share: its window gets the same facts, found while the list was read
    void archiveOnShare()
    {
        if (!CompressJob::available(CompressJob::Zip))
            QSKIP("7z is not installed");
        write(path("arcs/in/a.txt"), "aaaa");
        QVERIFY(QProcess::execute(QStringLiteral("7z"), {QStringLiteral("a"), QStringLiteral("-bso0"), QStringLiteral("-bsp0"), path("arcs/x.zip"), path("arcs/in/a.txt")}) == 0);
        const QString zip = path("arcs/x.zip");
        Opener opener;
        QSignalSpy read(&opener, &Opener::archiveRead);
        opener.readArchive(zip);
        QTRY_COMPARE(read.count(), 1);
        const QVariantMap here = opener.archiveInfo(zip);
        opener.forgetArchive(zip);

        qputenv("STARFILES_SHARE", QFile::encodeName(path("arcs")));
        const auto unset = qScopeGuard([] { qunsetenv("STARFILES_SHARE"); });
        QVERIFY(opener.extractsOnOpen(url("arcs/x.zip")));
        QVERIFY(!opener.extractsOnOpen(url("arcs/in/a.txt")));
        opener.readArchive(zip);
        QTRY_COMPARE(read.count(), 2);
        QVERIFY(opener.archiveEditable(zip));
        QCOMPARE(opener.archiveInfo(zip), here);
        opener.forgetArchive(zip);
        // closed before the share answered: nothing is read
        opener.readArchive(zip);
        opener.forgetArchive(zip);
        QTest::qWait(500);
        QCOMPARE(read.count(), 2);
        QSignalSpy listed(&opener, &Opener::archiveListed);
        opener.listArchive(zip);
        QTRY_COMPARE(listed.count(), 1);
        QCOMPARE(listed.at(0).at(2).toInt(), 1);
    }

private:
    // <dir>/two.zip with a.txt and b.txt
    QString zipOfTwo(const QString &dir)
    {
        write(path(dir + "/in/a.txt"), "aaaa");
        write(path(dir + "/in/b.txt"), "bbbb");
        const QString zip = path(dir + "/two.zip");
        QFile::remove(zip);
        QProcess::execute(QStringLiteral("bsdtar"), {QStringLiteral("-c"), QStringLiteral("-f"), zip, QStringLiteral("--format"), QStringLiteral("zip"), QStringLiteral("-C"), path(dir + "/in"), QStringLiteral("a.txt"), QStringLiteral("b.txt")});
        return zip;
    }
    // where the copy is; empty when it couldn't be taken out
    static QString takeOut(Opener &opener, const QString &zip, const QString &inner)
    {
        QSignalSpy pulled(&opener, &Opener::pulledOut);
        const auto ready = [&] { return opener.arcFiles(zip) && !opener.arcFiles(zip)->isEmpty(); };
        if (!QTest::qWaitFor(ready, 10000))
            return {};
        opener.pullOut(zip, {inner}, QStringLiteral("t"));
        if (!QTest::qWaitFor([&] { return pulled.size() == 1; }, 10000) || !pulled.at(0).at(2).toString().isEmpty())
            return {};
        return pulled.at(0).at(1).value<QList<QUrl>>().first().toLocalFile();
    }
    QStringList unpackedFolders(const QString &dir) const
    {
        return QDir(path(dir)).entryList({QStringLiteral(".starfiles-view-*")}, QDir::Dirs | QDir::Hidden);
    }

private Q_SLOTS:
    // What was taken out of an archive to be looked at is removed when its window closes
    void unpackedCopiesGoWithTheWindow_data()
    {
        QTest::addColumn<bool>("share");
        QTest::newRow("this PC") << false;
        QTest::newRow("a network drive") << true;
    }
    void unpackedCopiesGoWithTheWindow()
    {
        QFETCH(bool, share);
        const QString zip = zipOfTwo(QStringLiteral("unpacked"));
        if (share)
            qputenv("STARFILES_SHARE", QFile::encodeName(path("unpacked")));
        const auto unset = qScopeGuard([] { qunsetenv("STARFILES_SHARE"); });
        Opener opener;
        opener.readArchive(zip);
        opener.readArchive(zip); // in two windows
        const QString copy = takeOut(opener, zip, QStringLiteral("a.txt"));
        QCOMPARE(read(copy), QByteArray("aaaa"));
        opener.forgetArchive(zip);
        QTest::qWait(1500);
        QVERIFY(QFile::exists(copy)); // the other window still shows it
        opener.forgetArchive(zip);
        QTRY_VERIFY_WITH_TIMEOUT(unpackedFolders(QStringLiteral("unpacked")).isEmpty(), 8000);
        QVERIFY(QFile::exists(zip));

        // closed while a file is still being taken out
        opener.readArchive(zip);
        QSignalSpy pulled(&opener, &Opener::pulledOut);
        QSignalSpy listed(&opener, &Opener::archiveRead);
        QTRY_COMPARE(listed.size(), 1);
        opener.pullOut(zip, {QStringLiteral("b.txt")}, QStringLiteral("late"));
        opener.forgetArchive(zip);
        QTRY_COMPARE(pulled.size(), 1);
        QTRY_VERIFY_WITH_TIMEOUT(unpackedFolders(QStringLiteral("unpacked")).isEmpty(), 8000);
    }

    // ... unless something still reads from there: then it goes as soon as that is over, or when the app quits
    void unpackedCopiesStayWhileTheyAreUsed()
    {
        const QString dir = QStringLiteral("inuse");
        const QString zip = zipOfTwo(dir);
        const auto gone = [&] { return unpackedFolders(dir).isEmpty(); };
        const auto out = [&](Opener &opener) {
            opener.readArchive(zip);
            return takeOut(opener, zip, QStringLiteral("a.txt"));
        };
        {
            // a copy is running
            Opener opener;
            bool running = true;
            opener.setFileOps([&] { return running; }, {});
            QVERIFY(QFile::exists(out(opener)));
            opener.forgetArchive(zip);
            QTest::qWait(4000);
            QVERIFY(!gone());
            running = false;
            QTRY_VERIFY_WITH_TIMEOUT(gone(), 8000);
        }
        {
            // Nakazora View shows something from it
            StarViewStandIn viewer;
            viewer.shows = true;
            QDBusConnection bus = QDBusConnection::sessionBus();
            QVERIFY(bus.registerObject(QStringLiteral("/"), &viewer, QDBusConnection::ExportScriptableSlots));
            QVERIFY(bus.registerService(QStringLiteral("org.starfiles.StarView")));
            const auto undo = qScopeGuard([&] {
                bus.unregisterService(QStringLiteral("org.starfiles.StarView"));
                bus.unregisterObject(QStringLiteral("/"));
            });
            Opener opener;
            const QString copy = out(opener);
            opener.forgetArchive(zip);
            QTRY_COMPARE(viewer.asked, QFileInfo(copy).absolutePath());
            QTest::qWait(4000);
            QVERIFY(QFile::exists(copy));
            viewer.shows = false;
            QTRY_VERIFY_WITH_TIMEOUT(gone(), 8000);

            // a viewer that doesn't know the question (an older one that is still running) could be showing it
            bus.unregisterObject(QStringLiteral("/"));
            QVERIFY(QFile::exists(out(opener)));
            opener.forgetArchive(zip);
            QTest::qWait(4000);
            QVERIFY(!gone());
            bus.unregisterService(QStringLiteral("org.starfiles.StarView"));
            QTRY_VERIFY_WITH_TIMEOUT(gone(), 8000);
        }
        {
            // it was given to Nakazora View a moment ago, which isn't there yet
            Opener opener;
            const QString copy = out(opener);
            opener.lookWith({copy}, -1, QStringLiteral("t"));
            opener.forgetArchive(zip);
            QTest::qWait(4000);
            QVERIFY(QFile::exists(copy));
            QTRY_VERIFY_WITH_TIMEOUT(gone(), 20000);
        }
        {
            // the archive is opened again before that: what is there is used again, and what comes later is whole
            Opener opener;
            bool running = true;
            opener.setFileOps([&] { return running; }, {});
            const QString copy = out(opener);
            opener.forgetArchive(zip);
            QCOMPARE(out(opener), copy);
            running = false;
            QTest::qWait(4000);
            QVERIFY(QFile::exists(copy));
            for (int i = 0; i < 20; ++i) { // closed and opened at once: the old folder is on its way out
                opener.forgetArchive(zip);
                const QString next = out(opener);
                QTest::qWait(i * 5);
                QCOMPARE(read(next), QByteArray("aaaa"));
            }
            opener.forgetArchive(zip);
            QTRY_VERIFY_WITH_TIMEOUT(gone(), 8000);
        }
    }

    // Nobody can tell when another program is done with a file, and a file that was changed in there is somebody's work
    void unpackedCopiesStayUntilTheEnd_data()
    {
        QTest::addColumn<QString>("what");
        for (const char *what : {"changed", "a new file"})
            QTest::newRow(what) << QString::fromLatin1(what);
    }
    void unpackedCopiesStayUntilTheEnd()
    {
        QFETCH(QString, what);
        const QString zip = zipOfTwo(QStringLiteral("theend"));
        Opener opener;
        opener.readArchive(zip);
        const QString copy = takeOut(opener, zip, QStringLiteral("a.txt"));
        QVERIFY(QFile::exists(copy));
        QTest::qWait(1200);
        write(what == QLatin1String("changed") ? copy : QFileInfo(copy).absolutePath() + QStringLiteral("/mine.txt"), "mine");
        QVERIFY(QFile::exists(takeOut(opener, zip, QStringLiteral("b.txt")))); // more is taken out afterwards
        opener.forgetArchive(zip);
        QTest::qWait(5000);
        QCOMPARE(unpackedFolders(QStringLiteral("theend")).size(), 1);
        QVERIFY(QMetaObject::invokeMethod(qApp, "aboutToQuit", Qt::DirectConnection));
        QVERIFY(unpackedFolders(QStringLiteral("theend")).isEmpty());
    }

    // Dragged out: a program that takes the file asks where it is, and may read it much later
    void draggedOutOfAnArchive_data()
    {
        QTest::addColumn<bool>("asked");
        QTest::newRow("another program took it") << true;
        QTest::newRow("let go again") << false;
    }
    void draggedOutOfAnArchive()
    {
        QFETCH(bool, asked);
        const QString zip = zipOfTwo(QStringLiteral("dragged"));
        Opener opener;
        opener.readArchive(zip);
        const QByteArray list = QUrl::fromLocalFile(takeOut(opener, zip, QStringLiteral("a.txt"))).toEncoded();
        const std::unique_ptr<QMimeData> files(opener.filesToDrag(zip, QString::fromUtf8(list)));
        QCOMPARE(files->data(QStringLiteral("text/uri-list")).trimmed(), list); // Qt, while the drag starts
        QTest::qWait(50);
        if (asked)
            QCOMPARE(files->data(QStringLiteral("text/uri-list")).trimmed(), list);
        opener.forgetArchive(zip);
        if (asked) {
            QTest::qWait(4000);
            QCOMPARE(unpackedFolders(QStringLiteral("dragged")).size(), 1);
            QVERIFY(QMetaObject::invokeMethod(qApp, "aboutToQuit", Qt::DirectConnection));
        }
        QTRY_VERIFY_WITH_TIMEOUT(unpackedFolders(QStringLiteral("dragged")).isEmpty(), 8000);
    }

    // An archive in an archive is unpacked inside the folder of the outer one: what is used of it counts for the inner
    void unpackedFromAnInnerArchive()
    {
        const QString inner = zipOfTwo(QStringLiteral("nested/in")), outer = path(QStringLiteral("nested/outer.zip"));
        QCOMPARE(QProcess::execute(QStringLiteral("bsdtar"), {QStringLiteral("-c"), QStringLiteral("-f"), outer, QStringLiteral("--format"), QStringLiteral("zip"), QStringLiteral("-C"), path(QStringLiteral("nested/in")), QStringLiteral("two.zip")}), 0);
        for (int i = 0; i < 4; ++i) { // the order in which the archives are looked through is not always the same
            Opener opener;
            opener.readArchive(outer);
            const QString zip = takeOut(opener, outer, QStringLiteral("two.zip"));
            opener.readArchive(zip);
            const QString copy = takeOut(opener, zip, QStringLiteral("a.txt"));
            QVERIFY(copy.startsWith(QFileInfo(zip).absolutePath()));
            opener.lookWith({copy}, -1, QStringLiteral("t"));
            opener.forgetArchive(zip);
            QTest::qWait(1000);
            QVERIFY(QFile::exists(copy));
            QVERIFY(QMetaObject::invokeMethod(qApp, "aboutToQuit", Qt::DirectConnection));
            QVERIFY(unpackedFolders(QStringLiteral("nested")).isEmpty());
        }
    }

    // Two things asked for before a network drive answered the first: they share one folder
    void twoTakenOutAtOnce()
    {
        const QString zip = zipOfTwo(QStringLiteral("atonce"));
        qputenv("STARFILES_SHARE", QFile::encodeName(path("atonce")));
        const auto unset = qScopeGuard([] { qunsetenv("STARFILES_SHARE"); });
        Opener opener;
        opener.readArchive(zip);
        QTRY_VERIFY(opener.arcFiles(zip) && !opener.arcFiles(zip)->isEmpty());
        QSignalSpy pulled(&opener, &Opener::pulledOut);
        opener.pullOut(zip, {QStringLiteral("a.txt")}, QStringLiteral("1"));
        opener.pullOut(zip, {QStringLiteral("b.txt")}, QStringLiteral("2"));
        QTRY_COMPARE(pulled.size(), 2);
        QCOMPARE(unpackedFolders(QStringLiteral("atonce")).size(), 1);
        for (const auto &one : pulled)
            QVERIFY(QFile::exists(one.at(1).value<QList<QUrl>>().first().toLocalFile()));
        opener.forgetArchive(zip);
        QTRY_VERIFY_WITH_TIMEOUT(unpackedFolders(QStringLiteral("atonce")).isEmpty(), 8000);
    }

    // what Properties and quick look show at once of an item on a share, and where a window goes that has nothing to
    // go back to
    void knownFromTheList()
    {
        write(path("list/a.txt"), "abc");
        QDir().mkpath(path("list/sub"));
        DirModel m;
        m.open(url("list"));
        QTRY_COMPARE(m.rowCount(), 2);
        QVariantMap k = m.known(url("list/a.txt"));
        const QVariantMap real = Opener::info(url("list/a.txt"));
        for (const char *what : {"name", "path", "isDir", "type", "size", "iconName", "isLocal", "isTrash"})
            QCOMPARE(k.value(QLatin1String(what)), real.value(QLatin1String(what)));
        QCOMPARE(k.value("modified").toDateTime().toSecsSinceEpoch(), real.value("modified").toDateTime().toSecsSinceEpoch());
        QVERIFY(m.known(url("list/sub")).value("isDir").toBool());
        k = m.known(url("list"));
        QVERIFY(k.value("isDir").toBool());
        QCOMPARE(k.value("name").toString(), QStringLiteral("list"));
        QCOMPARE(m.known(url("elsewhere/b.txt")).value("name").toString(), QStringLiteral("b.txt"));

        qputenv("STARFILES_SHARE", QFile::encodeName(path("lost")));
        const auto unset = qScopeGuard([] { qunsetenv("STARFILES_SHARE"); });
        DirModel fresh;
        QSignalSpy errors(&fresh, &DirModel::error);
        fresh.open(url("lost/not-there"));
        QTRY_COMPARE(errors.count(), 1);
        QCOMPARE(fresh.url(), QUrl::fromLocalFile(QDir::homePath()));
    }

    // pins on a share: shown at once, and put right when the share answers
    void pinsOnShare()
    {
        write(path("pins/file.txt"), "x");
        write(path("pins/plain"), "x");
        QDir().mkpath(path("pins/folder"));
        qputenv("STARFILES_SHARE", QFile::encodeName(path("pins")));
        const auto unset = qScopeGuard([] { qunsetenv("STARFILES_SHARE"); });
        Places p;
        const QList<QUrl> urls{url("pins/file.txt"), url("pins/plain"), url("pins/folder"), url("pins/gone")};
        p.pin(urls);
        const auto unpin = qScopeGuard([&] { p.unpin(urls); });
        const auto row = [&](int i, int role) { return p.data(p.index(i), role).toBool(); };
        QVERIFY(row(3, Places::MountedRole)); // not known yet
        QVERIFY(!row(0, Places::IsDirRole) && row(2, Places::IsDirRole));
        QTRY_VERIFY(!row(3, Places::MountedRole));
        QVERIFY(row(0, Places::MountedRole) && row(1, Places::MountedRole) && row(2, Places::MountedRole));
        QVERIFY(!row(0, Places::IsDirRole) && !row(1, Places::IsDirRole) && row(2, Places::IsDirRole));
        p.refresh(); // what it said last is kept
        QVERIFY(!row(3, Places::MountedRole) && !row(1, Places::IsDirRole));
    }

    // copying to and from a share: the names are looked up aside, and settled as anywhere else
    void copyOnShare()
    {
        qputenv("STARFILES_SHARE", QFile::encodeName(path("box")));
        const auto unset = qScopeGuard([] { qunsetenv("STARFILES_SHARE"); });
        write(path("home/one/a.txt"), "1");
        write(path("home/two/a.txt"), "2");
        write(path("home/b.txt"), "b");
        write(path("box/a (copy).txt"), "there");
        write(path("box/b.txt"), "old");
        FileOps ops;
        QSignalSpy conflict(&ops, &FileOps::conflict);
        // nothing in the way
        write(path("home/plain.txt"), "p");
        ops.copyTo({url("home/plain.txt")}, url("box"));
        QVERIFY(!ops.idle());
        QTRY_VERIFY(ops.idle());
        QCOMPARE(read(path("box/plain.txt")), QByteArray("p"));
        QCOMPARE(conflict.count(), 0);
        // two of the same name: the second one's question shows the first; both are kept, under a name nobody has
        ops.copyTo({url("home/one/a.txt"), url("home/two/a.txt")}, url("box"));
        QTRY_COMPARE(conflict.count(), 1);
        QCOMPARE(conflict.at(0).at(0).toMap().value("dstSize").toLongLong(), 1);
        ops.resolveConflict(FileOps::KeepBoth, false);
        QTRY_VERIFY(ops.idle());
        QCOMPARE(read(path("box/a.txt")), QByteArray("1"));
        QCOMPARE(read(path("box/a (copy).txt")), QByteArray("there"));
        QCOMPARE(read(path("box/a (copy 2).txt")), QByteArray("2"));
        // a name that is taken: skipped, then replaced
        ops.copyTo({url("home/b.txt")}, url("box"));
        QTRY_COMPARE(conflict.count(), 2);
        QCOMPARE(conflict.at(1).at(0).toMap().value("dstSize").toLongLong(), 3);
        QCOMPARE(conflict.at(1).at(0).toMap().value("srcSize").toLongLong(), 1);
        ops.resolveConflict(FileOps::Skip, false);
        QTRY_VERIFY(ops.idle());
        QCOMPARE(read(path("box/b.txt")), QByteArray("old"));
        ops.copyTo({url("home/b.txt")}, url("box"));
        QTRY_COMPARE(conflict.count(), 3);
        ops.resolveConflict(FileOps::Replace, false);
        QTRY_VERIFY(ops.idle());
        QCOMPARE(read(path("box/b.txt")), QByteArray("b"));
        // into its own folder, next to it, several under one name, and back home
        ops.copyTo({url("box/plain.txt")}, url("box"));
        QTRY_COMPARE(read(path("box/plain (copy).txt")), QByteArray("p"));
        QTRY_VERIFY(ops.idle());
        ops.duplicate({url("box/plain.txt")});
        QTRY_COMPARE(read(path("box/plain (copy 2).txt")), QByteArray("p"));
        QTRY_VERIFY(ops.idle());
        ops.makeShortcuts({url("home/b.txt")}, url("box"));
        QTRY_VERIFY(QFileInfo(path("box/b (shortcut).txt")).isSymLink());
        QTRY_VERIFY(ops.idle());
        ops.renameMany({url("box/plain (copy).txt"), url("box/plain (copy 2).txt")}, url("box/plain (copy).txt"), QStringLiteral("many.txt"));
        QTRY_VERIFY(QFile::exists(path("box/many (1).txt")) && QFile::exists(path("box/many (2).txt")));
        QTRY_VERIFY(ops.idle());
        ops.drop({url("box/plain.txt")}, url("home/one"), 0); // the same drive: moved
        QTRY_COMPARE(read(path("home/one/plain.txt")), QByteArray("p"));
        QTRY_VERIFY(ops.idle());
        QVERIFY(!QFile::exists(path("box/plain.txt")));
        QCOMPARE(conflict.count(), 3);
    }

    // a remembered folder that can't be read this time doesn't pass for what is there now
    void rememberedFolderThatFails()
    {
        const QString d = path("slow/share");
        write(d + "/a.txt", "1");
        qputenv("STARFILES_SLOW_FOLDER", "0");
        const auto unset = qScopeGuard([] { qunsetenv("STARFILES_SLOW_FOLDER"); });
        write(path("slow/other/o.txt"), "o");
        DirModel m;
        QSignalSpy errors(&m, &DirModel::error);
        m.open(QUrl::fromLocalFile(d));
        QTRY_VERIFY(!m.loading());
        m.open(url("slow/other"));
        QTRY_VERIFY(!m.loading());
        QVERIFY(QDir().rename(d, path("slow/away")));
        QVERIFY(QFile::link(d, d));
        m.back();
        QCOMPARE(m.rowCount(), 1); // remembered
        QTRY_COMPARE(errors.count(), 1);
        QCOMPARE(m.rowCount(), 0);
        QVERIFY(QFile::remove(d));
        QVERIFY(QDir().rename(path("slow/away"), d));
        QTRY_COMPARE_WITH_TIMEOUT(m.rowCount(), 1, 8000);
    }

    // a second letter in the filter while the big list for the first one is still being sorted: the second one counts
    void filterWhileSorting()
    {
        qputenv("STARFILES_BIG_FOLDER", "1000");
        const auto unset = qScopeGuard([] { qunsetenv("STARFILES_BIG_FOLDER"); });
        // the first letter leaves out many (the list is replaced) or a few (its rows are taken out one by one)
        for (const int others : {100, 1000}) {
            const QString d = QStringLiteral("typing/%1/").arg(others);
            for (int i = 0; i < 3000; ++i)
                write(path(d + QStringLiteral("a%1.txt").arg(i)), "x");
            for (int i = 0; i < others; ++i)
                write(path(d + QStringLiteral("0%1.txt").arg(i)), "x");
            write(path(d + "ab.txt"), "x");
            DirModel m;
            m.open(url(d));
            QTRY_COMPARE(m.rowCount(), 3001 + others);
            QTest::qWait(200);
            m.setFilter("a");
            m.setFilter("ab");
            for (int i = 0; i < 60; ++i) { // all along: later the search through the subfolders makes the list anew
                QCOMPARE(m.rowCount(), 1);
                QTest::qWait(10);
            }
            m.setFilter("");
            QTRY_COMPARE(m.rowCount(), 3001 + others);
        }
    }

    // going from folder to folder while each is still being read: only the last one's items are shown
    void ownListerQuickSwitch()
    {
        for (int k = 0; k < 6; ++k)
            for (int i = 0; i < 300; ++i)
                write(path(QStringLiteral("quick/%1/f%1-%2").arg(k).arg(i)), "q");
        DirModel m;
        for (int round = 0; round < 20; ++round) {
            for (int k = 0; k < 6; ++k)
                m.open(url(QStringLiteral("quick/%1").arg(k)));
            QTRY_VERIFY(!m.loading());
            QCOMPARE(m.rowCount(), 300);
            for (int r = 0; r < 300; ++r)
                QVERIFY(m.index(r).data(DirModel::NameRole).toString().startsWith("f5-"));
        }
        // a model that goes away while its folder is being read
        for (int k = 0; k < 20; ++k) {
            DirModel gone;
            gone.open(QUrl::fromLocalFile("/usr/share"));
        }
    }

    void lrcParse()
    {
        const auto lines = Lrc::parse(QStringLiteral("[ar:Someone]\n[00:05.50]two\n[00:01]one\n[00:10.25][01:00.5]chorus\nno stamp\n[00:20.123] three \n"));
        QCOMPARE(lines.size(), 5);
        QCOMPARE(lines[0].text, QStringLiteral("one"));
        QCOMPARE(lines[0].time, 1.0);
        QCOMPARE(lines[1].time, 5.5);
        QCOMPARE(lines[2].text, QStringLiteral("chorus"));
        QCOMPARE(lines[2].time, 10.25);
        QCOMPARE(lines[3].text, QStringLiteral("three"));
        QVERIFY(qAbs(lines[3].time - 20.123) < 1e-9);
        QCOMPARE(lines[4].time, 60.5);
        QCOMPARE(Lrc::lineAt(lines, 0.5), -1);
        QCOMPARE(Lrc::lineAt(lines, 5.5), 1);
        QCOMPARE(Lrc::lineAt(lines, 15), 2);
        QCOMPARE(Lrc::lineAt(lines, 999), 4);
        // [offset:+500]: the words come half a second earlier
        const auto early = Lrc::parse(QStringLiteral("[offset:+500]\n[00:02.00]a\n[00:00.20]b\n"));
        QCOMPARE(early.size(), 2);
        QCOMPARE(early[0].time, 0.0);
        QCOMPARE(early[1].time, 1.5);
    }

    // apparent size of everything inside, a file with two names once, nothing from deeper folders left out
    void folderSizeCountsHardLinksOnce()
    {
        write(path("fs/one.bin"), QByteArray(1000, 'x'));
        write(path("fs/deep/two.bin"), QByteArray(2500, 'y'));
        QVERIFY(::link(QFile::encodeName(path("fs/deep/two.bin")).constData(), QFile::encodeName(path("fs/two-again.bin")).constData()) == 0);
        std::atomic_bool stop{false};
        QCOMPARE(FolderSizes::count(path("fs"), stop), qint64(3500));
        QCOMPARE(FolderSizes::count(path("fs/missing"), stop), qint64(-1));
        // asked through the cache: answered once counted, then known without counting
        QSignalSpy ready(FolderSizes::instance(), &FolderSizes::ready);
        FolderSizes::instance()->request({{path("fs"), 1}}, false);
        QTRY_COMPARE(ready.count(), 1);
        QCOMPARE(FolderSizes::instance()->lookup(path("fs")), qint64(3500));
        FolderSizes::instance()->request({{path("fs"), 1}}, false);
        QTest::qWait(200);
        QCOMPARE(ready.count(), 1);
    }

    void folderViewMemory()
    {
        Opener o;
        QVERIFY(o.folderView(url("fv")).isEmpty());
        o.setFolderView(url("fv/"), {{QStringLiteral("view"), QStringLiteral("list")}, {QStringLiteral("sort"), 2}});
        const QVariantMap m = o.folderView(url("fv"));
        QCOMPARE(m.value(QStringLiteral("view")).toString(), QStringLiteral("list"));
        QCOMPARE(m.value(QStringLiteral("sort")).toInt(), 2);
        QVERIFY(!m.contains(QStringLiteral("t")));
        o.forgetFolderViews();
        QVERIFY(o.folderView(url("fv")).isEmpty());
    }

    // KIO 6.33 serves a cached thumbnail without asking whether it is big enough, and then never makes a new one:
    // a tiny stale picture in the shared cache is stretched to the tile and stays blurry.
    void thumbStoreRedoesUndersizedCache()
    {
        write(path("tt/pic.jpg"), "");
        QImage blue(800, 600, QImage::Format_RGB32);
        blue.fill(Qt::blue);
        QVERIFY(blue.save(path("tt/pic.jpg"), "JPG", 95));
        const QUrl u = url("tt/pic.jpg");
        const QFileInfo fi(u.toLocalFile());
        const QString dir = QStandardPaths::writableLocation(QStandardPaths::GenericCacheLocation) + QStringLiteral("/thumbnails/normal/");
        QVERIFY(QDir().mkpath(dir));
        const QString name = QString::fromLatin1(QCryptographicHash::hash(u.toEncoded(QUrl::RemovePassword | QUrl::FullyEncoded), QCryptographicHash::Md5).toHex());
        QImage stale(16, 12, QImage::Format_RGB32);
        stale.fill(Qt::red);
        stale.setText(QStringLiteral("Thumb::URI"), QString::fromUtf8(u.toEncoded(QUrl::RemovePassword | QUrl::FullyEncoded)));
        stale.setText(QStringLiteral("Thumb::MTime"), QString::number(fi.lastModified().toSecsSinceEpoch()));
        stale.setText(QStringLiteral("Thumb::Size"), QString::number(fi.size()));
        QVERIFY(stale.save(dir + name + QStringLiteral(".png"), "PNG"));

        ThumbStore store;
        QSignalSpy ready(&store, &ThumbStore::ready);
        const ThumbStore::Key key{u, fi.lastModified().toMSecsSinceEpoch(), QSize(100, 100), false};
        QVERIFY(!store.get(key));
        const QImage *img = nullptr;
        QTRY_VERIFY_WITH_TIMEOUT((img = store.get(key)) != nullptr, 15000);
        QCOMPARE(img->size(), QSize(100, 75));
        const QColor c = img->pixelColor(50, 37);
        QVERIFY2(c.blue() > 200 && c.red() < 60, qPrintable(QStringLiteral("drawn from the stale cache: %1").arg(c.name())));
        // the shared cache holds a proper one now
        const QImage fresh(dir + name + QStringLiteral(".png"));
        QVERIFY2(qMax(fresh.width(), fresh.height()) >= 100, qPrintable(QStringLiteral("cache still %1x%2").arg(fresh.width()).arg(fresh.height())));

        // a picture that really is that small keeps its small thumbnail and is not asked for over and over
        QImage tiny(20, 15, QImage::Format_RGB32);
        tiny.fill(Qt::green);
        QVERIFY(tiny.save(path("tt/tiny.png"), "PNG"));
        const QUrl tu = url("tt/tiny.png");
        const ThumbStore::Key tkey{tu, QFileInfo(tu.toLocalFile()).lastModified().toMSecsSinceEpoch(), QSize(100, 100), false};
        QVERIFY(!store.get(tkey));
        const QImage *timg = nullptr;
        QTRY_VERIFY_WITH_TIMEOUT((timg = store.get(tkey)) != nullptr, 15000);
        QCOMPARE(timg->pixelColor(timg->width() / 2, timg->height() / 2), QColor(Qt::green));
    }

    // NTFS drives: read by a helper, once a day, and searched like the others. A search that waits for the fast drives
    // never waits for them.
    void slowDrivesAreSearchedToo()
    {
        write(path("sd/fast/near.txt"), "x");
        write(path("sd/slow/deep/farfile.txt"), "x");
        qputenv("STARFILES_INDEX_ROOTS", QFile::encodeName(path("sd/fast")));
        qputenv("STARFILES_INDEX_SLOW", QFile::encodeName(path("sd/slow")));
        write(path("sd/hold"), "");
        qputenv("STARFILES_INDEX_HOLD", QFile::encodeName(path("sd/hold")));
        const auto unset = qScopeGuard([] {
            for (const char *v : {"STARFILES_INDEX_ROOTS", "STARFILES_INDEX_SLOW", "STARFILES_INDEX_HOLD"})
                qunsetenv(v);
        });
        static const std::atomic_bool go{false};
        QCOMPARE(NameIndex::roots().size(), 2);
        QVERIFY(NameIndex::roots().last().slow);
        std::thread slow([] { NameIndex::refresh(0, true, go); });
        QTRY_VERIFY(NameIndex::builtAt(path("sd/fast")) > 0);
        QTest::qWait(300); // the slow drive's walk is under way (and held)
        const qint64 early = NameIndex::builtAt(path("sd/slow"));
        // let go after a while whatever happens: a search that does wait makes this fail, not hang
        std::thread letGo([hold = path("sd/hold")] { QThread::msleep(1500); QFile::remove(hold); });
        QElapsedTimer waited;
        waited.start();
        NameIndex::refresh(0, false, go);
        const qint64 ms = waited.elapsed();
        // a second window (or the app started again) meanwhile: the drive isn't read twice at the same time
        QProcess second;
        QElapsedTimer secondTook;
        secondTook.start();
        second.start(QCoreApplication::applicationFilePath(), {"--index-drive", path("sd/slow")});
        QVERIFY(second.waitForFinished(5000));
        const qint64 secondMs = secondTook.elapsed();
        letGo.join();
        slow.join();
        QCOMPARE(second.exitCode(), 0);
        QVERIFY2(secondMs < 1000, qPrintable(QString::number(secondMs)));
        QCOMPARE(early, 0);
        QVERIFY2(ms < 250, qPrintable(QStringLiteral("waited %1 ms for the slow drive").arg(ms)));
        const qint64 built = NameIndex::builtAt(path("sd/slow"));
        QVERIFY(built > 0);
        QTest::qWait(1100);
        NameIndex::refresh(0, true, go);
        QCOMPARE(NameIndex::builtAt(path("sd/slow")), built); // once a day is enough
        // the search in the window finds it, with nothing switched on
        DirModel dir;
        dir.open(url("sd/fast"));
        QTRY_VERIFY(!dir.loading());
        dir.setEverywhere(true);
        dir.setFilter(QStringLiteral("farfile"));
        QTRY_COMPARE_WITH_TIMEOUT(dir.rowCount(), 1, 5000);
        QCOMPARE(dir.urlAt(0), url("sd/slow/deep/farfile.txt"));
    }

    // A program's cache (marked by the file all of them use for it) is listed, what is inside isn't
    void indexLeavesCachesOut()
    {
        write(path("ct/caches/CACHEDIR.TAG"), "Signature: 8a477f597d28d172789f06886806bc55\n# made by a test");
        write(path("ct/caches/modules/inside-cache.txt"), "x");
        write(path("ct/notes/CACHEDIR.TAG"), "just a file with that name");
        write(path("ct/notes/sub/inside-notes.txt"), "x");
        qputenv("STARFILES_INDEX_ROOTS", QFile::encodeName(path("ct")));
        const auto unset = qScopeGuard([] { qunsetenv("STARFILES_INDEX_ROOTS"); });
        const std::atomic_bool go{false};
        NameIndex::refresh(0, false, go);
        auto hits = [&](const char *needle) { return NameIndex::search(QString::fromLatin1(needle), false, 10, go, [](const QByteArray &) {}); };
        QCOMPARE(hits("caches"), 1);
        QCOMPARE(hits("inside-cache"), 0);
        QCOMPARE(hits("inside-notes"), 1);
    }

    // The first search on a new installation starts the reading of the slow drives, without being told to
    void firstSearchReadsSlowDrives()
    {
        write(path("fs/fast/near.txt"), "x");
        write(path("fs/slow/later.txt"), "x");
        qputenv("STARFILES_INDEX_ROOTS", QFile::encodeName(path("fs/fast")));
        qputenv("STARFILES_INDEX_SLOW", QFile::encodeName(path("fs/slow")));
        const auto unset = qScopeGuard([] { qunsetenv("STARFILES_INDEX_ROOTS"); qunsetenv("STARFILES_INDEX_SLOW"); });
        DirModel dir;
        dir.open(url("fs/fast"));
        QTRY_VERIFY(!dir.loading());
        dir.setEverywhere(true);
        dir.setFilter(QStringLiteral("near"));
        QTRY_VERIFY_WITH_TIMEOUT(NameIndex::builtAt(path("fs/slow")) > 0, 10000);
    }

    // ---- our own recycle bin (trashbin.h)

    static QString homeBin() { return QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation) + QStringLiteral("/Trash"); }
    static QString drive(const QString &p = {}) { return qEnvironmentVariable("STARFILES_TEST_DRIVE") + QLatin1Char('/') + p; }
    static QString driveBin() { return drive(QStringLiteral(".Trash-%1").arg(getuid())); }
    static bool there(const QString &p) { return QFileInfo::exists(p) || QFileInfo(p).isSymLink(); }
    // the address of what is in the bin under this name
    static QUrl inBin(const QString &origin)
    {
        for (const TrashBin::Bin &b : TrashBin::bins())
            for (const FileItem &i : TrashBin::list(b))
                if (i.remote->origin == origin)
                    return i.url();
        return {};
    }

    // Another drive has a bin of its own: nothing is copied, KDE sees the same items at the same addresses
    void binOnAnotherDrive()
    {
        if (!qEnvironmentVariableIsSet("STARFILES_TEST_DRIVE"))
            QSKIP("start with tests/run.sh");
        FileOps ops;
        write(drive("a b/50% #1.txt"), "one");
        ops.trash({QUrl::fromLocalFile(drive("a b/50% #1.txt"))});
        QTRY_VERIFY(ops.idle());
        write(drive("a b/50% #1.txt"), "two");
        ops.trash({QUrl::fromLocalFile(drive("a b/50% #1.txt"))});
        QTRY_VERIFY(ops.idle());
        QCOMPARE(read(driveBin() + "/files/50% #1.txt"), QByteArray("one"));
        QCOMPARE(read(driveBin() + "/files/50% #1 (1).txt"), QByteArray("two"));
        QVERIFY(read(driveBin() + "/info/50% #1.txt.trashinfo").contains("\nPath=a%20b/50%25%20%231.txt\n"));
        QCOMPARE(QFileInfo(driveBin()).permissions() & (QFile::ReadGroup | QFile::ReadOther), QFile::Permissions());

        KIO::ListJob *job = KIO::listDir(QUrl("trash:/"), KIO::HideProgressInfo);
        QStringList theirs, ours;
        connect(job, &KIO::ListJob::entries, this, [&](KIO::Job *, const KIO::UDSEntryList &l) {
            for (const KIO::UDSEntry &e : l) {
                const KFileItem i(e, QUrl("trash:/"), true, true);
                if (i.localPath().startsWith(drive()))
                    theirs << i.url().toString() + '|' + i.localPath() + '|' + e.stringValue(KIO::UDSEntry::UDS_EXTRA) + '|' + e.stringValue(KIO::UDSEntry::UDS_EXTRA + 1);
            }
        });
        QVERIFY(job->exec());
        for (const TrashBin::Bin &b : TrashBin::bins())
            for (const FileItem &i : TrashBin::list(b))
                if (i.localPath().startsWith(drive()))
                    ours << i.url().toString() + '|' + i.localPath() + '|' + i.remote->origin + '|' + i.remote->deleted;
        theirs.sort();
        ours.sort();
        QCOMPARE(ours.size(), 2);
        QCOMPARE(ours, theirs);

        // one goes back (its folder is made again), the other finds its place taken and stays
        QVERIFY(QDir(drive("a b")).removeRecursively());
        QSignalSpy failed(&ops, &FileOps::failed);
        const QUrl first = QUrl(ours.at(0).section('|', 0, 0)), second = QUrl(ours.at(1).section('|', 0, 0));
        ops.restore({first});
        QTRY_VERIFY(ops.idle());
        QCOMPARE(failed.count(), 0);
        const QByteArray back = read(drive("a b/50% #1.txt"));
        QVERIFY(back == "one" || back == "two");
        ops.restore({second});
        QTRY_VERIFY(ops.idle());
        QCOMPARE(failed.count(), 1);
        QCOMPARE(read(drive("a b/50% #1.txt")), back);
        QCOMPARE(QDir(driveBin() + "/files").entryList(QDir::Files).size(), 1);
        QCOMPARE(QDir(driveBin() + "/info").entryList(QDir::Files).size(), 1);
        ops.remove({second});
        QTRY_VERIFY(ops.idle());
        QVERIFY(QDir(driveBin() + "/files").isEmpty());
        QVERIFY(QDir(driveBin() + "/info").isEmpty());
        QCOMPARE(read(drive("a b/50% #1.txt")), back);
    }

    // Deleting for good never leaves the bin: not through a link, not through an address with ".." in it
    void binDeletesOnlyWhatIsInIt()
    {
        FileOps ops;
        QSignalSpy failed(&ops, &FileOps::failed);
        write(path("sf/precious/keep.txt"), "keep");
        write(path("sf/folder/inner.txt"), "x");
        write(path("sf/folder/locked/file.txt"), "x");
        QVERIFY(QFile::link(path("sf/precious"), path("sf/folder/way out")));
        QVERIFY(QFile::link(path("sf/precious"), path("sf/link")));
        QFile::setPermissions(path("sf/folder/locked"), QFile::ReadOwner | QFile::ExeOwner);
        ops.trash({url("sf/folder"), url("sf/link")});
        QTRY_VERIFY(ops.idle());
        QCOMPARE(failed.count(), 0);
        QVERIFY(!there(path("sf/folder")) && !there(path("sf/link")));
        const QUrl folder = inBin(path("sf/folder")), link = inBin(path("sf/link"));
        QVERIFY(folder.isValid() && link.isValid());
        auto with = [](QUrl u, const QString &more) { u.setPath(u.path() + more); return u; };
        const QList<QUrl> bad{with(folder, "/way out/keep.txt"), with(folder, "/../../../precious"), QUrl("trash:/0-.."), QUrl("trash:/0-"), QUrl("trash:/"),
                              QUrl("trash:/0-../info"), QUrl("trash:/123456-x")};
        for (const QUrl &u : bad) {
            failed.clear();
            ops.remove({u});
            QTRY_VERIFY(ops.idle());
            QCOMPARE(failed.count(), 1);
        }
        QCOMPARE(read(path("sf/precious/keep.txt")), QByteArray("keep"));
        QVERIFY(inBin(path("sf/folder")).isValid());
        failed.clear();
        ops.remove({with(folder, "/inner.txt")}); // one item out of a binned folder
        QTRY_VERIFY(ops.idle());
        QVERIFY(!there(homeBin() + "/files/folder/inner.txt") && there(homeBin() + "/files/folder/locked/file.txt"));
        ops.remove({folder, link});
        QTRY_VERIFY(ops.idle());
        QCOMPARE(failed.count(), 0);
        QVERIFY(!inBin(path("sf/folder")).isValid() && !inBin(path("sf/link")).isValid());
        QVERIFY(!there(homeBin() + "/files/folder") && !there(homeBin() + "/files/link"));
        QCOMPARE(read(path("sf/precious/keep.txt")), QByteArray("keep"));
        // what is in the bin already doesn't go in again, and a folder that holds the bin stays
        write(homeBin() + "/files/loose.txt", "x");
        for (const QString &p : {homeBin() + "/files/loose.txt", homeBin(), QFileInfo(homeBin()).absolutePath()}) {
            failed.clear();
            ops.trash({QUrl::fromLocalFile(p)});
            QTRY_VERIFY(ops.idle());
            QCOMPARE(failed.count(), 1);
            QVERIFY(there(p));
        }
    }

    void binEmptyKeepsEverythingElse()
    {
        FileOps ops;
        write(path("em/precious/keep.txt"), "keep");
        write(path("em/folder/x.txt"), "x");
        QVERIFY(QFile::link(path("em/precious"), path("em/folder/link")));
        QVERIFY(QFile::link(path("em/precious"), path("em/link")));
        QList<QUrl> urls{url("em/folder"), url("em/link")};
        if (qEnvironmentVariableIsSet("STARFILES_TEST_DRIVE")) {
            write(drive("em/there.txt"), "x");
            write(drive("em/stays.txt"), "stays");
            urls << QUrl::fromLocalFile(drive("em/there.txt"));
        }
        ops.trash(urls);
        QTRY_VERIFY(ops.idle());
        KConfig rc("trashrc", KConfig::SimpleConfig);
        QCOMPARE(rc.group("Status").readEntry("Empty", true), false);
        ops.emptyTrash();
        QTRY_VERIFY(ops.idle());
        for (const TrashBin::Bin &b : TrashBin::bins()) {
            QVERIFY(QDir(b.dir + "/files").entryList(QDir::AllEntries | QDir::NoDotAndDotDot | QDir::Hidden | QDir::System).isEmpty());
            QVERIFY(QDir(b.dir + "/info").isEmpty());
        }
        QCOMPARE(read(path("em/precious/keep.txt")), QByteArray("keep"));
        if (urls.size() > 2)
            QCOMPARE(read(drive("em/stays.txt")), QByteArray("stays"));
        rc.reparseConfiguration();
        QCOMPARE(rc.group("Status").readEntry("Empty", false), true);
    }

    // The bin is shared with KDE's: either puts back what the other threw away
    void binSharedWithKde()
    {
        FileOps ops;
        write(path("kd/theirs.txt"), "theirs");
        write(path("kd/ours.txt"), "ours");
        QVERIFY(KIO::trash({url("kd/theirs.txt")}, KIO::HideProgressInfo)->exec());
        ops.trash({url("kd/ours.txt")});
        QTRY_VERIFY(ops.idle());
        const QUrl theirs = inBin(path("kd/theirs.txt")), ours = inBin(path("kd/ours.txt"));
        QVERIFY(theirs.isValid() && ours.isValid());
        ops.restore({theirs});
        QTRY_VERIFY(ops.idle());
        QVERIFY(KIO::restoreFromTrash({ours}, KIO::HideProgressInfo)->exec());
        QCOMPARE(read(path("kd/theirs.txt")), QByteArray("theirs"));
        QCOMPARE(read(path("kd/ours.txt")), QByteArray("ours"));
        QVERIFY(!inBin(path("kd/theirs.txt")).isValid() && !inBin(path("kd/ours.txt")).isValid());
    }

    // A place without a bin of its own (memory): said, and nothing happens to it. What came from another drive than the
    // one its bin is on is copied back
    void binAndPlacesWithoutOne()
    {
        QTemporaryDir memory("/dev/shm/starfiles-test-XXXXXX");
        QVERIFY(memory.isValid());
        const QString from = memory.filePath("note.txt");
        write(from, "memory");
        write(path("pw/with.txt"), "x");
        FileOps ops;
        QSignalSpy failed(&ops, &FileOps::failed);
        ops.trash({QUrl::fromLocalFile(from), url("pw/with.txt")});
        QTRY_VERIFY(ops.idle());
        QCOMPARE(failed.count(), 1);
        QVERIFY(failed.first().at(1).toString().contains("note.txt"));
        QCOMPARE(read(from), QByteArray("memory"));
        QVERIFY(!there(path("pw/with.txt"))); // the other one went
        QVERIFY(!there(memory.filePath(QStringLiteral(".Trash-%1").arg(getuid()))));

        if (!qEnvironmentVariableIsSet("STARFILES_TEST_DRIVE"))
            QSKIP("start with tests/run.sh");
        write(homeBin() + "/files/far.txt", "far");
        write(homeBin() + "/info/far.txt.trashinfo", ("[Trash Info]\nPath=" + drive("pw/far.txt") + "\nDeletionDate=2026-12-01T10:00:00\n").toUtf8());
        failed.clear();
        ops.restore({inBin(drive("pw/far.txt"))});
        QTRY_VERIFY(ops.idle() && there(drive("pw/far.txt")));
        QCOMPARE(failed.count(), 0);
        QCOMPARE(read(drive("pw/far.txt")), QByteArray("far"));
        QVERIFY(!there(homeBin() + "/info/far.txt.trashinfo") && !there(homeBin() + "/files/far.txt"));
    }

    // Undo goes back step by step, whether a step is the bin's or KIO's, and forward again in the same order
    void binUndoInOrder()
    {
        FileOps ops;
        write(path("uo/one.txt"), "1");
        write(path("uo/two.txt"), "2");
        auto settle = [&] { QTRY_VERIFY(ops.idle()); QTest::qWait(150); QTRY_VERIFY(ops.idle()); };
        ops.trash({url("uo/one.txt")});
        settle();
        ops.rename(url("uo/two.txt"), "second.txt");
        settle();
        ops.trash({url("uo/second.txt")});
        settle();
        const auto state = [&] { QStringList l = QDir(path("uo")).entryList(QDir::Files); l.sort(); return l.join(' '); };
        QCOMPARE(state(), QString());
        const QStringList back{"second.txt", "two.txt", "one.txt two.txt"};
        const QStringList again{"two.txt", "second.txt", ""};
        for (int round = 0; round < 2; ++round) {
            for (const QString &want : back) {
                QVERIFY(ops.canUndo());
                ops.undo();
                settle();
                QTRY_COMPARE(state(), want);
            }
            for (const QString &want : again) {
                QVERIFY(ops.canRedo());
                ops.redo();
                settle();
                QTRY_COMPARE(state(), want);
            }
            QVERIFY(!ops.canRedo());
        }
        ops.undo();
        settle();
        QTRY_COMPARE(state(), QString("second.txt"));
        QVERIFY(ops.canRedo());
        ops.newFolder(url("uo"), "fresh"); // something new: nothing to do again any more
        settle();
        QVERIFY(!ops.canRedo());
        // undoing never replaces what has the name by now
        ops.trash({url("uo/second.txt")});
        settle();
        write(path("uo/second.txt"), "newer");
        QSignalSpy failed(&ops, &FileOps::failed);
        ops.undo();
        settle();
        QCOMPARE(failed.count(), 1);
        QCOMPARE(read(path("uo/second.txt")), QByteArray("newer"));
        QVERIFY(inBin(path("uo/second.txt")).isValid());
    }

    // KDE's own bin programs that run now (they are started when something is asked of a trash: address)
    static QSet<QByteArray> kdeBinWorkers()
    {
        QSet<QByteArray> out;
        const QStringList all = QDir(QStringLiteral("/proc")).entryList(QDir::Dirs);
        for (const QString &pid : all) {
            QFile f(QStringLiteral("/proc/%1/cmdline").arg(pid));
            if (pid.at(0).isDigit() && f.open(QIODevice::ReadOnly) && f.readAll().contains("trash.so"))
                out.insert(pid.toLatin1());
        }
        return out;
    }

    // Out of the bin: moved (Ctrl: copied) under the name it had, the clash asked about with that name, undone and done again
    void binItemsAreTakenOut()
    {
        const QSet<QByteArray> workers = kdeBinWorkers();
        FileOps ops;
        QSignalSpy failed(&ops, &FileOps::failed), conflicts(&ops, &FileOps::conflict);
        const auto bin = [&](const QString &rel, const QByteArray &text) {
            write(path(rel), text);
            ops.trash({url(rel)});
            const bool gone = QTest::qWaitFor([&] { return ops.idle(); });
            return gone ? inBin(path(rel)) : QUrl();
        };
        // two of one name: the second lies in the bin under another
        const QUrl first = bin("bo/a.txt", "first");
        QVERIFY(!first.isEmpty());
        ops.trash({url("bo/none.txt")});
        QTRY_VERIFY(ops.idle());
        failed.clear();
        write(path("bo/sub/a.txt"), "second");
        ops.trash({url("bo/sub/a.txt")});
        QTRY_VERIFY(ops.idle());
        const QUrl second = inBin(path("bo/sub/a.txt"));
        const QString lies = TrashBin::pathOf(second);
        QCOMPARE(lies, homeBin() + "/files/a (1).txt");
        QCOMPARE(TrashBin::addressOf(lies), second);
        QCOMPARE(ops.realUrls({second, url("bo/x")}), (QList<QUrl>{QUrl::fromLocalFile(lies), url("bo/x")}));
        QDir().mkpath(path("bo/to"));

        // copied out
        ops.drop({second}, url("bo/to"), Qt::ControlModifier);
        QTRY_VERIFY(ops.idle());
        QCOMPARE(read(path("bo/to/a.txt")), QByteArray("second"));
        QVERIFY(there(lies));
        QVERIFY(QFile::remove(path("bo/to/a.txt")));
        // moved out, given as a drag gives it: as the file, for copying only
        ops.drop({QUrl::fromLocalFile(lies)}, url("bo/to"), Qt::ControlModifier);
        QTRY_VERIFY(ops.idle());
        QCOMPARE(read(path("bo/to/a.txt")), QByteArray("second"));
        QVERIFY(!there(lies) && !there(homeBin() + "/info/a (1).txt.trashinfo"));
        QVERIFY(ops.canUndo());
        ops.undo();
        QTRY_VERIFY(ops.idle());
        QVERIFY(!there(path("bo/to/a.txt")));
        QVERIFY(!inBin(path("bo/to/a.txt")).isEmpty());
        QVERIFY(ops.canRedo());
        ops.redo();
        QTRY_VERIFY(ops.idle());
        QCOMPARE(read(path("bo/to/a.txt")), QByteArray("second"));
        QVERIFY(inBin(path("bo/to/a.txt")).isEmpty());

        // the other one of that name: asked about under its real name
        QCOMPARE(conflicts.size(), 0);
        ops.drop({first}, url("bo/to"), 0);
        QTRY_COMPARE(conflicts.size(), 1);
        QCOMPARE(conflicts.at(0).at(0).toMap().value("name").toString(), QStringLiteral("a.txt"));
        QCOMPARE(conflicts.at(0).at(0).toMap().value("srcSize").toLongLong(), 5);
        ops.resolveConflict(FileOps::KeepBoth, false);
        QTRY_VERIFY(ops.idle());
        QCOMPARE(read(path("bo/to/a.txt")), QByteArray("second"));
        QCOMPARE(read(path("bo/to/a (copy).txt")), QByteArray("first"));
        const QUrl third = bin("bo/a.txt", "third");
        ops.moveTo({third}, url("bo/to"));
        QTRY_COMPARE(conflicts.size(), 2);
        ops.resolveConflict(FileOps::Replace, false);
        QTRY_VERIFY(ops.idle());
        QCOMPARE(read(path("bo/to/a.txt")), QByteArray("third"));
        QVERIFY(inBin(path("bo/a.txt")).isEmpty());

        // out of a folder in the bin: the folder stays there, with the note of where it came from
        write(path("bo/dir/in/deep.txt"), "deep");
        write(path("bo/dir/other.txt"), "other");
        ops.trash({url("bo/dir")});
        QTRY_VERIFY(ops.idle());
        QUrl deep = inBin(path("bo/dir"));
        deep.setPath(deep.path() + "/in/deep.txt");
        ops.cutToClipboard({deep});
        QCOMPARE(ops.cutUrls(), QStringList{deep.toString()});
        QCOMPARE(QGuiApplication::clipboard()->mimeData()->urls(), QList<QUrl>{QUrl::fromLocalFile(TrashBin::pathOf(deep))});
        ops.paste(url("bo/to"));
        QTRY_VERIFY(ops.idle());
        QCOMPARE(read(path("bo/to/deep.txt")), QByteArray("deep"));
        const QUrl dir = inBin(path("bo/dir"));
        QVERIFY(!dir.isEmpty() && !there(TrashBin::pathOf(deep)));
        // the whole folder
        ops.moveTo({dir}, url("bo/to"));
        QTRY_VERIFY(ops.idle());
        QCOMPARE(read(path("bo/to/dir/other.txt")), QByteArray("other"));
        QVERIFY(inBin(path("bo/dir")).isEmpty());

        // dropped onto the bin: thrown away; what is in it stays
        const QUrl stays = bin("bo/stays.txt", "stays");
        ops.drop({stays}, QUrl("trash:/"), 0);
        ops.drop({QUrl::fromLocalFile(TrashBin::pathOf(stays))}, QUrl("trash:/"), Qt::ControlModifier);
        QTRY_VERIFY(ops.idle());
        QCOMPARE(inBin(path("bo/stays.txt")), stays);
        write(path("bo/dropped.txt"), "dropped");
        ops.drop({url("bo/dropped.txt")}, QUrl("trash:/"), Qt::ControlModifier);
        QTRY_VERIFY(ops.idle());
        QVERIFY(!there(path("bo/dropped.txt")));
        QVERIFY(!inBin(path("bo/dropped.txt")).isEmpty());
        // it is gone from the bin meanwhile
        const QUrl gone = inBin(path("bo/dropped.txt"));
        ops.remove({gone});
        QTRY_VERIFY(ops.idle());
        ops.moveTo({gone}, url("bo/to"));
        QTRY_VERIFY(ops.idle());
        QVERIFY(!there(path("bo/to/dropped.txt")));

        if (qEnvironmentVariableIsSet("STARFILES_TEST_DRIVE")) {
            // to another drive, and from another drive's bin
            write(drive("bo/kept"), "x");
            ops.moveTo({stays}, QUrl::fromLocalFile(drive("bo")));
            QTRY_VERIFY(ops.idle());
            QCOMPARE(read(drive("bo/stays.txt")), QByteArray("stays"));
            QVERIFY(inBin(path("bo/stays.txt")).isEmpty() && !there(TrashBin::pathOf(stays)));
            QVERIFY(!there(homeBin() + "/info/stays.txt.trashinfo"));
            ops.trash({QUrl::fromLocalFile(drive("bo/stays.txt"))});
            QTRY_VERIFY(ops.idle());
            const QUrl far = inBin(drive("bo/stays.txt"));
            ops.drop({far}, url("bo/to"), 0);
            QTRY_VERIFY(ops.idle());
            QCOMPARE(read(path("bo/to/stays.txt")), QByteArray("stays"));
            QVERIFY(QDir(driveBin() + "/files").isEmpty() && QDir(driveBin() + "/info").isEmpty());
        }
        QCOMPARE(failed.size(), 0);
        QCOMPARE(kdeBinWorkers() - workers, QSet<QByteArray>());
    }

    // The sidebar's bin is full when any drive's is
    void binIconLooksAtEveryDrive()
    {
        if (!qEnvironmentVariableIsSet("STARFILES_TEST_DRIVE"))
            QSKIP("start with tests/run.sh");
        FileOps ops;
        ops.emptyTrash();
        QTRY_VERIFY(ops.idle());
        Places places;
        QTest::qWait(300);
        QVERIFY(!places.trashFull());
        write(drive("bi/one.txt"), "1");
        ops.trash({QUrl::fromLocalFile(drive("bi/one.txt"))});
        QTRY_VERIFY(ops.idle());
        QTRY_VERIFY(places.trashFull());
        {
            Places later; // one that starts with it full
            QTRY_VERIFY(later.trashFull());
        }
        // emptied by another program
        QVERIFY(QFile::remove(driveBin() + "/files/one.txt") && QFile::remove(driveBin() + "/info/one.txt.trashinfo"));
        QTRY_VERIFY(!places.trashFull());
        // a network drive's
        qputenv("STARFILES_BINS_NETWORK", qgetenv("STARFILES_TEST_DRIVE"));
        const auto unset = qScopeGuard([] { qunsetenv("STARFILES_BINS_NETWORK"); });
        write(drive("bi/two.txt"), "2");
        ops.trash({QUrl::fromLocalFile(drive("bi/two.txt"))});
        QTRY_VERIFY(places.trashFull());
        QTRY_VERIFY(ops.idle());
        ops.emptyTrash();
        QTRY_VERIFY(ops.idle());
        QTRY_VERIFY(!places.trashFull());
    }

    // The preview of a picture in the bin and the size of a folder there come without KDE's bin
    void binPreviewAndFolderSize()
    {
        const QSet<QByteArray> workers = kdeBinWorkers();
        write(path("bp/dir/a.txt"), "12345");
        write(path("bp/dir/sub/b.txt"), "678");
        QImage blue(800, 600, QImage::Format_RGB32);
        blue.fill(Qt::blue);
        QVERIFY(blue.save(path("bp/pic.jpg"), "JPG", 95));
        FileOps ops;
        ops.trash({url("bp/pic.jpg"), url("bp/dir")});
        QTRY_VERIFY(ops.idle());
        const QUrl pic = inBin(path("bp/pic.jpg"));
        ThumbStore store;
        const ThumbStore::Key key{pic, 1, QSize(100, 100), false};
        QVERIFY(!store.get(key));
        const QImage *img = nullptr;
        QTRY_VERIFY_WITH_TIMEOUT((img = store.get(key)) != nullptr, 15000);
        QCOMPARE(img->size(), QSize(100, 75));
        Opener opener;
        QSignalSpy sized(&opener, &Opener::dirSizeReady);
        const QUrl dir = inBin(path("bp/dir"));
        opener.measureFolder(dir);
        QTRY_VERIFY(!sized.isEmpty() && sized.last().at(4).toBool());
        QCOMPARE(sized.last().at(0).toUrl(), dir);
        QCOMPARE(sized.last().at(1).toLongLong(), 8);
        QCOMPARE(sized.last().at(2).toInt(), 2);
        QCOMPARE(kdeBinWorkers() - workers, QSet<QByteArray>());
        // (and it would have been seen)
        auto *job = KIO::listDir(QUrl("trash:/"), KIO::HideProgressInfo);
        QVERIFY(job->exec());
        QVERIFY(!kdeBinWorkers().isEmpty());
    }

    // A network drive that takes its time holds up neither the list nor the window, and what it has comes in later
    void binDoesNotWaitForNetworkDrives()
    {
        if (!qEnvironmentVariableIsSet("STARFILES_TEST_DRIVE"))
            QSKIP("start with tests/run.sh");
        FileOps ops;
        write(path("nw/near.txt"), "x");
        write(drive("nw/far.txt"), "x");
        ops.trash({url("nw/near.txt"), QUrl::fromLocalFile(drive("nw/far.txt"))});
        QTRY_VERIFY(ops.idle());
        write(path("nw/hold"), "");
        qputenv("STARFILES_BINS_NETWORK", qgetenv("STARFILES_TEST_DRIVE"));
        qputenv("STARFILES_BINS_HOLD", QFile::encodeName(path("nw/hold")));
        const auto unset = qScopeGuard([] { qunsetenv("STARFILES_BINS_NETWORK"); qunsetenv("STARFILES_BINS_HOLD"); });
        DirModel dir;
        const auto has = [&](const char *name) {
            for (int i = 0; i < dir.rowCount(); ++i)
                if (dir.data(dir.index(i), DirModel::NameRole).toString() == QLatin1String(name))
                    return true;
            return false;
        };
        dir.open(QUrl("trash:/"));
        QTRY_VERIFY_WITH_TIMEOUT(!dir.loading(), 1000);
        QTRY_VERIFY(has("near.txt"));
        QVERIFY(!has("far.txt"));
        QFile::remove(path("nw/hold"));
        QTRY_VERIFY(has("far.txt"));
        QVERIFY(has("near.txt"));
        // looked at again while it is slow once more: what it had stays in the list
        write(path("nw/hold"), "");
        dir.reload();
        QTest::qWait(300);
        QVERIFY(has("far.txt") && has("near.txt"));
        QFile::remove(path("nw/hold"));
        QTest::qWait(100);
        // deleted there: gone from the list, and it doesn't come back
        ops.remove({inBin(drive("nw/far.txt"))});
        QTRY_VERIFY(!has("far.txt"));
        QTest::qWait(500);
        QVERIFY(!has("far.txt"));
    }

    // The open bin follows what other programs do to it, and a binned folder can be looked into
    void binFollowsAndOpensFolders()
    {
        FileOps ops;
        write(path("fo/box/in/deep.txt"), "x");
        write(path("fo/box/.dot"), "x");
        ops.trash({url("fo/box")});
        QTRY_VERIFY(ops.idle());
        DirModel dir;
        dir.open(QUrl("trash:/"));
        QTRY_VERIFY(!dir.loading());
        const int before = dir.rowCount();
        // as a program without KDE does it: only files, no signal
        write(homeBin() + "/files/zen.txt", "x");
        write(homeBin() + "/info/zen.txt.trashinfo", "[Trash Info]\nPath=/somewhere/zen.txt\nDeletionDate=2026-12-01T10:00:00\n");
        QTRY_COMPARE(dir.rowCount(), before + 1);
        QFile::remove(homeBin() + "/files/zen.txt");
        QFile::remove(homeBin() + "/info/zen.txt.trashinfo");
        QTRY_COMPARE(dir.rowCount(), before);
        const QUrl box = inBin(path("fo/box"));
        dir.open(box);
        QTRY_VERIFY(!dir.loading());
        QCOMPARE(dir.rowCount(), 1);
        dir.setShowHidden(true);
        QTRY_COMPARE(dir.rowCount(), 2);
        QUrl in = box;
        in.setPath(in.path() + "/in");
        QVERIFY(dir.rowOf(in) >= 0);
        QCOMPARE(dir.data(dir.index(dir.rowOf(in)), DirModel::OriginRole).toString(), path("fo/box/in"));
        Opener opener;
        QUrl deep = in;
        deep.setPath(deep.path() + "/deep.txt");
        dir.open(in);
        QTRY_COMPARE(dir.rowCount(), 1);
        const QVariantMap about = opener.info(deep);
        QCOMPARE(about.value("path").toString(), path("fo/box/in/deep.txt"));
        QCOMPARE(about.value("size").toLongLong(), 1);
        QVERIFY(about.value("isTrash").toBool() && !about.value("isLocal").toBool());
        ops.restore({in}); // only a part of it goes back, to a folder that is made again
        QTRY_VERIFY(ops.idle());
        QVERIFY(there(path("fo/box/in/deep.txt")) && !there(path("fo/box/.dot")));
        QVERIFY(inBin(path("fo/box")).isValid());
    }

    void binLongAndOddNames()
    {
        FileOps ops;
        QSignalSpy failed(&ops, &FileOps::failed);
        const QString umlauts = QString(120, QChar(0xfc)) + ".tar.gz";
        const QStringList names{QString(255, 'n'), QString(250, 'm') + ".txt", umlauts, "line\nbreak.txt", " (1)", ".hidden", "a=b%20c", "-dash"};
        QList<QUrl> urls;
        for (const QString &n : names) {
            write(path("ln/") + n, n.toUtf8());
            urls << QUrl::fromLocalFile(path("ln/") + n);
        }
        ops.trash(urls);
        QTRY_VERIFY(ops.idle());
        QVERIFY2(failed.isEmpty(), failed.isEmpty() ? "" : qPrintable(failed.first().at(1).toString()));
        QVERIFY(QDir(path("ln")).isEmpty(QDir::AllEntries | QDir::Hidden | QDir::NoDotAndDotDot));
        ops.undo();
        QTRY_VERIFY(ops.idle());
        for (const QString &n : names)
            QCOMPARE(read(path("ln/") + n), n.toUtf8());
    }

    void trashListing()
    {
        FileOps ops;
        write(path("tl/listed.txt"), "x");
        ops.trash({url("tl/listed.txt")});
        QTRY_VERIFY(ops.idle());
        DirModel dir;
        dir.open(QUrl(QStringLiteral("trash:/")));
        QTRY_VERIFY(dir.isTrash());
        QTRY_VERIFY(dir.rowCount() >= 1);
        bool found = false;
        for (int i = 0; i < dir.rowCount(); ++i) {
            if (dir.data(dir.index(i), DirModel::NameRole).toString() == QLatin1String("listed.txt")) {
                found = true;
                qDebug() << "origin:" << dir.data(dir.index(i), DirModel::OriginRole) << "deleted:" << dir.data(dir.index(i), DirModel::DeletedRole);
            }
        }
        QVERIFY(found);
    }
};

int main(int argc, char **argv)
{
    QCoreApplication::setApplicationName(QStringLiteral("test_fileops")); // the helper below has no application object to name it
    if (int code = 0; NameIndex::ranAsHelper(argc, argv, &code)) // started by the search index for a slow drive
        return code;
    qputenv("QT_QPA_PLATFORM", "offscreen");
    QGuiApplication app(argc, argv);
    FileOpsTest t;
    return QTest::qExec(&t, argc, argv);
}

#include "test_fileops.moc"
