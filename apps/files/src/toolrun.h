#pragma once

#include "dirwatch.h"

#include <QFile>
#include <QObject>
#include <QProcess>

#include <cerrno>
#include <csignal>
#include <sys/prctl.h>
#include <unistd.h>

// For jobs that leave the work to a program (7z, bsdtar, unrar).
namespace ToolRun
{
// The program will start in `dir`. It goes there by itself: QProcess would open the folder here first, and a network
// drive can take many seconds for that. It also ends when this app does, so that a crash doesn't leave it writing on
// (the system watches the thread it is started from: that has to be the main one).
inline void startsIn(QProcess &p, const QString &dir)
{
    p.setChildProcessModifier([&p, dir = QFile::encodeName(dir), parent = ::getpid()] {
        ::prctl(PR_SET_PDEATHSIG, SIGTERM);
        if (::getppid() != parent)
            ::_exit(1);
        if (::chdir(dir.constData()) != 0)
            p.failChildProcessModifier("chdir", errno);
    });
}

// `look` asks the drives something, `then` goes on with the answer: at once, or (`far`: a network drive is involved)
// from a thread that nothing waits for. With the context gone, `then` doesn't run any more.
template<typename Look, typename Then>
void onDrive(bool far, QObject *context, Look look, Then then)
{
    if (far)
        aside(std::move(look)).then(context, std::move(then));
    else
        then(look());
}
}
