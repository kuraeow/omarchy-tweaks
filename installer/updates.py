"""Optional Omarchy hooks belonging to the managed installation."""
import subprocess
from .components import CONFIG, HOME, ROOT, STATE, TWEAKS
from .language import tr

MANAGED = ROOT == HOME / ".local/share/omatweaks"
HOOKS = [CONFIG / f"omarchy/hooks/{event}.d/omatweaks" for event in ("post-update", "post-boot")]
PENDING = STATE / "update-pending"
SCRIPT = ROOT / "installer/post-update"


def configured():
    return any(path.exists() for path in HOOKS)


def enabled():
    return all(path.is_file() and path.read_bytes() == SCRIPT.read_bytes() for path in HOOKS)


def configure(enable):
    for path in HOOKS:
        if path.is_symlink() or (path.exists() and not path.read_bytes().startswith(
                b"#!/usr/bin/env bash\n# Managed by OmaTweaks\n")):
            raise RuntimeError(f"Unexpected hook: {path}")
    for path in HOOKS:
        if enable:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(SCRIPT.read_bytes())
            path.chmod(0o755)
        else:
            path.unlink(missing_ok=True)
    if not enable:
        PENDING.unlink(missing_ok=True)


def defer_rebuild(selected):
    if "dock" not in selected:
        return False
    result = subprocess.run([TWEAKS / "windows/native.sh", "--compatible", "-", *sorted(selected)])
    if result.returncode != 75:
        result.check_returncode()
        return False
    if configured():
        STATE.mkdir(parents=True, exist_ok=True)
        PENDING.touch()
        print(tr("OmaTweaks will retry at next login.", "OmaTweaks повторит обновление при следующем входе."))
        return True
    raise RuntimeError(tr("Log in again and run omatweaks update.", "Войдите заново и выполните omatweaks update."))
