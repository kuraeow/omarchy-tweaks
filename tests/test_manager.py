import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from installer import __main__ as ui
from installer.components import ABSENT, OK, ROOT, ITEMS, reconcile


class Menu(unittest.TestCase):
    def choose(self, present, keys):
        states = {key: OK if key in present else ABSENT for key in ITEMS}
        with patch.object(ui, "c") as curses, patch.object(ui.updates, "MANAGED", True):
            screen = curses.screen
            screen.getmaxyx.return_value = (24, 80)
            screen.get_wch.side_effect = list(keys)
            curses.has_colors.return_value = False
            return ui.choose(screen, states)

    def test_toggle_dock(self):
        self.assertEqual(self.choose(set(ITEMS), " \n\n"),
                         ({"reminders", "brightness", "folio"}, False))
        self.assertEqual(self.choose({"dock"}, " \n\n"), (set(), False))
        self.assertEqual(self.choose({"dock"}, " \n\x1bq"), None)
        self.assertEqual(self.choose({"dock"}, "k \n\n"), ({"dock"}, True))
        self.assertEqual(self.choose({"brightness"}, "jjjjj \n\n"),
                         ({"brightness", "dock", "titlebars", "snap"}, False))

    def test_combined_plan(self):
        present = {"dock", "smart", "brightness"}
        states = {key: OK if key in present else ABSENT for key in ITEMS}
        steps, features = reconcile({"dock", "switcher", "reminders"}, states)
        self.assertEqual([(key, cmd[1]) for key, cmd in steps], [
            ("brightness", "--remove"), ("reminders", "--install"), ("desktop", "--install")])
        self.assertEqual(features, "switcher")


class Manager(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name)
        self.origin = self.home / "upstream"
        self.bin = self.home / ".local/bin/omatweaks"
        self.repo = self.home / ".local/share/omatweaks"
        self.env = dict(HOME=str(self.home), PATH="/usr/bin:/bin", LANG="C.UTF-8",
                        GIT_CONFIG_NOSYSTEM="1", GIT_ALLOW_PROTOCOL="file")
        (self.home / ".gitconfig").write_text(
            f'[url "{self.origin.as_uri()}"]\n insteadOf = https://github.com/kuraeow/omatweaks.git\n'
            '[user]\n name = Tester\n email = tester@example.org\n')
        self.origin.mkdir()
        for name in ("omatweaks", "install.sh", "setup.sh", "installer", "tweaks"):
            src = ROOT / name
            (shutil.copytree if src.is_dir() else shutil.copy2)(src, self.origin / name)
        self.call("git", "init", "-b", "main")
        self.call("git", "add", ".")
        self.call("git", "commit", "-m", "initial")

    def call(self, *args, fail=False):
        p = subprocess.run(args, cwd=self.origin, env=self.env, text=True, capture_output=True)
        self.assertEqual(bool(p.returncode), fail, p.stdout + p.stderr)
        return p.stdout

    def test_setup_and_update(self):
        self.assertIn("Not installed", self.call("./setup.sh", "--status"))
        self.assertTrue(self.bin.is_symlink())
        self.call("./setup.sh", "--check")
        (self.origin / "revision").touch()
        self.call("git", "add", "revision")
        self.call("git", "commit", "-m", "update")
        self.assertIn("No changes", self.call(self.bin, "update"))
        self.assertTrue((self.repo / "revision").exists())
        (self.repo / "local").touch()
        self.call(self.bin, "update", fail=True)
        self.assertTrue((self.repo / "local").exists())

    def test_hook_lifecycle(self):
        config = self.home / ".config"
        (config / "hypr").mkdir(parents=True)
        (config / "hypr/bindings.lua").touch()
        self.call("./setup.sh", "--auto-update", "on")
        hooks = config / "omarchy/hooks"
        update = hooks / "post-update.d/omatweaks"
        boot = hooks / "post-boot.d/omatweaks"
        self.assertIn("No changes", self.call("bash", update))
        self.assertEqual(self.call("bash", boot), "")
        pending = self.home / ".local/state/kuraeow.dock/update-pending"
        pending.touch()
        self.call("bash", boot)
        self.assertFalse(pending.exists())
        self.call(self.bin, "--auto-update", "off")
        self.assertFalse(update.exists() or boot.exists())

    def test_setup_preserves_existing_command(self):
        self.bin.parent.mkdir(parents=True)
        self.bin.write_text("user file")
        self.call("./setup.sh", "--status", fail=True)
        self.assertEqual(self.bin.read_text(), "user file")
