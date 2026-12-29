#pragma once

#include <QAbstractListModel>
#include <QPointer>

class Opener;

// What the archive window lists: one folder inside an archive (folders first), or, while a search text is set,
// everything below that folder whose name holds the text. Sorted here, so the window gets rows on demand instead of
// 20 000 JavaScript objects at once, which would be slow to hand over.
class ArchiveModel : public QAbstractListModel
{
    Q_OBJECT
    Q_PROPERTY(QObject *opener READ opener WRITE setOpener NOTIFY changed)
    Q_PROPERTY(QString archive READ archive WRITE setArchive NOTIFY changed)
    Q_PROPERTY(QString inner READ inner WRITE setInner NOTIFY changed)
    Q_PROPERTY(QString filter READ filter WRITE setFilter NOTIFY changed)
    Q_PROPERTY(int sortKey READ sortKey WRITE setSortKey NOTIFY changed)
    Q_PROPERTY(bool sortDescending READ sortDescending WRITE setSortDescending NOTIFY changed)
    Q_PROPERTY(int count READ count NOTIFY countChanged)
public:
    enum SortKey { SortName, SortSize, SortType };
    Q_ENUM(SortKey)
    enum Role { NameRole = Qt::UserRole + 1, PathRole, DirRole, IconRole, ImageRole, BytesRole, SizeTextRole, WhereRole };

    explicit ArchiveModel(QObject *parent = nullptr);
    QObject *opener() const;
    void setOpener(QObject *o);
    QString archive() const { return m_archive; }
    void setArchive(const QString &a);
    QString inner() const { return m_inner; }
    void setInner(const QString &i);
    QString filter() const { return m_filter; }
    void setFilter(const QString &f);
    int sortKey() const { return m_sortKey; }
    void setSortKey(int k);
    bool sortDescending() const { return m_desc; }
    void setSortDescending(bool d);
    int count() const { return int(m_rows.size()); }

    int rowCount(const QModelIndex &parent = {}) const override { return parent.isValid() ? 0 : count(); }
    QVariant data(const QModelIndex &index, int role) const override;
    QHash<int, QByteArray> roleNames() const override;

    // one row as the window's functions use it: {name, path, dir, icon, image, bytes, size, where}
    Q_INVOKABLE QVariantMap get(int row) const;
    Q_INVOKABLE int indexOfPath(const QString &path) const;
    // read the archive's list again (it arrived, or the archive was changed)
    Q_INVOKABLE void reload();

Q_SIGNALS:
    void changed();
    void countChanged();

private:
    struct Row {
        QString name;
        QString path;  // inside the archive
        QString where; // the folder it is in, for search results
        bool dir = false;
        qint64 bytes = 0;
        int files = 0; // a folder: how many files it holds
        QString suffix;
    };
    QPointer<Opener> m_opener;
    QString m_archive, m_inner, m_filter;
    int m_sortKey = SortName;
    bool m_desc = false;
    QList<Row> m_rows;
    mutable QHash<QString, std::pair<QString, bool>> m_typeBySuffix; // file ending -> icon, is a picture
    const std::pair<QString, bool> &typeOf(const Row &r) const;
    QString sizeText(const Row &r) const;
};
