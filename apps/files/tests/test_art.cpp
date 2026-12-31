#include "art.h"
#include "clockstyle.h"
#include "iconprovider.h"

#include <QDirIterator>
#include <QGuiApplication>
#include <QPainter>
#include <QDir>
#include <QIcon>
#include <QRegularExpression>
#include <QtMath>
#include <QSaveFile>
#include <QTemporaryDir>
#include <QTest>

namespace {
int inked(const QImage &i)
{
    int n = 0;
    for (int y = 0; y < i.height(); ++y)
        for (int x = 0; x < i.width(); ++x)
            n += qAlpha(i.pixel(x, y)) > 40;
    return n;
}
}

class TestArt : public QObject
{
    Q_OBJECT

private Q_SLOTS:
    // A name without a line icon of our own falls back to the system's theme, a coloured picture among white lines
    void everyIconNamedInTheWindowsIsOurs()
    {
        QSet<QString> names;
        const QRegularExpression named(QStringLiteral("\\b(?:icon|name): [^,;}\\n]*"));
        const QRegularExpression quoted(QStringLiteral("\"([a-z]+(?:-[a-z]+)*)\""));
        QDirIterator files(QStringLiteral(SOURCE_DIR "/qml"), {QStringLiteral("*.qml")}, QDir::Files);
        while (files.hasNext()) {
            QFile f(files.next());
            QVERIFY(f.open(QIODevice::ReadOnly));
            const QStringList lines = QString::fromUtf8(f.readAll()).remove(QRegularExpression(QStringLiteral("[!=]== \"[a-z]+\""))).split(QLatin1Char('\n'));
            for (const QString &line : lines) {
                if (!line.contains(QLatin1String("icon:")) && !line.contains(QLatin1String("Icon {")))
                    continue;
                for (auto part = named.globalMatch(line); part.hasNext();)
                    for (auto name = quoted.globalMatch(part.next().captured()); name.hasNext();)
                        names.insert(name.next().captured(1));
            }
        }
        for (const char *more : {"user-home", "user-desktop", "folder-documents", "folder-download", "folder-music", "folder-pictures", "folder-videos", "user-trash",
                                 "user-trash-full", "computer", "drive-harddisk", "drive-harddisk-root", "drive-removable-media-usb", "network-server", "network-workgroup",
                                 "archive-extract", "archive-insert"})
            names.insert(QLatin1String(more));
        QVERIFY2(names.size() > 45, qPrintable(QString::number(names.size()))); // the search still finds them
        QStringList missing;
        for (const QString &name : std::as_const(names))
            if (const char32_t glyph = Art::glyph(name); !glyph || inked(Art::line(glyph, 32, Qt::white)) < 20)
                missing.append(name);
        QVERIFY2(missing.isEmpty(), qPrintable(missing.join(QLatin1Char(' '))));
    }

    // the icons of apps in "Open with" stay their own, also where one is named like a type of file
    void anAppKeepsItsIcon()
    {
        for (const char *name : {"vlc", "zen-browser", "text-editor", "image-viewer", "video-player", "org.kde.konsole", ""})
            QCOMPARE(quint32(Art::glyph(QLatin1String(name))), 0u);
    }

    void theLabelIsTheEnding_data()
    {
        QTest::addColumn<QString>("name");
        QTest::addColumn<QString>("label");
        QTest::newRow("song") << "a song.mp3" << "MP3";
        QTest::newRow("last ending counts") << "backup.tar.gz" << "GZ";
        QTest::newRow("a text needs none") << "notes.txt" << "";
        QTest::newRow("no ending") << "Makefile" << "";
        QTest::newRow("hidden, no ending") << ".bashrc" << "";
        QTest::newRow("a version") << "libfoo.so.12" << "";
        QTest::newRow("too long") << "film.torrent" << "";
        QTest::newRow("no word") << "what.a b" << "";
        QTest::newRow("dot at the end") << "odd." << "";
        QTest::newRow("Arabic") << QStringLiteral("ملف.نص") << QStringLiteral("نص");
    }
    void theLabelIsTheEnding()
    {
        QFETCH(QString, name);
        QTEST(Art::label(name), "label");
    }

    // types that look alike by name get different sheets: compared by the colour at the sheet's left edge
    void kindsAreToldApart()
    {
        const auto colour = [](const char *type) { return Art::file(QLatin1String(type), {}, 100).pixelColor(20, 60); };
        const auto same = [&](const char *a, const char *b) { return colour(a) == colour(b); };
        QVERIFY(same("application-zip", "application-vnd.rar"));
        QVERIFY(same("application-zip", "application-x-compressed-tar"));
        QVERIFY(!same("application-zip", "application-epub+zip"));
        QVERIFY(!same("application-zip", "application-x-java-archive"));
        QVERIFY(same("application-vnd.openxmlformats-officedocument.spreadsheetml.sheet", "text-csv"));
        QVERIFY(same("application-vnd.openxmlformats-officedocument.wordprocessingml.document", "application-msword"));
        QVERIFY(!same("application-vnd.openxmlformats-officedocument.wordprocessingml.document", "application-json"));
        QVERIFY(same("application-vnd.microsoft.portable-executable", "application-x-executable"));
        QVERIFY(!same("application-x-sharedlib", "application-x-executable"));
        QVERIFY(same("text-x-c++src", "text-x-python"));
        QVERIFY(same("text-plain", "text-x-log"));
        QVERIFY(!same("text-plain", "text-x-c++src"));
        QVERIFY(!same("application-pdf", "text-plain"));
        QVERIFY(!same("application-octet-stream", "application-pdf"));
    }

    // every size and scale the views use, with and without pictures; the folder is never cut off by its margin
    void folders()
    {
        QImage blue(90, 60, QImage::Format_RGB32);
        blue.fill(QColor(20, 60, 220));
        for (const qreal scale : {1.0, 1.25, 2.0}) {
            for (const qreal w : {24.0, 64.0, 96.0, 136.0, 256.0}) {
                const QSizeF size(w, w * 0.78);
                const QList<Art::Card> cards{{QRectF(w * 0.03, w * 0.05, w * 0.58, w * 0.42), -7, {}}, {QRectF(w * 0.2, w * 0.02, w * 0.58, w * 0.42), 0, blue}};
                for (const QList<Art::Card> &inside : {QList<Art::Card>(), cards}) {
                    const QImage i = Art::folder(size, inside, scale);
                    QCOMPARE(i.devicePixelRatio(), scale);
                    QVERIFY(inked(i) > w * w * 0.78 * 0.8 * scale * scale);
                    for (int x = 0; x < i.width(); ++x)
                        QVERIFY(qAlpha(i.pixel(x, 0)) < 12 && qAlpha(i.pixel(x, i.height() - 1)) < 12);
                    for (int y = 0; y < i.height(); ++y)
                        QVERIFY(qAlpha(i.pixel(0, y)) < 12 && qAlpha(i.pixel(i.width() - 1, y)) < 12);
                }
            }
        }
        // the picture shines through the front and tints it; without one the front is grey
        const QSizeF size(136, 106);
        const QPoint front(80, 90);
        const QColor plain = Art::folder(size, {}, 1).pixelColor(front);
        const QColor tinted = Art::folder(size, {{QRectF(20, 6, 98, 64), 0, blue}}, 1).pixelColor(front);
        QVERIFY(plain.hsvSaturation() < 50);
        QVERIFY(tinted.blue() > tinted.red() + 25);
    }

    // 12 or 24 hours as the desktop's clock, and what a hand-typed format of it says about that
    void timesFollowTheDesktopsClock_data()
    {
        QTest::addColumn<QByteArray>("settings");
        QTest::addColumn<QString>("format");
        QTest::newRow("12 hours") << QByteArray(R"({"use24h": false, "leadingZero": true, "ampm": "lower", "clockCustom": ""})") << "hh:mm ap";
        QTest::newRow("12 hours, capitals, no zero") << QByteArray(R"({"use24h": false, "leadingZero": false, "ampm": "upper"})") << "h:mm AP";
        QTest::newRow("am and pm hidden") << QByteArray(R"({"use24h": false, "ampm": "hidden"})") << "hh:mm ap";
        QTest::newRow("24 hours") << QByteArray(R"({"use24h": true, "ampm": "lower"})") << "HH:mm";
        QTest::newRow("24 hours, no zero") << QByteArray(R"({"use24h": true, "leadingZero": false})") << "H:mm";
        QTest::newRow("typed, 12 hours") << QByteArray(R"({"use24h": true, "clockCustom": "h:mm:ss AP"})") << "hh:mm AP";
        QTest::newRow("typed, 24 hours") << QByteArray(R"({"use24h": false, "clockCustom": "HH.mm"})") << "HH:mm";
        QTest::newRow("says nothing") << QByteArray(R"({"font": "x"})") << "";
        QTest::newRow("damaged") << QByteArray("{\"use24h\": fal") << "";
    }
    void timesFollowTheDesktopsClock()
    {
        QFETCH(QByteArray, settings);
        QTEST(ClockStyle::fromSettings(settings), "format");
    }

    // the setting is changed while the program runs, by a new file in place of the old one as well
    void aChangedClockIsNoticed()
    {
        QTemporaryDir dir;
        const auto write = [&](const char *name, const QByteArray &text) {
            QSaveFile f(dir.filePath(QLatin1String(name)));
            QVERIFY(f.open(QIODevice::WriteOnly));
            f.write(text);
            QVERIFY(f.commit());
        };
        write("a.json", R"({"use24h": true})");
        ClockStyle clock({dir.filePath(QStringLiteral("a.json")), dir.filePath(QStringLiteral("not there.json"))});
        QCOMPARE(clock.time(), QStringLiteral("HH:mm"));
        QCOMPARE(QDateTime(QDate(2026, 10, 12), QTime(15, 24)).toString(clock.dateTime()), QStringLiteral("12 Oct 2026, 15:24"));
        for (int i = 0; i < 2; ++i) { // twice: the watch goes on after the first new file
            write("a.json", R"({"use24h": false})");
            QTRY_COMPARE(clock.time(), QStringLiteral("hh:mm ap"));
            QCOMPARE(QDateTime(QDate(2026, 10, 12), QTime(15, 24)).toString(clock.dateTime()), QStringLiteral("12 Oct 2026, 03:24 pm"));
            write("a.json", R"({"use24h": true})");
            QTRY_COMPARE(clock.time(), QStringLiteral("HH:mm"));
        }
        // taken away and made again
        QVERIFY(QFile::remove(dir.filePath(QStringLiteral("a.json"))));
        QTest::qWait(400);
        write("a.json", R"({"use24h": false, "ampm": "upper"})");
        QTRY_COMPARE(clock.time(), QStringLiteral("hh:mm AP"));
    }

    // the desktop shell is started for the first time while the program runs: neither its file nor its folder was there
    void aClockThatComesLaterIsNoticed()
    {
        QTemporaryDir dir;
        ClockStyle clock({dir.filePath(QStringLiteral("shell/one/settings.json"))});
        QCOMPARE(clock.time(), ClockStyle::fromSystem());
        QVERIFY(QDir(dir.path()).mkpath(QStringLiteral("shell/one")));
        QTest::qWait(400);
        QFile f(dir.filePath(QStringLiteral("shell/one/settings.json")));
        QVERIFY(f.open(QIODevice::WriteOnly));
        f.write(R"({"use24h": false, "leadingZero": false, "ampm": "lower"})");
        f.close();
        QTRY_COMPARE(clock.time(), QStringLiteral("h:mm ap"));
    }

    // what the windows ask the image loader for
    void theImageLoaderKnowsThem()
    {
        IconProvider loader;
        for (const char *id : {"edit-copy?32&e6e7ea", "edit-copy?32&!e6e7ea", "folder@?48", "inode-directory@?48", "folder-music@?48", "drive-harddisk@?48", "drive-removable-media-usb@?48", "user-trash@?48", "user-trash-full@?48", "network-server@?48", "audio-mpeg@mp3?48", "application-octet-stream@?48"}) {
            QSize size;
            const QImage i = loader.requestPixmap(QLatin1String(id), &size, {}).toImage();
            QVERIFY2(inked(i) > 100, id);
            QCOMPARE(size, i.size());
        }
        QVERIFY(loader.requestPixmap(QStringLiteral("user-trash@?48"), nullptr, {}).toImage() != loader.requestPixmap(QStringLiteral("user-trash-full@?48"), nullptr, {}).toImage());
        // shown at half the size asked for: the label is there at 48 and left out at 24, too small to read
        const auto song = [&](const char *end, int px) { return loader.requestPixmap(QStringLiteral("audio-mpeg@%1?%2").arg(QLatin1String(end)).arg(px), nullptr, {}).toImage(); };
        QVERIFY(song("mp3", 96) != song("", 96));
        QCOMPARE(song("mp3", 48), song("", 48));
        // on a screen of scale 2 twice as many pixels are asked for: still the same 24, still without a label
        const auto large = [&](const char *end) { return loader.requestPixmap(QStringLiteral("audio-mpeg@%1?48").arg(QLatin1String(end)), nullptr, QSize(96, 96)).toImage(); };
        QCOMPARE(large("mp3").size(), QSize(96, 96));
        QCOMPARE(large("mp3"), large(""));
    }

    // what is no file gets no sheet of paper: any folder is a folder, whatever stands on it in a theme, and a
    // drive, a disc or a card is a device
    void foldersAndDevicesAreNoSheets()
    {
        IconProvider loader;
        const auto picture = [&](const char *name) { return loader.requestPixmap(QLatin1String(name) + QStringLiteral("@?96"), nullptr, {}).toImage(); };
        const QImage sheet = picture("application-octet-stream");
        for (const char *name : {"folder-templates", "folder-publicshare", "folder-temp", "folder-red", "user-bookmarks"})
            QVERIFY2(picture(name) == picture("folder"), name);
        for (const char *name : {"drive-optical", "media-optical", "media-optical-dvd", "media-flash", "media-flash-sd-mmc", "drive-multidisk", "camera-photo", "multimedia-player", "phone", "network-workgroup"}) {
            QVERIFY2(inked(picture(name)) > 100 && picture(name) != sheet && picture(name) != picture("folder"), name);
            QVERIFY2(Art::glyph(QLatin1String(name)) != 0, name); // in the sidebar
        }
    }

    // the file of a program carries the program's own icon
    void aProgramKeepsItsPicture()
    {
        QTemporaryDir dir;
        QVERIFY(QDir(dir.path()).mkpath(QStringLiteral("lab/48")));
        QFile index(dir.filePath(QStringLiteral("lab/index.theme")));
        QVERIFY(index.open(QIODevice::WriteOnly));
        index.write("[Icon Theme]\nName=lab\nDirectories=48\n[48]\nSize=48\nType=Fixed\n");
        index.close();
        QImage red(48, 48, QImage::Format_ARGB32);
        red.fill(Qt::red);
        QVERIFY(red.save(dir.filePath(QStringLiteral("lab/48/some-player.png"))));
        const QStringList paths = QIcon::themeSearchPaths();
        const QString theme = QIcon::themeName();
        QIcon::setThemeSearchPaths({dir.path()});
        QIcon::setThemeName(QStringLiteral("lab"));
        IconProvider loader;
        const QImage own = loader.requestPixmap(QStringLiteral("some-player@?48"), nullptr, {}).toImage();
        const QImage none = loader.requestPixmap(QStringLiteral("not-installed@?48"), nullptr, {}).toImage();
        QIcon::setThemeSearchPaths(paths);
        QIcon::setThemeName(theme);
        QCOMPARE(own.pixelColor(24, 24), QColor(Qt::red));
        QCOMPARE(none, loader.requestPixmap(QStringLiteral("application-octet-stream@?48"), nullptr, {}).toImage());
    }

    // the arrow of a shortcut lies on the sheet, not beside it
    void theSheetIsWhereItIsSaidToBe()
    {
        for (const int px : {24, 75, 175}) {
            const QImage i = Art::file(QStringLiteral("application-octet-stream"), {}, px).convertToFormat(QImage::Format_ARGB32);
            const QRectF at = Art::sheetRect(px);
            QVERIFY(qAlpha(i.pixel(qCeil(at.left()) + 1, int(at.bottom()) - qCeil(px * 0.075))) > 200);
            QVERIFY(qAlpha(i.pixel(qMax(0, int(at.left()) - 2), int(at.center().y()))) < 80);
        }
    }
};

int main(int argc, char **argv)
{
    qputenv("QT_QPA_PLATFORM", "offscreen");
    QGuiApplication app(argc, argv);
    TestArt t;
    return QTest::qExec(&t, argc, argv);
}

#include "test_art.moc"
