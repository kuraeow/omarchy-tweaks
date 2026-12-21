"""Terminal and command-line entry point for OmaTweaks."""
import argparse
import curses as c
import fcntl
import os
import subprocess
import sys
from pathlib import Path

# Running the package by path keeps relative Folio source paths relative to the caller.
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from installer.components import (ABSENT, GROUPS, ITEMS, OK, REQUIRES, STATE, UPDATE,
                        expand, plan, status)
from installer.transaction import run


def choose(screen, states, remove=False):
    c.curs_set(0)
    c.set_escdelay(30)
    c.mousemask(c.BUTTON1_CLICKED)
    accent = c.A_BOLD
    if c.has_colors() and "NO_COLOR" not in os.environ:
        c.use_default_colors()
        c.init_pair(1, c.COLOR_BLUE if c.COLORS >= 16 else c.COLOR_CYAN, -1)
        accent |= c.color_pair(1)
    keys = list(ITEMS)
    present = {k for k in keys if states[k] != ABSENT}
    defaults = present or set(keys)
    selected = set() if remove else defaults.copy()
    cursor = 0
    review = False
    while True:
        screen.erase()
        rows, cols = screen.getmaxyx()
        if rows < 22 or cols < 50:
            screen.addnstr(0, 0, "Увеличьте окно до 50 × 22 · Esc", max(0, cols-1))
            if screen.get_wch() in (chr(27), "q", "й"):
                return None
            continue
        width = min(82, cols-4)
        left, top = (cols-width)//2, (rows-22)//2

        def put(y, text, style=0):
            screen.addnstr(top+y, left, text, width, style)

        active = expand(selected, present, remove)
        mode = "Удаление" if remove else "Установка и обновление"
        put(0, "OMATWEAKS".ljust(width-len(mode)) + mode, accent)
        put(1, "─"*width, c.A_DIM)
        y, lines = 2, {}
        for group, options in GROUPS.items():
            put(y, group.upper(), accent)
            y += 1
            for key, (name, _) in options.items():
                lines[y] = key
                mark = "✓" if key in selected else "+" if key in active else " "
                label = states[key]
                if review:
                    label = "—"
                    if key in active:
                        label = "Удалить" if remove else {OK: "Без изменений", ABSENT: "Установить",
                                                          UPDATE: "Обновить"}[states[key]]
                line = f"  [{mark}] {name}".ljust(width-len(label)-1) + label + " "
                focused = not review and keys[cursor] == key
                put(y, line, c.A_REVERSE if focused else 0 if key in active else c.A_DIM)
                y += 1
        put(15, "─"*width, c.A_DIM)
        focus = keys[cursor]
        note = ITEMS[focus][1]
        needs = [ITEMS[k][0] for k in keys if k in REQUIRES.get(focus, ())]
        extra = "Нужно → " + ", ".join(needs) if needs else ""
        if review:
            note = "Удалить отмеченное?" if remove else "Применить изменения?"
            warnings = []
            if "folio" in active and not remove and states["folio"] != OK:
                warnings.append("Сборка Folio")
            if "reminders" in active and remove:
                warnings.append("Данные останутся, оповещения остановятся")
            if "dock" in active and (remove or states["dock"] != OK):
                warnings.append("Перезапуск оболочки")
            extra = " · ".join(warnings)
        put(16, note, c.A_BOLD)
        put(17, extra)
        if active - selected:
            put(18, "[+] Зависимые функции тоже удалятся" if remove else "[+] Добавлено по зависимости", accent)
        if not review:
            put(19, "↑↓ Выбор   Пробел Отметить   A Все / снять", c.A_DIM)
        put(20, " Enter  Применить     Esc  Назад " if review else
            " Enter  Далее   Tab  Сменить режим   Esc  Выход ", c.A_REVERSE)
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
                key = ("\n" if x < 18 else chr(27)) if review else (
                    "\n" if x < 14 else "\t" if x < 35 else chr(27))
        if key in ("q", "й"):
            return None
        if key == chr(27):
            if not review:
                return None
            review = False
        elif key in ("\n", "\r", c.KEY_ENTER) and selected:
            if review:
                return selected, remove
            review = True
        elif not review:
            if key == "\t":
                remove = not remove
                selected = set() if remove else defaults.copy()
            elif key in (c.KEY_DOWN, "j"):
                cursor = (cursor+1) % len(keys)
            elif key in (c.KEY_UP, "k"):
                cursor = (cursor-1) % len(keys)
            elif key == " ":
                target = keys[cursor]
                if not remove or target in present:
                    if target in active:
                        selected.discard(target)
                        if not remove:
                            selected -= {k for k, deps in REQUIRES.items() if target in deps}
                        else:
                            selected -= REQUIRES.get(target, set())
                    else:
                        selected.add(target)
            elif key in ("a", "A", "ф", "Ф"):
                allowed = present if remove else set(keys)
                selected = set() if selected == allowed else allowed.copy()


def main():
    parser = argparse.ArgumentParser(prog="./install.sh", description="OmaTweaks · без аргументов открывается меню")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--check", action="store_true", help="Проверить установленные компоненты")
    mode.add_argument("--status", action="store_true", help="Показать состояние компонентов")
    mode.add_argument("--remove", action="store_true", help="Удалить выбранное вместе с зависимыми функциями")
    parser.add_argument("--dry-run", action="store_true", help="Показать план без установки")
    parser.add_argument("--all", action="store_true", help="Выбрать все компоненты")
    for name, (title, _) in ITEMS.items():
        opts = dict(nargs="?", const=True, metavar="SOURCE") if name == "folio" else dict(action="store_true")
        parser.add_argument("--"+name, dest=name, help=title, **opts)
    args = parser.parse_args()
    selected = set(ITEMS) if args.all else {k for k in ITEMS if vars(args)[k]}
    source = Path(args.folio).resolve() if isinstance(args.folio, str) else None
    if source and args.remove:
        parser.error("Для удаления Folio путь не нужен")
    states = status(args.check, selected)
    if args.status or args.check:
        for k, (name, _) in ITEMS.items():
            if not selected or k in selected:
                print(f"{k:14} {name:24} {states[k]}")
        return int(args.check and (any(states[k] == UPDATE for k in selected or ITEMS)
                                   or any(states[k] == ABSENT for k in selected)))
    remove = args.remove
    if not selected:
        if not sys.stdin.isatty() or not sys.stdout.isatty():
            parser.error("Нужен терминал или список компонентов. См. --help")
        choice = c.wrapper(choose, states, remove)
        if not choice:
            return 0
        selected, remove = choice
    steps, features = plan(selected, states, remove, source)
    if not steps:
        print("Изменений нет.")
        return 0
    print("Удаление" if remove else "Установка и обновление")
    present = {k for k in ITEMS if states[k] != ABSENT}
    active = expand(selected, present, remove)
    for k in ITEMS:
        changed = k in present if remove else states[k] != OK or (k == "folio" and source)
        if k in active and changed:
            print("  " + ITEMS[k][0] + (" (зависимость)" if k not in selected else ""))
    if remove and "reminders" in selected:
        print("Данные останутся на диске. Оповещения твика остановятся.")
    if not args.dry_run:
        STATE.mkdir(parents=True, exist_ok=True)
        with (STATE / "installer.lock").open("a") as lock:
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                raise RuntimeError("Установщик уже запущен") from None
            if status() != states:
                raise RuntimeError("Состав установки изменился. Откройте меню снова.")
            run(steps, features)
        print("Готово.")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        sys.exit(130)
    except (OSError, ValueError, RuntimeError, subprocess.CalledProcessError) as exc:
        sys.exit(f"Не удалось выполнить операцию. {exc}")
