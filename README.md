<p align="center"><img src="share/icons/128x128/apps/nakazora.png" width="96" alt=""></p>
<h1 align="center">Nakazora Desktop</h1>
<p align="center">A quiet black and white desktop for Arch Linux and CachyOS.<br>One line installs it. It keeps itself up to date.</p>

![The desktop with weather, calendar and to-do list](docs/pictures/desktop.webp)

## Install

Open a terminal, paste this line and press Enter:

```bash
curl -fsSL https://github.com/Nrl69/nakazora-desktop/releases/latest/download/install.sh | bash
```

It shows what it is going to do and waits for your yes. Then log out and choose **Nakazora** on the login screen.

The desktop you use now stays as it is. You can go back to it on the same login screen at any time.

You need Arch Linux or CachyOS on a 64-bit Intel or AMD processor. Graphics can be from AMD, Intel or NVIDIA.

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
| `Super` `V` | Everything you copied |
| `Super` `Q` | Close the window |
| `Super` `F` | Full screen |
| `Super` arrow keys | Go to the window on that side |
| `Super` `1` to `0` | Go to a workspace |
| `Super` `L` | Lock |
| `Ctrl` `Alt` `Del` | Log out, restart, power off |

All of them are in Settings → Input → Keybinds, where you can also add your own.

## What is in it

**The island** at the top holds the clock, workspaces, music, notifications and the volume. It grows when there is something to show.

![The control centre](docs/pictures/control-centre.webp)

**Files**, **View** and **Monitor** are apps made for this desktop: a file manager with tabs and archives, a viewer that can also cut videos and crop pictures, and a task manager.

![Files and Monitor side by side](docs/pictures/apps.webp)

**Settings** covers the rest, from wallpaper and colours to monitors, animations and what happens when you walk away.

![The settings window](docs/pictures/settings.webp)

<details>
<summary>More pictures</summary>

![The launcher](docs/pictures/launcher.webp)
![The lock screen](docs/pictures/lock.webp)

</details>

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
