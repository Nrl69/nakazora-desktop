// Startup apps against throw-away config folders (run through tests/run.sh, which sets a temporary HOME and XDG dirs
// and a private session bus). Only XDG autostart files are changed; no systemd unit is ever enabled or disabled here.
#include <QDir>
#include <QFile>
#include <QStandardPaths>
#include <QTest>

#include "startup.h"

namespace {
void write(const QString &rawPath, const QByteArray &text)
{
    const QString path = QDir::cleanPath(rawPath);
    QDir().mkpath(QFileInfo(path).absolutePath());
    QFile f(path);
    QVERIFY(f.open(QIODevice::WriteOnly));
    f.write(text);
}
QVariantMap find(const QVariantList &items, const QString &id)
{
    for (const QVariant &v : items)
        if (v.toMap().value(QStringLiteral("id")).toString() == id)
            return v.toMap();
    return {};
}
}

class TestStartup : public QObject
{
    Q_OBJECT
private slots:
    void initTestCase()
    {
        // refuse to run against a real home: the runner script sets this marker
        QVERIFY2(qEnvironmentVariableIsSet("MM_TEST_OK"), "run through tests/run.sh");
        QVERIFY(QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation).startsWith(QDir::tempPath()));
    }
    void xdgToggle()
    {
        const QString sys = qEnvironmentVariable("XDG_CONFIG_DIRS").section(QLatin1Char(':'), 0, 0);
        write(sys + QStringLiteral("/autostart/demo.desktop"), "[Desktop Entry]\nType=Application\nName=Demo App\nExec=demo --tray\n");
        StartupApps s;
        s.refresh();
        QVariantMap row = find(s.items(), QStringLiteral("xdg:demo.desktop"));
        QCOMPARE(row.value(QStringLiteral("name")).toString(), QStringLiteral("Demo App"));
        QCOMPARE(row.value(QStringLiteral("status")).toString(), QStringLiteral("Enabled"));

        QCOMPARE(s.setEnabled(QStringLiteral("xdg:demo.desktop"), false), QString());
        const QString user = StartupApps::userAutostartDir() + QStringLiteral("/demo.desktop");
        QFile f(user);
        QVERIFY(f.open(QIODevice::ReadOnly));
        const QByteArray text = f.readAll();
        QVERIFY(text.contains("Hidden=true"));
        QVERIFY(text.contains("Exec=demo --tray"));
        f.close();
        QCOMPARE(find(s.items(), QStringLiteral("xdg:demo.desktop")).value(QStringLiteral("status")).toString(), QStringLiteral("Disabled"));

        QCOMPARE(s.setEnabled(QStringLiteral("xdg:demo.desktop"), true), QString());
        QVERIFY(f.open(QIODevice::ReadOnly));
        QVERIFY(f.readAll().contains("Hidden=false"));
        QCOMPARE(find(s.items(), QStringLiteral("xdg:demo.desktop")).value(QStringLiteral("status")).toString(), QStringLiteral("Enabled"));
        QVERIFY(!s.setEnabled(QStringLiteral("xdg:../x.desktop"), false).isEmpty());
    }
    void otherDesktopOnly()
    {
        const QString sys = qEnvironmentVariable("XDG_CONFIG_DIRS").section(QLatin1Char(':'), 0, 0);
        write(sys + QStringLiteral("/autostart/kdeonly.desktop"), "[Desktop Entry]\nType=Application\nName=Plasma Thing\nExec=x\nOnlyShowIn=KDE;\n");
        StartupApps s;
        s.refresh();
        // never starts on this desktop, so it isn't listed at all
        QVERIFY(find(s.items(), QStringLiteral("xdg:kdeonly.desktop")).isEmpty());
    }
    void hyprlandLinesAreReadOnly()
    {
        write(QFileInfo(StartupApps::hyprExecsFile()).absolutePath() + QStringLiteral("/../variables.lua"),
              "local app = \"app2unit -s app-graphical.slice -- \"\nreturn {\n    daemonLauncher = app,\n    terminal = app .. \"kitty -1\",\n}\n");
        write(StartupApps::hyprExecsFile(), "hl.on(\"hyprland.start\", function()\n    hl.exec_cmd(\"trash-empty 30\")\n    -- hl.exec_cmd(vars.daemonLauncher .. \"easyeffects --service-mode\")\n"
                                            "    hl.exec_cmd(vars.terminal .. \" --start-as=hidden\")\nend)\n");
        StartupApps s;
        s.refresh();
        const QVariantMap a = find(s.items(), QStringLiteral("hypr:0"));
        const QVariantMap b = find(s.items(), QStringLiteral("hypr:1"));
        QCOMPARE(a.value(QStringLiteral("name")).toString(), QStringLiteral("trash-empty"));
        QCOMPARE(a.value(QStringLiteral("status")).toString(), QStringLiteral("Enabled"));
        QCOMPARE(b.value(QStringLiteral("name")).toString(), QStringLiteral("easyeffects"));
        QCOMPARE(b.value(QStringLiteral("status")).toString(), QStringLiteral("Disabled"));
        QCOMPARE(a.value(QStringLiteral("editable")).toBool(), false);
        // vars.terminal resolved from variables.lua and the app2unit wrapper looked through
        const QVariantMap c = find(s.items(), QStringLiteral("hypr:2"));
        QCOMPARE(c.value(QStringLiteral("name")).toString(), QStringLiteral("kitty"));
        QCOMPARE(c.value(QStringLiteral("command")).toString(), QStringLiteral("app2unit -s app-graphical.slice -- kitty -1 --start-as=hidden"));
        QVERIFY(!s.setEnabled(QStringLiteral("hypr:0"), false).isEmpty());
    }

    // inside Nakazora: its own config, the lines of the Settings window and the person's own lines
    void nakazorasOwnLines()
    {
        const QByteArray desktop = qgetenv("XDG_CURRENT_DESKTOP");
        qputenv("XDG_CURRENT_DESKTOP", "Nakazora:Hyprland");
        const auto restore = qScopeGuard([&desktop] { qputenv("XDG_CURRENT_DESKTOP", desktop); });
        const QString execs = StartupApps::hyprExecsFile();
        QVERIFY(execs.endsWith(QStringLiteral("/nakazora/current/hypr/hyprland/execs.lua")));
        write(QFileInfo(execs).absolutePath() + QStringLiteral("/../variables.lua"),
              "local root = os.getenv(\"HOME\") .. \"/somewhere\"\nlocal run = root .. \"/bin/nakazora-run \"\n"
              "local daemon = run .. \"background.slice \"\nreturn {\n    root = root,\n    daemonLauncher = daemon,\n}\n");
        write(execs, "    hl.exec_cmd(vars.root .. \"/bin/nakazora-shell\")\n    hl.exec_cmd(vars.daemonLauncher .. \"wl-paste --watch x\")\n");
        write(qEnvironmentVariable("XDG_CONFIG_HOME") + QStringLiteral("/nakazora/user.lua"), "hl.exec_cmd(\"discord\")\n");
        StartupApps s;
        s.refresh();
        QCOMPARE(find(s.items(), QStringLiteral("hypr:0")).value(QStringLiteral("name")).toString(), QStringLiteral("nakazora-shell"));
        QCOMPARE(find(s.items(), QStringLiteral("hypr:1")).value(QStringLiteral("name")).toString(), QStringLiteral("wl-paste"));
        const QVariantMap own = find(s.items(), QStringLiteral("hypr:2"));
        QCOMPARE(own.value(QStringLiteral("name")).toString(), QStringLiteral("discord"));
        QVERIFY(own.value(QStringLiteral("reason")).toString().contains(QStringLiteral("nakazora/user.lua")));
    }
};

QTEST_GUILESS_MAIN(TestStartup)
#include "test_startup.moc"
