"""No-op command mocks: no real xattr, app, Finder or UI operation."""

import contextlib
import importlib.util
import io
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("download_quarantine", Path(__file__).with_name("quarantine-downloaded-dmg.py"))
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class DownloadQuarantineTests(unittest.TestCase):
    def exercise(self, existing: str | None) -> tuple[list[list[str]], str | None]:
        calls = []
        attribute = existing
        with tempfile.TemporaryDirectory(prefix="ups-dmg-policy-") as temporary:
            path = Path(temporary) / "distribution.dmg"
            path.write_text("inert synthetic text, never mounted", encoding="utf-8")

            def no_op(command, **kwargs):
                nonlocal attribute
                self.assertEqual(command[0], "/usr/bin/xattr")
                self.assertEqual(command[-1], str(path), "must touch only the downloaded DMG")
                self.assertEqual(kwargs["timeout"], 10)
                calls.append(command)
                if command[1] == "-w":
                    self.assertIsNone(attribute, "existing flags must never be reassigned")
                    attribute = command[3]
                    output = ""
                elif command[1] == "-p":
                    output = attribute
                else:
                    output = "com.apple.quarantine\n" if attribute is not None else ""
                return subprocess.CompletedProcess(command, 0, stdout=output, stderr="")

            with patch.dict(os.environ, {"GITHUB_ACTIONS": "true", "RUNNER_ENVIRONMENT": "github-hosted", "RUNNER_TEMP": temporary}), \
                    patch.object(sys, "argv", ["quarantine-downloaded-dmg.py", str(path)]), \
                    patch.object(module.subprocess, "run", side_effect=no_op), \
                    contextlib.redirect_stdout(io.StringIO()):
                module.main()
        return calls, attribute

    def test_cli_download_gets_quarantine_only_once(self):
        calls, value = self.exercise(None)
        self.assertTrue(module.meaningful_quarantine(value))
        self.assertEqual(sum(call[1] == "-w" for call in calls), 1)

    def test_existing_flags_and_provenance_preserved_verbatim(self):
        original = "0183;1234;Synthetic Download Agent;synthetic-event"
        calls, value = self.exercise(original)
        self.assertEqual(value, original)
        self.assertFalse(any(call[1] == "-w" for call in calls))

    def test_approved_quarantine_fails_without_rewriting(self):
        with self.assertRaises(RuntimeError):
            self.exercise("00c1;1234;Synthetic Download Agent;")

    def test_ineffective_quarantine_fails_without_rewriting(self):
        with self.assertRaises(RuntimeError):
            self.exercise("0080;1234;Synthetic Download Agent;")

    def test_nonhosted_cannot_write(self):
        with patch.dict(os.environ, {"GITHUB_ACTIONS": "false"}), \
                patch.object(sys, "argv", ["quarantine-downloaded-dmg.py", "/synthetic/distribution.dmg"]), \
                patch.object(module.subprocess, "run") as command:
            with self.assertRaises(RuntimeError):
                module.main()
            command.assert_not_called()


if __name__ == "__main__":
    unittest.main()
