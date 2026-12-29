#pragma once

#include <QByteArray>
#include <QFile>

// Files that a job writes under a hidden name until they are whole. Each is noted (in the state folder, a small file
// for each) before it is made, so that the next start can put right what a crash left behind.
namespace Unfinished
{
// `file` is about to be made; it will take the place of `target` (none: what it is made from is still there, so nothing is
// lost with it)
void add(const QByteArray &file, const QByteArray &target);
// it is whole: from here on it may be all there is of the target
void whole(const QByteArray &file);
// `file` is the target itself, about to be moved out of the way: this one is never removed. False: it couldn't be noted, so
// it has to stay where it is
bool aside(const QByteArray &file, const QByteArray &target);
// it has taken its place or was removed
void done(const QByteArray &file);
// Gives a file that was moved aside its name back or, when that is taken, one like "name (recovered).txt". Both are in the
// folder `dir`. Empty: it couldn't be done
QByteArray putBack(int dir, const QByteArray &file, const QByteArray &name);

inline void add(const QString &file, const QString &target) { add(QFile::encodeName(file), QFile::encodeName(target)); }
inline void whole(const QString &file) { whole(QFile::encodeName(file)); }
inline void done(const QString &file) { done(QFile::encodeName(file)); }

// What earlier runs left. A file is removed, but one that was whole gets the target's name when that is gone, and one that
// was moved aside gets a name in any case. All paths are as they are on the drive, whatever their encoding. On a drive
// that isn't connected everything stays noted. Asks the drives: not for the main thread.
void cleanUp();
}
