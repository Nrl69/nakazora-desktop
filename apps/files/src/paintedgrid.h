#pragma once

#include "paintedview.h"

#include <QElapsedTimer>

class FolderPreviews;

// The icon view: big tiles with real thumbnails; a folder shows up to three of the pictures inside it.
class PaintedGrid : public PaintedView
{
    Q_OBJECT
    Q_PROPERTY(int iconSize READ iconSize WRITE setIconSize NOTIFY iconSizeChanged)
    // which pictures a folder holds (the application's FolderPreviews)
    Q_PROPERTY(QObject *previews READ previews WRITE setPreviews NOTIFY previewsChanged)
    // true while the search also lists items from subfolders: each then says where it lives
    Q_PROPERTY(bool showOrigin MEMBER m_showOrigin NOTIFY stateChanged)
    // how long a thumbnail takes to fade in when it arrives after its tile was shown (0: it just appears)
    Q_PROPERTY(int fadeMs MEMBER m_fadeMs NOTIFY stateChanged)
    Q_PROPERTY(int columns READ columns NOTIFY contentHeightChanged)
    Q_PROPERTY(qreal cellHeight READ cellH NOTIFY iconSizeChanged)

public:
    explicit PaintedGrid(QQuickItem *parent = nullptr);

    int iconSize() const { return m_icon; }
    void setIconSize(int px);
    QObject *previews() const;
    void setPreviews(QObject *p);
    int columns() const { return qMax(1, int(width() / (m_icon + 30))); }

    int rowAt(qreal x, qreal y) const override;
    // the row this many lines of tiles further down (up when negative), in the same column where there is one;
    // `page`: a move that runs out of lines ends on the last (first) item instead of stopping short
    Q_INVOKABLE int rowBeside(int row, int lines, bool page) const;
    QList<int> rowsInRect(const QRectF &rect) const override;
    QRectF rowRect(int row) const override;
    bool nameIsCut(int row) override;

Q_SIGNALS:
    void iconSizeChanged();
    void previewsChanged();

protected:
    std::unique_ptr<Frame> buildFrame() override;
    void forget(int first, int last) override;
    void afterFrame() override;
    qreal bodyHeight(int rows) const override;
    void rowsBetween(const Section &s, qreal from, qreal to, int &first, int &last) const override;

private:
    struct Name {
        QStaticText lines[2];
        int count = 0;
    };
    qreal cellW() const { return width() / columns(); }
    qreal artH() const { return m_icon * 0.78; }
    qreal cellH() const { return artH() + 58; }
    const Name &nameFor(int row, int width);
    int lineStep(int row, bool down) const;
    int m_textW = 0; // the width a name gets in a tile, as of the last frame

    QPointer<FolderPreviews> m_previews;
    QHash<int, Name> m_names;
    QList<QUrl> m_foldersShown;    // in the frame built last
    QSet<int> m_waiting;           // rows drawn without their thumbnail so far
    QHash<int, qint64> m_arrived;  // rows whose thumbnail is fading in -> when it came
    QElapsedTimer m_clock;
    QTimer m_fadeTick;
    int m_fadeMs = 0;
    int m_icon = 96;
    bool m_showOrigin = false;
};
