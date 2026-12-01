"""Deterministic safety checks; no GUI or application is launched."""

import importlib.util
import contextlib
import io
from pathlib import Path
import subprocess
import sys
import unittest
from unittest.mock import patch

SPEC = importlib.util.spec_from_file_location("navigation", Path(__file__).with_name("run_navigation.py"))
navigation = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(navigation)


class NavigationRunnerTests(unittest.TestCase):
    def test_running_probe_rejects_missing_or_inconsistent_fields(self):
        for payload in ('{}', '{"count":0,"pids":[12]}', '{"count":1,"pids":[true]}'):
            with self.subTest(payload=payload), patch.object(
                    navigation, "probe", return_value=subprocess.CompletedProcess([], 0, payload, "")):
                with self.assertRaisesRegex(navigation.TestFailure, "malformed process list"):
                    navigation.running_pids(Path("probe"), "fixture.synthetic")

    def test_main_reports_each_verified_cleanup_outcome(self):
        expected = {
            "requested-exit": "owned process quit normally",
            "ambiguous-response-exit": "disappeared after an ambiguous normal-termination response",
            "already-exited": "had already exited",
        }
        for result, message in expected.items():
            with self.subTest(result=result), patch.object(sys, "argv", ["runner", "--app", "/fixture.app",
                                                                          "--bundle-id", "fixture.synthetic"]), \
                    patch.object(navigation, "run", return_value=result):
                output = io.StringIO()
                with contextlib.redirect_stdout(output):
                    self.assertEqual(navigation.main(), 0)
                self.assertIn(message, output.getvalue())

    def test_handler_cleanup_is_verified_as_absent(self):
        absent = subprocess.CompletedProcess([], 0, '{"registered":false,"matchesFixture":false}', "")
        with patch.object(navigation, "unregister_url_handler") as unregister, \
             patch.object(navigation, "probe", return_value=absent):
            navigation.unregister_and_verify(Path("probe"), Path("Fixture.app"), "fixture.synthetic")
        unregister.assert_called_once_with(Path("Fixture.app"))

    def test_handler_cleanup_fails_if_launch_services_still_reports_handler(self):
        still_registered = subprocess.CompletedProcess([], 0,
                                                       '{"registered":true,"matchesFixture":false}', "")
        with patch.object(navigation, "unregister_url_handler"), \
             patch.object(navigation, "probe", return_value=still_registered):
            with self.assertRaisesRegex(navigation.TestFailure, "still reports a URL handler"):
                navigation.unregister_and_verify(Path("probe"), Path("Fixture.app"), "fixture.synthetic")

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
        running = subprocess.CompletedProcess([], 0, '{"count":1,"pids":[12]}', "")
        process = subprocess.CompletedProcess([], 0, '{"pid":12}', "")
        request = subprocess.CompletedProcess([], 0,
                                              '{"pid":12,"status":"TERMINATION_REQUESTED"}', "")
        exited = subprocess.CompletedProcess([], 0, '{"count":0,"pids":[]}', "")
        with patch.object(navigation, "probe", side_effect=[running, process, request, exited]) as probe, \
             patch.object(navigation, "read_state", side_effect=AssertionError("AX must not gate quit")), \
             patch.object(navigation, "process_has_token", return_value=True), \
             patch.object(navigation.time, "monotonic", return_value=0):
            result = navigation.request_owned_quit(Path("probe"), Path("Fixture.app"), "fixture.synthetic",
                                                    12, "--owner=test", 2)
        self.assertEqual(result, "requested-exit")
        self.assertEqual([call.args[1] for call in probe.call_args_list],
                         ["running", "process", "terminate", "running"])
        self.assertEqual(probe.call_args_list[1].args[2:],
                         ("fixture.synthetic", "Fixture.app", "12"))
        self.assertEqual(probe.call_args_list[2].args[1:],
                         ("terminate", "fixture.synthetic", "Fixture.app", "12"))

    def test_cleanup_accepts_disappearance_after_ambiguous_termination_error(self):
        running = subprocess.CompletedProcess([], 0, '{"count":1,"pids":[12]}', "")
        process = subprocess.CompletedProcess([], 0, '{"pid":12}', "")
        exited = subprocess.CompletedProcess([], 0, '{"count":0,"pids":[]}', "")
        with patch.object(navigation, "probe", side_effect=[running, process,
                                                             navigation.TestFailure("ambiguous -128 response"),
                                                             exited]), \
             patch.object(navigation, "process_has_token", return_value=True), \
             patch.object(navigation.time, "monotonic", return_value=0):
            result = navigation.request_owned_quit(Path("probe"), Path("Fixture.app"), "fixture.synthetic",
                                                    12, "--owner=test", 2)
        self.assertEqual(result, "ambiguous-response-exit")

    def test_cleanup_accepts_exit_between_alive_poll_and_identity_recheck(self):
        alive = subprocess.CompletedProcess([], 0, '{"count":1,"pids":[12]}', "")
        exited = subprocess.CompletedProcess([], 0, '{"count":0,"pids":[]}', "")
        process = subprocess.CompletedProcess([], 0, '{"pid":12}', "")
        request = subprocess.CompletedProcess([], 0,
                                              '{"pid":12,"status":"TERMINATION_REQUESTED"}', "")
        with patch.object(navigation, "probe", side_effect=[alive, process, request, alive,
                                                             navigation.TestFailure("process disappeared"),
                                                             exited]), \
             patch.object(navigation, "process_has_token", return_value=True):
            result = navigation.request_owned_quit(Path("probe"), Path("Fixture.app"), "fixture.synthetic",
                                                    12, "--owner=test", 2)
        self.assertEqual(result, "ambiguous-response-exit")

    def test_cleanup_fails_when_exact_fixture_remains_alive_after_termination_refusal(self):
        running = subprocess.CompletedProcess([], 0, '{"count":1,"pids":[12]}', "")
        process = subprocess.CompletedProcess([], 0, '{"pid":12}', "")
        refused = subprocess.CompletedProcess([], 0,
                                              '{"pid":12,"status":"TERMINATION_NOT_ACCEPTED"}', "")
        with patch.object(navigation, "probe", side_effect=[running, process, refused, running, process]), \
             patch.object(navigation, "process_has_token", return_value=True) as token_check, \
             patch.object(navigation.time, "monotonic", side_effect=[0, 2]), \
             patch.object(navigation.time, "sleep"):
            with self.assertRaisesRegex(navigation.TestFailure, "remained active"):
                navigation.request_owned_quit(Path("probe"), Path("Fixture.app"), "fixture.synthetic",
                                              12, "--owner=test", 1)
        self.assertEqual(token_check.call_count, 2)

    def test_cleanup_refuses_replacement_pid_instead_of_claiming_quit(self):
        original = subprocess.CompletedProcess([], 0, '{"count":1,"pids":[12]}', "")
        process = subprocess.CompletedProcess([], 0, '{"pid":12}', "")
        request = subprocess.CompletedProcess([], 0,
                                              '{"pid":12,"status":"TERMINATION_REQUESTED"}', "")
        replacement = subprocess.CompletedProcess([], 0, '{"count":1,"pids":[13]}', "")
        with patch.object(navigation, "probe", side_effect=[original, process, request, replacement]), \
             patch.object(navigation, "process_has_token", return_value=True):
            with self.assertRaisesRegex(navigation.TestFailure, "identity changed"):
                navigation.request_owned_quit(Path("probe"), Path("Fixture.app"), "fixture.synthetic",
                                              12, "--owner=test", 2)

    def test_cleanup_refuses_changed_path_for_same_pid(self):
        running = subprocess.CompletedProcess([], 0, '{"count":1,"pids":[12]}', "")
        process = subprocess.CompletedProcess([], 0, '{"pid":12}', "")
        request = subprocess.CompletedProcess([], 0,
                                              '{"pid":12,"status":"TERMINATION_REQUESTED"}', "")
        with patch.object(navigation, "probe", side_effect=[running, process, request, running,
                                                             navigation.TestFailure("wrong fixture path"), running]), \
             patch.object(navigation, "process_has_token", return_value=True):
            with self.assertRaisesRegex(navigation.TestFailure, "live fixture identity"):
                navigation.request_owned_quit(Path("probe"), Path("Fixture.app"), "fixture.synthetic",
                                              12, "--owner=test", 2)

    def test_cleanup_refuses_changed_token_for_same_pid(self):
        running = subprocess.CompletedProcess([], 0, '{"count":1,"pids":[12]}', "")
        process = subprocess.CompletedProcess([], 0, '{"pid":12}', "")
        request = subprocess.CompletedProcess([], 0,
                                              '{"pid":12,"status":"TERMINATION_REQUESTED"}', "")
        with patch.object(navigation, "probe", side_effect=[running, process, request, running, process, running]), \
             patch.object(navigation, "process_has_token", side_effect=[True, False]):
            with self.assertRaisesRegex(navigation.TestFailure, "ownership token"):
                navigation.request_owned_quit(Path("probe"), Path("Fixture.app"), "fixture.synthetic",
                                              12, "--owner=test", 2)

    def test_cleanup_refuses_process_without_ownership(self):
        running = subprocess.CompletedProcess([], 0, '{"count":1,"pids":[12]}', "")
        with patch.object(navigation, "probe", return_value=running), \
             patch.object(navigation, "process_has_token", return_value=False) as token_check:
            with self.assertRaisesRegex(navigation.TestFailure, "ownership token"):
                navigation.request_owned_quit(Path("probe"), Path("Fixture.app"), "fixture.synthetic",
                                              12, "--owner=test", 2)
        self.assertEqual(token_check.call_count, 1)


if __name__ == "__main__":
    unittest.main()
