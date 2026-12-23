"""Back up just the paths managed by the selected steps. Never roll back user queues."""
import os
import shutil
import subprocess
import tempfile
import time
from pathlib import Path

from .language import tr
from . import updates
from .components import (ABSENT, CONFIG, FEATURES, HOME, HYPR, LOGIN, OK, PLUGINS,
                        PLUGINS_BY_KEY, STATE, status)

UNIT = "kuraeow-reminders.service"
REMIND = HOME / ".local/state/kuraeow.reminders"


def targets(keys):
    paths = [HYPR / "bindings.lua"] if keys - {"updates"} else []
    if "updates" in keys:
        paths.extend([*updates.HOOKS, updates.PENDING])
    if keys & PLUGINS_BY_KEY.keys():
        paths.append(CONFIG / "omarchy/shell.json")
    for key in keys:
        paths.extend(PLUGINS / ("kuraeow." + name) for name in PLUGINS_BY_KEY.get(key, []))
    if keys & {"desktop", "dock"}:
        paths.extend([HYPR / "kuraeow-desktop.lua", HOME / ".local/lib/kuraeow.dock"])
    if "dock" in keys:
        paths.append(HYPR / "looknfeel.lua")
    if "titlebars" in keys:
        paths.extend([HYPR / "hyprland.lua", HYPR / "kuraeow-titlebars.lua"])
    if "folio" in keys:
        paths.extend([HOME / ".local/lib/omatweaks/folio-login.py", HOME / ".local/bin/folio", HOME / ".local/share/applications/folio.desktop",
                      LOGIN, STATE / "folio/installed.sha256", STATE / "folio/installed.patch"])
    if "reminders" in keys:
        paths.extend([HOME / ".local/lib/kuraeow.reminders/remind.py", CONFIG / "systemd/user" / UNIT,
                      REMIND / "indicators.json"])
    return paths


def copy(src, dest):
    dest.parent.mkdir(parents=True, exist_ok=True)
    if src.is_dir():
        shutil.copytree(src, dest, symlinks=True)
    else:
        shutil.copy2(src, dest)


def verify(steps, features):
    expected = {k: ABSENT if cmd[1] == "--remove" else OK for k, cmd in steps}
    expected.pop("updates", None)
    if "dock" in expected or "desktop" in expected:
        expected.pop("desktop", None)
        expected.setdefault("dock", OK)
        expected.update({k: OK if k in features.split() else ABSENT for k in FEATURES})
    # Plugin discovery is asynchronous after a shell restart.
    for attempt in range(5):
        if attempt:
            time.sleep(0.4)
        try:
            states = status()
        except RuntimeError:
            if attempt == 4:
                raise
            continue
        mismatch = [k for k, value in expected.items() if states[k] != value]
        if not mismatch:
            return
    raise RuntimeError(tr("Component check failed — ", "Не прошла проверка компонентов — ") + ", ".join(mismatch))


def run(steps, features):
    STATE.mkdir(parents=True, exist_ok=True)
    backup = Path(tempfile.mkdtemp(prefix="change-", dir=STATE))
    (backup / "incomplete").touch()
    print(tr("Backup and log —", "Резервная копия и журнал —"), backup, flush=True)
    keys = {key for key, _ in steps}
    service = "reminders" in keys
    if service and not os.environ.get("XDG_RUNTIME_DIR"):
        raise RuntimeError(tr("Run the installer in an Omarchy session", "Запустите установщик в сеансе Omarchy"))
    bindings = (HYPR / "bindings.lua").read_text().splitlines()
    for key, block in (("brightness", "kuraeow.monitor"), ("folio", "kuraeow.dock Folio")):
        if key not in keys:
            continue
        start, end = "-- begin " + block, "-- end " + block
        if start in bindings or end in bindings:
            if bindings.count(start) != 1 or bindings.count(end) != 1 or bindings.index(start) > bindings.index(end):
                raise RuntimeError(tr(f"Incomplete {block} block in bindings.lua. No files changed.", f"Неполный блок {block} в bindings.lua. Файлы не изменены."))
    paths = targets(keys)
    for path in paths:
        if path.is_symlink() or not path.is_relative_to(HOME):
            raise RuntimeError(tr(f"Review this path manually — {path}", f"Нужна ручная проверка пути {path}"))
        if path.exists():
            copy(path, backup / path.relative_to(HOME))
    enabled = service and not subprocess.call(["systemctl", "--user", "is-enabled", "--quiet", UNIT])
    runtime = Path(os.environ["XDG_RUNTIME_DIR"]) / "omarchy-reminders" if service else None
    linked = service and runtime.is_symlink()
    with (backup / "install.log").open("w") as log:
        def execute(*cmd):
            print(*cmd, file=log, flush=True)
            subprocess.run(cmd, env=dict(os.environ, TWEAK_FEATURES=features),
                           check=True, stdout=log, stderr=subprocess.STDOUT)
        try:
            for key, cmd in steps:
                print("  →", key, flush=True)
                if key == "updates":
                    updates.configure(cmd[1] == "--install")
                else:
                    execute(*cmd)
            verify(steps, features)
        except (Exception, KeyboardInterrupt):
            print(tr("Something went wrong. Restoring the backup.", "Ошибка. Восстанавливаю файлы из резервной копии."), flush=True)
            if service and not enabled:
                subprocess.run(["systemctl", "--user", "disable", "--now", UNIT], stderr=log)
            if service and not linked and runtime.is_symlink():
                from tweaks.reminders.uninstall import detach_queue
                try:
                    detach_queue()
                except (OSError, subprocess.CalledProcessError) as error:
                    print(tr("Check the reminder queue", "Проверьте очередь напоминаний"), error)
            for path in reversed(paths):
                saved = backup / path.relative_to(HOME)
                if path.exists() or path.is_symlink():
                    dst = backup / "failed" / path.relative_to(HOME)
                    dst.parent.mkdir(parents=True, exist_ok=True)
                    shutil.move(path, dst)
                if saved.exists():
                    copy(saved, path)
            if service:
                execute("systemctl", "--user", "daemon-reload")
                if enabled:
                    execute("systemctl", "--user", "enable", "--now", UNIT)
            if "folio" in keys:
                execute("update-desktop-database", HOME / ".local/share/applications")
            execute("hyprctl", "reload")
            execute("hyprctl", "configerrors")
            if keys & PLUGINS_BY_KEY.keys():
                execute("omarchy", "restart", "shell")
            raise
    (backup / "incomplete").unlink()
