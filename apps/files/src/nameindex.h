#pragma once

#include <QByteArray>
#include <QList>
#include <QString>
#include <atomic>
#include <functional>

// The names of every file and folder on the indexed drives, kept in one file per drive in the cache folder, so that
// "search everywhere" answers at once instead of walking the drives. Nothing of it is held in memory: a search maps
// the files, scans them and lets go again. The index is built by a walk at the lowest priority (folder entries only,
// no file is opened or asked about).
namespace NameIndex
{
struct Root {
    QString path;
    bool slow = false; // a drive where a walk costs (NTFS, exFAT, FAT): once a day at most, in a helper of its own
};
// The drives that are indexed: the mounted local file systems the user sees, from the mount table.
// STARFILES_INDEX_ROOTS=/a:/b names them instead, STARFILES_INDEX_SLOW=/c:/d the slow ones (tests).
QList<Root> roots();
// when this drive's index was built (seconds since 1970), 0 when it has none
qint64 builtAt(const QString &root);
// Walks the drive and writes its index. False when stopped or when it couldn't be written (the old one stays).
bool build(const Root &root, const std::atomic_bool &cancel);
// Builds the indexes that are missing or older than maxAgeSecs. For a worker thread: it returns when they are done.
// Slow drives are left out unless `slowToo`; they come last and under a lock of their own, so a search that waits for
// the others never waits for them.
void refresh(int maxAgeSecs, bool slowToo, const std::atomic_bool &cancel);
// Every indexed name that contains `needle` (letters A-Z in either case), at most `limit` of them, as full paths.
// `hidden`: also names that start with a dot and what lies in such folders. Returns how many were found.
// Every drive gets its share of the limit (one with thousands of hits must not keep the others out); `more` is set
// when a drive had more than its share.
int search(const QString &needle, bool hidden, int limit, const std::atomic_bool &cancel,
           const std::function<void(const QByteArray &path)> &found, bool *more = nullptr);
// every drive that is searched has an index (a slow drive counts only with `slowToo`)
bool ready(bool slowToo);
// Reading every folder of an NTFS drive leaves hundreds of MB of the system's memory full of file records, which
// nothing gives back until memory runs short. So such a drive is walked by a helper, this same program started with
// "--index-drive <root>" in a systemd scope: the records are counted to the scope, and the helper hands them back
// before it ends. For main(), before anything else: true when this process is that helper (its work is done then,
// `exitCode` is what to return).
bool ranAsHelper(int argc, char **argv, int *exitCode);
}
