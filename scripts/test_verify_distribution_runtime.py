"""Synthetic static checks for the recipient-side frozen runtime verifier."""
from __future__ import annotations

import hashlib
import importlib.util
import json
import os
from pathlib import Path
import plistlib
import sys
import tempfile
import unittest


SCRIPT = Path(__file__).with_name("verify-distribution-runtime.py")
SPEC = importlib.util.spec_from_file_location("verify_distribution_runtime", SCRIPT)
assert SPEC and SPEC.loader
verify = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = verify
SPEC.loader.exec_module(verify)

BACKEND = SCRIPT.parent.parent / "backend" / "nut"
sys.path.insert(0, str(BACKEND))
import managed_bundled_operational_entrypoint as common  # noqa: E402
import managed_frozen_operational_entrypoint as frozen  # noqa: E402


def sha(raw: bytes) -> str:
    return hashlib.sha256(raw).hexdigest()


def encode(value: object) -> bytes:
    return (json.dumps(value, sort_keys=True, separators=(",", ":"), allow_nan=False) + "\n").encode("ascii")


class RuntimeFixture:
    def __init__(self) -> None:
        self.temp = tempfile.TemporaryDirectory(dir="/private/tmp")
        self.app = Path(self.temp.name) / "UPS Monitor.app"
        self.contents = self.app / "Contents"
        self.contents.mkdir(parents=True)
        self.entries: dict[str, dict[str, object]] = {}
        self.manifest_path = self.contents / frozen.MANIFEST_PATH
        self.inventory_path = self.contents / frozen.INVENTORY_PATH
        self.executable = self.contents / "MacOS" / "UPS Monitor"
        self._add_file(frozen.HELPER_PATH, b"inert helper executable", 0o755)
        self._add_file(frozen.HELPER_ROOT + "/Contents/Info.plist", b"<plist/>")
        self._add_file(frozen.HELPER_ROOT + "/Contents/Frameworks/libpython3.15.dylib", b"inert library", 0o755)
        self._add_file(frozen.HELPER_ROOT + "/Contents/Resources/base_library.zip", b"inert archive")
        self._add_file(frozen.HELPER_ROOT + "/Contents/Resources/icon-windowed.icns", b"inert icon")
        self._add_symlink(frozen.HELPER_ROOT + "/Contents/Frameworks/base_library.zip",
                          "../Resources/base_library.zip",
                          frozen.HELPER_ROOT + "/Contents/Resources/base_library.zip")
        self._add_symlink(frozen.HELPER_ROOT + "/Contents/Resources/libpython3.15.dylib",
                          "../Frameworks/libpython3.15.dylib",
                          frozen.HELPER_ROOT + "/Contents/Frameworks/libpython3.15.dylib")
        self._add_file(common.NATIVE_PATH, b"inert signed reader", 0o755)
        self.module_pins: dict[str, str] = {}
        for name in sorted(frozen.MODULES):
            raw = ("# inert module " + name + "\n").encode("ascii")
            self._add_file(common.BACKEND_ROOT + "/" + name, raw)
            self.module_pins[name] = sha(raw)
        self.manifest: dict[str, object] = {
            "schema_version": 1,
            "profile": frozen.PROFILE,
            "architecture": "arm64",
            "minimum_macos": "27.0",
            "python": {"root": frozen.HELPER_ROOT, "executable": frozen.HELPER_PATH,
                       "sha256": self.entries[frozen.HELPER_PATH]["sha256"]},
            "backend": {"root": common.BACKEND_ROOT, "module_sha256": dict(self.module_pins)},
            "native": {"path": common.NATIVE_PATH, "name": common.NATIVE_NAME,
                       "sha256": self.entries[common.NATIVE_PATH]["sha256"],
                       "bytes": self.entries[common.NATIVE_PATH]["bytes"]},
            "closure": {"path": frozen.INVENTORY_PATH, "sha256": "", "entries": 0},
            "upstream": {"archive_sha256": "a" * 64, "metadata_sha256": "b" * 64},
        }
        self._save_controls()
        self._write_app_identity()

    def close(self) -> None:
        self.temp.cleanup()

    def _add_directories(self, name: str) -> None:
        parts = name.split("/")
        for index in range(1, len(parts)):
            prefix = "/".join(parts[:index])
            path = self.contents / prefix
            if path.exists() or path.is_symlink():
                continue
            path.mkdir()
            path.chmod(0o755)
            if prefix in (frozen.HELPER_ROOT, common.BACKEND_ROOT) or prefix.startswith(
                    (frozen.HELPER_ROOT + "/", common.BACKEND_ROOT + "/")):
                self.entries[prefix] = {"type": "directory", "mode": "0755"}

    def _add_file(self, name: str, raw: bytes, mode: int = 0o644) -> None:
        self._add_directories(name)
        path = self.contents / name
        path.write_bytes(raw)
        path.chmod(mode)
        self.entries[name] = {"type": "file", "mode": f"{mode:04o}", "bytes": len(raw), "sha256": sha(raw)}

    def _add_symlink(self, name: str, target: str, resolved_target: str) -> None:
        self._add_directories(name)
        old_mask = os.umask(0)
        try:
            os.symlink(target, self.contents / name)
        finally:
            os.umask(old_mask)
        self.entries[name] = {"type": "symlink", "mode": "0777", "target": target,
                              "resolved_target": resolved_target}

    def _save_controls(self) -> None:
        inventory_raw = encode({"schema_version": 1, "entries": self.entries})
        self.inventory_path.parent.mkdir(parents=True, exist_ok=True)
        self.inventory_path.write_bytes(inventory_raw)
        self.inventory_path.chmod(0o644)
        self.manifest["closure"].update(sha256=sha(inventory_raw), entries=len(self.entries))  # type: ignore[union-attr]
        manifest_raw = encode(self.manifest)
        self.manifest_path.write_bytes(manifest_raw)
        self.manifest_path.chmod(0o644)
        self.pin = sha(manifest_raw)
        self.executable.parent.mkdir(parents=True, exist_ok=True)
        self.executable.write_bytes(b"synthetic inert app executable\n" + self.pin.encode("ascii"))
        self.executable.chmod(0o755)

    def _write_app_identity(self) -> None:
        info = {"CFBundleIdentifier": verify.EXPECTED_APP_IDENTIFIER, "CFBundleExecutable": "UPS Monitor"}
        info_path = self.contents / "Info.plist"
        info_path.write_bytes(plistlib.dumps(info, fmt=plistlib.FMT_XML))
        info_path.chmod(0o644)

    def refresh(self) -> None:
        self._save_controls()

    def verify(self) -> dict[str, object]:
        return verify.verify_app_runtime(self.app)


class DistributionRuntimeVerifierTests(unittest.TestCase):
    def setUp(self) -> None:
        self.fixture = RuntimeFixture()
        self.addCleanup(self.fixture.close)

    def test_accepts_compiled_pin_exact_real_profile_and_complete_inventory(self) -> None:
        result = self.fixture.verify()
        self.assertEqual(result["state"], "PASS")
        self.assertEqual(result["profile"], "apc-smc1500i-operational-frozen-v1")
        self.assertEqual(result["manifest_sha256"], self.fixture.pin)
        self.assertEqual(result["inventory_sha256"], self.fixture.manifest["closure"]["sha256"])

    def test_rejects_compiled_pin_mismatch(self) -> None:
        self.fixture.executable.write_bytes(b"compiled app without the manifest pin")
        with self.assertRaisesRegex(verify.VerificationError, "compiled_manifest_pin"):
            self.fixture.verify()

    def test_rejects_non_real_application_identifier(self) -> None:
        info_path = self.fixture.contents / "Info.plist"
        info = plistlib.loads(info_path.read_bytes())
        info["CFBundleIdentifier"] = "org.openupsmonitor.mac.continuous.synthetic"
        info_path.write_bytes(plistlib.dumps(info))
        with self.assertRaisesRegex(verify.VerificationError, "app_identifier"):
            self.fixture.verify()

    def test_rejects_wrong_profile_even_when_manifest_and_pin_are_recomputed(self) -> None:
        self.fixture.manifest["profile"] = "apc-smc1500i-operational-bundled-v1"
        self.fixture.refresh()
        with self.assertRaises(verify.VerificationError):
            self.fixture.verify()

    def test_rejects_duplicate_runtime_control_copy(self) -> None:
        duplicate = self.fixture.contents / "PlugIns/UPSMonitorWidget.appex/Contents/Resources/ManagedOperationalRuntime/frozen-runtime-tree.json"
        duplicate.parent.mkdir(parents=True)
        duplicate.write_bytes(self.fixture.inventory_path.read_bytes())
        with self.assertRaisesRegex(verify.VerificationError, "control_copies"):
            self.fixture.verify()

    def test_rejects_mutated_file_type_mode_size_digest_or_destination(self) -> None:
        path = common.BACKEND_ROOT + "/app_controlled_operational.py"
        mutations = {
            "type": lambda entries: entries[path].update(type="directory"),
            "mode": lambda entries: entries[path].update(mode="0755"),
            "bytes": lambda entries: entries[path].update(bytes=entries[path]["bytes"] + 1),
            "digest": lambda entries: entries[path].update(sha256="0" * 64),
            "destination": lambda entries: entries.__setitem__("Resources/ManagedOperationalRuntime/moved.py", entries.pop(path)),
        }
        for label, mutate in mutations.items():
            with self.subTest(record_field=label):
                fixture = RuntimeFixture()
                self.addCleanup(fixture.close)
                mutate(fixture.entries)
                fixture.refresh()
                with self.assertRaises(verify.VerificationError):
                    fixture.verify()

    def test_rejects_symlink_destination_or_mode_mutation(self) -> None:
        name = frozen.HELPER_ROOT + "/Contents/Frameworks/base_library.zip"
        self.fixture.entries[name]["mode"] = "0755"
        self.fixture.refresh()
        with self.assertRaises(verify.VerificationError):
            self.fixture.verify()

    def test_rejects_payload_tamper_even_if_control_files_are_unchanged(self) -> None:
        path = self.fixture.contents / common.BACKEND_ROOT / "continuous_capture.py"
        path.write_bytes(b"tampered")
        with self.assertRaises(verify.VerificationError):
            self.fixture.verify()


if __name__ == "__main__":
    unittest.main()
