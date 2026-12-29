#!/usr/bin/env python3
# Follows the update's terminal log (scripts/update-start.sh) for Settings → Updates, like `tail -F`, but
# passes on whole characters only: UTF-8 is decoded across reads and terminal escape sequences are dropped
# here, so neither arrives cut in two (a cut one would show as "�" or a stray "[0m"). Ends with the shell.
# Kept: the cursor moves and line erasing (CSI A-G, K) that pacman and paru redraw their progress lines with
# (UpdateTerminal.qml follows them).
# usage: term-follow.py <log>
import codecs, os, re, sys, time

ESC = re.compile(r"\x1b(\[[0-9;?]*[ -/]*[@-~]|\][^\x07\x1b]*(\x07|\x1b\\)|[()][0-9A-Za-z]|[=>78])")
# the start of one not finished yet. An OSC ends with ESC \, so its last ESC isn't where it starts: looking
# only at the last ESC would let "]3008;end=…\" (systemd's OSC 3008, cut between two reads) through as text.
UNFINISHED = re.compile(r"\x1b(\[[0-9;?]*[ -/]*|\][^\x07\x1b]*\x1b?|[()])?")
KEEP = re.compile(r"\x1b\[[0-9;]*[A-GK]")
dec = codecs.getincrementaldecoder("utf-8")(errors="replace")
parent = os.getppid()
pending = ""

def emit(text):
    global pending
    s = pending + text
    pending = ""
    out, pos = [], 0
    while True:
        i = s.find("\x1b", pos)
        if i == -1:
            out.append(s[pos:])
            break
        out.append(s[pos:i])
        m = ESC.match(s, i)
        if m:
            if KEEP.fullmatch(m.group(0)):
                out.append(m.group(0))
            pos = m.end()
        elif UNFINISHED.fullmatch(s, i) and len(s) - i < 4096:
            # waits for the next read (unless it can't be one: too long)
            pending = s[i:]
            break
        else:
            pos = i + 1     # a stray ESC
    s = "".join(out)
    if s:
        sys.stdout.write(s)
        sys.stdout.flush()

f = None
while True:
    if os.getppid() != parent:          # the shell went away
        break
    if f is None:
        try:
            f = open(sys.argv[1], "rb")
        except OSError:
            time.sleep(0.2)
            continue
    b = f.read(4096)
    if b:
        emit(dec.decode(b))
    else:
        time.sleep(0.05)
