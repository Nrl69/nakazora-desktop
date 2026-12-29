#pragma once

#include <QAbstractListModel>
#include <QFileSystemWatcher>
#include <QHash>
#include <QPointer>
#include <QSet>
#include <QUrl>

// The sidebar: the usual folders, drives (through Solid, so USB sticks appear and can be mounted/ejected) and the recycle bin.
class Places : public QAbstractListModel
{
    Q_OBJECT
    Q_PROPERTY(bool trashFull READ trashFull NOTIFY trashChanged)

public:
    enum Roles { NameRole = Qt::UserRole + 1, IconRole, UrlRole, KindRole, MountedRole, UsedRole, FreeTextRole, RemovableRole, GroupRole, IsDirRole };

    explicit Places(QObject *parent = nullptr);
    int rowCount(const QModelIndex &parent = {}) const override;
    QVariant data(const QModelIndex &index, int role) const override;
    QHash<int, QByteArray> roleNames() const override;

    bool trashFull() const { return m_trashFull; }
    // A drive that isn't mounted is mounted first; `openRequested` follows with its folder.
    // `asker` is the window part that was clicked in. This one model serves every window and file dialog, so each
    // answer names who asked: without it a click in one sidebar would move all the open windows to that place.
    Q_INVOKABLE void activate(int row, QObject *asker);
    Q_INVOKABLE void eject(int row, QObject *asker);
    Q_INVOKABLE QUrl urlAt(int row) const;
    Q_INVOKABLE QUrl trashUrl() const { return QUrl(QStringLiteral("trash:/")); }
    Q_INVOKABLE void refresh();
    // Pinned files and folders: their own section at the top of the sidebar, kept between runs.
    Q_INVOKABLE void pin(const QList<QUrl> &urls);
    Q_INVOKABLE void unpin(const QList<QUrl> &urls);
    Q_INVOKABLE bool isPinned(const QUrl &url) const;
    Q_INVOKABLE QString kindAt(int row) const;
    Q_INVOKABLE bool isDirAt(int row) const;

Q_SIGNALS:
    void trashChanged();
    void openRequested(const QUrl &url, QObject *asker);
    // a pinned file was clicked: it is opened with its app
    void openFileRequested(const QUrl &url, QObject *asker);
    void failed(const QString &text, QObject *asker);

private:
    struct Place {
        QString name;
        QString icon;
        QUrl url;
        QString kind; // place, device, trash
        QString group;
        QString udi;
        bool mounted = true;
        bool removable = false;
        double used = -1;
        QString freeText;
        bool isDir = true;
    };
    void updateTrash();
    void showTrash(); // its icon, from what is known of the bins
    void savePins() const;
    // pins on a network share: what is there is asked aside, and the sidebar follows when the answer comes
    struct PinFacts {
        bool exists = true;
        bool isDir = true;
        QString icon;
    };
    static PinFacts lookAtPin(const QString &path);
    void askPins(const QStringList &paths);
    QHash<QString, PinFacts> m_pinFacts;
    QSet<QString> m_pinsAsked; // no answer yet

    QList<Place> m_places;
    QSet<QString> m_watched;
    QFileSystemWatcher m_trashWatcher;
    QStringList m_pins; // local paths
    bool m_trashFull = false;
    bool m_homeFull = false;
    QHash<QString, bool> m_binsFull; // the other drives' bins, by their folder: asked on threads
    bool m_askingBins = false;
    bool m_askAgain = false;
};
