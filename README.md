<p align="center"><img src="docs/pictures/banner.webp" alt="Nakazora, a quiet black and white desktop"></p>

<p align="center">For Arch Linux and CachyOS. Installed with one command, updated automatically.</p>

<p align="center">
  <a href="#install">Install</a> ·
  <a href="#features">Features</a> ·
  <a href="#keyboard-shortcuts">Keyboard shortcuts</a> ·
  <a href="#updates">Updates</a> ·
  <a href="#troubleshooting">Troubleshooting</a> ·
  <a href="#privacy">Privacy</a> ·
  <a href="docs/DEVELOPING.md">Development</a>
</p>

## Install

Run this command in a terminal:

```bash
curl -fsSL https://github.com/Nrl69/nakazora-desktop/releases/latest/download/install.sh | bash
```

The installer shows a summary and asks for confirmation before it changes anything. It then updates the system with `pacman`, adds the packages it needs and sets up Nakazora. When it has finished, log out and choose **Nakazora** on the login screen.

Your current desktop stays installed and keeps its settings. You can return to it from the login screen at any time.

**Requirements:** Arch Linux or CachyOS, a 64-bit Intel or AMD processor, and AMD, Intel or NVIDIA graphics.

## Features

![The desktop with weather, calendar, to-do list and dock](docs/pictures/desktop.webp)

### Island

The bar at the top of the screen shows the clock, workspaces, music, notifications and volume. It expands when there is more to show, for example into the control centre or the launcher, which finds apps and folders.

<p align="center">
  <img src="docs/pictures/control-centre.webp" width="49%" alt="The control centre">
  <img src="docs/pictures/launcher.webp" width="49%" alt="The launcher with apps and folders">
</p>

### Widgets

The desktop shows the weather, a calendar with reminders, and your to-do lists and notes. Each widget can be turned off in Settings.

<p align="center">
  <img src="docs/pictures/weather.webp" width="44.5%" alt="The weather card">
  <img src="docs/pictures/to-do.webp" width="54%" alt="The to-do list with notes">
</p>

### Dock

Pin the apps you use most, drag them into order, and see which ones are open. The dock is off by default. Turn it on in Settings → Desktop → Dock.

![The dock with the menu of an app](docs/pictures/dock.webp)

### Files, View and Monitor

Three apps are included. **Files** manages your files, with tabs, archives and a recycle bin. **Monitor** shows running processes and how much of the processor, memory, disks and network is in use.

![Files and Monitor side by side](docs/pictures/apps.webp)

**View** opens pictures and videos, and can trim, crop and rotate them.

![Trimming a video in View](docs/pictures/view.webp)

### Settings

One window for the whole desktop: appearance, monitors, windows, input, power and updates. Pages that change how the desktop looks show a live preview. On these pages the desktop changes only after you press **Save**, and **Discard** takes the changes back.

![The settings window with a live preview and a change waiting to be saved](docs/pictures/settings.webp)

Every setting can be found by name with the search field. Every keyboard shortcut can be viewed and changed in one list.

<p align="center">
  <img src="docs/pictures/settings-widgets.webp" width="49%" alt="The widgets page with its preview">
  <img src="docs/pictures/settings-keybinds.webp" width="49%" alt="The list of keyboard shortcuts">
</p>

<details>
<summary>Lock screen</summary>

![The lock screen](docs/pictures/lock.webp)

</details>

## Keyboard shortcuts

`Super` is the key with the Windows logo.

| Shortcut | Action |
|---|---|
| `Super` | Launcher: search for apps and folders |
| `Super` `T` | Terminal |
| `Super` `E` | Files |
| `Super` `W` | Browser |
| `Super` `O` | Settings |
| `Super` `N` | Control centre: network, Bluetooth, sound |
| `Super` `S` | Screenshot |
| `Super` `Shift` `W` | Change the wallpaper |
| `Super` `V` | Clipboard history |
| `Super` `Q` | Close window |
| `Super` `F` | Full screen |
| `Super` arrow keys | Move the focus to the window on that side |
| `Super` `1` to `0` | Switch to workspace 1 to 10 |
| `Super` `L` | Lock the screen |
| `Ctrl` `Alt` `Del` | Log out, restart or power off |

All shortcuts are listed in Settings → Input → Keybinds. To change one, click its keys and press the new combination. You can also add your own shortcuts, or block combinations that apps should not receive, such as `Ctrl` `Q`.

## Wallpapers

Put your own pictures into `Pictures/Wallpapers` in your home folder. JPG, PNG and WebP files appear in the wallpaper picker immediately. A different folder can be set in Settings → Display → Wallpaper.

## Updates

Updates are automatic. New versions are downloaded in the background and applied while the computer is idle or at the next login. If a new version fails to start, the previous one is restored automatically.

| Command | Description |
|---|---|
| `nakazora status` | Show the installed version |
| `nakazora update` | Update now |
| `nakazora rollback` | Return to the previous version |

System packages are never updated automatically. Settings → System → Updates lists the available updates.

## Customisation

Most options are available in Settings. Your own Hyprland configuration belongs in `~/.config/nakazora/user.lua`, which updates never change.

## Uninstall

```bash
nakazora uninstall
```

Your files and your other desktops are kept. At the end, the command lists the packages that were installed with Nakazora, so you can remove them as well.

## Troubleshooting

- **The browser shortcut does nothing.** No browser is included. Install one, for example with `sudo pacman -S firefox`.
- **Nakazora is missing from the login screen.** Press `Ctrl` `Alt` `F3`, log in and run `nakazora-session`. Nakazora is tested with the SDDM login screen.
- **Something does not look right.** Press `Ctrl` `Super` `Alt` `R` to restart the shell. If the problem started with an update, run `nakazora rollback`.
- **A red error bar from Hyprland appears after the update to 0.1.2.** Open Settings once. It corrects values that older versions saved in the wrong form.

## Privacy

Nakazora collects no data. It connects to these services:

- **GitHub** for new versions of Nakazora.
- **Arch Linux and CachyOS** for system updates and news.
- **[ipinfo.io](https://ipinfo.io)** for your approximate location and **[Open-Meteo](https://open-meteo.com)** for the forecast. Both are used only by the weather widget, which can be turned off in Settings → Desktop → Widgets.
- **Your music player's own server** for album covers, if the player provides them as web addresses.

## Development

[docs/DEVELOPING.md](docs/DEVELOPING.md) explains the structure of the project and how to test a change.

## License

Nakazora Desktop is free software under the [GNU GPL, version 3 or later](LICENSE). It includes work by others, listed in [THIRD-PARTY.md](THIRD-PARTY.md).
