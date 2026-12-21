"""One catalog and one plan for the terminal menu and CLI."""
import json
import shutil
import subprocess
from pathlib import Path
import os

ROOT = Path(__file__).resolve().parents[1]
TWEAKS = ROOT / "tweaks"
DESKTOP = TWEAKS / "windows/desktop.sh"
HOME = Path.home()
CONFIG = HOME / ".config"
HYPR = CONFIG / "hypr"
PLUGINS = CONFIG / "omarchy/plugins"
STATE = HOME / ".local/state/kuraeow.dock"
LOGIN = Path(os.getenv("XDG_CONFIG_HOME") or CONFIG) / "autostart/kuraeow-folio-mount.desktop"

# The order here is also the order of the menu.
GROUPS = {
    "Интерфейс": {
        "dock": ("Док", "Место под док, Win + M, восстановление окон и перенос файлов"),
        "titlebars": ("Кнопки окон", "Кнопки заголовка, размеры и меню по правому клику"),
    },
    "Управление окнами": {
        "switcher": ("Alt + Tab", "Панель переключения, включая свёрнутые окна"),
        "show-desktop": ("Win + D", "Свернуть и вернуть группу окон рабочего стола"),
        "smart": ("Умное сворачивание", "Скрывать перекрывающие окна при выборе плитки"),
        "snap": ("Вставка в мозаику", "Перетаскивание за заголовок к краям и между плитками"),
    },
    "Приложения": {
        "folio": ("Folio", "Локальная сборка, диски, закладки, свойства и ассоциации"),
        "reminders": ("Задачи и напоминания", "Панель у часов и восстановление при входе"),
    },
    "Оборудование": {
        "brightness": ("Яркость", "Шаг 1% и плавный индикатор DDC/CI"),
    },
}
ITEMS = {key: item for group in GROUPS.values() for key, item in group.items()}
FEATURES = tuple(GROUPS["Управление окнами"])
REQUIRES = {k: {"dock"} for k in FEATURES}
REQUIRES["snap"].add("titlebars")
PLUGINS_BY_KEY = {"dock": ["dock"], "titlebars": ["title-menu"],
                  "reminders": ["agenda", "reminders"], "brightness": ["monitor"]}
ABSENT, OK, UPDATE = "Не установлен", "Установлен", "Обновить"


def installed():
    found = {k for k, ids in PLUGINS_BY_KEY.items()
             if any((PLUGINS / ("kuraeow." + name)).is_dir() for name in ids)}
    if (STATE / "folio/installed.sha256").exists() and (
            (HOME / ".local/bin/folio").exists() or LOGIN.exists()):
        found.add("folio")
    bindings = HYPR / "bindings.lua"
    hooks = bindings.read_text() if bindings.exists() else ""
    if 'require("hypr.kuraeow-desktop")' in hooks:
        found.add("dock")
    if '-- begin kuraeow.monitor' in hooks:
        found.add("brightness")
    if '-- kuraeow.agenda' in hooks:
        found.add("reminders")
    config = HYPR / "hyprland.lua"
    if config.exists() and 'require("hypr.kuraeow-titlebars")' in config.read_text():
        found.add("titlebars")
    if (CONFIG / "systemd/user/kuraeow-reminders.service").exists():
        found.add("reminders")
    features = subprocess.check_output([DESKTOP, "--features"], text=True).split()
    if features:
        found.add("dock")
    return found | (set(features) & set(FEATURES))


def status(verbose=False, selected=None):
    present = installed()
    states = dict.fromkeys(ITEMS, ABSENT)
    enabled = set()
    if present & PLUGINS_BY_KEY.keys():
        result = subprocess.run(["omarchy-plugin-list", "--json"], capture_output=True, text=True)
        if result.returncode:
            raise RuntimeError("Не удалось получить список плагинов Omarchy")
        enabled = {p["id"] for p in json.loads(result.stdout) if p["enabled"] and not p.get("error")}
    for key in sorted(present - set(FEATURES)):
        check = subprocess.run([TWEAKS / key / (key + ".sh"), "--check"], capture_output=True, text=True)
        missing = {"kuraeow." + name for name in PLUGINS_BY_KEY.get(key, [])} - enabled
        states[key] = UPDATE if check.returncode or missing else OK
        if verbose and states[key] == UPDATE and (not selected or key in selected):
            print(key, (check.stdout + check.stderr).strip(), " ".join(sorted(missing)))
    if "snap" in present and shutil.which("pkg-config"):
        version = subprocess.run(["pkg-config", "--modversion", "hyprland"], capture_output=True, text=True).stdout.strip()
        if not (HOME / f".local/lib/kuraeow.dock/title-click-{version}.so").is_file():
            states["dock"] = UPDATE
    for key in present & set(FEATURES):
        states[key] = OK if all(states[k] == OK for k in REQUIRES[key]) else UPDATE
    return states


def expand(requested, present, remove):
    """Dependencies are visible at review. Removal only cascades to installed dependents."""
    result = set(requested)
    for key, deps in REQUIRES.items():
        if remove:
            if key in present and deps & result:
                result.add(key)
        elif key in result:
            result.update(deps)
    return result


def plan(requested, states, remove=False, source=None):
    present = {k for k in states if states[k] != ABSENT}
    selected = expand(requested, present, remove)
    changes = selected & present if remove else {k for k in selected if states[k] != OK}
    if source:
        changes.add("folio")
    final = present - changes if remove else present | changes
    features = " ".join(k for k in FEATURES if k in final)
    action = "--remove" if remove else "--install"
    steps = []
    for key in ("titlebars", "folio", "reminders", "brightness", "dock"):
        if key in changes:
            cmd = [TWEAKS / key / (key + ".sh"), action]
            if key == "folio" and source:
                cmd.append(source)
            steps.append((key, cmd))
        elif key == "dock" and changes.intersection(FEATURES):
            steps.append(("desktop", [DESKTOP, "--install"]))
    if remove:
        steps.reverse()
    return steps, features
