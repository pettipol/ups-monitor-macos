#!/usr/bin/env python3
"""Exercise the synthetic widget deep link without rebuilding the app bundle."""

from __future__ import annotations

import argparse
import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time
import uuid


HERE = Path(__file__).resolve().parent
PROBE_SOURCE = HERE / "NavigationProbe.swift"
PROBE_TIMEOUT = 5
LSREGISTER = Path("/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/LaunchServices.framework/Versions/A/Support/lsregister")


class SkipRun(Exception):
    pass


class TestFailure(Exception):
    pass


def command(args: list[str], *, timeout: float, check: bool = True) -> subprocess.CompletedProcess[str]:
    try:
        result = subprocess.run(args, capture_output=True, text=True, timeout=timeout, check=False)
    except subprocess.TimeoutExpired as exc:
        raise TestFailure(f"command timed out after {timeout:g}s: {args[0]}") from exc
    if check and result.returncode:
        message = result.stderr.strip() or result.stdout.strip() or f"exit {result.returncode}"
        raise TestFailure(message)
    return result


def probe(binary: Path, *args: str, check: bool = True) -> subprocess.CompletedProcess[str]:
    result = command([str(binary), *args], timeout=PROBE_TIMEOUT, check=False)
    if check and result.returncode:
        message = result.stderr.strip() or result.stdout.strip() or f"probe exit {result.returncode}"
        if result.returncode == 3:
            raise SkipRun(message)
        raise TestFailure(message)
    return result


def json_output(result: subprocess.CompletedProcess[str]) -> dict:
    try:
        value = json.loads(result.stdout)
        if not isinstance(value, dict):
            raise ValueError("JSON value is not an object")
        return value
    except (json.JSONDecodeError, ValueError) as exc:
        raise TestFailure(f"probe returned invalid JSON: {exc}") from exc


def running_pids(binary: Path, bundle_id: str) -> list[int]:
    state = json_output(probe(binary, "running", bundle_id))
    pids = state.get("pids")
    count = state.get("count")
    if (not isinstance(pids, list) or not isinstance(count, int) or isinstance(count, bool)
            or count != len(pids)
            or any(not isinstance(pid, int) or isinstance(pid, bool) or pid <= 0 for pid in pids)
            or len(set(pids)) != len(pids)):
        raise TestFailure("running probe returned an inconsistent or malformed process list")
    return pids


def validate_identity(binary: Path, app: Path, bundle_id: str) -> None:
    result = probe(binary, "validate", bundle_id, str(app), check=False)
    if result.returncode:
        raise SkipRun(result.stderr.strip() or "input does not identify a synthetic fixture app")
    details = json_output(result)
    if details.get("status") != "VALID" or details.get("bundleID") != bundle_id:
        raise SkipRun("fixture identity did not validate")


def expect_identity_rejected(binary: Path, bundle_id: str, app: Path, label: str) -> None:
    result = probe(binary, "validate", bundle_id, str(app), check=False)
    if result.returncode == 0:
        raise TestFailure(f"negative identity case was accepted: {label}")
    print(f"PASS negative identity rejection: {label}")


def read_state(binary: Path, bundle_id: str, app: Path, pid: int) -> dict:
    result = probe(binary, "inspect", bundle_id, str(app), str(pid))
    return json_output(result)


def wait_state(binary: Path, bundle_id: str, app: Path, pid: int,
               predicate, description: str, timeout: float) -> dict:
    deadline = time.monotonic() + timeout
    last: dict | None = None
    while time.monotonic() < deadline:
        try:
            last = read_state(binary, bundle_id, app, pid)
        except TestFailure as exc:
            # AX can briefly return cannotComplete while a new app launches.
            # Keep the error visible if the finite observation never succeeds.
            last = {"observationError": str(exc)}
            time.sleep(0.15)
            continue
        if predicate(last):
            return last
        time.sleep(0.15)
    raise TestFailure(f"timed out waiting for {description}; last state={last}")


def require_single_front_window(state: dict, description: str, *, ax_trusted: bool) -> None:
    ax_count_ok = not ax_trusted or state.get("windowCount") == 1
    if not ax_count_ok or len(state.get("windowIDs", [])) != 1:
        raise TestFailure(f"{description}: expected one accessible, on-screen window; state={state}")
    if not state.get("active") or not state.get("frontmost"):
        raise TestFailure(f"{description}: fixture did not become active and frontmost")


def open_url(app: Path, url: str, *, launch_args: list[str] | None = None) -> None:
    # Resolve the URL through its default handler, as a WidgetKit link does.
    # The caller has already checked that this handler is the exact fixture.
    args = ["/usr/bin/open", url]
    if launch_args:
        args.extend(["--args", *launch_args])
    command(args, timeout=8)


def process_has_token(pid: int, token: str) -> bool:
    result = command(["/bin/ps", "-p", str(pid), "-o", "command="], timeout=3, check=False)
    return result.returncode == 0 and token in result.stdout


def ensure_url_handler(binary: Path, app: Path, bundle_id: str) -> bool:
    handler = json_output(probe(binary, "handler", bundle_id, str(app)))
    if handler.get("registered"):
        if handler.get("matchesFixture") is not True:
            raise SkipRun("the fixture URL scheme is already registered to another app; it was left untouched")
        return False
    if not LSREGISTER.is_file():
        raise SkipRun("Launch Services registration utility is unavailable")
    try:
        command([str(LSREGISTER), "-f", "-R", str(app)], timeout=8)
    except TestFailure as exc:
        command([str(LSREGISTER), "-u", str(app)], timeout=8, check=False)
        raise SkipRun("Launch Services could not register this fixture bundle") from exc
    try:
        handler = json_output(probe(binary, "handler", bundle_id, str(app)))
        if handler.get("matchesFixture") is True:
            return True
    except Exception:
        command([str(LSREGISTER), "-u", str(app)], timeout=8, check=False)
        raise
    command([str(LSREGISTER), "-u", str(app)], timeout=8, check=False)
    raise SkipRun("Launch Services did not route the synthetic scheme to the selected fixture")


def unregister_url_handler(app: Path) -> None:
    if LSREGISTER.is_file():
        command([str(LSREGISTER), "-u", str(app)], timeout=8, check=False)


def unregister_and_verify(binary: Path, app: Path, bundle_id: str) -> None:
    unregister_url_handler(app)
    handler = json_output(probe(binary, "handler", bundle_id, str(app)))
    if handler.get("registered") is not False:
        raise TestFailure("Launch Services still reports a URL handler after fixture deregistration")


def request_owned_quit(binary: Path, app: Path, bundle_id: str, pid: int, token: str,
                       timeout: float) -> str:
    pids = running_pids(binary, bundle_id)
    if pids != [pid]:
        if not pids:
            return "already-exited"
        raise TestFailure("cleanup refused: fixture bundle ID is no longer unique; no process was asked to quit")
    try:
        probe(binary, "process", bundle_id, str(app), str(pid))
        has_token = process_has_token(pid, token)
    except TestFailure as exc:
        if not running_pids(binary, bundle_id):
            return "already-exited"
        raise TestFailure("cleanup refused: live fixture identity could not be revalidated") from exc
    if not has_token:
        if not running_pids(binary, bundle_id):
            return "already-exited"
        raise TestFailure("cleanup refused: fixture PID no longer carries this run's ownership token")

    request_error: str | None = None
    try:
        response = json_output(probe(binary, "terminate", bundle_id, str(app), str(pid)))
        if response.get("status") == "TERMINATION_NOT_ACCEPTED":
            request_error = "NSRunningApplication did not accept the normal termination request"
        elif response.get("status") != "TERMINATION_REQUESTED":
            request_error = "NSRunningApplication returned an unexpected termination response"
    except TestFailure as exc:
        request_error = str(exc)

    deadline = time.monotonic() + timeout
    while True:
        pids = running_pids(binary, bundle_id)
        if not pids:
            return "ambiguous-response-exit" if request_error else "requested-exit"
        if pids != [pid]:
            raise TestFailure("cleanup refused: fixture identity changed while waiting for termination")
        try:
            probe(binary, "process", bundle_id, str(app), str(pid))
            has_token = process_has_token(pid, token)
        except TestFailure as exc:
            if not running_pids(binary, bundle_id):
                return "ambiguous-response-exit"
            raise TestFailure("cleanup refused: live fixture identity could not be revalidated") from exc
        if not has_token:
            if not running_pids(binary, bundle_id):
                return "ambiguous-response-exit"
            raise TestFailure("cleanup refused: fixture PID no longer carries this run's ownership token")
        if time.monotonic() >= deadline:
            detail = f" ({request_error})" if request_error else ""
            raise TestFailure("owned fixture remained active after its normal termination request" + detail)
        time.sleep(0.15)


def run(app_arg: str, bundle_id: str, timeout: float) -> str:
    app = Path(app_arg).expanduser().absolute()
    if not re.fullmatch(r"[A-Za-z0-9]+(?:[.-][A-Za-z0-9]+)*\.synthetic", bundle_id):
        raise SkipRun("bundle ID must end in .synthetic; real/release IDs are refused")
    if not PROBE_SOURCE.is_file():
        raise TestFailure("NavigationProbe.swift is missing")

    with tempfile.TemporaryDirectory(prefix="ups-widget-navigation-") as temporary:
        probe_binary = Path(temporary) / "navigation-probe"
        module_cache = Path(temporary) / "module-cache"
        command(["/usr/bin/xcrun", "swiftc", "-module-cache-path", str(module_cache),
                 str(PROBE_SOURCE), "-O", "-o", str(probe_binary)],
                timeout=90)

        validate_identity(probe_binary, app, bundle_id)
        print("PASS synthetic fixture identity: app ID, URL scheme, executable, and widget extension match")
        expect_identity_rejected(probe_binary, "org.example.ups.public", app,
                                 "public/release-style bundle ID against fixture")
        wrong_synthetic_id = bundle_id.removesuffix(".synthetic") + ".other.synthetic"
        expect_identity_rejected(probe_binary, wrong_synthetic_id, app,
                                 "different synthetic bundle ID against fixture")
        expect_identity_rejected(probe_binary, bundle_id, Path(str(app) + ".wrong"), "wrong app path")

        trust = json_output(probe(probe_binary, "trust"))
        ax_trusted = trust.get("axTrusted") is True

        if running_pids(probe_binary, bundle_id):
            raise SkipRun("a process with this fixture bundle ID is already running; it was left untouched")

        token = f"--widget-navigation-owner={uuid.uuid4()}"
        url = f"{bundle_id}://widget/details"
        owned_pid: int | None = None
        quit_result = "not-requested"
        registered_by_run = False
        try:
            registered_by_run = ensure_url_handler(probe_binary, app, bundle_id)
            open_url(app, url, launch_args=["--synthetic-preview", token])
            deadline = time.monotonic() + timeout
            initial: dict | None = None
            while time.monotonic() < deadline:
                pids = running_pids(probe_binary, bundle_id)
                if len(pids) > 1:
                    raise TestFailure("fixture launch created multiple same-ID processes")
                if len(pids) == 1:
                    candidate = int(pids[0])
                    if not process_has_token(candidate, token):
                        raise SkipRun("could not prove the launched fixture PID belongs to this run")
                    owned_pid = candidate
                    initial = wait_state(
                        probe_binary, bundle_id, app, owned_pid,
                        lambda s: (not ax_trusted or s.get("windowCount") == 1)
                        and len(s.get("windowIDs", [])) == 1
                        and s.get("active") is True and s.get("frontmost") is True,
                        "cold URL launch to one synthetic details window", timeout,
                    )
                    require_single_front_window(initial, "cold URL launch", ax_trusted=ax_trusted)
                    print("PASS cold URL launch: one synthetic details window became frontmost")
                    break
                time.sleep(0.15)
            if owned_pid is None or initial is None:
                raise TestFailure("cold URL launch did not create an owned fixture process")

            original_window_ids = initial["windowIDs"]
            open_url(app, url)
            warm = wait_state(
                probe_binary, bundle_id, app, owned_pid,
                lambda s: (not ax_trusted or s.get("windowCount") == 1)
                and s.get("windowIDs") == original_window_ids
                and s.get("active") is True and s.get("frontmost") is True,
                "warm URL activation without a duplicate window", timeout,
            )
            require_single_front_window(warm, "warm URL", ax_trusted=ax_trusted)
            print("PASS warm URL: same process and window, active/frontmost, no duplicate")

            for invalid_url in (f"{bundle_id}://widget/other", f"{url}?action=stop"):
                probe(probe_binary, "send-url", bundle_id, str(app), str(owned_pid), invalid_url)
                negative = wait_state(
                    probe_binary, bundle_id, app, owned_pid,
                    lambda s: (not ax_trusted or s.get("windowCount") == 1)
                    and s.get("windowIDs") == original_window_ids,
                    "invalid URL leaves the existing window unchanged", timeout,
                )
                if ax_trusted and "Synthetic preview" not in negative.get("accessibilityLabels", []):
                    raise TestFailure("invalid URL changed the visible app mode")
            print("PASS negative URL cases: wrong path and action query left the existing fixture window unchanged")

            if ax_trusted:
                close_result = json_output(probe(probe_binary, "close", bundle_id, str(app), str(owned_pid)))
                if close_result.get("status") != "CLOSE_REQUESTED":
                    raise TestFailure("AX close action was not confirmed")
                wait_state(
                    probe_binary, bundle_id, app, owned_pid,
                    lambda s: s.get("windowCount") == 0 and not s.get("windowIDs"),
                    "AX close to zero windows and no on-screen window", timeout,
                )
                print("PASS zero windows: AX close left the fixture process running with no visible window")

                open_url(app, url)
                reopened = wait_state(
                    probe_binary, bundle_id, app, owned_pid,
                    lambda s: s.get("windowCount") == 1 and len(s.get("windowIDs", [])) == 1
                    and s.get("active") is True and s.get("frontmost") is True,
                    "URL reopen from zero windows", timeout,
                )
                require_single_front_window(reopened, "reopen from zero windows", ax_trusted=True)
                print("PASS zero-window reopen: same process restored one frontmost details window")
            else:
                print("SKIP zero-window close/reopen: Accessibility permission is unavailable")
        finally:
            try:
                if owned_pid is not None:
                    quit_result = request_owned_quit(probe_binary, app, bundle_id, owned_pid, token, timeout)
            finally:
                if registered_by_run:
                    unregister_and_verify(probe_binary, app, bundle_id)

        if not ax_trusted:
            raise SkipRun("cold/warm/negative URL checks passed via on-screen window IDs; AX close/reopen could not be verified")
        return quit_result


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", required=True, help="canonical path to the synthetic .app bundle")
    parser.add_argument("--bundle-id", required=True, help="expected app bundle ID ending in .synthetic")
    parser.add_argument("--timeout-seconds", type=float, default=12.0,
                        help="finite per-state wait (2 through 30 seconds; default: 12)")
    args = parser.parse_args()
    if not 2 <= args.timeout_seconds <= 30:
        print("SKIP: timeout must be between 2 and 30 seconds", file=sys.stderr)
        return 3
    try:
        quit_result = run(args.app, args.bundle_id, args.timeout_seconds)
    except SkipRun as exc:
        print(f"SKIP: {exc}", file=sys.stderr)
        return 3
    except TestFailure as exc:
        print(f"FAIL: {exc}", file=sys.stderr)
        return 1
    except (OSError, subprocess.SubprocessError) as exc:
        print(f"FAIL: {exc}", file=sys.stderr)
        return 1
    if quit_result == "ambiguous-response-exit":
        print("PASS: navigation checks completed; exact owned fixture process disappeared after an ambiguous normal-termination response")
    elif quit_result == "already-exited":
        print("PASS: navigation checks completed; exact owned fixture process had already exited")
    else:
        print("PASS: widget navigation fixture checks completed; owned process quit normally")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
