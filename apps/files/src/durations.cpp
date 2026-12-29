#include "durations.h"

#include <QSet>

#include <QCoreApplication>
#include <QSharedPointer>
#include <QFileInfo>
#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>
#include <QStandardPaths>
#include <QDir>

Durations *Durations::instance()
{
    static Durations *d = new Durations; // lives for the whole run
    return d;
}

Durations::Durations()
{
    m_file = QStandardPaths::writableLocation(QStandardPaths::CacheLocation) + QStringLiteral("/durations.json");
    m_saveTimer.setSingleShot(true);
    m_saveTimer.setInterval(3000);
    connect(&m_saveTimer, &QTimer::timeout, this, &Durations::save);
    load();
}

QString Durations::keyFor(const QString &path, qint64 size, qint64 mtimeMs)
{
    return path + QLatin1Char('|') + QString::number(size) + QLatin1Char('|') + QString::number(mtimeMs);
}

double Durations::lookup(const QString &path, qint64 size, qint64 mtimeMs) const
{
    const double v = m_cache.value(keyFor(path, size, mtimeMs), -1);
    return v < 0 ? -1 : v;
}

void Durations::request(const QList<Item> &items)
{
    m_queue.clear();
    for (const Item &it : items)
        if (!m_cache.contains(keyFor(it.path, it.size, it.mtimeMs)))
            m_queue.enqueue(it);
    pump();
    if (m_queue.isEmpty() && m_running == 0)
        Q_EMIT idle();
}

void Durations::prioritise(const QList<Item> &items)
{
    QSet<QString> waiting;
    for (const Item &it : std::as_const(m_queue))
        waiting.insert(it.path);
    // in reverse so the first asked ends up first in line
    for (auto it = items.crbegin(); it != items.crend(); ++it) {
        if (m_cache.contains(keyFor(it->path, it->size, it->mtimeMs)))
            continue;
        if (waiting.contains(it->path)) {
            for (qsizetype i = 0; i < m_queue.size(); ++i)
                if (m_queue.at(i).path == it->path) {
                    m_queue.removeAt(i);
                    break;
                }
        }
        m_queue.prepend(*it);
    }
    pump();
}

void Durations::pump()
{
    while (m_running < 3 && !m_queue.isEmpty())
        start(m_queue.dequeue());
}

void Durations::start(const Item &item)
{
    ++m_running;
    auto *p = new QProcess(this);
    // niceness 19, 2 GB of address space, 20 s of CPU; and a wall clock limit below. The "file:" in front keeps a file
    // called "-something" from being read as an option.
    const QStringList args{QStringLiteral("-n"), QStringLiteral("19"), QStringLiteral("prlimit"), QStringLiteral("--as=2147483648"), QStringLiteral("--cpu=20"),
                           QStringLiteral("ffprobe"), QStringLiteral("-v"), QStringLiteral("error"), QStringLiteral("-show_entries"), QStringLiteral("format=duration"),
                           QStringLiteral("-of"), QStringLiteral("csv=p=0"), QStringLiteral("file:") + item.path};
    auto *timeout = new QTimer(p);
    timeout->setSingleShot(true);
    timeout->setInterval(10000);
    connect(timeout, &QTimer::timeout, p, [p] { p->kill(); });

    // one place that records the answer, whatever way the process ended
    auto done = QSharedPointer<bool>::create(false);
    auto finish = [this, p, item, done](const QString &out) {
        if (*done)
            return;
        *done = true;
        bool ok = false;
        const double secs = out.trimmed().toDouble(&ok);
        m_cache.insert(keyFor(item.path, item.size, item.mtimeMs), ok && secs >= 0 ? secs : -2.0); // -2: unreadable, not asked again
        m_dirty = true;
        m_saveTimer.start();
        p->deleteLater();
        --m_running;
        if (ok && secs >= 0)
            Q_EMIT ready(item.path);
        pump();
        if (m_queue.isEmpty() && m_running == 0)
            Q_EMIT idle();
    };
    connect(p, &QProcess::finished, this, [p, finish] { finish(QString::fromUtf8(p->readAllStandardOutput())); });
    connect(p, &QProcess::errorOccurred, this, [finish](QProcess::ProcessError e) {
        if (e == QProcess::FailedToStart)
            finish(QString());
    });
    timeout->start();
    p->start(QStringLiteral("nice"), args);
}

void Durations::load()
{
    QFile f(m_file);
    if (!f.open(QIODevice::ReadOnly))
        return;
    const QJsonObject o = QJsonDocument::fromJson(f.readAll()).object();
    for (auto it = o.begin(); it != o.end(); ++it)
        m_cache.insert(it.key(), it.value().toDouble(-2));
}

void Durations::save()
{
    if (!m_dirty)
        return;
    m_dirty = false;
    // keep the file from growing for ever: past 60 000 entries start again
    if (m_cache.size() > 60000)
        m_cache.clear();
    QDir().mkpath(QFileInfo(m_file).absolutePath());
    QJsonObject o;
    for (auto it = m_cache.cbegin(); it != m_cache.cend(); ++it)
        o.insert(it.key(), it.value());
    QFile f(m_file + QStringLiteral(".tmp"));
    if (f.open(QIODevice::WriteOnly)) {
        f.write(QJsonDocument(o).toJson(QJsonDocument::Compact));
        f.close();
        QFile::remove(m_file);
        f.rename(m_file);
    }
}
