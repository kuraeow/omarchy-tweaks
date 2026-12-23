import os
from pathlib import Path
import subprocess
import tempfile
import unittest

from installer.components import ROOT


class CleanupTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        self.state = self.home / ".local/state/kuraeow.dock"
        self.state.mkdir(parents=True)
        self.env = dict(HOME=str(self.home), PATH="/usr/bin:/bin", LANG="C.UTF-8")

    def clean(self, *args):
        return subprocess.check_output([ROOT/"install.sh", "--clean", *args], text=True, env=self.env)

    def backup(self, number, prefix="change", marker="install.log", root=None):
        path = (root or self.state) / f"{prefix}-{number:08d}"
        path.mkdir(parents=True)
        (path / marker).touch()
        os.utime(path, (number, number))
        return path

    def test_rotation_and_preview(self):
        copies = [self.backup(i) for i in range(7)]
        (copies[0]/"failed").mkdir()
        (copies[1]/"incomplete").touch()
        self.assertIn("Would remove 2", self.clean("--dry-run"))
        self.assertTrue(all(p.exists() for p in copies))
        self.assertIn("Removed 2", self.clean())
        self.assertEqual([p.exists() for p in copies], [True, True, False, False, True, True, True])
        self.assertIn("Removed 0", self.clean())

    def test_unknown_files_and_links(self):
        foreign = self.home / "elsewhere"
        foreign.mkdir()
        (foreign/"install.log").touch()
        link = self.state/"change-00000000"
        link.symlink_to(foreign)
        unknown = self.backup(1, marker="personal")
        for i in range(2, 7):
            self.backup(i)
        (self.state/"folio").symlink_to(foreign)
        for i in range(5):
            self.backup(i, "launchers", "bindings.lua", foreign)
        self.clean()
        self.assertTrue(link.is_symlink() and unknown.exists())
        self.assertEqual(len(list(foreign.iterdir())), 6)

    def test_original_reminder_layout(self):
        root = self.state.parent/"kuraeow.reminders"
        copies = [self.backup(i, "backup", "shell.json", root) for i in range(6)]
        for i, path in enumerate(copies):
            os.utime(path/"shell.json", (i, i))
        (root/"tasks.json").write_text("keep")
        self.clean()
        self.assertEqual([p.exists() for p in copies], [True, False, False, True, True, True])
        self.assertEqual((root/"tasks.json").read_text(), "keep")

    def test_folio_duplicates_and_unrelated_changes(self):
        for i, data in enumerate(["a", "b", "c", "d", "d"]):
            path = self.backup(i)
            exe = path/".local/bin/folio"
            exe.parent.mkdir(parents=True)
            exe.write_text(data)
            os.utime(path, (i, i))
        for i in range(5, 9):
            self.backup(i)
        self.clean()
        names = {p.name for p in self.state.glob("change-*")}
        self.assertEqual(names, {f"change-{i:08d}" for i in [1, 2, 4, 6, 7, 8]})
