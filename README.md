<p align="center"><img src="docs/pictures/banner.webp" alt="Nakazora, a quiet black and white desktop"></p>

<p align="center">For Arch Linux and CachyOS. One line installs it, and it keeps itself up to date.</p>

<p align="center">
  <a href="#install">Install</a> ·
  <a href="#what-is-in-it">What is in it</a> ·
  <a href="#first-keys">First keys</a> ·
  <a href="#updates">Updates</a> ·
  <a href="#good-to-know">Good to know</a> ·
  <a href="docs/DEVELOPING.md">Change the code</a>
</p>

## Install

Open a terminal, paste this line and press Enter:

```bash
curl -fsSL https://github.com/Nrl69/nakazora-desktop/releases/latest/download/install.sh | bash
```

It shows what it is going to do and waits for your yes. Then log out and choose **Nakazora** on the login screen.

The desktop you use now stays as it is. You can go back to it on the same login screen at any time.

You need Arch Linux or CachyOS on a 64-bit Intel or AMD processor. Graphics can be from AMD, Intel or NVIDIA.

## What is in it

![The desktop with weather, calendar, to-do list and dock](docs/pictures/desktop.webp)

### The island

The bar at the top holds the clock, workspaces, music, notifications and the volume. It grows when there is something to show, for example into the control centre or the search for apps and folders.

<p align="center">
  <img src="docs/pictures/control-centre.webp" width="49%" alt="The control centre">
  <img src="docs/pictures/launcher.webp" width="49%" alt="The search for apps and folders">
</p>

### The widgets

Weather, a calendar with reminders, and your lists and notes sit on the desktop. Each has its own switch in Settings.

<p align="center">
  <img src="docs/pictures/weather.webp" width="44.5%" alt="The weather card">
  <img src="docs/pictures/to-do.webp" width="54%" alt="The to-do list with notes">
</p>

### The dock

Keep the apps you use most, drag them into order, and see which ones are open. It is off at first; Settings → Desktop → Dock turns it on.

![The dock with the menu of an app](docs/pictures/dock.webp)

### Files, View and Monitor

Three apps made for this desktop. **Files** has tabs, archives and a recycle bin. **Monitor** shows what your computer is busy with.

![Files and Monitor side by side](docs/pictures/apps.webp)

**View** opens pictures and videos, and can also cut, crop and turn them.

![Cutting a video in View](docs/pictures/view.webp)

### Settings

From wallpaper and colours to monitors, animations and what happens when you walk away. Where there is something to see, a small preview shows a change first, and your desktop follows when you press Save. The search finds everything by name.

![The settings window](docs/pictures/settings.webp)

<details>
<summary>The lock screen</summary>

![The lock screen](docs/pictures/lock.webp)

</details>

## First keys

The key with the Windows logo is called Super.

| Keys | What happens |
|---|---|
| `Super` | Search for apps and folders |
| `Super` `T` | Terminal |
| `Super` `E` | Files |
| `Super` `W` | Browser |
| `Super` `O` | Settings |
| `Super` `N` | Control centre: network, Bluetooth, sound |
| `Super` `S` | Screenshot |
| `Super` `Shift` `W` | Change the wallpaper |
| `Super` `V` | Everything you copied |
| `Super` `Q` | Close the window |
| `Super` `F` | Full screen |
| `Super` arrow keys | Go to the window on that side |
| `Super` `1` to `0` | Go to a workspace |
| `Super` `L` | Lock |
| `Ctrl` `Alt` `Del` | Log out, restart, power off |

Your own wallpapers go into the folder `Pictures/Wallpapers` in your home folder. JPG, PNG and WebP pictures show up in the picker right away. To use another folder, type its path in Settings → Display → Wallpaper.

All shortcuts are in Settings → Input → Keybinds. Click the keys of one and press the new ones to change it. You can also add your own there, or block keys that apps shouldn't get, like `Ctrl` `Q`.

## Updates

There is nothing to do. New versions download in the background and are put in place while you are away from the computer, or the next time you log in. If a new version doesn't start, the one before it comes back by itself.

| Command | What it does |
|---|---|
| `nakazora status` | Shows your version |
| `nakazora update` | Updates right now |
| `nakazora rollback` | Goes back to the version before |

Your system's own updates stay in your hands. Settings → System → Updates shows them.

## Make it yours

Most things have a switch in Settings. Your own Hyprland lines go into `~/.config/nakazora/user.lua`, a file that updates never touch.

## Remove it

```bash
nakazora uninstall
```

Your files and your other desktop stay. At the end it lists the packages that came with it, in case you want those gone too.

## Good to know

- **The browser key does nothing?** No browser comes with it. Install the one you like, for example with `sudo pacman -S firefox`.
- **Nakazora isn't on the login screen?** Press `Ctrl` `Alt` `F3`, log in and type `nakazora-session`. It was tested with the SDDM login screen.
- **Something looks wrong?** Press `Ctrl` `Super` `Alt` `R` to restart the shell. If that doesn't help, `nakazora rollback` does.
- **What goes over the internet?** It asks GitHub for new versions of itself, and Arch and CachyOS for system updates and their news. The weather card asks [ipinfo.io](https://ipinfo.io) roughly where you are and [Open-Meteo](https://open-meteo.com) for the forecast; you can switch it off in Settings → Desktop → Widgets. Nakazora itself collects nothing.

## Change the code

[docs/DEVELOPING.md](docs/DEVELOPING.md) shows where everything is and how to try a change in a minute.

Nakazora Desktop is free software under the [GNU GPL, version 3 or later](LICENSE). It builds on the work of others, listed in [THIRD-PARTY.md](THIRD-PARTY.md).
