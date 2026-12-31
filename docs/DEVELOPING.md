# Developer guide

## The parts

| Part | Written in | Folder |
|---|---|---|
| Shell: island, launcher, widgets, lock screen, settings | QML, [Quickshell](https://quickshell.org) | `shell/` |
| Window manager settings and shortcuts | Lua, [Hyprland](https://wiki.hypr.land) | `hypr/` |
| Nakazora Files and View | C++ and QML, Qt 6, KDE's KIO, mpv | `apps/files/` |
| Nakazora Monitor | C++ and QML, Qt 6 | `apps/monitor/` |
| The `nakazora` command: updates, going back, removal | Python | `bin/nakazora` |
| Installer | Bash | `install.sh` |

## Try a change to the shell

Install Nakazora, log in to it, then:

```bash
git clone https://github.com/Nrl69/nakazora-desktop
```

```bash
cd nakazora-desktop
```

```bash
~/.local/share/nakazora/current/bin/nakazora-shell stop
```

```bash
NAKAZORA_TEST=1 qs -p shell
```

The shell now runs from your folder. Every time you save a file it loads the change, and mistakes are printed in the terminal. With `NAKAZORA_TEST=1` the power menu and system updates only show what they would do.

`Ctrl` `C` stops it. `Ctrl` `Super` `Alt` `R` starts the installed one again. Both use the same settings, in `~/.local/state/quickshell/by-shell/nakazora/`.

`shell/scripts/wallpaper/build.sh` builds the small program that shows the wallpaper. Without it the shell draws the wallpaper itself, which works too but needs more memory.

Open a panel without the mouse:

```bash
qs -p shell ipc call island toggle control
```

`qs -p shell ipc show` lists everything that can be called.

## Where things are in the shell

```
shell/
  shell.qml              which windows exist, and when
  Config.qml             every setting of the shell with its default
  Theme.qml              colours, corners, fonts; use Theme.text, never a fixed colour
  components/            building blocks: buttons, sliders, text, icons
    settings/            the ones for the Settings window; SLook.qml has its colours and sizes
  services/              one file per topic, no windows: sound, network, notifications, game mode...
  modules/
    island/              the bar at the top and everything it grows into, one file per panel
    desktop/             calendar, to-do list, weather
    Dock.qml  dock/      the dock: its window, its icons and their menu; what is in it: services/DockApps.qml
    settings/            the Settings window
      pages.js           list of all pages; a new page is one line here and one file
      pages/             the shell's own settings
      controls/          the rows and columns pages are made of
      preview/           the small live picture at the top of some pages
      hypr/              Hyprland's settings: monitors, shortcuts, animations, window rules...
    clip/  snip/  lock/  clipboard history, screenshots, lock screen
  scripts/               small helpers the shell starts
  data/                  Hyprland's options with their descriptions, for the Settings window; the ones marked
                         `common` show at once, the others under "More"
```

Some common jobs:

| I want to... | Go to |
|---|---|
| add a shortcut or change its default keys | `hypr/hyprland/keybinds.lua`; its name is what Settings lists and saves other keys under, so keep names as they are |
| change the look of windows | `hypr/hyprland/decoration.lua` and `animations.lua` |
| add a setting | a property in `Config.qml`, then a row on a page in `modules/settings/pages/`. If few people need it, put it into the page's `More`. On a page with a preview also add its name to `waits` in `pages.js`, so it waits for Save |
| add a panel to the island | a file in `modules/island/`, then its name in `Island.qml` and `services/Panels.qml` |
| add a desktop widget | a file in `modules/desktop/`, then `Widgets.qml` |
| add a colour scheme | a file in `assets/schemes/` |
| add a needed package | `packages.txt` |

One trap in QML: a property of a singleton whose name starts with `on` and a capital letter, such as `Theme.onPrimary`, is taken for a signal handler and always reads as black. That is why it is called `primaryText`.

## Build the apps

Besides the packages in `packages.txt` you need these:

```bash
sudo pacman -S --needed base-devel cmake ninja wayland-protocols bubblewrap
```

Build and start Files:

```bash
cmake -S apps/files -B build/files -G Ninja && cmake --build build/files
```

```bash
build/files/starfiles
```

Monitor works the same way with `apps/monitor`; its program is `build/monitor/nakazora-monitor`.

Files and View are called `starfiles` and `starview` inside the code, in their file names and on D-Bus. People only see the names Nakazora Files and Nakazora View.

```
apps/files/
  src/dirmodel.cpp       the list of files on screen
  src/dirwatch.cpp       notices changes in a folder
  src/fileops.cpp        copy, move, delete, undo as the window asks for them
  src/filejob.cpp        the work itself, with progress and questions
  src/trashbin.cpp       the recycle bin of every drive
  src/archive*.cpp       reading and changing archives
  src/opener.cpp         opening files, "Open with", properties
  src/portal.cpp         the file dialog of other apps
  src/painted*.cpp       the grid and lists, drawn in one piece to save memory
  src/art.cpp            the icons: folders, a sheet for each kind of file, line icons
  src/clockstyle.cpp     times as the desktop's clock writes them, 12 or 24 hours
  src/viewer/            Nakazora View, its editor and the program that saves edits
  qml/                   the windows

apps/monitor/
  src/procreader.cpp     reads /proc and /sys
  src/sampler.cpp        turns two readings into speeds and percentages
  src/gpu_nvidia.cpp     graphics cards by NVIDIA, through its own library
  src/gpu_amd.cpp        graphics cards by AMD, through /sys
  src/startup.cpp        the Startup apps page
  src/history.cpp        the App history page
  qml/                   the pages
```

The AMD numbers follow the kernel's documentation and were tested with made-up values, not with a real card yet. If something is off on yours, please open an issue.

## Tests

```bash
ctest --test-dir build/files --no-tests=error --output-on-failure
```

```bash
ctest --test-dir build/monitor --no-tests=error --output-on-failure
```

They run with a throw-away home folder. The Files tests delete things and empty recycle bins, so `apps/files/tests/run.sh` hides every real drive from them. Always start them through `ctest` or that script, never directly.

Mistakes in the Hyprland settings:

```bash
Hyprland --verify-config -c hypr/hyprland.lua
```

`hyprctl configerrors` doesn't show mistakes in Lua files.

## How an installed Nakazora is laid out

```
~/.local/share/nakazora/
  versions/1.2.3/        one complete version: shell, hypr, bin and the rest
  current                link to the version in use
  hyprland.lua           what Hyprland starts with; it loads current/hypr/hyprland.lua
~/.config/nakazora/
  user.lua               the person's own Hyprland lines
  hyprland-gui.lua       written by the Settings window
~/.local/state/nakazora/ what the updater remembers
/usr/local/bin/nakazora, nakazora-session
/usr/local/share/wayland-sessions/nakazora.desktop
```

An update is unpacked next to the version in use, and its Hyprland settings are checked. In a quiet moment or at the next login, `current` is pointed at it. If the shell then doesn't answer, `current` goes back and that version is never tried again.

## Release a version

Only the person with the signing key can do this. Installed copies refuse everything that isn't signed with it.

```bash
release/release.sh 1.2.3 "What is new, in one line"
```

It checks for private details, runs the tests, builds, signs, shows what it is about to publish and asks before it does.

## Style

- A comment says what something is for or why it is done this way. History belongs in the commit message.
- Commits follow [Conventional Commits](https://www.conventionalcommits.org), for example `fix(island): keep the clock centred`.
- Texts on screen are plain, short English.
- Anything new has to work with AMD, Intel and NVIDIA graphics, and without internet.
