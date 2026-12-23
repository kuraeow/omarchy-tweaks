"""Run from the repo root. Integration tests use a disposable home and fake session."""
import itertools
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

from installer.components import ABSENT, DESKTOP, FEATURES, ITEMS, OK, REQUIRES, ROOT, expand, plan


def subsets(keys):
    for n in range(len(keys)+1):
        for group in itertools.combinations(keys, n):
            yield set(group)


class Selection(unittest.TestCase):
    def test_matrix(self):
        keys = set(ITEMS)
        for selected in subsets(keys):
            for remove in (False, True):
                current = keys if remove else set()
                states = dict.fromkeys(keys, OK if remove else ABSENT)
                steps, opts = plan(selected, states, remove)
                active = expand(selected, current, remove)
                final = current-active if remove else current|active
                self.assertEqual(set(opts.split()), final.intersection(FEATURES))
                for key, deps in REQUIRES.items():
                    if key in final:
                        self.assertTrue(deps <= final)
                self.assertEqual({k for k, _ in steps} - {"desktop"}, active-set(FEATURES))
                self.assertFalse(plan(selected, dict.fromkeys(keys, ABSENT if remove else OK), remove)[0])

    def test_lua_variants(self):
        for selected in subsets(FEATURES):
            data = subprocess.check_output([DESKTOP, "--render", *sorted(selected)])
            subprocess.run(["lua", "-", *sorted(selected)], input=b"""
package.loaded["default.hypr.workspace-modes"] = {}
local keys = {}
hl = {
  on=function() end, bind=function() end, window_rule=function() end,
  get_windows=function() return {} end,
}
o = {rebind=function(k) keys[k]=true end}
local selected = {}
for _, k in ipairs(arg) do selected[k]=true end
""" + data + b"""
assert(keys["SUPER + M"])
assert(keys["ALT + TAB"] == selected.switcher)
assert(keys["SUPER + D"] == selected["show-desktop"])
assert((startDrag ~= nil) == (selected.snap == true))
assert((pointerPress ~= nil) == (selected.smart == true))
assert((uncover ~= nil) == (selected.smart == true))
""", check=True)


FAKE = """#!/usr/bin/env python3
import os, sys, pathlib, json
cmd = pathlib.Path(sys.argv[0]).name
args = sys.argv[1:]
home = pathlib.Path.home()
cfg = home / ".config/omarchy/shell.json"
data = json.loads(cfg.read_text())
plugins = data["enabled"]
if cmd == 'omarchy-plugin-list':
    ids = {p.name for p in (cfg.parent/'plugins').iterdir()} | {'omarchy.dock','omarchy.reminders','omarchy.monitor'}
    print(json.dumps([dict(id=k,enabled=k in plugins) for k in ids]))
elif cmd.startswith('omarchy-plugin-'):
    name = args[0]
    if name == os.getenv('FAIL_PLUGIN'): sys.exit(7)
    if cmd.endswith('enable'):
        alt = name.replace("omarchy.", "kuraeow.") if name.startswith("omarchy.") else name.replace("kuraeow.", "omarchy.")
        if alt in plugins: plugins.remove(alt)
        if name not in plugins: plugins.append(name)
    elif name in plugins: plugins.remove(name)
    cfg.write_text(json.dumps(data))
elif cmd == 'omarchy' and args[:2] == ['bar','set']:
    data["bar"]["layout"]["right"][0]["items"] = json.loads(args[4])
    cfg.write_text(json.dumps(data))
elif cmd == 'hyprctl' and args[0]=='getoption': print('str: ')
elif cmd == 'hyprctl' and args == ['-j', 'version']:
    print(json.dumps(dict(version='0.57.2', commit=os.getenv('TEST_COMMIT', 'abc123'))))
elif cmd == 'hyprctl' and args == ['-j', 'plugins', 'list']:
    print(json.dumps([dict(name='kuraeow-'+n) for n in ('title-click','surface-size') if n != os.getenv('SKIP_PLUGIN')]))
elif cmd == 'pkg-config':
    print('0.57.2' if '--modversion' in args else home if '--variable=prefix' in args else '')
elif cmd == 'g++':
    if os.getenv('FAIL_BUILD'): sys.exit(1)
    pathlib.Path(args[-1]).write_bytes(b'fake module')
elif cmd == 'systemctl':
    if 'list-units' in args and (home/'timers').exists():
        print((home/'timers').read_text())
    if 'show' in args and 'abcdef' in args[-1]:
        print(home/'.local/lib/kuraeow.reminders/remind.py')
    if 'stop' in args:
        (home/'stopped').write_text(' '.join(args))
    flag = home/'enabled'
    if 'enable' in args: flag.touch()
    if 'disable' in args: flag.unlink(missing_ok=True)
    if 'is-enabled' in args: sys.exit(not flag.exists())
"""


@unittest.skipUnless(Path('/usr/share/omarchy/shell/plugins/dock').exists(), 'Omarchy required')
class Sandbox(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = h = Path(temp.name)
        header = h/'hyprland/src/version.h'
        header.parent.mkdir(parents=True)
        header.write_text('#define GIT_COMMIT_HASH "abc123"')
        self.hypr = hypr = h/'.config/hypr'
        self.cfg = h/'.config/omarchy/shell.json'
        for d in [h/'bin', hypr, self.cfg.parent/'plugins', h/'run', h/'.config/systemd/user']:
            d.mkdir(parents=True)
        for cmd in ['omarchy', 'omarchy-shell', 'omarchy-plugin-list', 'omarchy-plugin-enable',
                    'omarchy-plugin-disable', 'hyprctl', 'systemctl', 'pkg-config', 'g++']:
            p = h/'bin'/cmd
            p.write_text(FAKE)
            p.chmod(0o755)
        self.env = dict(PATH=f"{h}/bin:/usr/bin", HOME=str(h), XDG_RUNTIME_DIR=str(h/'run'),
                        LANG='C.UTF-8', LC_MESSAGES='ru_RU.UTF-8', TMPDIR=str(h))
        for name in ('looknfeel', 'bindings', 'hyprland'):
            (hypr/(name+'.lua')).write_text('require("default.hypr.toggles")\n')
        self.cfg.write_text(json.dumps(dict(enabled=['omarchy.dock','omarchy.reminders','omarchy.monitor'],
            bar=dict(layout=dict(right=[dict(id='omarchy.indicators',items=['Other','Reminder'])])))))

    def cli(self, *args, fail=False):
        result = subprocess.run([ROOT/'install.sh', *args], env=self.env, cwd=self.home, text=True, capture_output=True)
        if bool(result.returncode) != fail:
            logs = ''.join(p.read_text() for p in self.home.rglob('install.log'))
            self.fail(result.stdout + result.stderr + logs[-1500:])
        return result.stdout

    def test_language(self):
        self.assertIn("Док", self.cli("--status"))
        language = self.cfg.parent / "language"
        language.write_text("de")
        self.assertIn("Window controls", self.cli("--status"))
        self.assertIn("Dock (dependency)", self.cli("--snap", "--dry-run"))
        language.write_text("ru")
        self.env["LC_ALL"] = "C.UTF-8"
        self.assertIn("Док", self.cli("--status"))
        language.unlink()
        self.assertIn("Window controls", self.cli("--status"))

    def test_native_health(self):
        self.cli('--smart')
        lib = self.home/'.local/lib/kuraeow.dock'
        for name in ('surface-size', 'title-click'):
            binary = lib/f'{name}-0.57.2.so'
            self.env['SKIP_PLUGIN'] = name
            self.assertIn('not loaded', self.cli('--check', '--dock', fail=True))
            del self.env['SKIP_PLUGIN']
            binary.write_bytes(b'corrupt')
            self.cli('--check', '--dock', fail=True)
            self.cli('--dock')
            self.assertEqual(binary.read_bytes(), b'fake module')
        self.env['TEST_COMMIT'] = 'other'
        self.assertIn('do not match', self.cli('--check', '--dock', fail=True))
        self.cli('--dock', fail=True)
        del self.env['TEST_COMMIT']
        self.cli('--check')

    def test_failed_rebuild_cannot_reuse_old_binary(self):
        self.cli('--snap')
        lib = self.home/'.local/lib/kuraeow.dock'
        (lib/'title-click-0.57.2.so.sha256').write_text('old')
        self.env['FAIL_BUILD'] = '1'
        self.cli('--dock', fail=True)
        self.cli('--check', '--dock', fail=True)

    def test_cycle(self):
        self.cli('--dock')
        self.assertNotIn("ALT + TAB", (self.hypr/'kuraeow-desktop.lua').read_text())
        self.cli('--switcher','--smart','--snap','--show-desktop','--reminders','--brightness')
        self.cli('--check')
        self.assertIn('Изменений нет', self.cli('--snap','--reminders'))
        self.cli('--remove','--titlebars','--smart')
        self.cli('--check')
        module = (self.hypr/'kuraeow-desktop.lua').read_text()
        self.assertIn('ALT + TAB', module)
        self.assertNotIn('local function snapZone', module)
        self.assertNotIn('uncover = function', module)
        state = self.home/'.local/state/kuraeow.reminders'
        tasks = state/'tasks.json'
        tasks.write_text('{"keep":1}')
        (state/'pending').mkdir()
        (self.home/'run/omarchy-reminders').symlink_to(state/'pending')
        self.cli('--remove','--all')
        self.assertEqual(tasks.read_text(), '{"keep":1}')
        self.assertFalse((self.home/'run/omarchy-reminders').is_symlink())
        self.assertEqual(json.loads(self.cfg.read_text())['bar']['layout']['right'][0]['items'], ['Other','Reminder'])
        self.assertNotIn('kuraeow', (self.hypr/'bindings.lua').read_text())
        self.assertEqual(self.cli('--status').count(ABSENT), len(ITEMS))

    def test_removal_preserves_native_and_managed_messages(self):
        self.cli('--reminders')
        queue = self.home/'.local/state/kuraeow.reminders/pending'
        queue.mkdir()
        runtime = self.home/'run/omarchy-reminders'
        runtime.symlink_to(queue)
        native = 'omarchy-reminder-10m-1234'
        managed = 'omarchy-reminder-15m-2345-abcdefabcdef'
        for name in [native, managed]:
            (queue/(name+'.message')).write_text(name)
        (self.home/'timers').write_text(native+'.timer loaded\n'+managed+'.timer loaded')
        self.cli('--remove','--reminders')
        self.assertEqual((runtime/(native+'.message')).read_text(), native)
        self.assertEqual((queue/(managed+'.message')).read_text(), managed)
        stopped = (self.home/'stopped').read_text()
        self.assertIn(managed, stopped)
        self.assertNotIn(native, stopped)

    def test_upgrade_preserves_choices(self):
        self.cli('--snap')
        module = self.hypr/'kuraeow-desktop.lua'
        module.write_text('-- Window switching for the Omarchy dock. Legacy version')
        self.cli('--check', fail=True)
        self.cli('--dock')
        self.assertEqual(module.read_text().splitlines()[0], '-- omarchy-tweaks:'+' '.join(FEATURES))
        self.cli('--remove','--switcher')
        self.cli('--dock')
        self.assertNotIn('ALT + TAB', module.read_text())
        self.cli('--check')

    def test_damaged_markers_are_not_deleted(self):
        path = self.hypr/'bindings.lua'
        content = '-- begin kuraeow.monitor\n-- my unrelated hotkey\n'
        path.write_text(content)
        self.cli('--remove','--brightness', fail=True)
        self.assertEqual(path.read_text(), content)

    def test_dry_run(self):
        before = self.cfg.read_bytes()
        out = self.cli('--snap', '--dry-run')
        self.assertIn("Док (зависимость)", out)
        self.assertIn("Кнопки окон (зависимость)", out)
        self.assertFalse((self.home/'.local').exists())
        self.assertEqual(self.cfg.read_bytes(), before)

    def test_rollback(self):
        original = self.cfg.read_bytes()
        self.env['FAIL_PLUGIN'] = 'kuraeow.dock'
        self.assertIn('Восстанавливаю', self.cli('--snap', '--brightness', '--reminders', fail=True))
        self.assertEqual(self.cfg.read_bytes(), original)
        self.assertEqual(self.cli('--status').count(ABSENT), len(ITEMS))
        self.assertFalse((self.home/'enabled').exists())

    def test_deferred_update(self):
        self.cli('--smart')
        hook = self.cfg.parent/'hooks/post-update.d/omatweaks'
        hook.parent.mkdir(parents=True)
        hook.write_bytes((ROOT/'installer/post-update').read_bytes())
        self.env['TEST_COMMIT'] = 'other'
        self.cli('--update-installed')
        pending = self.home/'.local/state/kuraeow.dock/update-pending'
        self.assertTrue(pending.exists())
        del self.env['TEST_COMMIT']
        self.cli('--update-installed')
        self.assertFalse(pending.exists())
        self.assertEqual(self.cli('--status').count(ABSENT), len(ITEMS)-2)

    def test_menu_transaction(self):
        self.cli("--smart", "--brightness")
        script = """
import sys
from installer import __main__ as ui
ui.c.wrapper = lambda *args: ({"dock", "switcher", "reminders"}, False)
sys.stdin.isatty = sys.stdout.isatty = lambda: True
sys.exit(ui.main())
"""
        def apply():
            return subprocess.run(["python3", "-B", "-c", script], cwd=ROOT, env=self.env,
                                  capture_output=True, text=True)
        original = self.cfg.read_bytes()
        self.env['FAIL_PLUGIN'] = 'kuraeow.agenda'
        failed = apply()
        self.assertNotEqual(failed.returncode, 0)
        self.assertEqual(self.cfg.read_bytes(), original)
        self.cli("--check", "--smart", "--brightness")
        del self.env['FAIL_PLUGIN']
        result = apply()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.cli("--check", "--dock", "--switcher", "--reminders")
        self.assertEqual(self.cli('--status').count(ABSENT), len(ITEMS)-3)

    def test_reminders_survive_cleanup_and_reinstallation(self):
        state = self.home/'.local/state/kuraeow.reminders'
        helper = self.home/'.local/lib/kuraeow.reminders/remind.py'
        queue = state/'pending'
        runtime = self.home/'run/omarchy-reminders'
        timer = self.home/'bin/systemd-run'
        timer.write_text('#!/bin/sh\necho "$@" >> "$HOME/scheduled"\n')
        timer.chmod(0o755)
        def invoke(*args):
            subprocess.run(['python3', helper, *args], env=self.env, check=True)
        self.cli('--reminders')
        invoke('restore')
        invoke('task', 'save', '', '0', 'Keep task', '0')
        tasks = (state/'tasks.json').read_bytes()
        expired = 'omarchy-reminder-1m-1234-abcdefabcdef.message'
        future = 'omarchy-reminder-5m-4102444800-112233445566.message'
        shown = 'omarchy-reminder-5m-1234-000000000000.delivered'
        for name in (expired, future, shown):
            (queue/name).write_text(name)
        for flag in ('--reminders', '--all'):
            self.cli('--remove', flag)
            self.assertFalse((self.home/'enabled').exists())
            self.cli('--clean')
            self.cli('--reminders')
            (self.home/'scheduled').unlink(missing_ok=True)
            invoke('restore')
            self.assertEqual((state/'tasks.json').read_bytes(), tasks)
            for name in (expired, future, shown):
                self.assertEqual((runtime/name).read_text(), name)
            lines = (self.home/'scheduled').read_text().splitlines()
            self.assertEqual(len(lines), 2)
            self.assertTrue(any('--on-active=1s' in line and expired[:-8] in line for line in lines))
            self.assertTrue(any('--on-calendar=@4102444800' in line for line in lines))
