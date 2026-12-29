#include "fileops.h"
#include "dirwatch.h"

#include <KIO/CopyJob>
#include <KIO/DeleteJob>
#include <KIO/JobUiDelegateExtension>
#include <KIO/JobUiDelegateFactory>
#include <KJobUiDelegate>
#include <KIO/MkdirJob>
#include <KIO/StoredTransferJob>
#include <QClipboard>
#include <QDateTime>
#include <QDir>
#include <QFileInfo>
#include <QBuffer>
#include <QGuiApplication>
#include <QImage>
#include <QLocale>
#include <QMimeData>
#include <QMimeDatabase>
#include <QStorageInfo>
#include <algorithm>
#include <functional>
#include <memory>
#include <optional>

namespace {
// KIO's default delegate builds a widget dialog when a job meets something it wants to ask about (a file that
// appeared in the destination after our check, an unreadable folder...). This app has no QApplication, so that is
// a crash. These stand-ins ask nothing: such a job just fails with its error, which is shown in our own dialog.
class PlainDelegateFactory : public KIO::JobUiDelegateFactory
{
public:
    KJobUiDelegate *createDelegate() const override { return new KJobUiDelegate(KJobUiDelegate::AutoHandlingDisabled); }
    KJobUiDelegate *createDelegate(KJobUiDelegate::Flags, QWidget *) const override { return new KJobUiDelegate(KJobUiDelegate::AutoHandlingDisabled); }
};
class NoQuestions : public KIO::JobUiDelegateExtension
{
public:
    bool askDeleteConfirmation(const QList<QUrl> &, DeletionType, ConfirmationType) override { return true; } // the window asked already
};

// The undo manager asks a widget dialog when a copied file was changed since; there are no widgets here, so
// undoing goes ahead (the same answer the dialog's default button gives).
class QuietUndoUi : public KIO::FileUndoManager::UiInterface
{
public:
    bool copiedFileWasModified(const QUrl &, const QUrl &, const QDateTime &, const QDateTime &) override { return true; }
    void jobError(KIO::Job *job) override { qWarning() << "undo failed:" << job->errorString(); }
};

QUrl childUrl(const QUrl &dir, const QString &name)
{
    QUrl u = dir;
    u.setPath(QDir::cleanPath(dir.path() + QLatin1Char('/') + name));
    return u;
}

QString splitBase(const QString &name, bool isDir, QString *ext)
{
    ext->clear();
    if (isDir)
        return name;
    // keep ".tar.gz" together, otherwise the last suffix
    static const QStringList twoPart = {QStringLiteral(".tar.gz"), QStringLiteral(".tar.xz"), QStringLiteral(".tar.bz2"), QStringLiteral(".tar.zst")};
    for (const QString &s : twoPart) {
        if (name.endsWith(s, Qt::CaseInsensitive)) {
            *ext = name.right(s.size());
            return name.left(name.size() - s.size());
        }
    }
    const int dot = name.lastIndexOf(QLatin1Char('.'));
    if (dot <= 0)
        return name;
    *ext = name.mid(dot);
    return name.left(dot);
}

// `claimed`: names (lower case) that items of the same transfer are already going to take in that folder; `there`: the
// names (lower case) in it, if they are known, so that the disk isn't asked
QString uniqueFor(const QString &dirPath, const QString &name, const QString &marker, bool isDir, const QSet<QString> &claimed = {}, const std::optional<QSet<QString>> &there = {})
{
    QString ext;
    const QString base = splitBase(name, isDir, &ext);
    QDir dir(dirPath);
    auto taken = [&](const QString &n) {
        return claimed.contains(n.toLower())
            || (there ? there->contains(n.toLower()) : QFileInfo::exists(dir.filePath(n)) || QFileInfo(dir.filePath(n)).isSymLink());
    };
    if (!taken(name))
        return name;
    for (int i = 1; i < 100000; ++i) {
        QString tag;
        if (marker.isEmpty())
            tag = QStringLiteral(" (%1)").arg(i + 1);
        else if (i == 1)
            tag = QStringLiteral(" (%1)").arg(marker);
        else
            tag = QStringLiteral(" (%1 %2)").arg(marker).arg(i);
        const QString candidate = base + tag + ext;
        if (!taken(candidate))
            return candidate;
    }
    return name;
}

bool allLocal(const QList<QUrl> &urls)
{
    return std::all_of(urls.cbegin(), urls.cend(), [](const QUrl &u) { return u.isLocalFile(); });
}

// Windows-format drives cannot hold ":" in a name. The kernel's NTFS driver (ntfs3, with or without windows_names)
// does not refuse a rename to such a name either: it reads what follows the colon as a stream name and cuts the name
// there. So on those drives a ":" is stored as U+A789 (modifier letter colon), which looks the same and which they
// accept.
QString nameOn(const QUrl &dir, const QString &name)
{
    if (!name.contains(QLatin1Char(':')) || !dir.isLocalFile())
        return name;
    static const QSet<QByteArray> windowsFormats = {"ntfs3", "ntfs", "fuseblk", "exfat", "vfat", "msdos"};
    if (onShare(dir.toLocalFile()) || !windowsFormats.contains(QStorageInfo(dir.toLocalFile()).fileSystemType()))
        return name;
    QString safe = name;
    return safe.replace(QLatin1Char(':'), QChar(0xA789));
}

// The files of the recycle bin's own folders are its items, however they are written (dragged and copied they are given
// to other programs as files, see realUrls)
QList<QUrl> asBinned(const QList<QUrl> &urls)
{
    QList<QUrl> out;
    out.reserve(urls.size());
    for (const QUrl &u : urls) {
        const QUrl inBin = u.isLocalFile() ? TrashBin::addressOf(u.toLocalFile()) : QUrl();
        out.append(inBin.isEmpty() ? u : inBin);
    }
    return out;
}

bool isBinned(const QUrl &u) { return u.scheme() == QLatin1String("trash"); }

QString itemsText(const QList<QUrl> &urls)
{
    if (urls.size() == 1)
        return QStringLiteral("“%1”").arg(urls.first().fileName());
    return QObject::tr("%1 items").arg(urls.size());
}
}

FileOps::FileOps(QObject *parent)
    : QObject(parent)
{
    static PlainDelegateFactory factory;
    static NoQuestions extension;
    KIO::setDefaultJobUiDelegateFactory(&factory);
    KIO::setDefaultJobUiDelegateExtension(&extension);
    auto *undo = KIO::FileUndoManager::self();
    undo->setUiInterface(new QuietUndoUi);
    connect(undo, &KIO::FileUndoManager::undoAvailable, this, &FileOps::undoChanged);
    connect(undo, &KIO::FileUndoManager::redoAvailable, this, &FileOps::undoChanged);
    connect(undo, &KIO::FileUndoManager::undoTextChanged, this, &FileOps::undoChanged);
    // something new was done: what was undone before can't be done again
    connect(undo, &KIO::FileUndoManager::jobRecordingFinished, this, [this] {
        if (!std::exchange(m_kioRedoing, false))
            nothingToRedo();
        Q_EMIT undoChanged();
    });
    connect(undo, &KIO::FileUndoManager::undoJobFinished, this, [this] {
        m_kioRedoing = false;
        Q_EMIT undoChanged();
        Q_EMIT toast(tr("Undone"));
    });
    connect(QGuiApplication::clipboard(), &QClipboard::dataChanged, this, &FileOps::clipboardChanged);
    m_changeTimer.setSingleShot(true);
    m_changeTimer.setInterval(qEnvironmentVariableIsSet("STARFILES_JOB_CHANGE_MS") ? qEnvironmentVariableIntValue("STARFILES_JOB_CHANGE_MS") : 100);
    connect(&m_changeTimer, &QTimer::timeout, this, &FileOps::jobsChanged);
}

void FileOps::markChanged()
{
    if (!m_changeTimer.isActive())
        m_changeTimer.start();
}

QVariantList FileOps::jobs() const
{
    QVariantList out;
    for (const Tracked &t : m_tracked) {
        if (!t.shown)
            continue;
        QVariantMap m;
        m[QStringLiteral("id")] = t.id;
        m[QStringLiteral("title")] = t.title;
        m[QStringLiteral("percent")] = t.percent;
        const QLocale loc;
        m[QStringLiteral("speed")] = t.speed ? tr("%1/s").arg(loc.formattedDataSize(qint64(t.speed), 1, QLocale::DataSizeTraditionalFormat)) : QString();
        m[QStringLiteral("current")] = t.current;
        if (t.totalBytes > 0)
            m[QStringLiteral("bytes")] = tr("%1 of %2").arg(loc.formattedDataSize(qint64(t.processedBytes), 1, QLocale::DataSizeTraditionalFormat), loc.formattedDataSize(qint64(t.totalBytes), 1, QLocale::DataSizeTraditionalFormat));
        else if (t.processedBytes > 0)
            m[QStringLiteral("bytes")] = loc.formattedDataSize(qint64(t.processedBytes), 1);
        if (t.totalFiles > 1)
            m[QStringLiteral("files")] = tr("%1 of %2 items").arg(t.processedFiles).arg(t.totalFiles);
        if (t.speed > 0 && t.totalBytes > t.processedBytes) {
            const qulonglong sec = (t.totalBytes - t.processedBytes) / t.speed;
            QString left;
            if (sec < 60)
                left = tr("%1 s").arg(sec);
            else if (sec < 3600)
                left = sec < 600 ? tr("%1 min %2 s").arg(sec / 60).arg(sec % 60) : tr("%1 min").arg(sec / 60);
            else
                left = tr("%1 h %2 min").arg(sec / 3600).arg((sec % 3600) / 60);
            m[QStringLiteral("eta")] = tr("%1 left").arg(left);
        }
        out.append(m);
    }
    return out;
}

bool FileOps::ownStepIsNext() const
{
    const auto *kio = KIO::FileUndoManager::self();
    return !m_ownUndo.isEmpty() && (!kio->isUndoAvailable() || m_ownUndo.constLast().serial > kio->currentCommandSerialNumber());
}

bool FileOps::canUndo() const { return !m_ownUndoing && (!m_ownUndo.isEmpty() || KIO::FileUndoManager::self()->isUndoAvailable()); }

bool FileOps::canRedo() const
{
    if (m_ownUndoing || m_redoOrder.isEmpty())
        return false;
    return m_redoOrder.constLast() ? !m_ownRedo.isEmpty() : KIO::FileUndoManager::self()->isRedoAvailable();
}

QString FileOps::undoText() const
{
    if (!ownStepIsNext())
        return KIO::FileUndoManager::self()->undoText();
    switch (m_ownUndo.constLast().kind) {
    case OwnStep::IntoBin: return tr("moving to the recycle bin");
    case OwnStep::OutOfBin: return tr("moving out of the recycle bin");
    case OwnStep::MadeFile: return tr("creating a file");
    case OwnStep::Copied: return tr("copying");
    case OwnStep::Moved: return tr("moving");
    case OwnStep::Renamed: return tr("renaming");
    case OwnStep::Folder: return tr("creating a folder");
    case OwnStep::Links: return tr("making a shortcut");
    }
    return {};
}

void FileOps::nothingToRedo()
{
    m_ownRedo.clear();
    m_redoOrder.clear();
    m_newSince = true;
}

// of what the step brought, that which was in one of the places or in something there
void FileOps::leaveOut(OwnStep &step, const QSet<QString> &places)
{
    if (step.kind == OwnStep::IntoBin) // (nothing was brought there)
        return;
    const auto lost = [&places](const QString &where) {
        for (QString path = Disk::foldedPath(where); !path.isEmpty(); path.truncate(qMax<qsizetype>(0, path.lastIndexOf(QLatin1Char('/')))))
            if (places.contains(path))
                return true;
        return false;
    };
    step.items.removeIf([&lost](const BinJob::Step &i) { return lost(i.path); });
    step.files.removeIf([&lost](const FileJob::Item &i) { return lost(i.to); });
}

void FileOps::keep(OwnStep step)
{
    for (const Replaced &r : std::as_const(m_replaced))
        if (r.at > step.since)
            leaveOut(step, r.places);
    if (step.items.isEmpty() && step.files.isEmpty())
        return;
    const auto half = std::find_if(m_ownUndo.cbegin(), m_ownUndo.cend(), [&step](const OwnStep &s) { return s.serial == step.serial; });
    if (half != m_ownUndo.cend())
        join(step, m_ownUndo.takeAt(half - m_ownUndo.cbegin()));
    // (a long copy can end after what was done meanwhile)
    const auto after = std::upper_bound(m_ownUndo.cbegin(), m_ownUndo.cend(), step.serial, [](quint64 serial, const OwnStep &s) { return serial < s.serial; });
    m_ownUndo.insert(after, step);
}

void FileOps::keepForRedo(OwnStep step)
{
    if (!m_ownRedo.isEmpty() && m_redoOrder.constLast() && m_ownRedo.constLast().serial == step.serial)
        join(step, m_ownRedo.takeLast());
    else
        m_redoOrder.append(true);
    m_ownRedo.append(step);
}

void FileOps::join(OwnStep &step, OwnStep other)
{
    leave(other, step, {});
    step.items = other.items + step.items;
    step.files = other.files + step.files;
    // (the earlier ones: what is asked by them is only looked at more closely then)
    step.begun = qMin(step.begun, other.begun);
    step.ended = qMin(step.ended, other.ended);
    step.since = qMin(step.since, other.since);
}

bool FileOps::leave(OwnStep &step, const OwnStep &did, const QSet<QString> &partly)
{
    QSet<QString> places;
    for (const BinJob::Step &i : did.items)
        places.insert(i.path);
    for (const FileJob::Item &i : did.files)
        places.insert(i.to);
    places.subtract(partly);
    step.items.removeIf([&places](const BinJob::Step &i) { return places.contains(i.path); });
    step.files.removeIf([&places](const FileJob::Item &i) { return places.contains(i.to); });
    for (FileJob::Item &i : step.files)
        if (i.clash == FileJob::Fail && partly.contains(i.to)) // the rest of a folder joins what is there of it
            i.clash = FileJob::Merge;
    return !step.items.isEmpty() || !step.files.isEmpty();
}

FileOps::End FileOps::endOf(const FileJob *job) { return {job->error() == 0, job->cancelled(), job->replaced(), job->partly()}; }

void FileOps::remember(const OwnStep &step, quint64 redone, const End &end)
{
    const bool nothing = step.items.isEmpty() && step.files.isEmpty();
    if (redone) {
        m_ownUndoing = false;
        OwnStep rest = m_redoing;
        if (!end.ok && !m_newSince && (!nothing || end.cancelled || !rest.tried) && leave(rest, step, end.partly)) {
            rest.tried = !end.cancelled;
            keepForRedo(rest);
        }
    } else if (!nothing || !end.replaced.isEmpty()) {
        nothingToRedo();
    }
    if (!nothing)
        keep(step);
    // what an older step brought to these places isn't there any more: undoing it would take the new one away
    if (!end.replaced.isEmpty()) {
        Replaced now{++m_replacements, {}};
        for (const QString &p : end.replaced)
            now.places.insert(Disk::foldedPath(p));
        for (OwnStep &s : m_ownUndo)
            leaveOut(s, now.places);
        m_ownUndo.removeIf([](const OwnStep &s) { return s.items.isEmpty() && s.files.isEmpty(); });
        m_replaced.append(now);
    }
}

void FileOps::run(FileJob *job, OwnStep::Kind kind, const QString &title, std::function<void(bool)> done, quint64 redone)
{
    const quint64 serial = redone ? redone : KIO::FileUndoManager::self()->newCommandSerialNumber();
    const qint64 begun = QDateTime::currentSecsSinceEpoch();
    track(job, title, [this, job, kind, serial, begun, since = m_replacements, redone, done = std::move(done)](bool ok) {
        const QList<FileJob::Item> did = job->done();
        OwnStep step{kind, serial, {}, {}, begun, QDateTime::currentSecsSinceEpoch(), since};
        if (kind != OwnStep::MadeFile)
            step.files = did;
        else if (!did.isEmpty())
            step.items = {{did.constFirst().to, QUrl()}};
        remember(step, redone, endOf(job));
        if (done)
            done(ok);
    });
    job->start();
}

QList<QUrl> FileOps::clipboardUrls(bool *cut)
{
    const QMimeData *md = QGuiApplication::clipboard()->mimeData();
    if (cut)
        *cut = false;
    if (!md)
        return {};
    QList<QUrl> urls = md->urls();
    bool isCut = md->data(QStringLiteral("application/x-kde-cutselection")).trimmed() == "1";
    const QByteArray gnome = md->data(QStringLiteral("x-special/gnome-copied-files"));
    if (!gnome.isEmpty()) {
        const QList<QByteArray> lines = gnome.split('\n');
        if (!lines.isEmpty() && lines.first().trimmed() == "cut")
            isCut = true;
        if (urls.isEmpty()) {
            for (int i = 1; i < lines.size(); ++i)
                if (!lines.at(i).trimmed().isEmpty())
                    urls.append(QUrl::fromEncoded(lines.at(i).trimmed()));
        }
    }
    if (cut)
        *cut = isCut;
    return urls;
}

bool FileOps::clipboardHasFiles() const { return !clipboardUrls(nullptr).isEmpty(); }

bool FileOps::clipboardIsCut() const
{
    bool cut = false;
    clipboardUrls(&cut);
    return cut;
}

QStringList FileOps::cutUrls() const
{
    bool cut = false;
    const QList<QUrl> urls = clipboardUrls(&cut);
    QStringList out;
    if (cut) {
        out.reserve(urls.size());
        for (const QUrl &u : asBinned(urls))
            out << u.toString();
    }
    return out;
}

bool FileOps::clipboardHasImage() const
{
    const QMimeData *md = QGuiApplication::clipboard()->mimeData();
    return md && md->hasImage();
}

void FileOps::cancelCut()
{
    if (clipboardIsCut())
        QGuiApplication::clipboard()->clear();
}

QList<QUrl> FileOps::realUrls(const QList<QUrl> &urls) const
{
    QList<QUrl> out;
    out.reserve(urls.size());
    for (const QUrl &u : urls) {
        const QString path = isBinned(u) ? TrashBin::pathOf(u) : QString();
        out.append(path.isEmpty() ? u : QUrl::fromLocalFile(path));
    }
    return out;
}

void FileOps::putOnClipboard(const QList<QUrl> &given, bool cut)
{
    if (given.isEmpty())
        return;
    const QList<QUrl> urls = realUrls(given);
    auto *md = new QMimeData;
    md->setUrls(urls);
    md->setData(QStringLiteral("application/x-kde-cutselection"), cut ? "1" : "0");
    QByteArray gnome = cut ? "cut" : "copy";
    QStringList paths;
    for (const QUrl &u : urls) {
        gnome += '\n' + u.toEncoded();
        paths << (u.isLocalFile() ? u.toLocalFile() : u.toString());
    }
    md->setData(QStringLiteral("x-special/gnome-copied-files"), gnome);
    md->setText(paths.join(QLatin1Char('\n')));
    QGuiApplication::clipboard()->setMimeData(md);
}

// a share that takes its time: say what is being waited for, or it looks as if nothing happened
template<typename T>
void FileOps::tellIfSlow(const QFuture<T> &answer)
{
    QTimer::singleShot(1000, this, [this, answer] {
        if (!answer.isFinished())
            Q_EMIT toast(tr("Waiting for the network drive to answer."));
    });
}

bool FileOps::startMaking(const QUrl &wanted)
{
    if (m_making.contains(wanted)) {
        Q_EMIT toast(tr("Still waiting for the network drive."));
        return false;
    }
    if (wanted.isLocalFile() && onShare(wanted.toLocalFile()))
        m_making.insert(wanted);
    return true;
}

// One of them that is on a share, or `otherwise`. (Most of them are in one folder: that is asked once)
static QUrl sharedOne(const QList<QUrl> &urls, const QUrl &otherwise)
{
    QHash<QString, bool> asked;
    for (const QUrl &u : urls) {
        if (!u.isLocalFile())
            continue;
        const QString folder = u.adjusted(QUrl::RemoveFilename).toLocalFile();
        auto known = asked.constFind(folder);
        if (known == asked.cend())
            known = asked.insert(folder, onShare(u.toLocalFile()));
        if (*known)
            return u;
    }
    return otherwise;
}

template<typename Look, typename Then>
void FileOps::lookUp(const QUrl &dir, Look look, Then then)
{
    if (dir.isLocalFile() && onShare(dir.toLocalFile())) {
        using Answer = decltype(look());
        auto answer = aside(std::move(look));
        ++m_asking;
        answer.then(this, [this, then = std::move(then)](const Answer &found) mutable {
            --m_asking;
            then(found);
            settled();
        });
        tellIfSlow(answer);
    } else {
        then(look());
    }
}

void FileOps::copyToClipboard(const QList<QUrl> &urls) { putOnClipboard(urls, false); }
void FileOps::cutToClipboard(const QList<QUrl> &urls) { putOnClipboard(urls, true); }

void FileOps::paste(const QUrl &destDir)
{
    bool cut = false;
    const QList<QUrl> urls = clipboardUrls(&cut);
    if (urls.isEmpty()) {
        pasteImage(destDir);
        return;
    }
    startTransfer(urls, destDir, cut);
    if (cut)
        QGuiApplication::clipboard()->clear();
}

// A picture on the clipboard becomes "Pasted image.png" in the folder.
void FileOps::pasteImage(const QUrl &destDir)
{
    const QMimeData *md = QGuiApplication::clipboard()->mimeData();
    if (!md || !md->hasImage() || !destDir.isValid())
        return;
    // the PNG the other app put there is taken as it is; anything else is turned into one
    QByteArray png = md->data(QStringLiteral("image/png"));
    if (png.isEmpty()) {
        const QImage image = qvariant_cast<QImage>(md->imageData());
        QBuffer out(&png);
        if (image.isNull() || !out.open(QIODevice::WriteOnly) || !image.save(&out, "PNG")) {
            Q_EMIT failed(tr("Can't paste"), tr("The picture on the clipboard couldn't be read."));
            return;
        }
    }
    const QString wanted = tr("Pasted image.png");
    lookUp(destDir, [destDir, wanted] { return destDir.isLocalFile() ? uniqueFor(destDir.toLocalFile(), wanted, QString(), false) : wanted; },
           [this, destDir, png](const QString &finalName) {
        const QUrl url = childUrl(destDir, finalName);
        if (url.isLocalFile()) {
            run(FileJob::makeFile(url.toLocalFile(), png), OwnStep::MadeFile, tr("Pasting a picture"), [this, url](bool ok) {
                if (ok)
                    Q_EMIT created(url);
            });
            return;
        }
        auto *job = KIO::storedPut(png, url, -1);
        KIO::FileUndoManager::self()->recordJob(KIO::FileUndoManager::Put, {}, url, job);
        track(job, tr("Pasting a picture"), [this, url](bool ok) {
            if (ok)
                Q_EMIT created(url);
        });
    });
}

void FileOps::copyTo(const QList<QUrl> &urls, const QUrl &destDir) { startTransfer(urls, destDir, false); }
void FileOps::moveTo(const QList<QUrl> &urls, const QUrl &destDir) { startTransfer(urls, destDir, true); }

void FileOps::drop(const QList<QUrl> &given, const QUrl &destDir, int modifiers)
{
    m_droppedHere = true;
    if (given.isEmpty())
        return;
    if (isBinned(destDir)) {
        trash(given);
        return;
    }
    const QList<QUrl> urls = asBinned(given);
    // a binned item is offered for copying only, so that no other program moves the file away: here that says nothing
    if (urls.first() != given.first())
        modifiers = 0;
    bool move;
    // the keys held right now count too: Ctrl copies, Shift moves
    modifiers |= int(QGuiApplication::queryKeyboardModifiers());
    if (modifiers & Qt::ControlModifier) {
        move = false;
    } else if (modifiers & Qt::ShiftModifier || isBinned(urls.first())) {
        move = true;
    } else {
        const QUrl first = urls.first();
        lookUp(sharedOne({first}, destDir), [first, destDir] {
            return first.isLocalFile() && destDir.isLocalFile()
                && QStorageInfo(first.toLocalFile()).device() == QStorageInfo(destDir.toLocalFile()).device();
        }, [this, urls, destDir](bool sameDrive) { startTransfer(urls, destDir, sameDrive); });
        return;
    }
    startTransfer(urls, destDir, move);
}

QString FileOps::describe(const char *verb, const QList<QUrl> &urls, const QUrl &dest) const
{
    QString where = dest.isLocalFile() ? QFileInfo(dest.toLocalFile()).fileName() : dest.fileName();
    if (where.isEmpty())
        where = dest.toString(QUrl::PreferLocalFile);
    return tr("%1 %2 to %3").arg(QString::fromLatin1(verb), itemsText(urls), where);
}

void FileOps::startTransfer(const QList<QUrl> &given, const QUrl &dest, bool move, const QList<QUrl> &emptied)
{
    if (given.isEmpty() || !dest.isValid())
        return;
    const QList<QUrl> srcs = asBinned(given);
    if (m_transfer.active) {
        Q_EMIT toast(m_transfer.looking ? tr("The first copy is still being prepared.") : tr("Answer the question about the first copy first."));
        return;
    }
    if (move && dest.isLocalFile()) {
        for (const QUrl &s : srcs) {
            if (!s.isLocalFile())
                continue;
            const QString sp = QDir::cleanPath(s.toLocalFile());
            const QString dp = QDir::cleanPath(dest.toLocalFile());
            if (dp == sp || dp.startsWith(sp + QLatin1Char('/'))) {
                Q_EMIT failed(tr("Can't move"), tr("You can't move a folder into itself."));
                return;
            }
        }
    }
    m_transfer = Transfer();
    m_transfer.srcs = srcs;
    m_transfer.dest = dest;
    m_transfer.move = move;
    m_transfer.active = true;
    m_transfer.emptied = emptied;
    if (sharedOne(QList<QUrl>{dest} + srcs, {}).isEmpty() && std::none_of(srcs.cbegin(), srcs.cend(), isBinned)) {
        advanceTransfer();
        return;
    }
    // every name takes a question to the share, and every binned item one to its bin: all are asked aside before the
    // first is decided on
    m_transfer.looking = true;
    struct Looked {
        QList<QUrl> srcs;
        QList<Found> found;
        QSet<QString> there;
        QHash<QUrl, QString> binned;
        int gone = 0; // no longer in the bin
    };
    auto answer = aside([srcs, dest] {
        Looked out;
        bool clash = false; // with what is there, or between two of the sources
        QSet<QString> names;
        for (const QUrl &src : srcs) {
            QUrl file = src;
            QString name = src.fileName();
            if (isBinned(src)) {
                const auto place = TrashBin::find(src);
                if (!place) {
                    ++out.gone;
                    continue;
                }
                file = QUrl::fromLocalFile(place->path);
                name = place->name;
                out.binned.insert(src, name);
            }
            name = nameOn(dest, name);
            out.srcs.append(src);
            out.found.append(findOut(file, childUrl(dest, name)));
            clash |= out.found.constLast().exists || names.contains(name.toLower());
            names.insert(name.toLower());
        }
        if (clash) {
            const QStringList there = QDir(dest.toLocalFile()).entryList(QDir::AllEntries | QDir::NoDotAndDotDot | QDir::Hidden | QDir::System);
            for (const QString &n : there)
                out.there.insert(n.toLower());
        }
        return out;
    });
    answer.then(this, [this](const Looked &looked) {
        m_transfer.looking = false;
        m_transfer.srcs = looked.srcs;
        m_transfer.found = looked.found;
        m_transfer.there = looked.there;
        m_transfer.binned = looked.binned;
        if (looked.gone > 0)
            Q_EMIT toast(tr("%n item(s) are no longer in the recycle bin.", nullptr, looked.gone));
        advanceTransfer();
    });
    tellIfSlow(answer);
}

FileOps::Found FileOps::findOut(const QUrl &src, const QUrl &dst)
{
    Found f;
    f.src = QFileInfo(src.isLocalFile() ? src.toLocalFile() : QString());
    f.dst = QFileInfo(dst.isLocalFile() ? dst.toLocalFile() : QString());
    f.src.stat(); // remembered: what is asked of them later doesn't go to the disk again
    f.dst.stat();
    f.exists = dst.isLocalFile() && (f.dst.exists() || f.dst.isSymLink());
    f.same = f.exists && src.isLocalFile() && f.src.canonicalFilePath() == f.dst.canonicalFilePath();
    return f;
}

void FileOps::advanceTransfer()
{
    Transfer &t = m_transfer;
    while (t.next < t.srcs.size()) {
        const QUrl src = t.srcs.at(t.next);
        const QString name = nameOn(t.dest, t.nameOf(src));
        const QUrl dst = childUrl(t.dest, name);
        const Found found = t.found.isEmpty() ? findOut(src, dst) : t.found.at(t.next);
        const bool exists = found.exists;
        const QString key = name.toLower();
        const bool claimed = t.claimed.contains(key);
        // (what came first is lost when it is replaced: "replace all" of what was there before isn't enough for that)
        const bool answered = t.forAll >= 0 && (t.forAll != Replace || !claimed || t.forOwnToo);
        if (!exists && !claimed) {
            t.plain.append(src);
            t.claimed.insert(key, src);
            ++t.next;
            continue;
        }
        if (found.same) {
            if (t.move) {
                ++t.skipped; // moving something onto itself does nothing
            } else {
                const QString fresh = uniqueFor(t.dest.toLocalFile(), name, QStringLiteral("copy"), found.src.isDir(), QSet<QString>(t.claimed.keyBegin(), t.claimed.keyEnd()), t.there);
                t.keepBoth.append({src, childUrl(t.dest, fresh)});
                t.claimed.insert(fresh.toLower(), src);
            }
            ++t.next;
            continue;
        }
        if (answered) {
            resolveConflict(t.forAll, false);
            return;
        }
        QVariantMap info;
        info[QStringLiteral("name")] = name;
        const QFileInfo s = found.src;
        // when the clash is with another item of this same transfer, that one is what the question shows
        const qsizetype other = !claimed || t.found.isEmpty() ? -1 : t.srcs.indexOf(t.claimed.value(key));
        const QFileInfo d = !claimed ? found.dst : other >= 0 ? t.found.at(other).src : QFileInfo(t.claimed.value(key).toLocalFile());
        info[QStringLiteral("isDir")] = d.isDir() && !d.isSymLink(); // nothing is put into a folder through a link
        info[QStringLiteral("srcIsDir")] = s.isDir();
        info[QStringLiteral("srcSize")] = s.exists() ? s.size() : -1;
        info[QStringLiteral("srcDate")] = s.exists() ? s.lastModified() : QDateTime();
        info[QStringLiteral("dstSize")] = d.size();
        info[QStringLiteral("dstDate")] = d.lastModified();
        info[QStringLiteral("left")] = t.srcs.size() - t.next - 1;
        Q_EMIT conflict(info);
        return;
    }
    finishTransfer();
}

void FileOps::resolveConflict(int action, bool applyToAll)
{
    Transfer &t = m_transfer;
    if (!t.active || t.looking || t.next >= t.srcs.size())
        return;
    const QUrl src = t.srcs.at(t.next);
    const QString name = nameOn(t.dest, t.nameOf(src));
    if (applyToAll) {
        t.forAll = action;
        t.forOwnToo |= t.claimed.contains(name.toLower());
    }
    switch (action) {
    case Replace:
        t.overwrite.append(src);
        t.claimed.insert(name.toLower(), src);
        break;
    case Skip:
        ++t.skipped;
        break;
    case KeepBoth: {
        const bool isDir = (src.isLocalFile() || isBinned(src)) && (t.found.isEmpty() ? QFileInfo(src.toLocalFile()) : t.found.at(t.next).src).isDir();
        const QString fresh = uniqueFor(t.dest.toLocalFile(), name, QStringLiteral("copy"), isDir, QSet<QString>(t.claimed.keyBegin(), t.claimed.keyEnd()), t.there);
        t.keepBoth.append({src, childUrl(t.dest, fresh)});
        t.claimed.insert(fresh.toLower(), src);
        break;
    }
    }
    ++t.next;
    advanceTransfer();
}

void FileOps::cancelConflict()
{
    m_transfer = Transfer();
    settled();
}

void FileOps::moveOutOfFolders(const QList<QUrl> &folders, const QUrl &dest)
{
    if (!dest.isLocalFile()) {
        Q_EMIT failed(tr("Can't move"), tr("This only works for folders on this computer."));
        return;
    }
    struct Inside {
        QList<QUrl> items;
        QList<QUrl> emptied;
        int skipped = 0;
    };
    const auto look = [folders, destPath = QDir::cleanPath(dest.toLocalFile())] {
        Inside in;
        for (const QUrl &f : folders) {
            if (!f.isLocalFile())
                continue;
            const QString fp = QDir::cleanPath(f.toLocalFile());
            const QFileInfo fi(fp);
            if (!fi.isDir() || fi.isSymLink())
                continue;
            const QFileInfoList kids = QDir(fp).entryInfoList(QDir::AllEntries | QDir::NoDotAndDotDot | QDir::Hidden | QDir::System);
            bool any = false;
            for (const QFileInfo &k : kids) {
                if (destPath + QLatin1Char('/') + k.fileName() == fp) { // "A/A": moving it up would replace its own folder
                    ++in.skipped;
                    continue;
                }
                in.items.append(QUrl::fromLocalFile(k.absoluteFilePath()));
                any = true;
            }
            if (any)
                in.emptied.append(QUrl::fromLocalFile(fp));
        }
        return in;
    };
    lookUp(dest, look, [this, dest](const Inside &in) {
        if (in.items.isEmpty()) {
            Q_EMIT toast(tr("There is nothing inside to move out."));
            return;
        }
        if (in.skipped > 0)
            Q_EMIT toast(tr("%n item(s) stay where they are: they have the same name as their folder.", nullptr, in.skipped));
        startTransfer(in.items, dest, true, in.emptied);
    });
}

void FileOps::trashEmptied()
{
    const QList<QUrl> folders = std::exchange(m_emptyAfterMove, {});
    lookUp(folders.constFirst(), [folders] {
        QList<QUrl> now;
        for (const QUrl &u : folders)
            if (QDir(u.toLocalFile()).isEmpty(QDir::AllEntries | QDir::NoDotAndDotDot | QDir::Hidden | QDir::System))
                now.append(u);
        return now;
    }, [this](const QList<QUrl> &now) {
        if (!now.isEmpty()) {
            Q_EMIT leaving(now);
            trash(now);
        }
    });
}

void FileOps::finishTransfer()
{
    Transfer t = m_transfer;
    m_transfer = Transfer();
    const bool move = t.move;
    const bool nothing = t.plain.isEmpty() && t.overwrite.isEmpty() && t.keepBoth.isEmpty();
    if (!t.binned.isEmpty()) {
        QList<Out> out;
        const auto pick = [&](QList<QUrl> &from, bool replace) {
            for (const QUrl &u : std::as_const(from))
                if (isBinned(u))
                    out.append({u, childUrl(t.dest, nameOn(t.dest, t.nameOf(u))), replace});
            from.removeIf(isBinned);
        };
        pick(t.plain, false);
        for (const auto &p : std::as_const(t.keepBoth))
            if (isBinned(p.first))
                out.append({p.first, p.second});
        t.keepBoth.removeIf([](const auto &p) { return isBinned(p.first); });
        pick(t.overwrite, true);
        takeOut(out, move);
    }
    if (!nothing)
        m_emptyAfterMove += t.emptied;
    else if (t.skipped > 0)
        Q_EMIT toast(tr("Nothing to do."));

    QList<QUrl> urls = t.plain + t.overwrite;
    for (const auto &p : std::as_const(t.keepBoth))
        urls.append(p.first);
    if (urls.isEmpty()) {
        settled();
        return;
    }
    if (!t.dest.isLocalFile() || !allLocal(urls)) {
        transferByKio(t);
        return;
    }
    // what replaces something comes after the new ones: what it replaces may be one of them
    QList<FileJob::Item> items;
    const auto add = [&](const QUrl &from, const QUrl &to, FileJob::Clash clash) { items.append({from.toLocalFile(), to.toLocalFile(), clash, move}); };
    const auto at = [&t](const QUrl &u) { return childUrl(t.dest, nameOn(t.dest, u.fileName())); };
    for (const QUrl &u : std::as_const(t.plain))
        add(u, at(u), FileJob::Fail);
    for (const QUrl &u : std::as_const(t.overwrite))
        add(u, at(u), FileJob::Replace);
    for (const auto &p : std::as_const(t.keepBoth))
        add(p.first, p.second, FileJob::Fail);
    run(FileJob::transfer(items), move ? OwnStep::Moved : OwnStep::Copied, describe(move ? "Moving" : "Copying", urls, t.dest));
}

void FileOps::transferByKio(const Transfer &t)
{
    const bool move = t.move;
    auto *undo = KIO::FileUndoManager::self();
    // replacing can't be undone (the old file is gone), so it isn't recorded. It starts when the plain job is done:
    // what it replaces may be a file that job is bringing in
    auto startOverwrite = [this, t, move] {
        if (t.overwrite.isEmpty())
            return;
        auto *job = move ? KIO::move(t.overwrite, t.dest, KIO::Overwrite) : KIO::copy(t.overwrite, t.dest, KIO::Overwrite);
        track(job, describe(move ? "Moving" : "Copying", t.overwrite, t.dest));
    };
    if (!t.plain.isEmpty()) {
        auto *job = move ? KIO::move(t.plain, t.dest) : KIO::copy(t.plain, t.dest);
        undo->recordCopyJob(job);
        track(job, describe(move ? "Moving" : "Copying", t.plain, t.dest), [startOverwrite](bool) { startOverwrite(); });
    } else {
        startOverwrite();
    }
    for (const auto &p : t.keepBoth) {
        auto *job = move ? KIO::moveAs(p.first, p.second) : KIO::copyAs(p.first, p.second);
        undo->recordCopyJob(job);
        track(job, describe(move ? "Moving" : "Copying", {p.first}, t.dest));
    }
}

void FileOps::trackExternal(KJob *job, const QString &title)
{
    track(job, title, {}, true);
}

void FileOps::track(KJob *job, const QString &title, std::function<void(bool)> done, bool quiet)
{
    Tracked t;
    t.id = m_nextId++;
    t.job = job;
    t.title = title;
    m_tracked.append(t);
    const int id = t.id;
    auto find = [this, id]() -> Tracked * {
        for (Tracked &x : m_tracked)
            if (x.id == id)
                return &x;
        return nullptr;
    };
    connect(job, &KJob::percentChanged, this, [this, find](KJob *, unsigned long p) {
        if (Tracked *x = find()) {
            x->percent = int(p);
            markChanged();
        }
    });
    connect(job, &KJob::speed, this, [this, find](KJob *, unsigned long s) {
        if (Tracked *x = find()) {
            x->speed = s;
            markChanged();
        }
    });
    connect(job, &KJob::processedAmountChanged, this, [this, find](KJob *, KJob::Unit unit, qulonglong amount) {
        if (Tracked *x = find()) {
            (unit == KJob::Bytes ? x->processedBytes : x->processedFiles) = amount;
            markChanged();
        }
    });
    connect(job, &KJob::totalAmountChanged, this, [this, find](KJob *, KJob::Unit unit, qulonglong amount) {
        if (Tracked *x = find()) {
            if (unit == KJob::Bytes)
                x->totalBytes = amount;
            else if (unit == KJob::Files)
                x->totalFiles = amount;
            markChanged();
        }
    });
    // KIO says what it is working on ("Source: /path/file"): shown as the current file
    connect(job, &KJob::description, this, [this, find](KJob *j, const QString &, const QPair<QString, QString> &f1, const QPair<QString, QString> &) {
        if (Tracked *x = find()) {
            // a job with stages (ExtractJob) names the one it is in
            if (const QString phase = j->property("phaseTitle").toString(); !phase.isEmpty())
                x->title = phase;
            const QUrl u = QUrl::fromUserInput(f1.second);
            x->current = u.isValid() && !u.fileName().isEmpty() ? u.fileName() : f1.second.section(QLatin1Char('/'), -1);
            markChanged();
        }
    });
    // a job that ends within a moment never gets a progress card (no flicker for small copies)
    const int cardDelay = qEnvironmentVariableIsSet("STARFILES_JOB_CARD_DELAY") ? qEnvironmentVariableIntValue("STARFILES_JOB_CARD_DELAY") : 400;
    QTimer::singleShot(cardDelay, this, [this, find] {
        if (Tracked *x = find()) {
            x->shown = true;
            Q_EMIT jobsChanged();
        }
    });
    connect(job, &KJob::result, this, [this, id, title, done, quiet](KJob *j) {
        for (int i = 0; i < m_tracked.size(); ++i) {
            if (m_tracked.at(i).id == id) {
                m_tracked.removeAt(i);
                break;
            }
        }
        const bool ok = j->error() == 0;
        if (!ok && !quiet && j->error() != KJob::KilledJobError)
            Q_EMIT failed(title, j->errorString());
        if (done)
            done(ok);
        Q_EMIT jobsChanged();
        Q_EMIT undoChanged();
        settled();
    });
}

void FileOps::settled()
{
    if (!m_emptyAfterMove.isEmpty() && idle())
        trashEmptied();
    if (m_tracked.isEmpty())
        m_replaced.clear();
    if (idle())
        Q_EMIT allJobsFinished();
}

// Test aid (only with STARFILES_DEBUG set): a made-up job, to look at the progress card without a huge copy.
void FileOps::debugFakeJob()
{
    if (!qEnvironmentVariableIsSet("STARFILES_DEBUG"))
        return;
    Tracked t;
    t.id = m_nextId++;
    t.title = tr("Copying 3 items to Backup");
    t.percent = 37;
    t.speed = 84 * 1024 * 1024;
    t.processedBytes = 410ull * 1024 * 1024;
    t.totalBytes = 1100ull * 1024 * 1024;
    t.processedFiles = 1;
    t.totalFiles = 3;
    t.current = QStringLiteral("Release Collection (2006-2016) - full album.wav");
    t.shown = true;
    m_tracked.append(t);
    Q_EMIT jobsChanged();
}

void FileOps::cancelJob(int id)
{
    for (const Tracked &t : m_tracked) {
        if (t.id == id && t.job) {
            t.job->kill(KJob::EmitResult);
            return;
        }
    }
}

static QList<QUrl> pathsOf(const QList<BinJob::Step> &steps)
{
    QList<QUrl> urls;
    for (const BinJob::Step &s : steps)
        urls.append(QUrl::fromLocalFile(s.path));
    return urls;
}

// Binned items to where they were dropped. On their own drive they are moved, else copied and then taken out of the bin.
void FileOps::takeOut(const QList<Out> &items, bool move)
{
    if (move) {
        QList<BinJob::Step> steps;
        QList<Out> later;
        for (const Out &o : items) {
            if (o.target.isLocalFile() && !o.replace)
                steps.append({o.target.toLocalFile(), o.inBin});
            else
                later.append(o);
        }
        moveOut(steps, later);
        return;
    }
    QList<FileJob::Item> local;
    QList<QUrl> targets;
    for (const Out &o : items) {
        const QString path = TrashBin::pathOf(o.inBin);
        if (o.target.isLocalFile()) {
            local.append({path, o.target.toLocalFile(), o.replace ? FileJob::Replace : FileJob::Fail});
            targets.append(o.target);
            continue;
        }
        auto *job = KIO::copyAs(QUrl::fromLocalFile(path), o.target, o.replace ? KIO::Overwrite : KIO::DefaultFlags);
        if (!o.replace)
            KIO::FileUndoManager::self()->recordCopyJob(job);
        track(job, tr("Copying %1").arg(itemsText({o.target})));
    }
    if (!local.isEmpty())
        run(FileJob::transfer(local), OwnStep::Copied, tr("Copying %1").arg(itemsText(targets)));
}

void FileOps::moveOut(const QList<BinJob::Step> &steps, const QList<Out> &later, quint64 redone)
{
    const quint64 serial = redone ? redone : KIO::FileUndoManager::self()->newCommandSerialNumber();
    QList<QUrl> all = pathsOf(steps);
    for (const Out &o : later)
        all.append(o.target);
    const QString title = tr("Moving %1 out of the recycle bin").arg(itemsText(all));
    auto *job = BinJob::restoreTo(steps);
    track(job, title, [this, job, serial, since = m_replacements, later, redone, title](bool) {
        OwnStep step{OwnStep::OutOfBin, serial, job->done()};
        step.since = since;
        if (job->cancelled()) { // the others stay where they are
            remember(step, redone, {false, true});
            return;
        }
        QList<Out> far;
        for (const BinJob::Step &s : job->elsewhere())
            far.append({s.inBin, QUrl::fromLocalFile(s.path)});
        bring(far + later, title, [this, step, redone](const QList<BinJob::Step> &brought, const QStringList &replaced) mutable {
            step.items += brought;
            remember(step, redone, {false, false, replaced});
        });
    });
    job->start();
}

void FileOps::bring(const QList<Out> &items, const QString &title, std::function<void(const QList<BinJob::Step> &, const QStringList &)> then)
{
    // the note of where it came from goes when the item itself is no longer in the bin
    const auto forget = [this, title](const QList<QUrl> &inBin) {
        if (inBin.isEmpty())
            return;
        auto *notes = BinJob::forget(inBin);
        track(notes, title);
        notes->start();
    };
    QList<FileJob::Item> local;
    QList<Out> brought;
    for (const Out &o : items) {
        const QString path = TrashBin::pathOf(o.inBin);
        if (o.target.isLocalFile()) {
            local.append({path, o.target.toLocalFile(), o.replace ? FileJob::Replace : FileJob::Fail, true});
            brought.append(o);
            continue;
        }
        auto *job = KIO::moveAs(QUrl::fromLocalFile(path), o.target, KIO::HideProgressInfo | (o.replace ? KIO::Overwrite : KIO::DefaultFlags));
        track(job, title, [forget, inBin = o.inBin](bool ok) {
            if (ok)
                forget({inBin});
        });
    }
    if (local.isEmpty()) {
        if (then)
            then({}, {});
        return;
    }
    auto *job = FileJob::transfer(local);
    track(job, title, [job, brought, forget, then](bool) {
        const QStringList gone = job->gone();
        QList<QUrl> left;
        for (const Out &o : brought)
            if (gone.contains(TrashBin::pathOf(o.inBin)))
                left.append(o.inBin);
        forget(left);
        QList<BinJob::Step> steps;
        for (const FileJob::Item &i : job->done())
            steps.append({i.to, QUrl()});
        if (then)
            then(steps, job->replaced());
    });
    job->start();
}

void FileOps::trash(const QList<QUrl> &given)
{
    // dragged from the bin onto the bin
    QList<QUrl> urls = given;
    urls.removeIf([](const QUrl &u) { return isBinned(u) || TrashBin::known(TrashBin::addressOf(u.toLocalFile())); });
    if (urls.isEmpty()) {
        if (!given.isEmpty())
            Q_EMIT toast(tr("It is in the recycle bin already."));
        return;
    }
    if (allLocal(urls)) {
        throwAway(urls);
        return;
    }
    auto *job = KIO::trash(urls);
    KIO::FileUndoManager::self()->recordCopyJob(job);
    track(job, tr("Moving %1 to the recycle bin").arg(itemsText(urls)));
}

void FileOps::throwAway(const QList<QUrl> &urls, quint64 redone)
{
    const quint64 serial = redone ? redone : KIO::FileUndoManager::self()->newCommandSerialNumber();
    auto *job = BinJob::throwAway(urls);
    track(job, tr("Moving %1 to the recycle bin").arg(itemsText(urls)), [this, job, serial, redone](bool) {
        remember({OwnStep::IntoBin, serial, job->done()}, redone, {job->error() == 0, job->cancelled()});
    });
    job->start();
}

// Items that came from another drive (KDE keeps such ones in the home bin) can't just be moved back
void FileOps::copyBack(const QList<BinJob::Step> &steps)
{
    if (steps.isEmpty())
        return;
    QList<Out> items;
    for (const BinJob::Step &s : steps)
        items.append({s.inBin, QUrl::fromLocalFile(s.path)});
    bring(items, tr("Restoring %1").arg(itemsText(pathsOf(steps))));
}

void FileOps::remove(const QList<QUrl> &urls)
{
    if (urls.isEmpty())
        return;
    if (std::all_of(urls.cbegin(), urls.cend(), [](const QUrl &u) { return u.scheme() == QLatin1String("trash"); })) {
        auto *job = BinJob::erase(urls);
        track(job, tr("Deleting %1").arg(itemsText(urls)));
        job->start();
        return;
    }
    if (!allLocal(urls)) {
        track(KIO::del(urls), tr("Deleting %1").arg(itemsText(urls)));
        return;
    }
    QStringList paths;
    for (const QUrl &u : urls)
        paths.append(u.toLocalFile());
    auto *job = FileJob::erase(paths);
    track(job, tr("Deleting %1").arg(itemsText(urls)));
    job->start();
}

void FileOps::restore(const QList<QUrl> &urls)
{
    if (urls.isEmpty())
        return;
    auto *job = BinJob::restore(urls);
    track(job, tr("Restoring %1").arg(itemsText(urls)), [this, job](bool) {
        if (!job->cancelled())
            copyBack(job->elsewhere());
    });
    job->start();
}

void FileOps::emptyTrash()
{
    auto *job = BinJob::empty();
    track(job, tr("Emptying the recycle bin"));
    job->start();
}

QString FileOps::uniqueName(const QUrl &dir, const QString &name, const QString &marker) const
{
    if (!dir.isLocalFile())
        return name;
    return uniqueFor(dir.toLocalFile(), name, marker, false);
}

void FileOps::newFolder(const QUrl &parent, const QString &name)
{
    const QUrl wanted = childUrl(parent, name);
    if (!startMaking(wanted))
        return;
    lookUp(parent, [parent, name] { return parent.isLocalFile() ? uniqueFor(parent.toLocalFile(), name, QString(), true) : name; },
           [this, parent, wanted](const QString &finalName) {
        const QUrl url = childUrl(parent, nameOn(parent, finalName));
        if (url.isLocalFile()) {
            run(FileJob::makeFolder(url.toLocalFile()), OwnStep::Folder, tr("Creating a folder"), [this, url, wanted](bool ok) {
                m_making.remove(wanted);
                if (ok)
                    Q_EMIT created(url);
            });
            return;
        }
        auto *job = KIO::mkdir(url);
        KIO::FileUndoManager::self()->recordJob(KIO::FileUndoManager::Mkdir, {}, url, job);
        track(job, tr("Creating a folder"), [this, url, wanted](bool ok) {
            m_making.remove(wanted);
            if (ok)
                Q_EMIT created(url);
        });
    });
}

void FileOps::newFile(const QUrl &parent, const QString &name)
{
    const QUrl wanted = childUrl(parent, name);
    if (!startMaking(wanted))
        return;
    lookUp(parent, [parent, name] { return parent.isLocalFile() ? uniqueFor(parent.toLocalFile(), name, QString(), false) : name; },
           [this, parent, wanted](const QString &finalName) {
        const QUrl url = childUrl(parent, nameOn(parent, finalName));
        if (url.isLocalFile()) {
            run(FileJob::makeFile(url.toLocalFile(), {}), OwnStep::MadeFile, tr("Creating a file"), [this, url, wanted](bool ok) {
                m_making.remove(wanted);
                if (ok)
                    Q_EMIT created(url);
            });
            return;
        }
        auto *job = KIO::storedPut(QByteArray(), url, -1);
        KIO::FileUndoManager::self()->recordJob(KIO::FileUndoManager::Put, {}, url, job);
        track(job, tr("Creating a file"), [this, url, wanted](bool ok) {
            m_making.remove(wanted);
            if (ok)
                Q_EMIT created(url);
        });
    });
}

QString FileOps::nameForDrive(const QUrl &dir, const QString &name) const { return nameOn(dir, name); }

void FileOps::rename(const QUrl &url, const QString &newNameIn)
{
    const QString newName = nameForDrive(url.adjusted(QUrl::RemoveFilename | QUrl::StripTrailingSlash), newNameIn.trimmed());
    if (!url.isValid() || url.fileName().isEmpty() || newName.isEmpty() || newName == url.fileName())
        return;
    if (newName.contains(QLatin1Char('/')) || newName == QLatin1String(".") || newName == QLatin1String("..")) {
        Q_EMIT failed(tr("Can't rename"), tr("That name isn't allowed."));
        return;
    }
    QUrl parent = url.adjusted(QUrl::RemoveFilename | QUrl::StripTrailingSlash);
    const QUrl target = childUrl(parent, newName);
    lookUp(parent, [url, target] {
        return target.isLocalFile() && (QFileInfo::exists(target.toLocalFile()) || QFileInfo(target.toLocalFile()).isSymLink())
            && QFileInfo(target.toLocalFile()).canonicalFilePath() != QFileInfo(url.toLocalFile()).canonicalFilePath();
    }, [this, url, target, newName](bool taken) {
        if (taken) {
            Q_EMIT failed(tr("Can't rename"), tr("A file or folder called “%1” already exists here.").arg(newName));
            return;
        }
        if (url.isLocalFile() && target.isLocalFile()) {
            run(FileJob::transfer({{url.toLocalFile(), target.toLocalFile(), FileJob::Fail, true}}), OwnStep::Renamed, tr("Renaming %1").arg(itemsText({url})), [this, target](bool ok) {
                if (ok)
                    Q_EMIT created(target);
            });
            return;
        }
        auto *job = KIO::moveAs(url, target);
        KIO::FileUndoManager::self()->recordJob(KIO::FileUndoManager::Rename, {url}, target, job);
        track(job, tr("Renaming %1").arg(itemsText({url})), [this, target](bool ok) {
            if (ok)
                Q_EMIT created(target);
        });
    });
}

void FileOps::renameMany(const QList<QUrl> &urls, const QUrl &edited, const QString &typedIn)
{
    QString typed = typedIn.trimmed();
    if (urls.size() < 2 || typed.isEmpty() || typed == edited.fileName())
        return;
    // each keeps its own extension, as the MIME database knows it
    auto extensionOf = [](const QString &name) {
        const QString suffix = QMimeDatabase().suffixForFileName(name);
        return suffix.isEmpty() ? QString() : QLatin1Char('.') + suffix;
    };
    // the name was typed on one file: its extension is not part of the shared name
    const QString editedExt = extensionOf(edited.fileName());
    if (!editedExt.isEmpty() && typed.endsWith(editedExt, Qt::CaseInsensitive))
        typed.chop(editedExt.size());
    if (typed.isEmpty() || typed.contains(QLatin1Char('/'))) {
        Q_EMIT failed(tr("Can't rename"), tr("That name isn't allowed."));
        return;
    }
    typed = nameForDrive(edited.adjusted(QUrl::RemoveFilename | QUrl::StripTrailingSlash), typed);
    for (const QUrl &u : urls)
        if (!u.isLocalFile())
            return;
    // every number is checked against what is on disk first, so nothing can be overwritten and the job never stops half way
    lookUp(edited, [urls, typed, extensionOf] {
        QList<FileJob::Item> items;
        QSet<QString> claimed;
        int number = 1;
        for (const QUrl &u : urls) {
            const QFileInfo fi(u.toLocalFile());
            const QString ext = fi.isDir() && !fi.isSymLink() ? QString() : extensionOf(u.fileName());
            for (;; ++number) {
                const QString target = QStringLiteral("%1 (%2)").arg(typed).arg(number) + ext;
                const QString targetPath = fi.absolutePath() + QLatin1Char('/') + target;
                const bool free = !claimed.contains(target.toLower()) && !QFileInfo::exists(targetPath) && !QFileInfo(targetPath).isSymLink();
                if (free) {
                    items.append({u.toLocalFile(), targetPath, FileJob::Fail, true});
                    claimed.insert(target.toLower());
                    ++number;
                    break;
                }
            }
        }
        return items;
    }, [this, urls](const QList<FileJob::Item> &items) {
        auto *job = FileJob::transfer(items);
        run(job, OwnStep::Renamed, tr("Renaming %1").arg(itemsText(urls)), [this, job](bool) {
            for (const FileJob::Item &i : job->done())
                Q_EMIT created(QUrl::fromLocalFile(i.to));
        });
    });
}

// a free name for each, in `inDir` or (empty) next to it: {item, where its copy or shortcut goes}
static QList<QPair<QUrl, QUrl>> placesFor(const QList<QUrl> &urls, const QString &marker, const QString &inDir)
{
    QList<QPair<QUrl, QUrl>> out;
    QHash<QString, QSet<QString>> claimed; // folder -> names (lower case) earlier items of this call take there
    for (const QUrl &u : urls) {
        if (!u.isLocalFile())
            continue;
        const QFileInfo fi(u.toLocalFile());
        const QString dir = inDir.isEmpty() ? fi.absolutePath() : inDir;
        const QString fresh = uniqueFor(dir, fi.fileName(), marker, fi.isDir() && !fi.isSymLink(), claimed.value(dir));
        claimed[dir].insert(fresh.toLower());
        out.append({u, QUrl::fromLocalFile(dir + QLatin1Char('/') + fresh)});
    }
    return out;
}

void FileOps::duplicate(const QList<QUrl> &urls)
{
    if (urls.isEmpty())
        return;
    lookUp(sharedOne(urls, urls.first()), [urls] { return placesFor(urls, QStringLiteral("copy"), {}); }, [this](const QList<QPair<QUrl, QUrl>> &places) {
        QList<FileJob::Item> items;
        QList<QUrl> from;
        for (const auto &[u, target] : places) {
            items.append({u.toLocalFile(), target.toLocalFile()});
            from.append(u);
        }
        if (items.isEmpty())
            return;
        auto *job = FileJob::transfer(items);
        run(job, OwnStep::Copied, tr("Copying %1").arg(itemsText(from)), [this, job](bool) {
            for (const FileJob::Item &i : job->done())
                Q_EMIT created(QUrl::fromLocalFile(i.to));
        });
    });
}

void FileOps::makeShortcuts(const QList<QUrl> &urls, const QUrl &destDir)
{
    if (!destDir.isLocalFile()) {
        Q_EMIT failed(tr("Can't make a shortcut"), tr("Shortcuts can only be made in folders on this computer."));
        return;
    }
    if (urls.isEmpty())
        return;
    const QString dir = QDir::cleanPath(destDir.toLocalFile());
    lookUp(sharedOne(urls, destDir), [urls, dir] { return placesFor(urls, QStringLiteral("shortcut"), dir); }, [this](const QList<QPair<QUrl, QUrl>> &places) {
        QList<FileJob::Item> items;
        QList<QUrl> from;
        for (const auto &[u, target] : places) {
            items.append({u.toLocalFile(), target.toLocalFile()});
            from.append(u);
        }
        if (items.isEmpty())
            return;
        auto *job = FileJob::makeLinks(items);
        run(job, OwnStep::Links, tr("Making a shortcut to %1").arg(itemsText(from)), [this, job](bool) {
            for (const FileJob::Item &i : job->done())
                Q_EMIT created(QUrl::fromLocalFile(i.to));
        });
    });
}

static QList<FileJob::Item> turnedRound(const QList<FileJob::Item> &moves)
{
    QList<FileJob::Item> out;
    for (auto i = moves.crbegin(); i != moves.crend(); ++i)
        out.append({i->to, i->from, i->clash, true});
    return out;
}

void FileOps::undone(OwnStep step, OwnStep back, const End &end)
{
    m_ownUndoing = false;
    const bool any = !back.items.isEmpty() || !back.files.isEmpty();
    // The rest can be undone later: what was in the way can be cleared. When nothing at all could be undone twice, the
    // older ones get their turn
    if (!end.ok && (any || end.cancelled || !step.tried) && leave(step, back, end.partly)) {
        step.tried = !end.cancelled;
        keep(step);
    }
    if (any && !m_newSince) {
        back.tried = false;
        keepForRedo(back);
    }
    if (end.ok && step.kind != OwnStep::IntoBin && step.kind != OwnStep::OutOfBin)
        Q_EMIT toast(tr("Undone"));
}

void FileOps::undo()
{
    if (!canUndo())
        return;
    if (!ownStepIsNext()) {
        m_redoOrder.append(false);
        KIO::FileUndoManager::self()->undo();
        return;
    }
    const OwnStep step = m_ownUndo.takeLast();
    m_ownUndoing = true;
    m_newSince = false;
    Q_EMIT undoChanged();
    switch (step.kind) {
    case OwnStep::IntoBin:
    case OwnStep::OutOfBin: {
        auto *job = step.kind == OwnStep::IntoBin ? BinJob::restoreTo(step.items) : BinJob::throwAway(pathsOf(step.items));
        track(job, tr("Undo"), [this, job, step](bool ok) {
            OwnStep back = step;
            back.items = job->done();
            OwnStep left = step;
            for (const BinJob::Step &far : job->elsewhere()) // (it came from another drive and is copied there now)
                left.items.removeIf([&far](const BinJob::Step &i) { return i.path == far.path; });
            undone(left, back, {ok, job->cancelled()});
            if (!job->cancelled())
                copyBack(job->elsewhere());
        });
        job->start();
        break;
    }
    case OwnStep::MadeFile: {
        auto *job = BinJob::throwAway(pathsOf(step.items));
        track(job, tr("Undo"), [this, job, step](bool ok) {
            OwnStep back = step;
            back.items = job->done();
            if (ok || job->cancelled()) {
                undone(step, back, {ok, job->cancelled()});
                return;
            }
            // its drive has no bin: one that nothing was written into can go all the same
            auto *empty = FileJob::takeBackEmptyFile(step.items.constFirst().path);
            track(empty, tr("Undo"), [this, empty, step, back, why = job->errorString()](bool ok) mutable {
                back.files = empty->done();
                if (!ok)
                    Q_EMIT failed(tr("Undo"), why);
                undone(step, back, {ok});
            }, true);
            empty->start();
        }, true);
        job->start();
        break;
    }
    case OwnStep::Copied: {
        auto *job = FileJob::takeBackCopies(step.files, step.begun, step.ended);
        track(job, tr("Undo"), [this, job, step](bool ok) {
            OwnStep back = step;
            back.files = job->done();
            QList<QUrl> rest; // changed since, or all there is of it by now
            for (const QString &p : job->rest())
                rest.append(QUrl::fromLocalFile(p));
            if (job->cancelled()) // they stay
                back.files.removeIf([job](const FileJob::Item &i) { return job->rest().contains(i.to); });
            if (rest.isEmpty() || job->cancelled()) {
                undone(step, back, {ok, job->cancelled()});
                return;
            }
            auto *bin = BinJob::throwAway(rest);
            track(bin, tr("Undo"), [this, bin, step, back, rest](bool ok) mutable {
                QSet<QString> stay;
                for (const QUrl &u : rest)
                    stay.insert(u.toLocalFile());
                for (const BinJob::Step &i : bin->done())
                    stay.remove(i.path);
                back.files.removeIf([&stay](const FileJob::Item &i) { return stay.contains(i.to); });
                undone(step, back, {ok, bin->cancelled()});
                if (ok)
                    Q_EMIT toast(tr("Undone. %1 went to the recycle bin: changed, or without an original.").arg(itemsText(rest)));
            });
            bin->start();
        });
        job->start();
        break;
    }
    case OwnStep::Moved:
    case OwnStep::Renamed:
    case OwnStep::Folder:
    case OwnStep::Links: {
        auto *job = step.kind == OwnStep::Folder ? FileJob::takeBackFolder(step.files.constFirst().to)
            : step.kind == OwnStep::Links ? FileJob::takeBackLinks(step.files) : FileJob::transfer(turnedRound(step.files));
        track(job, tr("Undo"), [this, job, step](bool ok) {
            OwnStep back = step;
            back.files = step.kind == OwnStep::Folder || step.kind == OwnStep::Links ? job->done() : turnedRound(job->done());
            undone(step, back, endOf(job));
        });
        job->start();
        break;
    }
    }
}

void FileOps::redo()
{
    if (!canRedo())
        return;
    if (!m_redoOrder.takeLast()) {
        m_kioRedoing = true;
        KIO::FileUndoManager::self()->redo();
        return;
    }
    const OwnStep step = m_redoing = m_ownRedo.takeLast();
    m_ownUndoing = true;
    m_newSince = false;
    Q_EMIT undoChanged();
    switch (step.kind) {
    case OwnStep::IntoBin: throwAway(pathsOf(step.items), step.serial); break;
    case OwnStep::OutOfBin: moveOut(step.items, {}, step.serial); break;
    case OwnStep::MadeFile: {
        if (step.items.isEmpty()) { // it wasn't put in the bin
            run(FileJob::makeFile(step.files.constFirst().to, {}), step.kind, tr("Redo"), {}, step.serial);
            break;
        }
        auto *job = BinJob::restoreTo(step.items);
        track(job, tr("Redo"), [this, job, step, since = m_replacements](bool ok) {
            OwnStep again{step.kind, step.serial, job->done()};
            again.since = since;
            remember(again, step.serial, {ok, job->cancelled()});
        });
        job->start();
        break;
    }
    case OwnStep::Copied:
    case OwnStep::Moved:
    case OwnStep::Renamed: run(FileJob::transfer(step.files), step.kind, tr("Redo"), {}, step.serial); break;
    case OwnStep::Folder: run(FileJob::makeFolder(step.files.constFirst().to), step.kind, tr("Redo"), {}, step.serial); break;
    case OwnStep::Links: run(FileJob::makeLinks(step.files), step.kind, tr("Redo"), {}, step.serial); break;
    }
}
