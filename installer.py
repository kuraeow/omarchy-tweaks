"""Interactive selector for the Omarchy tweaks. Requires only Python and a TTY."""
import curses as c
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import textwrap

ROOT = Path(__file__).resolve().parent
# The dock restarts the shell, so install it last.
ITEMS = [
    ("dock", "Док", "Родные иконки, место под док, Win + D и Alt + Tab"),
    ("titlebars", "Кнопки окон", "Режим окна и меню по правому клику на ◫"),
    ("folio", "Folio", "Диски, закрепление папок и свойства файлов"),
    ("reminders", "Напоминания", "Список, даты и сохранение после перезагрузки"),
    ("brightness", "Яркость", "Шаг 1% и плавный индикатор для мониторов с DDC/CI"),
]
KEYS = {name for name, *_ in ITEMS}


def read_key(screen):
    key = screen.get_wch()
    return ord(key) if isinstance(key, str) else key


def choose(screen):
    c.curs_set(0)
    c.set_escdelay(30)
    c.mousemask(c.BUTTON1_CLICKED)
    accent = c.A_BOLD
    if c.has_colors() and "NO_COLOR" not in os.environ:
        c.use_default_colors()
        c.init_pair(1, c.COLOR_BLUE if c.COLORS >= 16 else c.COLOR_CYAN, -1)
        accent |= c.color_pair(1)
    selected = KEYS.copy()
    cursor = 0
    review = False
    while True:
        screen.erase()
        rows, cols = screen.getmaxyx()
        width = min(80, cols - 4)
        left = (cols - width) // 2
        tall = rows >= 24
        stride = 2 if tall else 1
        top = max(0, (rows - (23 if tall else 16)) // 2)

        def put(y, text, attr=0, x=0):
            if y + top < rows and width > x:
                screen.addnstr(top + y, left + x, text, width - x, attr)

        if rows < 16 or cols < 44:
            screen.addnstr(0, 0, "Увеличьте окно до 44 × 16 · Esc", max(0, cols - 1))
            if read_key(screen) in (27, ord('q'), ord('й')):
                return None
            continue

        heading = "Проверка выбора" if review else "Выберите твики"
        count = f"{len(selected)} / {len(ITEMS)}"
        for i, line in enumerate(("█▀▀▀█▀▀▀█", "█ █▀▀▀█ █", "█▄▄▄█▄▄▄█")):
            put(i, line, accent)
        put(0, "OMARCHY  /  TWEAKS", c.A_BOLD, 12)
        put(2, heading, 0, 12)
        put(2, count, accent, width - len(count))
        put(4, "─" * width, c.A_DIM)
        start = 6 if tall else 5
        for i, (name, title, description) in enumerate(ITEMS):
            y = start + i * stride
            focused = not review and cursor == i
            mark = "[✓]" if name in selected else "[ ]"
            line = f"  {mark}  {title}"
            if width >= 74:
                line = line.ljust(23) + description
            attr = c.A_REVERSE | c.A_BOLD if focused else 0 if name in selected else c.A_DIM
            put(y, line.ljust(width), attr)
        y = start + len(ITEMS) * stride
        put(y, "─" * width, c.A_DIM)
        if not selected:
            info = "Выберите хотя бы один пункт"
        elif review:
            info = "Установить выбранные твики?"
        else:
            info = ITEMS[cursor][2] if width < 74 else (
                "Список приложений и настройки дока сохранятся.",
                "Добавляет кнопки в заголовки окон Hyprland.",
                "При первой установке Folio 0.8.4 будет скачан и собран из исходников.",
                "Добавляет значок у часов и службу восстановления напоминаний.",
                "Работает с клавишами яркости и колесом над значком монитора.",
            )[cursor]
        for offset, line in enumerate(textwrap.wrap(info, width)[:2]):
            put(y + 1 + offset, line)
        if review:
            note = "Возможна сборка Folio." if "folio" in selected else ""
            if "dock" in selected:
                note += " Перезапуск оболочки."
            for offset, line in enumerate(textwrap.wrap(note.strip(), width)):
                put(y + 2 + offset, line, c.A_DIM)
            put(y + 4, " Enter  Установить ", c.A_BOLD | c.A_REVERSE)
            put(y + 4, "Esc  Назад", 0, 22)
        else:
            put(y + 3, "↑↓ Выбор  Пробел Отметить  A Все / снять", c.A_DIM)
            put(y + 4, " Enter  Далее ", c.A_REVERSE if selected else c.A_DIM)
            put(y + 4, "Esc  Выход", 0, 17)
        key = read_key(screen)
        if key == c.KEY_RESIZE:
            continue
        if key in (ord('q'), ord('й')):
            return None
        if key == 27:
            if not review:
                return None
            review = False
            continue
        if key == c.KEY_MOUSE:
            try:
                _, mx, my, _, _ = c.getmouse()
            except c.error:
                continue
            x, row = mx - left, my - top
            if row == y + 4 and (22 if review else 17) <= x < (32 if review else 27):
                if not review:
                    return None
                review = False
                continue
            if row == y + 4 and 0 <= x < (19 if review else 14):
                key = 10
            elif not review and 0 <= x < width and start <= row < y and (row-start) % stride == 0:
                cursor = (row-start) // stride
                key = 32
        if key in (10, 13, c.KEY_ENTER) and selected:
            if review:
                return selected
            review = True
        elif not review:
            if key in (c.KEY_DOWN, ord('j')):
                cursor = (cursor + 1) % len(ITEMS)
            elif key in (c.KEY_UP, ord('k')):
                cursor = (cursor - 1) % len(ITEMS)
            elif key == 32:
                selected.symmetric_difference_update([ITEMS[cursor][0]])
            elif key in (ord('a'), ord('A'), ord('ф'), ord('Ф')):
                selected = set() if selected == KEYS else KEYS.copy()


def install(selected):
    state = Path.home() / ".local/state/kuraeow.dock"
    state.mkdir(parents=True, exist_ok=True)
    plan = [item for item in ITEMS[1:] + ITEMS[:1] if item[0] in selected]
    with tempfile.NamedTemporaryFile(dir=state, prefix="install-", suffix=".log", delete=False) as log:
        print(f"\n  OMARCHY  /  TWEAKS\n\n  Журнал  {log.name}\n")
        for i, (name, title, _) in enumerate(plan, 1):
            prefix = f"  {i}/{len(plan)}  {title}"
            if name == "folio" and subprocess.run([ROOT / "folio.sh", "--check"],
                                                   stdout=log, stderr=log).returncode == 0:
                print(prefix + "  ✓ Уже установлен")
                continue
            log.write(f"\n--- {name} ---\n".encode())
            log.flush()
            with subprocess.Popen([ROOT / "install.sh", "--" + name], stdout=log,
                                  stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL) as proc:
                started = time.monotonic()
                while proc.poll() is None:
                    secs = int(time.monotonic() - started)
                    print(f"\r{prefix}  ·  Установка  {secs} с", end="", flush=True)
                    time.sleep(0.2)
            print("\r\033[K" + prefix + ("  ✓ Готово" if not proc.returncode else "  × Ошибка"))
            if proc.returncode:
                print("  Установка остановлена. Предыдущие шаги сохранены.")
                print(f"  Подробности в журнале {log.name}")
                return 1
    print("\n  ✓ Установка завершена.\n")
    return 0


if __name__ == "__main__":
    if not sys.stdin.isatty() or not sys.stdout.isatty():
        sys.exit("Откройте ./install.sh в терминале или укажите компонент через --help.")
    try:
        selection = c.wrapper(choose)
        if selection:
            sys.exit(install(selection))
    except KeyboardInterrupt:
        sys.exit(130)
