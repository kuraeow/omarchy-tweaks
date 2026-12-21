"""Return the bar to Omarchy, keeping tasks and pending messages for reinstall."""
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

home = Path.home()
state = home / ".local/state/kuraeow.reminders"
config = home / ".config"
helper = home / ".local/lib/kuraeow.reminders/remind.py"
service = "kuraeow-reminders.service"


def run(*args):
    return subprocess.check_output(args, text=True).strip()


def indicators(path):
    layout = json.loads(path.read_text())["bar"]["layout"]
    for section in layout.values():
        for widget in section:
            if isinstance(widget, dict) and widget.get("id") == "omarchy.indicators":
                return widget.get("items", widget.get("indicators"))
    return []


def restore_indicator():
    saved = state / "indicators.json"
    if saved.exists():
        original = json.loads(saved.read_text())
    else:
        # Older installations kept only a full shell backup.
        backups = sorted(state.glob("backup-*/shell.json"), key=lambda p: p.stat().st_mtime)
        original = indicators(backups[0]) if backups else None
    if original is None:
        manifest = Path("/usr/share/omarchy/shell/plugins/bar/widgets/Indicators.manifest.json")
        schema = json.loads(manifest.read_text())["barWidget"]["schema"]
        original = [v["value"] for row in schema if row["key"] == "items" for v in row["options"]]
    current = indicators(config / "omarchy/shell.json")
    def reminder(item):
        return (item.get("id") if isinstance(item, dict) else item) == "Reminder"
    if current and not any(map(reminder, current)):
        for index, item in enumerate(original):
            if reminder(item):
                current.insert(index, item)
                run("omarchy", "bar", "set", "omarchy.indicators", "items", json.dumps(current), "--json")
                break


def detach_queue():
    runtime = Path(os.environ["XDG_RUNTIME_DIR"]) / "omarchy-reminders"
    queue = state / "pending"
    # Leave timers created by the stock CLI running. Only stop our helper.
    units = run("systemctl", "--user", "list-units", "--all", "--plain", "--no-legend",
                "omarchy-reminder-*", "kuraeow-task-*")
    names = {line.split()[0].rsplit(".", 1)[0] for line in units.splitlines() if line.strip()}
    native = set()
    for name in names:
        if not re.fullmatch(r"(?:omarchy-reminder-\d+m-\d+(?:-[0-9a-f]{12})?|kuraeow-task-\d+-[0-9a-f]{12})", name):
            continue
        if str(helper) in run("systemctl", "--user", "show", "-p", "ExecStart", name+".service"):
            run("systemctl", "--user", "stop", name+".timer", name+".service")
        else:
            native.add(name)
    if runtime.is_symlink() and runtime.resolve() == queue.resolve():
        runtime.unlink()
        runtime.mkdir(mode=0o700)
        for name in native:
            message = queue / (name + ".message")
            if re.fullmatch(r"omarchy-reminder-\d+m-\d+", name) and message.is_file() and not message.is_symlink():
                shutil.move(message, runtime / message.name)


def remove():
    state.mkdir(parents=True, exist_ok=True)
    backup = Path(tempfile.mkdtemp(prefix="removed-", dir=state))
    bindings = config / "hypr/bindings.lua"
    hook = 'o.rebind("SUPER + CTRL + ALT + R", "Show reminders", "omarchy-shell kuraeow.agenda toggle")'
    text = bindings.read_text()
    if "kuraeow.agenda" in text.replace("-- kuraeow.agenda\n", "").replace(hook, ""):
        raise RuntimeError("Проверьте изменённый хоткей напоминаний")
    shutil.copy2(bindings, backup)
    bindings.write_text(text.replace("-- kuraeow.agenda\n", "").replace(hook, ""))
    run("hyprctl", "reload")
    errors = run("hyprctl", "configerrors")
    if errors:
        raise RuntimeError(errors)
    run("omarchy-plugin-disable", "kuraeow.agenda")
    run("omarchy-plugin-enable", "omarchy.reminders")
    restore_indicator()
    unit = config / "systemd/user" / service
    if unit.exists():
        run("systemctl", "--user", "disable", "--now", service)
    detach_queue()
    for path in [unit, helper, state / "indicators.json",
                 config / "omarchy/plugins/kuraeow.agenda", config / "omarchy/plugins/kuraeow.reminders"]:
        if path.exists():
            shutil.move(path, backup / path.name)
    run("systemctl", "--user", "daemon-reload")
    run("omarchy-shell", "shell", "rescanPlugins")


if __name__ == "__main__":
    remove()
