import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch, Mock
from tweaks.reminders import remind


class ReminderTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        base = Path(tmp.name)
        changes = patch.multiple(remind, queue=base / "state", runtime=base / "runtime",
                                 refresh=Mock(), run=Mock(return_value=Mock(stdout="")))
        changes.start()
        self.addCleanup(changes.stop)

    def test_login_and_clear(self):
        remind.runtime.mkdir()
        name = "omarchy-reminder-10m-1700000000.message"
        (remind.runtime / name).write_text("test")
        with patch.object(remind, "schedule") as schedule:
            remind.restore()
            self.assertEqual(remind.deadline(schedule.call_args.args[0]), 1700000600)
            remind.runtime.unlink()  # fresh login
            remind.restore()
            self.assertEqual((remind.runtime / name).read_text(), "test")
            (remind.runtime / name).unlink()  # stock clear
            remind.restore()
            self.assertEqual(schedule.call_count, 2)

    def test_failed_delivery_retries_and_success_persists(self):
        remind.prepare()
        unit = "omarchy-reminder-2m-1700000000-0123456789ab"
        self.assertEqual(remind.deadline(unit), 1700000000)
        f = remind.queue / (unit + ".message")
        f.write_text("--exec")
        remind.run.side_effect = [Mock(stdout="Reminder"), OSError()]
        with self.assertRaises(OSError):
            remind.fire(unit)
        self.assertTrue(f.exists())
        remind.run.side_effect = None
        remind.fire(unit)
        self.assertFalse(f.exists())
        self.assertEqual(remind.run.call_args.args[-1], " --exec")
        remind.run.reset_mock()
        remind.fire(unit)
        remind.run.assert_not_called()
        with patch.object(remind, "schedule") as schedule:
            remind.runtime.unlink()
            remind.restore()
            schedule.assert_not_called()
        remind.run.return_value.stdout = '{"reminders":[]}'
        self.assertEqual(remind.agenda()["reminders"], [
            dict(unit=unit, message="--exec", label="--exec", at=1700000000, delivered=True)])
        remind.run.reset_mock()
        remind.cancel(unit)
        remind.run.assert_not_called()
        self.assertEqual(remind.agenda()["reminders"], [])

    def test_reschedule_delivered(self):
        remind.prepare()
        unit = "omarchy-reminder-10m-123"
        old = remind.queue / (unit + ".delivered")
        old.write_text("old")
        with patch.object(remind, "schedule") as schedule, patch("subprocess.run"):
            remind.create(4102444800, "next", unit)
        self.assertFalse(old.exists())
        new = remind.queue / (schedule.call_args.args[0] + ".message")
        self.assertEqual(new.read_text(), "next")
        remind.run.return_value.stdout = '{"reminders":[{"unit":"stock"}]}'
        self.assertEqual(len(remind.agenda()["reminders"]), 2)

    def test_existing_timer_not_duplicated(self):
        remind.prepare()
        unit = "omarchy-reminder-5m-1700000000"
        (remind.queue / (unit + ".message")).write_text("test")
        remind.run.return_value.stdout = unit + ".timer loaded active waiting"
        with patch.object(remind, "schedule") as schedule:
            remind.restore()
            schedule.assert_not_called()

    def test_bad_date_and_failed_creation_leave_no_files(self):
        with self.assertRaises(ValueError):
            remind.create(0, "past")
        with patch.object(remind, "schedule", side_effect=OSError()):
            with self.assertRaises(OSError):
                remind.create(4102444800, "future")
        self.assertFalse(list(remind.queue.iterdir()))

    def test_cancel_one_only(self):
        remind.prepare()
        a, b = ["omarchy-reminder-10m-" + str(i) for i in (123, 456)]
        for unit in (a, b):
            (remind.queue / (unit + ".message")).write_text("same text")
        remind.cancel(a)
        remind.run.assert_called_once_with("systemctl", "--user", "stop", a + ".timer", a + ".service")
        self.assertEqual([f.stem for f in remind.queue.iterdir()], [b])
        with self.assertRaises(ValueError):
            remind.cancel("../other")

    def test_failed_edit_preserves_original(self):
        remind.prepare()
        unit = "omarchy-reminder-10m-123"
        original = remind.queue / (unit + ".message")
        original.write_text("old")
        with patch.object(remind, "schedule", side_effect=OSError()):
            with self.assertRaises(OSError):
                remind.create(4102444800, "future", unit)
        self.assertEqual(list(remind.queue.iterdir()), [original])
        self.assertEqual(original.read_text(), "old")

    def test_checklist(self):
        remind.task_change("save", "", message="  test  ")
        key, = remind.read_tasks()
        self.assertEqual(remind.read_tasks()[key]["message"], "test")
        remind.task_change("done", key)
        self.assertTrue(remind.read_tasks()[key]["done"])
        remind.task_change("undo", key)
        self.assertFalse(remind.read_tasks()[key]["done"])
        remind.task_change("delete", key)
        self.assertFalse(remind.read_tasks())
        remind.run.assert_not_called()

    def test_task_notification_does_not_complete_or_repeat(self):
        with patch.object(remind, "schedule") as schedule:
            remind.task_change("save", "", 4102444800, "future", True)
            key, = remind.read_tasks()
            self.assertEqual(remind.deadline(key), 4102444800)
            schedule.assert_called_once_with(key)
            remind.task_change("fire", key)
            task = remind.read_tasks()[key]
            self.assertFalse(task["done"])
            self.assertTrue(task["delivered"])
            remind.run.reset_mock()
            remind.task_change("fire", key)
            remind.run.assert_not_called()
            schedule.reset_mock()
            remind.restore()
            schedule.assert_not_called()

    def test_convert_both_ways_and_keep_original_on_failure(self):
        remind.prepare()
        unit = "omarchy-reminder-10m-123"
        original = remind.queue / (unit + ".delivered")
        original.write_text("test")
        remind.task_change("save", unit, 723, "test")
        key, = remind.read_tasks()
        self.assertFalse(original.exists())
        with self.assertRaises(ValueError):
            remind.task_change("reminder", key, 723, "test")
        self.assertIn(key, remind.read_tasks())
        with patch.object(remind, "schedule"), patch("subprocess.run"):
            remind.task_change("reminder", key, 4102444800, "test")
        self.assertFalse(remind.read_tasks())
        entry, = remind.queue.glob("*.message")
        self.assertEqual(entry.read_text(), "test")

    def test_invalid_or_failed_task_edit(self):
        remind.task_change("save", "", message="original")
        key, = remind.read_tasks()
        with self.assertRaises(ValueError):
            remind.task_change("save", key, 0, "   ")
        with patch.object(remind, "schedule", side_effect=OSError()), patch("subprocess.run"):
            with self.assertRaises(OSError):
                remind.task_change("save", key, 4102444800, "next", True)
        self.assertEqual(remind.read_tasks()[key]["message"], "original")
