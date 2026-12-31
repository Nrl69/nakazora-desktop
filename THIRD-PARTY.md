# What comes from other projects

Nakazora Desktop is free software under the GNU GPL, version 3 or later ([LICENSE](LICENSE)). These parts come from others:

| Part | From | Licence |
|---|---|---|
| Hyprland settings in `hypr/`: window rules, helper functions, many shortcuts | [Caelestia](https://github.com/caelestia-dots/caelestia) | GPL-3.0 |
| Named colour schemes in `shell/assets/schemes/`, ideas for the lock screen | [Caelestia](https://github.com/caelestia-dots/cli) ([shell](https://github.com/caelestia-dots/shell)) | GPL-3.0 |
| The Hyprland pages of the Settings window (`shell/modules/settings/hypr/`), `shell/scripts/cursor-preview.py`, `shell/data/` | [HyprMod](https://github.com/BlueManCZ/hyprmod) | GPL-3.0 |
| Icon fonts in `shell/assets/fonts/` and `apps/files/assets/` (the second one only has the icons Files uses) | [Tabler Icons](https://github.com/tabler/tabler-icons) | MIT, [text](shell/assets/fonts/LICENSE-tabler-icons.txt) |
| Weather icons in `shell/assets/weather/` (recoloured and cropped) | [Meteocons](https://github.com/basmilius/meteocons) | MIT, [text](shell/assets/weather/LICENSE-meteocons.txt) |
| `thermometer`, `umbrella`, `humidity` and `wind` in the same folder (recoloured) | [Phosphor Icons](https://github.com/phosphor-icons/core) | MIT, [text](shell/assets/weather/LICENSE-phosphor.txt) |
| Workspace numbers in `shell/assets/fonts/numerals-*.otf` (11 characters of Noto Sans CJK, renamed) | [Noto CJK](https://github.com/notofonts/noto-cjk) | OFL 1.1, [text](shell/assets/fonts/LICENSE-numerals.txt) |
| Icons in `apps/monitor/assets/icons/` | [Fluent UI System Icons](https://github.com/microsoft/fluentui-system-icons) | MIT, [text](apps/monitor/assets/icons/LICENSE-FluentUI-System-Icons.txt) |
| Font in `apps/monitor/assets/fonts/` | [Selawik](https://github.com/microsoft/Selawik) | OFL 1.1, [text](apps/monitor/assets/fonts/LICENSE-Selawik.txt) |
| `shell/scripts/wallpaper/wlr-layer-shell.xml` | [wlr-protocols](https://gitlab.freedesktop.org/wlroots/wlr-protocols) | HPND, text inside the file |

The colour schemes themselves were made by their own projects: Catppuccin, Dracula, Everforest, Everblush, Gruvbox, Nord,
Oldworld, One Dark, Rosé Pine, Shadotheme, Solarized and Tokyo Night.

The weather widget asks [ipinfo.io](https://ipinfo.io) for your rough position and [Open-Meteo](https://open-meteo.com) for the forecast.
