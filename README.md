![OmaTweaks](assets/omatweaks.png)

**OmaTweaks** brings tiled and floating windows together on [Omarchy](https://github.com/omacom/omarchy). Choose individual tweaks for window management, the dock, Folio, reminders, and display brightness from one terminal menu.

[![Watch the 48-second OmaTweaks demo on YouTube](assets/demo.jpg)](https://www.youtube.com/watch?v=GDgKQD3kDZU)

## Tiling meets floating

Right-click the apps grid in the dock and choose **Layout → Hybrid** for the current workspace and for empty or new workspaces. Other workspaces with open or minimized windows keep their layout. New windows float. You can tile individual windows using Dwindle. The other three layouts keep Omarchy’s window behavior. The dock, Alt+Tab and Super+D remain available across layouts when installed.

Right-click anywhere on an Omarchy title bar or use **Super+Right click** over a window to manage it. Hold **Super** and drag with the right mouse button to resize as usual. **Show Omarchy title bar** remembers your choice per application in `~/.config/hypr/omatweaks-titlebars.conf`. ChatGPT and Steam start with their own headers.

Right-click a running app in the dock for the same menu. With multiple windows, right-click the preview you want. **Shift+Right click** opens the original dock menu directly.

Keep your editor and browser tiled side by side. Open Folio above them to grab a file, then choose what happens next.

- **Get back to work.** With smart minimization enabled, click a tile to hide floating windows covering it. When you return, windows from the same app hidden together on that workspace come back together, with your selection in front. Pinned windows stay visible. Windows you minimized yourself stay in the dock.
- **Make room for Folio.** Drag its title bar to the gap between the tiles. In Dwindle, pause for the preview and release to insert Folio there. Click **◫** to float it again.
- **Switch without losing the layout.** The **Alt+Tab** switcher groups tiled windows and includes minimized ones. When you restore a tile, OmaTweaks tries to put it back on the same side at its previous size if its neighbors still fit.

[See all tweaks and their dependencies](#available-tweaks)

## Quick start

Run the [setup script](setup.sh) as your regular user in an Omarchy terminal. You’ll need Git, Python 3.10+, `jq`, and a Lua-based Hyprland configuration. The patches target Omarchy 4.6.1. See [requirements](#requirements) for individual tweaks.

```bash
curl -fsSL https://raw.githubusercontent.com/kuraeow/omatweaks/main/setup.sh | bash
```

Setup downloads the GitHub `main` branch to `~/.local/share/omatweaks` and adds `~/.local/bin/omatweaks`. If you already use OmaTweaks, setup detects your installed tweaks and leaves your original clone alone.

**Run `omatweaks` to change your setup.** Checked tweaks stay installed. Uncheck a tweak to remove it. On a fresh installation all tweaks start checked. Automatic updates are a separate opt-in.

- Use **↑/↓** to move, **Space** to toggle a tweak and **A** to select or clear all tweaks.
- Selecting a tweak checks its dependencies. Unchecking a dependency clears the tweaks that need it.
- Press **Enter** to review additions, updates and removals. Press **Enter** again to apply or **Esc** to go back.

The menu follows Omarchy’s language setting and supports English and Russian.

## Available tweaks

| Flag | What changes | Requires |
| --- | --- | --- |
| `--dock` | Minimize with **Super+M**. Hover over an app with multiple windows to preview, select or close individual windows. Chrome picture-in-picture appears alongside browser windows. While dragging a file, pause over a running app’s icon for half a second to bring its window forward, then drop the file in the window. | — |
| `--titlebars` | In Hybrid, add controls to tiled and floating windows. Click **◫** to switch modes or right-click it for layout options. | Dock |
| `--switcher` | **Alt+Tab** includes minimized windows and groups tiles on the current workspace. Release **Alt** to switch or press **Esc** to cancel. | Dock |
| `--show-desktop` | Press **Super+D** to hide the current workspace’s windows. Press it again to restore only those windows. | Dock |
| `--smart` | In Hybrid, selecting a tile minimizes floating windows that cover it. Pinned windows stay visible. | Dock |
| `--snap` | In Hybrid, drag a floating window by its title bar to a gap or screen edge. Pause for the preview, then release to tile it. | Dock and title bars |
| `--folio` | Filter drives, mount selected volumes at login, rename bookmarks, and use **Ctrl+I** to inspect files or change their default app. | Local build |
| `--reminders` | Open tasks and reminders from the clock area or with **Super+Ctrl+Alt+R**. Delivered reminders stay listed until you dismiss them. | User systemd session |
| `--brightness` | Adjust the active display in 1% steps with the brightness keys or the mouse wheel over the monitor icon. | DDC/CI for external displays |

**Super** is the Windows key on most keyboards.

## Updates and removal

| Command | Action |
| --- | --- |
| `omatweaks` | Choose which tweaks to keep |
| `omatweaks update` | Fetch GitHub `main` and apply updates to installed tweaks |
| `omatweaks check` | Check installed components against the local copy |
| `omatweaks status` | List component states |
| `omatweaks clean --dry-run` | Preview old backups and their disk usage |
| `omatweaks clean` | Remove old backups now |

Enable **Update with Omarchy** to run `omatweaks update` after a system update. This lets the latest code on GitHub run as your user. If the running Hyprland version and installed headers differ, OmaTweaks retries the downloaded update at the next desktop login. Uncheck the option to remove both hooks. You can also run `omatweaks --auto-update on` or `omatweaks --auto-update off`.

Updates require a clean checkout and fast-forward history. Use a separate clone for development.

### Cleanup and saved data

After a successful change, OmaTweaks keeps the latest three backups of each kind and protects the three most recent distinct Folio builds. Failed transactions and the original reminder indicator layout are kept for recovery. The installer uses a temporary directory for Folio sources it downloads and removes it when the build script exits. Cleanup leaves system packages, user-supplied source directories and older unmarked build caches alone.

Removing the reminders tweak or all tweaks stops its alerts. Tasks and reminders stay in `~/.local/state/kuraeow.reminders/`, even after cleanup. Reinstalling the tweak schedules missed alerts for immediate delivery and keeps previously delivered reminders in the list.

### Command line

Flags apply immediately to the requested components and their dependencies. Use `--dry-run` to preview changes.

```bash
omatweaks --switcher --dry-run
omatweaks --switcher              # Install Alt+Tab and the dock
omatweaks --remove --switcher     # Keep the dock
omatweaks --remove --dock --dry-run
omatweaks --remove --all          # Remove tweaks and update hooks
```

Removing all tweaks keeps the manager and saved data. To remove the manager too, delete the `~/.local/bin/omatweaks` symlink and the managed checkout after checking it for local files.

### Manual installation

If you prefer to manage the source yourself, run the installer from a clone. Update it with `git pull --ff-only` followed by `./install.sh`. The same component flags work here. The managed command and automatic updates are available through setup.

```bash
git clone https://github.com/kuraeow/omatweaks.git
cd omatweaks
./install.sh
```

## Requirements

- **Smart minimize and window snapping** need `g++`, `pkg-config`, and Hyprland headers matching the running compositor. The installer builds the click listener locally. The dock also builds a frame-size helper when the toolchain is available.
- **Folio** builds [Folio 0.8.7](https://github.com/omacom/folio/tree/v0.8.7) in your user account. It needs CMake 3.21+, a C++17 compiler, `pkg-config`, `desktop-file-utils`, and development files for Qt 6 (including Quick and Test), GIO, Fontconfig, and zlib. Open a new window after installation. System package updates leave `~/.local/bin/folio` unchanged.
- **External displays** need DDC/CI enabled in the monitor’s settings. Run `ddcutil detect --brief` to check whether your user can access the display.

## Troubleshooting and data

- **After an Omarchy update**, run `omatweaks check` to compare installed components with this checkout. For native modules this checks the Hyprland version and commit, source and binary checksums, and loaded plugin names. If the headers are newer than the running session, log out and back in before running `omatweaks update`. Review any local edits before reinstalling. If a patch no longer applies, include your Omarchy and Hyprland versions in a [bug report](https://github.com/kuraeow/omatweaks/issues).
- **If installation fails**, the installer attempts to restore the affected files. It prints the backup directory, which contains `install.log`. Backups live under `~/.local/state/kuraeow.dock/change-*/`.
- **Tasks and reminders** are stored as plain text under `~/.local/state/kuraeow.reminders/`. Removing the tweak stops its notifications and keeps your data for reinstallation.

## Folio updates

Folio imports existing GTK bookmarks on first use and stores later changes in `~/.config/folio/bookmarks.json`. The original GTK file stays intact.

For an internal drive, right-click its partition and choose **Mount at login**. Confirm the system prompt once to grant your active local account permission to mount that filesystem from any application. The UDisks rule matches both the filesystem UUID and the drive serial number or WWN. Login never asks for a password. Disabling the option or uninstalling the tweak requests authorization to remove the rule. If you enabled this option before the rule was introduced, turn it off and back on once.

Pinned SMB folders stay visible when disconnected. Click a dimmed folder to reconnect through GVfs. Right-click a connected pin and choose **Disconnect** to unmount the entire share without removing the pin. **Mount at login** is on by default for SMB pins. Uncheck it to connect manually. Automatic connections use saved credentials and require GVfs SMB support (`gvfs-smb`).

From the checkout, run `./tweaks/folio/folio.sh --check-upstream` to compare the version pinned here with the latest stable Folio tag. This only reads tags from GitHub. Once OmaTweaks supports a newer version, run `omatweaks update` to rebuild it locally.

## Contributing

[Upstream checks](https://github.com/kuraeow/omatweaks/actions/workflows/upstream.yml) run daily, on pushes to main and on pull requests. They check the dock and brightness patches against stable Omarchy and its development branch, verify integration points, and flag new Folio releases for review. Separate jobs exercise window scenarios in Lua and build the pinned Folio with our patch in a disposable Arch container. The Qt tests run offscreen as a regular user. CI does not publish binaries.

The [installer](installer/) handles selection, dependencies, and rollback. Each [tweak](tweaks/) has its own directory. Run the [tests](tests/) from the repository root.

```bash
python3 -B -m unittest discover -s tests
lua tests/desktop.lua
lua tests/titlebars.lua
# Optional clean build and all seven Folio suites
tests/folio-build.sh
# Requires the OmaTweaks dock to be installed
node tests/dock-pins.js
```

The patches include code from [Omarchy](https://github.com/omacom/omarchy/tree/v4.6.1) and [Folio](https://github.com/omacom/folio/tree/v0.8.7). Their MIT license notices are in [licenses/](licenses/).
