"""Deterministic safety checks; no GUI or application is launched."""

import importlib.util
from pathlib import Path
import subprocess
import unittest
from unittest.mock import patch

SPEC = importlib.util.spec_from_file_location("navigation", Path(__file__).with_name("run_navigation.py"))
navigation = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(navigation)


class NavigationRunnerTests(unittest.TestCase):
    def test_links_use_default_handler_including_cold_launch_arguments(self):
        with patch.object(navigation, "command") as command:
            navigation.open_url(Path("/unused/Fixture.app"), "fixture.synthetic://widget/details",
                                launch_args=["--synthetic-preview", "--owner=test"])
        self.assertEqual(command.call_args.args[0],
                         ["/usr/bin/open", "fixture.synthetic://widget/details", "--args",
                          "--synthetic-preview", "--owner=test"])

    def test_launch_observation_retries_transient_ax_failure(self):
        state = {"windowCount": 1}
        with patch.object(navigation, "read_state", side_effect=[navigation.TestFailure("AX busy"), state]), \
             patch.object(navigation.time, "sleep"):
            result = navigation.wait_state(Path("probe"), "fixture.synthetic", Path("Fixture.app"),
                                           12, lambda s: s.get("windowCount") == 1, "window", 2)
        self.assertEqual(result, state)

    def test_cleanup_verifies_identity_without_ax(self):
        running = subprocess.CompletedProcess([], 0, '{"pids":[12]}', "")
        exited = subprocess.CompletedProcess([], 0, '{"pids":[]}', "")
        with patch.object(navigation, "probe", side_effect=[running, running, exited]) as probe, \
             patch.object(navigation, "read_state", side_effect=AssertionError("AX must not gate quit")), \
             patch.object(navigation, "process_has_token", return_value=True), \
             patch.object(navigation, "command") as command:
            navigation.request_owned_quit(Path("probe"), Path("Fixture.app"), "fixture.synthetic",
                                          12, "--owner=test", 2)
        self.assertEqual(probe.call_args_list[1].args[1], "process")
        self.assertIn("quit", command.call_args.args[0][-1])

    def test_cleanup_refuses_process_without_ownership(self):
        running = subprocess.CompletedProcess([], 0, '{"pids":[12]}', "")
        with patch.object(navigation, "probe", return_value=running), \
             patch.object(navigation, "process_has_token", return_value=False), \
             patch.object(navigation, "command") as command:
            with self.assertRaisesRegex(navigation.TestFailure, "ownership token"):
                navigation.request_owned_quit(Path("probe"), Path("Fixture.app"), "fixture.synthetic",
                                              12, "--owner=test", 2)
        command.assert_not_called()


if __name__ == "__main__":
    unittest.main()
