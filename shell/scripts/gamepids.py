#!/usr/bin/env python3
"""Print (JSON list) which of the given window pids belong to a game, judged by the process itself.

Used by services/Game.qml next to the class/tag rules, because Wine/Proton games often get a class
that is just their .exe name (DW-Proton has no steam_app_<id> class patch) and new games would each
need a rule. A process counts as a game when:
  - Steam started it as a game: SteamGameId is set and not "0" (Steam games and non-Steam shortcuts)
  - umu started it (Faugus, Lutris with umu, Heroic): UMU_ID is set
  - it is Minecraft: a java process whose command line runs Minecraft, or that Prism started (INST_ID)
Other users' or vanished processes are skipped silently.
"""
import json
import os
import sys

NOT_GAMES = {"steam", "steamwebhelper", "steam-runtime-launcher-service", "pressure-vessel-wrap"}


def is_game(pid: int) -> bool:
    try:
        with open(f"/proc/{pid}/environ", "rb") as f:
            env = dict(kv.split(b"=", 1) for kv in f.read().split(b"\0") if b"=" in kv)
        with open(f"/proc/{pid}/cmdline", "rb") as f:
            cmd = f.read().split(b"\0")
        exe = os.path.basename(os.readlink(f"/proc/{pid}/exe"))
    except OSError:
        return False
    if exe in NOT_GAMES:
        return False
    if env.get(b"SteamGameId", b"0") not in (b"", b"0") or b"UMU_ID" in env:
        return True
    if exe == "java" or exe.startswith("java"):
        joined = b" ".join(cmd).lower()
        if b"INST_ID" in env or b"net.minecraft" in joined or b"minecraft" in joined:
            return True
    return False


def main() -> None:
    pids = []
    for a in sys.argv[1:]:
        try:
            pids.append(int(a))
        except ValueError:
            continue
    print(json.dumps([p for p in pids if p > 0 and is_game(p)]))


if __name__ == "__main__":
    main()
