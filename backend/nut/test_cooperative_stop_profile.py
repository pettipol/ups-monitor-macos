#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Exercise the authenticated cooperative Stop profile with synthetic HID only."""
from __future__ import annotations

import argparse
import importlib
from pathlib import Path
import re
import signal
import subprocess
import sys
import tempfile
import unittest
from threading import Event
from unittest.mock import patch

BACKEND = Path(__file__).resolve().parent
sys.path.insert(0, str(BACKEND))
import cooperative_stop_source as profile
sys.path.pop(0)

UNITS = ("apcmicrolink-hidapi-native.c", "apcmicrolink-hidapi-shared.c",
         "apcmicrolink-hid-descriptor-checked.c")
EXTRACT_START = "static volatile sig_atomic_t guarded_dump_signal = 0;"
EXTRACT_END = "static void exit_if_guarded_dump_signal_requested(void)"


class CooperativeStopTests(unittest.TestCase):
    stage: Path | None = None

    @classmethod
    def setUpClass(cls):
        if cls.stage is None:
            raise unittest.SkipTest("requires an authenticated cooperative Stop source stage")
        selected = profile.validate_source_stage(cls.stage, BACKEND)
        scratch = tempfile.TemporaryDirectory(prefix="ups-cooperative-stop-replay-")
        cls.addClassCleanup(scratch.cleanup)
        cls.parent = Path(scratch.name).resolve(strict=True)
        drivers = cls.stage / "source" / "drivers"
        source = profile._base._read(drivers / "main.c")
        if profile._base._sha(source) != selected.native_map["drivers/main.c"]:
            raise AssertionError("producer source changed")
        text = source.decode("utf-8")
        start, end = text.index(EXTRACT_START), text.index(EXTRACT_END)
        (cls.parent / "guarded_stop_pipe.inc").write_text(text[start:end], encoding="utf-8")
        for name in ("test_hidapi_native.c", "test_cooperative_stop_native.c"):
            (cls.parent / name).write_bytes(profile._base._read(BACKEND / name))
        vendor = drivers / "hidapi-0.16.0"
        cls.binary = cls.parent / "fake-producer"
        subprocess.run(["/usr/bin/clang", "--no-default-config", "-std=c11", "-Wall",
                        "-Wextra", "-Werror", "-DMLINK_HIDAPI_OPERATIONAL_V2=1",
                        "-DMLINK_HIDAPI_SHARED_TEST=1",
                        "-I", cls.parent, "-I", drivers, "-I", vendor / "hidapi",
                        "-I", vendor / "mac",
                        *(drivers / unit for unit in UNITS),
                        cls.parent / "test_cooperative_stop_native.c", "-o", cls.binary],
                       check=True, timeout=30)
        cls.pin = profile._base._sha(cls.binary.read_bytes())
        libs = subprocess.check_output(["/usr/bin/otool", "-L", cls.binary], text=True, timeout=5)
        symbols = subprocess.check_output(["/usr/bin/nm", cls.binary], text=True, timeout=5)
        if [line.split()[0] for line in libs.splitlines()[1:]] != ["/usr/lib/libSystem.B.dylib"]:
            raise AssertionError("unexpected fake producer dependency")
        if re.search(r"\bU _(hid_|libusb_|IOHID|IOService|dlopen|socket|connect)", symbols):
            raise AssertionError("hardware or network import in fixture")
        if not re.search(r"\bT _hid_write$", symbols, re.M):
            raise AssertionError("missing synthetic write")
        sys.path.insert(0, str(selected.runtime_root))
        cls.addClassCleanup(sys.path.pop, 0)
        cls.runner = importlib.import_module("process_deadline")
        if Path(cls.runner.__file__) != selected.runtime_root / "process_deadline.py":
            raise AssertionError("wrong runner loaded")

    def run_child(self, case, *, expect_code, expect_trigger="cancelled",
                  marker=b"inside-hid-write\n", terminal=None,
                  expected_signals=(), grace=2.0):
        received = bytearray()
        stop = Event()
        sent = []
        runner = self.runner
        signal_child = runner._signal_child

        def on_chunk(chunk):
            received.extend(chunk)
            if marker is not None and marker in received:
                stop.set()
            return bool(chunk)

        def record_signal(process, sig, group):
            sent.append(sig)
            return signal_child(process, sig, group)

        with patch.object(runner, "_signal_child", side_effect=record_signal):
            result = runner.run_streaming(
                [str(self.binary), case], executable_sha256=self.pin,
                output_directory=self.parent / self._testMethodName, cancel_event=stop,
                on_stdout=on_chunk, startup_timeout_seconds=1.0,
                progress_timeout_seconds=1.0, termination_grace_seconds=grace,
                private_nut_environment=True, cooperative_stop=True,
            )
        self.assertEqual(result.trigger, expect_trigger)
        self.assertEqual(result.returncode, expect_code)
        self.assertEqual(tuple(sent), expected_signals)
        self.assertTrue(result.stdout_eof and result.stderr_eof and result.ownership_resolved)
        if marker is not None:
            self.assertIn(marker, received)
        if terminal is not None:
            self.assertTrue(received.endswith(terminal), bytes(received))

    def test_stop_before_hid_call(self):
        self.run_child("before-write", marker=b"before-hid-write\n",
                       terminal=b"cancelled\n", expect_code=0)

    def test_stop_during_full_hid_call(self):
        self.run_child("64", terminal=b"cancelled\n", expect_code=0)

    def test_stop_during_failing_hid_call(self):
        self.run_child("-1", terminal=b"guard-error\n", expect_code=1)

    def test_stop_during_short_hid_call(self):
        self.run_child("63", terminal=b"guard-error\n", expect_code=1)

    def test_stuck_hid_call_keeps_bounded_escalation(self):
        self.run_child("stuck-write", expect_code=-signal.SIGKILL, grace=0.1,
                       expected_signals=(signal.SIGKILL,))

    def test_startup_watchdog_keeps_term(self):
        self.run_child("startup-watchdog", expect_code=0, expect_trigger="startup_deadline",
                       marker=None, expected_signals=(signal.SIGTERM,))

    def test_progress_watchdog_keeps_term(self):
        self.run_child("progress-watchdog", expect_code=0, expect_trigger="progress_deadline",
                       marker=None, expected_signals=(signal.SIGTERM,))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-stage", type=Path, required=True)
    options, remaining = parser.parse_known_args()
    CooperativeStopTests.stage = options.source_stage
    unittest.main(argv=[sys.argv[0], *remaining])
