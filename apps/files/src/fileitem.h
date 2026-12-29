#pragma once

#include <QExplicitlySharedDataPointer>
#include <QFile>
#include <QSharedData>
#include <QString>
#include <QUrl>
#include <fcntl.h>
#include <sys/stat.h>

// One item of a folder, as small as the views allow: a folder of 100 000 files holds 100 000 of these. A QUrl or
// KFileItem per file would cost more memory than everything else together, so addresses are put together when asked for.
struct FileItem {
    // what an item that is not simply `dir`/`name` needs besides (the recycle bin, sftp:/, smb:/ ...)
    struct Remote : QSharedData {
        QUrl url;
        QString localPath;
        QString origin, deleted;  // recycle bin: where it was, and when it was deleted
    };

    QString name;
    QString dir;        // the folder it is in, without a slash at the end ("" is /); shared by all items of a folder
    QExplicitlySharedDataPointer<const Remote> remote; // null: a plain local file
    qint64 size = 0;
    qint64 mtime = 0;   // ms since the epoch
    bool isDir = false;
    bool isLink = false;
    bool isHidden = false;
    bool hasTime = false;

    bool isLocal() const { return !remote || remote->url.isLocalFile(); }
    QString localPath() const { return remote ? remote->localPath : dir + QLatin1Char('/') + name; }
    QUrl url() const { return remote ? remote->url : QUrl::fromLocalFile(localPath()); }

    // whether a new listing says the same about it (a folder's own size is shown nowhere)
    bool sameAs(const FileItem &o) const
    {
        return (isDir || size == o.size) && mtime == o.mtime && isDir == o.isDir && isLink == o.isLink && isHidden == o.isHidden && hasTime == o.hasTime
            && name == o.name && (!remote || (o.remote && remote->origin == o.remote->origin && remote->deleted == o.remote->deleted));
    }

    // From what lstat said about `path`. A link reads as what it points to (a link to a folder is a folder); one that
    // points nowhere is an empty file with the link's own time, as KIO describes it.
    static FileItem fromStat(const QString &dir, const QString &name, const char *path, const struct stat &lst, int dirFd = AT_FDCWD)
    {
        FileItem i;
        i.dir = dir;
        i.name = name;
        i.isLink = S_ISLNK(lst.st_mode);
        i.isHidden = name.size() > 1 && name.at(0) == QLatin1Char('.');
        struct stat st = lst;
        const bool nowhere = i.isLink && fstatat(dirFd, path, &st, 0) != 0;
        if (nowhere)
            st = lst;
        i.isDir = S_ISDIR(st.st_mode);
        i.size = nowhere ? 0 : qint64(st.st_size);
        i.mtime = qint64(st.st_mtim.tv_sec) * 1000;
        i.hasTime = true;
        return i;
    }
};
