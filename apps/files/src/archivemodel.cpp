#include "archivemodel.h"
#include "opener.h"

#include <QCollator>
#include <QLocale>
#include <QMap>
#include <QMimeDatabase>
#include <algorithm>

ArchiveModel::ArchiveModel(QObject *parent)
    : QAbstractListModel(parent)
{
}

QObject *ArchiveModel::opener() const { return m_opener; }

void ArchiveModel::setOpener(QObject *o)
{
    if (m_opener == o)
        return;
    m_opener = qobject_cast<Opener *>(o);
    reload();
    Q_EMIT changed();
}

void ArchiveModel::setArchive(const QString &a)
{
    if (m_archive == a)
        return;
    m_archive = a;
    reload();
    Q_EMIT changed();
}

void ArchiveModel::setInner(const QString &i)
{
    if (m_inner == i)
        return;
    m_inner = i;
    reload();
    Q_EMIT changed();
}

void ArchiveModel::setFilter(const QString &f)
{
    if (m_filter == f)
        return;
    m_filter = f;
    reload();
    Q_EMIT changed();
}

void ArchiveModel::setSortKey(int k)
{
    if (m_sortKey == k)
        return;
    m_sortKey = k;
    reload();
    Q_EMIT changed();
}

void ArchiveModel::setSortDescending(bool d)
{
    if (m_desc == d)
        return;
    m_desc = d;
    reload();
    Q_EMIT changed();
}

void ArchiveModel::reload()
{
    QList<Row> rows;
    const QList<Opener::ArcFile> *files = m_opener ? m_opener->arcFiles(m_archive) : nullptr;
    if (files) {
        const QString prefix = m_inner.isEmpty() ? QString() : m_inner + QLatin1Char('/');
        QMap<QString, Row> dirs; // by path inside the archive
        auto suffixOf = [](const QString &name) {
            const qsizetype dot = name.lastIndexOf(QLatin1Char('.'));
            return dot > 0 ? name.mid(dot + 1).toLower() : QString();
        };
        for (const Opener::ArcFile &f : *files) {
            if (!f.path.startsWith(prefix))
                continue;
            const QString rest = f.path.mid(prefix.size());
            if (m_filter.isEmpty()) {
                const qsizetype slash = rest.indexOf(QLatin1Char('/'));
                if (slash < 0) {
                    rows.append({rest, f.path, QString(), false, f.size, 0, suffixOf(rest)});
                } else {
                    const QString name = rest.left(slash);
                    Row &d = dirs[prefix + name];
                    if (d.name.isEmpty()) {
                        d.name = name;
                        d.path = prefix + name;
                        d.dir = true;
                    }
                    ++d.files;
                    d.bytes += f.size;
                }
                continue;
            }
            // a search: the file when its own name fits, and every folder on the way to it whose name fits
            qsizetype from = 0;
            for (qsizetype slash = rest.indexOf(QLatin1Char('/')); slash >= 0; from = slash + 1, slash = rest.indexOf(QLatin1Char('/'), from)) {
                const QString name = rest.mid(from, slash - from);
                if (!name.contains(m_filter, Qt::CaseInsensitive))
                    continue;
                Row &d = dirs[prefix + rest.left(slash)];
                if (d.name.isEmpty()) {
                    d.name = name;
                    d.path = prefix + rest.left(slash);
                    d.where = from > 0 ? rest.left(from - 1) : QString();
                    d.dir = true;
                }
                ++d.files;
                d.bytes += f.size;
            }
            const QString name = rest.mid(from);
            if (name.contains(m_filter, Qt::CaseInsensitive))
                rows.append({name, f.path, from > 0 ? rest.left(from - 1) : QString(), false, f.size, 0, suffixOf(name)});
        }
        // Folders first, then files; inside each by the chosen key, names as the file views order them (2 before 10).
        // The keys are made once per row: comparing with the collator itself is too slow for 20 000 names.
        QCollator order;
        order.setNumericMode(true);
        order.setCaseSensitivity(Qt::CaseInsensitive);
        auto sorted = [&](QList<Row> list) {
            struct Keyed {
                QCollatorSortKey key;
                qsizetype at;
            };
            std::vector<Keyed> keys;
            keys.reserve(list.size());
            for (qsizetype i = 0; i < list.size(); ++i)
                keys.push_back({order.sortKey(list.at(i).name), i});
            std::stable_sort(keys.begin(), keys.end(), [&](const Keyed &a, const Keyed &b) {
                const Row &x = list.at(a.at), &y = list.at(b.at);
                int c = 0;
                if (m_sortKey == SortSize)
                    c = x.bytes < y.bytes ? -1 : x.bytes > y.bytes ? 1 : 0;
                else if (m_sortKey == SortType)
                    c = x.suffix.compare(y.suffix);
                if (c == 0)
                    c = a.key.compare(b.key);
                return m_desc ? c > 0 : c < 0;
            });
            QList<Row> out;
            out.reserve(list.size());
            for (const Keyed &k : keys)
                out.append(list.at(k.at));
            return out;
        };
        rows = sorted(dirs.values()) + sorted(rows);
    }
    const bool resized = rows.size() != m_rows.size();
    beginResetModel();
    m_rows = std::move(rows);
    endResetModel();
    if (resized)
        Q_EMIT countChanged();
}

const std::pair<QString, bool> &ArchiveModel::typeOf(const Row &r) const
{
    static const std::pair<QString, bool> folder{QStringLiteral("folder"), false};
    if (r.dir)
        return folder;
    // the type from the file ending, looked up once per ending
    auto it = m_typeBySuffix.find(r.suffix);
    if (it == m_typeBySuffix.end()) {
        static QMimeDatabase db;
        const QMimeType mime = db.mimeTypeForFile(r.name, QMimeDatabase::MatchExtension);
        it = m_typeBySuffix.insert(r.suffix, {mime.iconName(), mime.name().startsWith(QLatin1String("image/"))});
    }
    return *it;
}

QString ArchiveModel::sizeText(const Row &r) const
{
    if (r.bytes < 0)
        return {};
    const QLocale loc;
    const QString size = loc.formattedDataSize(r.bytes, 1, QLocale::DataSizeTraditionalFormat);
    return r.dir ? (r.files == 1 ? tr("1 file") : tr("%1 files").arg(r.files)) + QStringLiteral("  ·  ") + size : size;
}

QVariant ArchiveModel::data(const QModelIndex &index, int role) const
{
    if (!index.isValid() || index.row() < 0 || index.row() >= m_rows.size())
        return {};
    const Row &r = m_rows.at(index.row());
    switch (role) {
    case NameRole: return r.name;
    case PathRole: return r.path;
    case DirRole: return r.dir;
    case IconRole: return typeOf(r).first;
    case ImageRole: return typeOf(r).second;
    case BytesRole: return double(r.bytes);
    case SizeTextRole: return sizeText(r);
    case WhereRole: return r.where;
    }
    return {};
}

QHash<int, QByteArray> ArchiveModel::roleNames() const
{
    return {{NameRole, "name"}, {PathRole, "path"}, {DirRole, "dir"}, {IconRole, "icon"}, {ImageRole, "image"},
            {BytesRole, "bytes"}, {SizeTextRole, "sizeText"}, {WhereRole, "where"}};
}

QVariantMap ArchiveModel::get(int row) const
{
    if (row < 0 || row >= m_rows.size())
        return {};
    const Row &r = m_rows.at(row);
    return {{QStringLiteral("name"), r.name}, {QStringLiteral("path"), r.path}, {QStringLiteral("dir"), r.dir},
            {QStringLiteral("icon"), typeOf(r).first}, {QStringLiteral("image"), typeOf(r).second},
            {QStringLiteral("bytes"), double(r.bytes)}, {QStringLiteral("size"), sizeText(r)}, {QStringLiteral("where"), r.where}};
}

int ArchiveModel::indexOfPath(const QString &path) const
{
    for (int i = 0; i < m_rows.size(); ++i)
        if (m_rows.at(i).path == path)
            return i;
    return -1;
}
