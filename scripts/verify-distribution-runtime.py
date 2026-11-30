#!/usr/bin/env python3
"""Statically verify the frozen real-profile runtime embedded in an app bundle."""
from __future__ import annotations

import argparse
import hashlib
import importlib
import os
from pathlib import Path
import plistlib
import re
import stat
import sys
from typing import Any


EXPECTED_APP_IDENTIFIER = "org.openupsmonitor.mac.continuous.real"
MAX_CONTROL_BYTES = 16 * 1024 * 1024
MAX_EXECUTABLE_BYTES = 256 * 1024 * 1024


class VerificationError(ValueError):
    """A closed verification error without file contents or private paths."""

    def __init__(self, code: str):
        self.code = code
        super().__init__(code)


def _require(condition: Any, code: str) -> None:
    if not condition:
        raise VerificationError(code)


def _read_regular(path: Path, maximum: int, code: str) -> bytes:
    try:
        info = path.lstat()
        _require(stat.S_ISREG(info.st_mode) and info.st_nlink == 1
                 and not info.st_mode & 0o7000 and 0 <= info.st_size <= maximum, code)
        with path.open("rb") as stream:
            before = os.fstat(stream.fileno())
            raw = stream.read(maximum + 1)
            after = os.fstat(stream.fileno())
        _require(len(raw) == info.st_size == before.st_size == after.st_size
                 and (info.st_dev, info.st_ino, info.st_mode, info.st_mtime_ns, info.st_ctime_ns)
                 == (before.st_dev, before.st_ino, before.st_mode, before.st_mtime_ns, before.st_ctime_ns)
                 and (before.st_dev, before.st_ino, before.st_mode, before.st_mtime_ns, before.st_ctime_ns)
                 == (after.st_dev, after.st_ino, after.st_mode, after.st_mtime_ns, after.st_ctime_ns), code)
        return raw
    except OSError as error:
        raise VerificationError(code) from error


def _mode(path: Path, expected: str, code: str) -> None:
    try:
        info = path.lstat()
    except OSError as error:
        raise VerificationError(code) from error
    _require(stat.S_ISREG(info.st_mode) and f"{stat.S_IMODE(info.st_mode):04o}" == expected, code)


def _control_copies(contents: Path, manifest_path: Path, inventory_path: Path) -> None:
    names = {"frozen-runtime-bundle.json", "frozen-runtime-tree.json"}
    found: set[Path] = set()
    try:
        for directory, subdirectories, files in os.walk(contents, followlinks=False):
            base = Path(directory)
            for name in list(subdirectories):
                candidate = base / name
                if name in names:
                    found.add(candidate)
                if candidate.is_symlink():
                    subdirectories.remove(name)
            for name in files:
                if name in names:
                    found.add(base / name)
    except OSError as error:
        raise VerificationError("control_scan") from error
    _require(found == {manifest_path, inventory_path}, "control_copies")


def _runtime_modules():
    backend = Path(__file__).resolve(strict=True).parent.parent / "backend" / "nut"
    if str(backend) not in sys.path:
        sys.path.insert(0, str(backend))
    try:
        common = importlib.import_module("managed_bundled_operational_entrypoint")
        frozen = importlib.import_module("managed_frozen_operational_entrypoint")
    except (ImportError, OSError) as error:
        raise VerificationError("runtime_validator_unavailable") from error
    return common, frozen


def verify_app_runtime(app: Path) -> dict[str, Any]:
    """Verify manifest, compiled pin, inventory closure, and the real app identity."""
    _require(app.is_absolute() and app.name.endswith(".app") and app.resolve(strict=True) == app
             and not app.is_symlink() and app.is_dir(), "app_path")
    contents = app / "Contents"
    _require(contents.is_dir() and not contents.is_symlink(), "app_contents")

    info_path = contents / "Info.plist"
    info_raw = _read_regular(info_path, 256 * 1024, "app_info")
    try:
        info = plistlib.loads(info_raw)
    except (plistlib.InvalidFileException, ValueError, TypeError) as error:
        raise VerificationError("app_info") from error
    _require(type(info) is dict and info.get("CFBundleIdentifier") == EXPECTED_APP_IDENTIFIER,
             "app_identifier")
    executable_name = info.get("CFBundleExecutable")
    _require(type(executable_name) is str and re.fullmatch(r"[A-Za-z0-9 ._-]{1,128}", executable_name)
             is not None, "app_executable_name")
    executable = contents / "MacOS" / executable_name
    executable_raw = _read_regular(executable, MAX_EXECUTABLE_BYTES, "app_executable")
    _require(stat.S_IMODE(executable.lstat().st_mode) == 0o755, "app_executable_mode")

    common, frozen = _runtime_modules()
    _require(frozen.PROFILE == "apc-smc1500i-operational-frozen-v1", "expected_profile")
    manifest_path = contents / frozen.MANIFEST_PATH
    inventory_path = contents / frozen.INVENTORY_PATH
    _mode(manifest_path, "0644", "manifest_mode")
    _mode(inventory_path, "0644", "inventory_mode")
    _control_copies(contents, manifest_path, inventory_path)
    manifest_raw = _read_regular(manifest_path, 32768, "manifest_file")
    inventory_raw = _read_regular(inventory_path, MAX_CONTROL_BYTES, "inventory_file")
    manifest_sha256 = hashlib.sha256(manifest_raw).hexdigest()
    _require(manifest_sha256.encode("ascii") in executable_raw, "compiled_manifest_pin")

    try:
        binding = frozen._validate_bundle(contents, manifest_sha256, check_process=False)
    except Exception as error:
        code = getattr(error, "code", "runtime_inventory")
        raise VerificationError(code if type(code) is str else "runtime_inventory") from error
    _require(binding.manifest_sha256 == manifest_sha256, "manifest_binding")
    inventory_sha256 = hashlib.sha256(inventory_raw).hexdigest()
    return {
        "state": "PASS",
        "app_identifier": EXPECTED_APP_IDENTIFIER,
        "profile": frozen.PROFILE,
        "manifest_sha256": manifest_sha256,
        "inventory_sha256": inventory_sha256,
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path, help="already extracted real-profile .app bundle")
    arguments = parser.parse_args(argv)
    try:
        result = verify_app_runtime(arguments.app)
    except VerificationError as error:
        print(f"FAIL: frozen real-profile runtime verification failed ({error.code}).", file=sys.stderr)
        return 1
    print("PASS: compiled manifest pin, frozen real profile, and complete runtime inventory verified.")
    print(f"PROFILE: {result['profile']}")
    print(f"MANIFEST_SHA256: {result['manifest_sha256']}")
    print(f"INVENTORY_SHA256: {result['inventory_sha256']}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
