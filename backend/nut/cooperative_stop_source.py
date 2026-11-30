#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Reconstruct and authenticate the optional cooperative Stop source profile."""
from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
from types import ModuleType

BACKEND = Path(__file__).resolve().parent
PROFILE = "cooperative-stop-v1"
PROFILE_SHA256 = "56ff1b9fd490f59d5e2fdbc47b4224c0edd348a8d416ae40112d73f1d31c74cb"
VENDOR_PREFIX = "drivers/hidapi-0.16.0/"
ENTRYPOINT = "managed_operational_entrypoint.py"
PATCHES = {
    "source": "native-cooperative-stop-v1.patch",
    "runtime": "runtime-cooperative-stop-v1.patch",
}


def _load_base_validator() -> ModuleType:
    # The build and package entrypoints can load this file with isolated sys.path.
    path = BACKEND / "first_io_source_stage.py"
    name = "_cooperative_stop_first_io_source"
    module = ModuleType(name)
    module.__file__ = str(path)
    sys.modules[name] = module
    exec(compile(path.read_bytes(), str(path), "exec", dont_inherit=True), module.__dict__)
    return module


_base = _load_base_validator()
SourceStageError = _base.SourceStageError
AuthenticatedSourceStage = _base.AuthenticatedSourceStage


def _replace(rows: dict[str, str], deltas: dict) -> dict[str, str]:
    output = dict(rows)
    for name, delta in deltas.items():
        _base._need(output.get(name) == delta["before"], "cooperative_stop_preimage")
        output[name] = delta["after"]
    return output


def _profile_inputs(backend_root: Path) -> tuple[dict, dict[str, bytes]]:
    profile_dir = backend_root / "native-build" / PROFILE
    profile, _ = _base._load_json(profile_dir / "manifest.json", PROFILE_SHA256)
    _base._need(profile["first_io_manifest_sha256"] == _base.PROFILE_SHA256,
                "cooperative_stop_base")
    patches = {name: _base._read(profile_dir / name) for name in PATCHES.values()}
    _base._need({name: _base._sha(raw) for name, raw in patches.items()} == profile["patches"],
                "cooperative_stop_patch")
    return profile, patches


def _expected_receipt(profile: dict, vendor_map: dict[str, str]) -> dict:
    return {
        "state": "SOURCE_ONLY_PASS",
        "profile": PROFILE,
        "profile_manifest_sha256": PROFILE_SHA256,
        "first_io_manifest_sha256": _base.PROFILE_SHA256,
        "native_postmap_sha256": profile["native_postimage_map_sha256"],
        "runtime_postmap_sha256": profile["runtime_postimage_map_sha256"],
        "vendor_map_sha256": _base._map_sha(vendor_map),
        "build": "NOT_RUN",
        "signing": "NOT_RUN",
        "payload_execution": "NOT_RUN",
    }


def validate_source_stage(stage_root: Path, backend_root: Path) -> AuthenticatedSourceStage:
    """Read and verify the entire staged native, vendor and runtime closure."""
    stage_root = _base._root(Path(stage_root), private=True)
    backend_root = _base._root(Path(backend_root))
    profile, _ = _profile_inputs(backend_root)
    first_io, _ = _base._load_json(
        backend_root / "native-build/first-io-v1/manifest.json", _base.PROFILE_SHA256)
    hidapi, _ = _base._load_json(
        backend_root / "native-build/hidapi-0.16/manifest.json", _base.BASE_HIDAPI_SHA256)
    runtime_base, _ = _base._load_json(
        backend_root / "qualification/module-sha256.json", _base.BASE_RUNTIME_SHA256)
    native_base = hidapi["post_hidapi_016_sha256"]
    vendor_map = {row["path"]: row["sha256"] for row in hidapi["hidapi"]["files"]}
    native_map = _replace(_replace(native_base, first_io["native_delta"]), profile["native_delta"])
    runtime_map = _replace(_replace(runtime_base, first_io["runtime_delta"]), profile["runtime_delta"])
    _base._need(_base._map_sha(native_map) == profile["native_postimage_map_sha256"]
                and _base._map_sha(runtime_map) == profile["runtime_postimage_map_sha256"],
                "cooperative_stop_postmap_pin")
    _base._inventory(stage_root, {"SOURCE_RECEIPT.json"}, "cooperative_stop_stage_inventory",
                     opaque_directories=("source", "runtime"))
    source_root, runtime_root = stage_root / "source", stage_root / "runtime"
    source_map = native_map | {VENDOR_PREFIX + name: pin for name, pin in vendor_map.items()}
    for root, rows in ((source_root, source_map), (runtime_root, runtime_map)):
        sizes = _base._inventory(root, set(rows), "cooperative_stop_inventory")
        _base._need(_base._hash_inventory(root, sizes) == rows, "cooperative_stop_tree_pin")
    receipt_raw = _base._read(stage_root / "SOURCE_RECEIPT.json", 8192)
    _base._need(receipt_raw == _receipt_bytes(profile, vendor_map), "cooperative_stop_receipt")
    identity = _expected_receipt(profile, vendor_map)
    identity = {key: value for key, value in identity.items()
                if key not in {"state", "build", "signing", "payload_execution"}}
    identity["source_receipt_sha256"] = _base._sha(receipt_raw)
    native_overlay = {}
    for name, pin in native_map.items():
        if pin != native_base[name]:
            raw = _base._read(source_root / name)
            _base._need(_base._sha(raw) == pin, "cooperative_stop_overlay")
            native_overlay[name] = raw
    return AuthenticatedSourceStage(identity, runtime_root, runtime_map, native_base,
                                    native_map, vendor_map, native_overlay)


def _receipt_bytes(profile: dict, vendor_map: dict[str, str]) -> bytes:
    return (json.dumps(_expected_receipt(profile, vendor_map), sort_keys=True,
                       separators=(",", ":"), ensure_ascii=True) + "\n").encode("ascii")


def _copy_pinned(origin: Path, target: Path, rows: dict[str, str]) -> None:
    for name, pin in rows.items():
        raw = _base._read(origin / name)
        _base._need(_base._sha(raw) == pin, "cooperative_stop_copy_pin")
        path = target / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(raw)
        path.chmod(0o600)


def stage_sources(first_io_stage: Path, output_parent: Path, backend_root: Path) -> Path:
    """Create the new profile from a verified first-IO stage in private scratch."""
    first_io_stage = _base._root(Path(first_io_stage), private=True)
    output_parent = _base._root(Path(output_parent), private=True)
    backend_root = _base._root(Path(backend_root))
    for root in (first_io_stage, backend_root.parent.parent):
        _base._need(not output_parent.is_relative_to(root) and not root.is_relative_to(output_parent),
                    "cooperative_stop_overlap")
    selected = _base.validate_source_stage(first_io_stage, backend_root)
    profile, patches = _profile_inputs(backend_root)
    entrypoint_pin = profile["runtime_delta"][ENTRYPOINT]["after"]
    entrypoint = _base._read(backend_root / ENTRYPOINT)
    _base._need(_base._sha(entrypoint) == entrypoint_pin, "cooperative_stop_entrypoint")
    stage_root = Path(tempfile.mkdtemp(prefix=PROFILE + ".", dir=output_parent))
    try:
        native_rows = selected.native_map | {
            VENDOR_PREFIX + name: pin for name, pin in selected.vendor_map.items()}
        _copy_pinned(first_io_stage / "source", stage_root / "source", native_rows)
        _copy_pinned(selected.runtime_root, stage_root / "runtime", selected.runtime_map)
        for subdir, name in PATCHES.items():
            try:
                subprocess.run(
                    ["/usr/bin/patch", "-f", "-F", "0", "-p1"], check=True,
                    input=patches[name], cwd=stage_root / subdir,
                    env={"PATH": "/usr/bin:/bin", "LC_ALL": "C"},
                    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=30,
                )
            except (OSError, subprocess.SubprocessError) as error:
                raise SourceStageError("cooperative_stop_patch_application") from error
        (stage_root / "runtime" / ENTRYPOINT).write_bytes(entrypoint)
        receipt = stage_root / "SOURCE_RECEIPT.json"
        receipt.write_bytes(_receipt_bytes(profile, selected.vendor_map))
        receipt.chmod(0o600)
        validate_source_stage(stage_root, backend_root)
        return stage_root
    except BaseException:
        shutil.rmtree(stage_root)
        raise


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--first-io-source-stage", type=Path, required=True)
    parser.add_argument("--output-parent", type=Path, required=True)
    args = parser.parse_args()
    try:
        print(stage_sources(args.first_io_source_stage, args.output_parent, BACKEND))
    except SourceStageError as error:
        parser.exit(1, f"source stage rejected ({error})\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
