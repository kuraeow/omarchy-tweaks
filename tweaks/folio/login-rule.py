"""Authorize one internal filesystem for the active local user, via pkexec."""
import json
import os
from pathlib import Path
import re
import subprocess
import sys

# Run a fixed program in isolated Python. The privileged process never imports
# files from the user account or accepts rule text or a destination path.
ADMIN = r'''
import json, os, pwd, re, sys, tempfile
from pathlib import Path
op, uuid, key, serial = sys.argv[1:]
uid = int(os.environ["PKEXEC_UID"])
user = pwd.getpwuid(uid).pw_name
if op not in ("enable", "disable") or not re.fullmatch("[a-zA-Z0-9-]{1,80}", uuid):
    sys.exit(2)
directory = Path("/etc/polkit-1/rules.d")
path = directory / f"49-omatweaks-folio-{uid}-{uuid}.rules"
header = "// Managed by OmaTweaks Folio\n"
if path.is_symlink() or (path.exists() and not path.read_text().startswith(header)):
    sys.exit("Refusing to replace an unrelated rule")
if op == "disable":
    path.unlink(missing_ok=True)
    sys.exit()
if key not in ("drive.serial", "drive.wwn") or not serial or len(serial) > 256:
    sys.exit(2)
rule = header + """polkit.addRule(function(action, subject) {
    if (action.id === "org.freedesktop.udisks2.filesystem-mount-system" &&
        subject.local && subject.active && subject.user === %s &&
        action.lookup("id.uuid") === %s && action.lookup(%s) === %s)
        return polkit.Result.YES;
});
""" % tuple(map(json.dumps, (user, uuid, key, serial)))
with tempfile.NamedTemporaryFile(dir=directory, mode="w", delete=False) as f:
    f.write(rule)
    os.fchmod(f.fileno(), 0o644)
os.replace(f.name, path)
'''


def prop(path, interface, key):
    data = subprocess.check_output(["/usr/bin/busctl", "--system", "--json=short",
                                    "get-property", "org.freedesktop.UDisks2", path,
                                    "org.freedesktop.UDisks2." + interface, key], timeout=5)
    return json.loads(data)["data"]


def identify(uuid):
    device = (Path("/dev/disk/by-uuid") / uuid).resolve(strict=True)
    block = "/org/freedesktop/UDisks2/block_devices/" + device.name
    if (not device.is_block_device() or prop(block, "Block", "IdUUID") != uuid
            or prop(block, "Block", "HintIgnore") or prop(block, "Block", "IdUsage") != "filesystem"):
        raise ValueError("Invalid volume")
    drive = prop(block, "Block", "Drive")
    if prop(drive, "Drive", "Removable") or prop(drive, "Drive", "ConnectionBus") in ("usb", "sdio"):
        raise ValueError("Not an internal disk")
    serial = prop(drive, "Drive", "Serial")
    if serial:
        return "drive.serial", serial
    serial = prop(drive, "Drive", "WWN")
    if not serial:
        raise ValueError("Missing drive identifier")
    return "drive.wwn", serial


def change(op, uuid):
    if op not in ("enable", "disable") or not re.fullmatch("[a-zA-Z0-9-]{1,80}", uuid):
        raise ValueError("Invalid request")
    key, serial = identify(uuid) if op == "enable" else ("none", "none")
    grants = Path.home() / ".local/state/kuraeow.dock/folio/grants"
    grants.mkdir(parents=True, exist_ok=True)
    marker = grants / uuid
    cmd = ["/usr/bin/python3", "-I", "-S", "-c", ADMIN, op, uuid, key, serial]
    ru = os.getenv("LANG", "").startswith("ru")
    action = ("Разрешить" if op == "enable" else "Отменить разрешение на") if ru else (
        "Allow" if op == "enable" else "Revoke permission for")
    reason = (f"{action} автоматическое подключение раздела {uuid} при входе в систему"
              if ru else f"{action} mounting volume {uuid} at login")
    subprocess.run(["omarchy-shell", "-q", "omarchy.polkit", "expect", " ".join(cmd),
                    "OmaTweaks · Folio — " + reason], timeout=5)
    result = subprocess.run(["/usr/bin/pkexec", "--disable-internal-agent", *cmd]).returncode
    if result == 0:
        if op == "enable":
            marker.touch()
        else:
            marker.unlink(missing_ok=True)
    return result


if __name__ == "__main__":
    sys.exit(change(*sys.argv[1:]))
