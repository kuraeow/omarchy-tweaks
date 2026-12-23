"""Terminal and command-line entry point for OmaTweaks."""
import argparse
from contextlib import contextmanager
import curses as c
import fcntl
import os
import subprocess
import sys
from pathlib import Path

# Running the package by path keeps relative Folio source paths relative to the caller.
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from installer.language import tr
from installer import updates
from installer.cleanup import clean
from installer.components import (ABSENT, GROUPS, ITEMS, OK, REQUIRES, STATE, UPDATE,
                        expand, plan, reconcile, status)
from installer.transaction import run


def choose(screen, states, auto=False):
    c.curs_set(0)
    c.set_escdelay(30)
    c.mousemask(c.BUTTON1_CLICKED)
    accent = c.A_BOLD
    if c.has_colors() and "NO_COLOR" not in os.environ:
        c.use_default_colors()
        c.init_pair(1, c.COLOR_BLUE if c.COLORS >= 16 else c.COLOR_CYAN, -1)
        accent |= c.color_pair(1)
    keys = list(ITEMS)
    if updates.MANAGED:
        keys.append("updates")
    present = {k for k in ITEMS if states[k] != ABSENT}
    selected = expand(present or set(ITEMS), present, False)
    cursor, review = 0, False
    while True:
        screen.erase()
        rows, cols = screen.getmaxyx()
        if rows < 22 or cols < 50:
            screen.addnstr(0, 0, tr("Resize to at least 50 × 22 · Esc", "Увеличьте окно до 50 × 22 · Esc"), max(0, cols-1))
            if screen.get_wch() in (chr(27), "q", "й"):
                return None
            continue
        width = min(82, cols-4)
        left, top = (cols-width)//2, (rows-22)//2

        def put(y, text, style=0):
            screen.addnstr(top+y, left, text, width, style)

        def option(key, name, checked, label):
            lines[y] = key
            mark = "✓" if checked else " "
            line = f"  [{mark}] {name}".ljust(width-len(label)-1) + label + " "
            put(y, line, c.A_REVERSE if not review and keys[cursor] == key else 0 if checked else c.A_DIM)

        mode = tr("Review changes", "Проверка изменений") if review else tr("Manage tweaks", "Управление твиками")
        put(0, "OMATWEAKS".ljust(width-len(mode)) + mode, accent)
        put(1, "─"*width, c.A_DIM)
        y, lines = 2, {}
        for group, options in GROUPS.items():
            put(y, group.upper(), accent)
            y += 1
            for key, (name, _) in options.items():
                label = states[key]
                if key in present - selected:
                    label = tr("Remove", "Удалить")
                elif key in selected - present:
                    label = tr("Install", "Установить")
                elif review and label != UPDATE:
                    label = "—"
                option(key, name, key in selected, label)
                y += 1
        if updates.MANAGED:
            option("updates", tr("Update with Omarchy", "Обновлять вместе с Omarchy"), auto,
                   tr("On", "Вкл") if auto else tr("Off", "Выкл"))
        else:
            put(y, "─"*width, c.A_DIM)
        focus = keys[cursor]
        note = (tr("Run updates from GitHub main after Omarchy updates", "Устанавливать обновления из main после обновления ОС")
                if focus == "updates" else ITEMS[focus][1])
        needs = [ITEMS[k][0] for k in ITEMS if k in REQUIRES.get(focus, ())]
        extra = tr("Requires → ", "Нужно → ") + ", ".join(needs) if needs else ""
        if review:
            note = tr("Apply changes?", "Применить изменения?")
            warnings = []
            if "folio" in selected and states["folio"] != OK:
                warnings.append(tr("Build Folio", "Сборка Folio"))
            if "reminders" in present - selected:
                warnings.append(tr("Keep reminder data", "Данные напоминаний останутся"))
            if "dock" in present ^ selected or ("dock" in selected and states["dock"] != OK):
                warnings.append(tr("Restart shell", "Перезапуск оболочки"))
            extra = " · ".join(warnings)
        put(16, note, c.A_BOLD)
        put(17, extra)
        if present - selected:
            put(18, tr("Unchecked installed tweaks will be removed", "Снятые галочки означают удаление твиков"), accent)
        if not review:
            put(19, tr("↑↓ Move   Space Toggle   A All / none", "↑↓ Выбор   Пробел Отметить   A Все / снять"), c.A_DIM)
        footer = tr(" Enter  Apply     Esc  Back ", " Enter  Применить     Esc  Назад ") if review else tr(" Enter  Review     Esc  Quit ", " Enter  Проверить     Esc  Выход ")
        put(20, footer, c.A_REVERSE)
        key = screen.get_wch()
        if key == c.KEY_MOUSE:
            try:
                _, x, y, _, _ = c.getmouse()
            except c.error:
                continue
            x, y = x-left, y-top
            if not 0 <= x < width:
                continue
            if y in lines and not review:
                cursor, key = keys.index(lines[y]), " "
            elif y == 20:
                key = "\n" if x < footer.index("Esc") else chr(27)
        if key in ("q", "й"):
            return None
        if key == chr(27):
            if not review:
                return None
            review = False
        elif key in ("\n", "\r", c.KEY_ENTER):
            if review:
                return selected, auto
            review = True
        elif not review:
            if key in (c.KEY_DOWN, "j"):
                cursor = (cursor+1) % len(keys)
            elif key in (c.KEY_UP, "k"):
                cursor = (cursor-1) % len(keys)
            elif key == " ":
                if focus == "updates":
                    auto = not auto
                elif focus in selected:
                    selected -= expand({focus}, selected, True)
                else:
                    selected = expand(selected | {focus}, present, False)
            elif key in ("a", "A", "ф", "Ф"):
                selected = set() if selected == set(ITEMS) else set(ITEMS)


@contextmanager
def installer_lock():
    STATE.mkdir(parents=True, exist_ok=True)
    with (STATE / "installer.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise RuntimeError(tr("The installer is already running", "Установщик уже запущен")) from None
        yield


def main():
    parser = argparse.ArgumentParser(prog="./install.sh", description=tr("OmaTweaks · Run without arguments to open the menu", "OmaTweaks · без аргументов открывается меню"))
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--clean", action="store_true", help=tr("Remove old backups", "Очистить старые резервные копии"))
    mode.add_argument("--check", action="store_true", help=tr("Check installed components", "Проверить установленные компоненты"))
    mode.add_argument("--status", action="store_true", help=tr("Show component status", "Показать состояние компонентов"))
    mode.add_argument("--remove", action="store_true", help=tr("Remove selected tweaks and their dependents", "Удалить выбранное вместе с зависимыми функциями"))
    mode.add_argument("--update-installed", action="store_true", help=argparse.SUPPRESS)
    if updates.MANAGED:
        mode.add_argument("--auto-update", choices=("on", "off"), help=tr("Update with Omarchy", "Обновлять вместе с Omarchy"))
    parser.add_argument("--dry-run", action="store_true", help=tr("Preview changes without applying them", "Показать план без установки"))
    parser.add_argument("--all", action="store_true", help=tr("Select all components", "Выбрать все компоненты"))
    for name, (title, _) in ITEMS.items():
        opts = dict(nargs="?", const=True, metavar="SOURCE") if name == "folio" else dict(action="store_true")
        parser.add_argument("--"+name, dest=name, help=title, **opts)
    args = parser.parse_args()
    selected = set(ITEMS) if args.all else {k for k in ITEMS if vars(args)[k]}
    if args.clean:
        if selected:
            parser.error("--clean takes no component flags")
        if args.dry_run:
            clean(dry_run=True)
        else:
            with installer_lock():
                clean()
        return 0
    source = Path(args.folio).resolve() if isinstance(args.folio, str) else None
    if source and args.remove:
        parser.error(tr("Omit the source path when removing Folio", "Для удаления Folio путь не нужен"))
    states = status(args.check, selected)
    if args.status or args.check:
        if updates.MANAGED and not selected:
            enabled = updates.configured()
            print(tr("Update with Omarchy", "Обновлять вместе с Omarchy"),
                  tr("On", "Вкл") if enabled else tr("Off", "Выкл"))
        for k, (name, _) in ITEMS.items():
            if not selected or k in selected:
                print(f"{k:14} {name:24} {states[k]}")
        return int(args.check and (any(states[k] == UPDATE for k in selected or ITEMS)
                                   or any(states[k] == ABSENT for k in selected)))
    present = {k for k in ITEMS if states[k] != ABSENT}
    auto = updates.MANAGED and updates.configured()
    previous = auto
    setting = getattr(args, "auto_update", None)
    remove = args.remove
    removed = set()
    if setting:
        if selected:
            parser.error("--auto-update takes no component flags")
        auto = setting == "on"
        steps, features = [], ""
    elif args.update_installed:
        selected = present
        if not args.dry_run and updates.defer_rebuild(selected):
            return 0
        steps, features = plan(selected, states)
    elif not selected and not remove:
        if not sys.stdin.isatty() or not sys.stdout.isatty():
            parser.error(tr("Use a terminal or select components. See --help", "Нужен терминал или список компонентов. См. --help"))
        choice = c.wrapper(choose, states, auto)
        if not choice:
            return 0
        selected, auto = choice
        removed = present - selected
        steps, features = reconcile(selected, states)
    else:
        if not selected:
            parser.error(tr("Specify a component or --all", "Укажите компонент или --all"))
        if remove:
            removed = expand(selected, present, True) & present
            if args.all:
                auto = False
        steps, features = plan(selected, states, remove, source)
    if previous != auto or (auto and not updates.enabled()):
        steps.append(("updates", [updates.SCRIPT, "--install" if auto else "--remove"]))
    if not steps:
        if args.update_installed and not args.dry_run:
            updates.PENDING.unlink(missing_ok=True)
        print(tr("No changes.", "Изменений нет."))
        return 0
    active = expand(selected, present, remove)
    for k in ITEMS:
        if k in removed:
            print("  − " + ITEMS[k][0])
        elif k in active and not remove and (states[k] != OK or (k == "folio" and source)):
            print("  + " + ITEMS[k][0] + (tr(" (dependency)", " (зависимость)") if k not in selected else ""))
    if any(key == "updates" for key, _ in steps):
        print(("  + " if auto else "  − ") + tr("Update with Omarchy", "Обновлять вместе с Omarchy"))
    if "reminders" in removed:
        print(tr("Your data will stay on disk. Alerts from this tweak will stop.", "Данные останутся на диске. Оповещения твика остановятся."))
    if not args.dry_run:
        with installer_lock():
            if status() != states or (updates.MANAGED and previous != updates.configured()):
                raise RuntimeError(tr("The installation has changed. Reopen the menu.", "Состав установки изменился. Откройте меню снова."))
            run(steps, features)
            try:
                clean(automatic=True)
            except OSError as exc:
                print(tr("Cleanup skipped", "Очистка не завершена"), exc, file=sys.stderr)
            if args.update_installed:
                updates.PENDING.unlink(missing_ok=True)
        print(tr("Done.", "Готово."))
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        sys.exit(130)
    except (OSError, ValueError, RuntimeError, subprocess.CalledProcessError) as exc:
        sys.exit(tr(f"Operation failed. {exc}", f"Не удалось выполнить операцию. {exc}"))
