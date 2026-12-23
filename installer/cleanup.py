"""Rotate only known installer artifacts. Never search the user's home for builds."""
import hashlib
import os
import re
import shutil

from .components import STATE
from .language import tr

KEEP = 3


def backups(root, prefix, markers):
    if not root.is_dir() or root.is_symlink():
        return []
    return [p for p in root.glob(prefix + "-????????")
            if re.fullmatch(prefix + r"-[a-zA-Z0-9_]{8}", p.name)
            and not p.is_symlink() and p.is_dir() and not p.is_mount()
            and any((p / marker).is_file() for marker in markers)]


def old(paths):
    return sorted(paths, key=lambda p: (p.stat().st_mtime_ns, p.name), reverse=True)[KEEP:]


def recent_folio(paths):
    # Uninstalling Folio can back up the same binary twice.
    versions = {}
    for path in sorted(paths, key=lambda p: p.stat().st_mtime_ns, reverse=True):
        binary = path if path.is_file() else path / ("folio" if path.name.startswith("backup-") else ".local/bin/folio")
        if binary.is_symlink():
            continue
        digest = hashlib.sha256()
        with binary.open("rb") as f:
            while chunk := f.read(1024 * 1024):
                digest.update(chunk)
        versions.setdefault(digest.digest(), path)
        if len(versions) == KEEP:
            break
    return set(versions.values())


def candidates(state):
    if not state.is_dir() or state.is_symlink():
        return
    for prefix, marker in (("backup", "shell.json"), ("backup-desktop", "bindings.lua"),
                           ("backup-titlebars", "hyprland.lua"), ("backup-minimize", "looknfeel.lua"),
                           ("removed", "kuraeow.dock/manifest.json")):
        yield from old(backups(state, prefix, [marker]))
    monitor = state.parent / "kuraeow.monitor"
    yield from old(backups(monitor, "backup", ["bindings.lua"]))
    reminders = state.parent / "kuraeow.reminders"
    copies = backups(reminders, "backup", ["shell.json", "remind.py"])
    # Older installations still consult the first shell.json during uninstall.
    original = min((p for p in copies if (p / "shell.json").is_file()),
                   key=lambda p: (p / "shell.json").stat().st_mtime_ns, default=None)
    yield from (p for p in old(copies) if p != original)
    yield from old(backups(reminders, "removed", ["bindings.lua"]))

    changes = [p for p in backups(state, "change", ["install.log"])
               if not (p / "failed").exists() and not (p / "incomplete").exists()]
    # Some versions stored the previous Folio binary inside the transaction,
    # others kept a standalone copy. Protect the latest three across both.
    binaries = [p for p in changes if (p / ".local/bin/folio").is_file()]
    folio = state / "folio"
    if folio.is_dir() and not folio.is_symlink():
        yield from old(backups(folio, "launchers", ["bindings.lua"]))
        binaries += [p for p in backups(folio, "backup", ["installed.sha256"]) if (p / "folio").is_file()]
        binaries += [p for p in folio.glob("folio-*") if re.fullmatch(r"folio-[0-9]{19}", p.name)
                     and not p.is_symlink() and p.is_file() and os.access(p, os.X_OK)]
    keep = recent_folio(binaries)
    yield from (p for p in old(changes) if p not in keep)
    yield from (p for p in binaries if p.parent == folio and p not in keep)


def disk_usage(path):
    size = path.lstat().st_blocks * 512
    if path.is_dir() and not path.is_symlink():
        for child in path.iterdir():
            if child.is_mount():
                raise OSError(f"Mount inside backup: {child}")
            size += disk_usage(child)
    return size


def clean(dry_run=False, automatic=False):
    total = count = 0
    for path in list(candidates(STATE)):
        size = disk_usage(path)
        if not automatic:
            print(f"{size / 1048576:7.2f} MiB  {path.relative_to(STATE.parent)}")
        if not dry_run:
            if path.is_dir():
                shutil.rmtree(path)
            else:
                path.unlink()
        total += size
        count += 1
    if count or not automatic:
        label = tr("Would remove", "К удалению") if dry_run else tr("Removed", "Удалено")
        print(f"{label} {count} · {total / 1048576:.2f} MiB")
