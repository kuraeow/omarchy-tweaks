import os
from pathlib import Path
import pwd
import runpy
import subprocess
import sys
import tempfile
import unittest

helper = runpy.run_path(str(Path(__file__).resolve().parents[1] / "tweaks/folio/login-rule.py"))


class FolioRule(unittest.TestCase):
    def test_grant_scope_and_revoke(self):
        with tempfile.TemporaryDirectory() as folder:
            code = helper["ADMIN"].replace("/etc/polkit-1/rules.d", folder)
            def run(op, uuid="AB-CD"):
                return subprocess.run([sys.executable, "-I", "-S", "-c", code, op, uuid,
                                       "drive.serial", 's"1'], env={"PKEXEC_UID": str(os.getuid())},
                                      capture_output=True).returncode
            self.assertNotEqual(run("enable", "../bad"), 0)
            self.assertEqual(run("enable"), 0)
            rule, = Path(folder).glob("*.rules")
            subprocess.run(["node", "-e", """
const assert = require("assert")
const polkit = { Result: {YES: true}, addRule: fn => { polkit.check = fn } }
eval(require("fs").readFileSync(process.argv[1], "utf8"))
const action = {id:"org.freedesktop.udisks2.filesystem-mount-system",
                lookup:k => ({"id.uuid":"AB-CD","drive.serial":'s"1'})[k]}
const subject = {active:true, local:true, user:process.argv[2]}
assert.strictEqual(polkit.check(action, subject), true)
for (let diff of [{active:false}, {local:false}, {user:"other-user"}])
  assert.strictEqual(polkit.check(action, {...subject,...diff}), undefined)
for (let diff of [{id:"other"}, {lookup:k => k==="id.uuid"?"AB-CD":"other"},
                  {lookup:k => k==="id.uuid"?"other":'s"1'}])
  assert.strictEqual(polkit.check({...action,...diff},subject), undefined)
""", rule, pwd.getpwuid(os.getuid()).pw_name], check=True)
            self.assertEqual(run("disable"), 0)
            self.assertFalse(rule.exists())
            rule.write_text("unrelated")
            self.assertNotEqual(run("disable"), 0)
            self.assertEqual(rule.read_text(), "unrelated")
