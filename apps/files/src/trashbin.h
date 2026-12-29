#pragma once

#include "fileitem.h"

#include <KJob>
#include <QList>
#include <QPair>
#include <QStringList>
#include <QUrl>
#include <atomic>
#include <memory>
#include <optional>

// The recycle bin, in the format all Linux desktops share (specifications.freedesktop.org/trash-spec): one in the home
// folder and one at the top of every other drive, "files" holding the items and "info" where each came from. KDE's own
// asks every mounted drive in turn, network drives included, before it shows anything.
//
// Everything here goes to the drives: never call it from the main thread. BinJob brings its own thread.
namespace TrashBin
{
struct Bin {
    QString dir;          // .../Trash or <drive>/.Trash-1000
    QString top;          // the drive's top folder, which the noted places are relative to ("" for the home bin)
    quint64 id = 0;       // the number in its items' addresses, the same as KDE's: trash:/<id>-<name in the bin>
    bool network = false; // may take long to answer, or never
};
// The home bin, then the other drives' (whether they have a bin yet isn't looked at).
// For tests: STARFILES_BINS_ONLY=/a:/b leaves all drives but these out, whatever is done ("": only the home bin is left),
// STARFILES_BINS_NETWORK=/a has a drive taken for a network drive.
QList<Bin> bins();

// What is in it. A bin that isn't there is empty.
QList<FileItem> list(const Bin &bin);
// What is in a folder that is in the bin
QList<FileItem> listFolder(const QUrl &folder, QString *error);

// Whether anything is in it
bool hasItems(const Bin &bin);

// Where an item really lies, and the name it had (in the bin it can have another). Null: it isn't there any more
struct Place {
    QString path;
    QString name;
};
std::optional<Place> find(const QUrl &url);

// An item's address as a path and back, for the bins that were looked at so far. No drive is asked: fine for the main
// thread. Empty: none of them
QString pathOf(const QUrl &url);
QUrl addressOf(const QString &path);

// An item as the last listing that had it described it, from memory: this one is fine for the main thread. Null: not listed
std::optional<FileItem> known(const QUrl &url);
}

// One change to the bin, on a thread of its own. Results are complete when the job ends, cancelled or not.
class BinJob : public KJob
{
    Q_OBJECT

public:
    enum Kind { Throw, Restore, Erase, Forget, Empty };
    struct Step {
        QString path; // where it was, or is again
        QUrl inBin;
        QByteArray note = {}; // what the bin has noted of it: a name in there is given to another item when it is free
    };
    static BinJob *throwAway(const QList<QUrl> &urls);
    // each goes back to where it came from, or to the path given here. Nothing that is there is ever replaced
    static BinJob *restore(const QList<QUrl> &inBin);
    static BinJob *restoreTo(const QList<Step> &steps);
    static BinJob *erase(const QList<QUrl> &inBin);
    // they were taken out by other means: only the bin's notes of them go, and only when they really are gone
    static BinJob *forget(const QList<QUrl> &inBin);
    static BinJob *empty();

    void start() override;

    QList<Step> done() const;       // what was moved, in or out
    QList<Step> elsewhere() const;  // Restore: came from another drive, so they have to be copied
    bool cancelled() const;

protected:
    bool doKill() override;

private:
    struct State;
    BinJob(Kind kind, QList<Step> steps);
    std::shared_ptr<State> m_state;
};
