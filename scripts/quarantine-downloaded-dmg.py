#!/usr/bin/env python3
"""Mark only the freshly downloaded DMG; never edit installed-app quarantine.

CLI downloads do not acquire a browser's quarantine automatically. Preserve an
existing quarantine verbatim and reject already-approved or ineffective flags.
Apple TN2206 requires a quarantined download and a normal drag-install/launch.
"""

import os
from pathlib import Path
import re
import stat
import subprocess
import sys
import time


def meaningful_quarantine(value: str) -> bool:
    fields = value.strip().split(";")
    if len(fields) < 3 or not re.fullmatch(r"[0-9a-fA-F]{4,8}", fields[0]):
        return False
    flags = int(fields[0], 16)
    # 0x0001 means quarantined; 0x0040 records an existing user approval.
    return bool(flags & 0x0001) and not bool(flags & 0x0040)


def xattr(*arguments: str) -> str:
    result = subprocess.run(["/usr/bin/xattr", *arguments], capture_output=True,
                            text=True, timeout=10, check=False)
    if result.returncode != 0:
        raise RuntimeError("extended-attribute operation failed")
    return result.stdout.strip()


def main() -> None:
    if sys.argv[1:] == ["--self-test"]:
        assert meaningful_quarantine("0081;1234;Download;")
        assert meaningful_quarantine("0183;1234;Download;synthetic-id")
        assert not meaningful_quarantine("00c1;1234;Download;")
        assert not meaningful_quarantine("0000;1234;Download;")
        assert not meaningful_quarantine("0080;1234;Download;")
        assert not meaningful_quarantine("garbage")
        print("PASS: six synthetic download-quarantine policy checks; no xattr operations.")
        return
    env = os.environ
    if (len(sys.argv) != 2 or env.get("GITHUB_ACTIONS") != "true"
            or env.get("RUNNER_ENVIRONMENT") != "github-hosted"):
        raise RuntimeError("download quarantine requires the disposable hosted runner")
    path = Path(sys.argv[1])
    expected = Path(env["RUNNER_TEMP"]) / "distribution.dmg"
    if path != expected or not stat.S_ISREG(path.lstat().st_mode):
        raise RuntimeError("unexpected downloaded DMG resource")
    attribute = "com.apple.quarantine"
    if attribute not in xattr(str(path)).splitlines():
        xattr("-w", attribute, f"0081;{int(time.time()):x};UPS Monitor Download Verification;", str(path))
        origin = "added-to-CLI-download"
    else:
        origin = "preserved-existing"
    value = xattr("-p", attribute, str(path))
    if not meaningful_quarantine(value):
        raise RuntimeError("download quarantine missing, ineffective or already approved; unchanged")
    # Only flags are diagnostic; timestamps, agent strings and event UUIDs stay private.
    print(f"PASS: DMG quarantine flags={value.split(';')[0]}, {origin}; no installed-app attribute writes.")


if __name__ == "__main__":
    try:
        main()
    except (OSError, RuntimeError, subprocess.SubprocessError) as error:
        print(f"DOWNLOAD_QUARANTINE_UNQUALIFIED: {type(error).__name__}; no security override applied.", file=sys.stderr)
        sys.exit(1)
