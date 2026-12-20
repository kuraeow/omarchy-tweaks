#!/usr/bin/python3
"""Recover Omarchy's reminder queue at graphical login."""
import fcntl
import json
import os
import re
import secrets
import subprocess
import sys
import time
from datetime import datetime
from pathlib import Path

queue = Path.home() / ".local/state/kuraeow.reminders/pending"
runtime = Path(os.environ["XDG_RUNTIME_DIR"]) / "omarchy-reminders"
pattern = re.compile(r"omarchy-reminder-(\d+)m-(\d+)(?:-([0-9a-f]{12}))?")


def run(*args, **kwargs):
    return subprocess.run(args, check=True, **kwargs)


def deadline(unit):
    if task := task_pattern.fullmatch(unit):
        return int(task[1])
    # Stock units encode creation time. Our suffixed units encode the deadline.
    minutes, stamp, suffix = pattern.fullmatch(unit).groups()
    return int(stamp) + (0 if suffix else int(minutes) * 60)


def refresh():
    subprocess.run(["omarchy-shell", "-q", "omarchy.indicators", "refresh"],
                   stdout=subprocess.DEVNULL, check=False)


def prepare():
    # Stock show/clear and the bar all use this runtime path. Keep a single
    # source of truth so clearing a reminder cannot resurrect it at login.
    queue.mkdir(parents=True, exist_ok=True, mode=0o700)
    if runtime.is_symlink():
        if runtime.resolve() != queue.resolve():
            raise RuntimeError(f"Unexpected symlink: {runtime}")
        return
    if runtime.exists():
        files = list(runtime.iterdir())
        for f in files:
            if (f.is_symlink() or not f.is_file() or f.suffix != ".message"
                    or not pattern.fullmatch(f.stem) or (queue / f.name).exists()):
                raise RuntimeError(f"Cannot migrate {f} safely")
        for f in files:
            with (queue / f.name).open("xb") as dest:
                dest.write(f.read_bytes())
            f.unlink()
        runtime.rmdir()
    runtime.symlink_to(queue, target_is_directory=True)


def schedule(unit):
    at = deadline(unit)
    when = [f"--on-calendar=@{at}"] if at > time.time() + 1 else ["--on-active=1s"]
    run("systemd-run", "--user", "--quiet", "--collect", "--unit=" + unit,
        "--timer-property=AccuracySec=1s", "--property=Restart=on-failure",
        "--property=RestartSec=15s", *when, sys.executable, str(Path(__file__).resolve()),
        "fire", unit)


task_pattern = re.compile(r"kuraeow-task-(\d+)-[0-9a-f]{12}")


def read_tasks():
    try:
        return json.loads((queue.parent / "tasks.json").read_text())
    except FileNotFoundError:
        return {}


def write_tasks(items):
    tmp = queue.parent / "tasks.json.tmp"
    tmp.write_text(json.dumps(items, ensure_ascii=False) + "\n")
    tmp.replace(queue.parent / "tasks.json")


def armed(task):
    return task["notify"] and not task["done"] and not task["delivered"]


def stop_task(task):
    if armed(task):
        unit = task["unit"]
        # A concurrently dispatched service checks the current record under lock.
        subprocess.run(["systemctl", "--user", "stop", "--no-block",
                        unit + ".timer", unit + ".service"], check=False)


def task_change(action, unit, at=0, message="", notify=False):
    queue.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    with (queue.parent / "tasks.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        items = read_tasks()
        old = items.get(unit)
        if action == "fire":
            if old and armed(old):
                title = run("omarchy-i18n", "reminder.title", capture_output=True, text=True).stdout.strip()
                run("omarchy-notification-send", "-g", "󰄬", title, " " + old["message"])
                old["delivered"] = True
                write_tasks(items)
            return
        if action == "reminder":
            if not old:
                raise ValueError("Missing task")
            create(at, message)
            action = "delete"
        if action == "save":
            if unit and not old and not pattern.fullmatch(unit):
                raise ValueError("Invalid original")
            if not message.strip() or at < 0 or (notify and not at):
                raise ValueError("Invalid task")
            delivered = bool(notify and old and old["delivered"] and old["at"] == at)
            if notify and at <= time.time() and not delivered:
                raise ValueError("Notification must be in the future")
            key = f"kuraeow-task-{at}-{secrets.token_hex(6)}"
            new = dict(unit=key, message=message.strip(), at=at, notify=notify,
                       done=False, delivered=delivered)
            previous = items.copy()
            items.pop(unit, None)
            items[key] = new
            write_tasks(items)
            try:
                if armed(new):
                    schedule(key)
                if unit and not old:
                    cancel(unit)
            except Exception:
                write_tasks(previous)
                stop_task(new)
                raise
            if old:
                stop_task(old)
            return
        if not old or action not in ("done", "undo", "delete"):
            raise ValueError("Invalid task action")
        if action == "delete":
            del items[unit]
        else:
            items[unit] = dict(old, done=action == "done")
            if action == "undo" and old["at"] <= time.time():
                items[unit]["notify"] = False
            if old["done"] and armed(items[unit]):
                schedule(unit)
        write_tasks(items)
        if action != "undo":
            stop_task(old)


def restore():
    prepare()
    active = run("systemctl", "--user", "list-units", "--all", "--plain",
                 "--no-legend", "omarchy-reminder-*", "kuraeow-task-*", capture_output=True, text=True)
    loaded = {line.split()[0].rsplit(".", 1)[0] for line in active.stdout.splitlines() if line.strip()}
    for task in read_tasks().values():
        if armed(task) and task["unit"] not in loaded:
            schedule(task["unit"])
    for f in queue.glob("omarchy-reminder-*.message"):
        if pattern.fullmatch(f.stem) and f.stem not in loaded:
            schedule(f.stem)
    refresh()


def agenda():
    # Stock show only reports future timers, including fileless CLI timers.
    data = run("omarchy-reminder", "show", "--json", capture_output=True, text=True)
    items = {item["unit"]: item for item in json.loads(data.stdout)["reminders"]}
    for suffix in (".message", ".delivered"):
        for f in queue.glob("omarchy-reminder-*" + suffix):
            if not pattern.fullmatch(f.stem):
                continue
            try:
                message = f.read_text()
            except FileNotFoundError:
                continue  # Cancelled or delivered during this refresh.
            items[f.stem] = dict(unit=f.stem, at=deadline(f.stem), message=message,
                                 label=message, delivered=suffix == ".delivered")
    return {"reminders": list(items.values())}


def cancel(unit):
    if not pattern.fullmatch(unit):
        raise ValueError("Invalid reminder")
    delivered = queue / (unit + ".delivered")
    if not delivered.exists():
        try:
            run("systemctl", "--user", "stop", unit + ".timer", unit + ".service")
        except subprocess.CalledProcessError:
            if not delivered.exists():
                raise
    delivered.unlink(missing_ok=True)
    (queue / (unit + ".message")).unlink(missing_ok=True)
    refresh()


def create(at, message, replacing=None):
    if replacing:
        if not pattern.fullmatch(replacing):
            raise ValueError("Invalid reminder")
        if not (queue / (replacing + ".delivered")).exists():
            run("systemctl", "--user", "is-active", "--quiet", replacing + ".timer")
    now = int(time.time())
    if at <= now:
        raise ValueError("Expected a future time")
    prepare()
    minutes = (at - now + 59) // 60
    unit = f"omarchy-reminder-{minutes}m-{at}-{secrets.token_hex(6)}"
    f = queue / (unit + ".message")
    date = datetime.fromtimestamp(at).strftime("%d.%m.%Y %H:%M")
    with f.open("x") as dest:
        dest.write(message.strip() or date)
    try:
        schedule(unit)
    except Exception:
        f.unlink(missing_ok=True)
        raise
    if replacing:
        # Only retire the original after the replacement is scheduled.
        try:
            cancel(replacing)
        except Exception:
            cancel(unit)
            raise
    refresh()
    confirmation = run("omarchy-i18n", "reminder.willRemindAt", date,
                       text=True, capture_output=True).stdout.strip()
    subprocess.run(["omarchy-notification-send", "-g", "󰢌", confirmation, " " + message], check=False)


def fire(unit):
    if not pattern.fullmatch(unit):
        raise ValueError("Invalid reminder")
    f = queue / (unit + ".message")
    if not f.exists():
        return
    title = run("omarchy-i18n", "reminder.title", capture_output=True, text=True).stdout.strip()
    run("omarchy-notification-send", "-g", "󰢌", title, " " + f.read_text())
    # Only .message files are scheduled at login. Keep acknowledged delivery
    # separate from deletion, even after the transient timer is gone.
    try:
        f.rename(f.with_suffix(".delivered"))
    except FileNotFoundError:
        return
    refresh()


if __name__ == "__main__":
    os.umask(0o077)
    match sys.argv[1:]:
        case ["task", "save", unit, at, message, notify]:
            task_change("save", unit, int(at), message, notify == "1")
        case ["task", "reminder", unit, at, message]:
            task_change("reminder", unit, int(at), message)
        case ["task", ("done" | "undo" | "delete") as action, unit]:
            task_change(action, unit)
        case ["fire", unit] if task_pattern.fullmatch(unit):
            task_change("fire", unit)
        case ["list"]:
            print(json.dumps(agenda(), ensure_ascii=False))
        case ["restore"]:
            restore()
        case ["create", at, message]:
            create(int(at), message)
        case ["cancel", unit]:
            cancel(unit)
        case ["edit", unit, at, message]:
            create(int(at), message, unit)
        case ["fire", unit]:
            fire(unit)
        case _:
            sys.exit("Usage: remind.py list | restore | create UNIX_TIME MESSAGE | edit UNIT UNIX_TIME MESSAGE | cancel UNIT | fire UNIT")
