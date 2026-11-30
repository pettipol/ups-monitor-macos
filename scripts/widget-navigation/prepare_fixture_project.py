#!/usr/bin/env python3
"""Copy the minimal source tree and assign distinct synthetic app/widget IDs."""

from __future__ import annotations

import argparse
from pathlib import Path
import re
import shutil
import sys


ROOT_ITEMS = ("Package.swift", "Sources", "Tests", "App", "Widget", "UPSMonitor.xcodeproj")


def prepare(source_root: Path, output_root: Path, bundle_id: str) -> None:
    if not re.fullmatch(r"[A-Za-z0-9]+(?:[.-][A-Za-z0-9]+)*\.synthetic", bundle_id):
        raise ValueError("app bundle ID must end in .synthetic")
    source = source_root.expanduser().resolve(strict=True)
    output = output_root.expanduser().absolute()
    if output.exists():
        raise ValueError("output directory already exists; choose a fresh temporary path")
    if output == source or source in output.parents or output in source.parents:
        raise ValueError("source and output directories must be separate")

    output.mkdir(parents=True, mode=0o700)
    try:
        for item in ROOT_ITEMS:
            path = source / item
            if not path.exists():
                raise ValueError(f"required source input is missing: {item}")
            destination = output / item
            if path.is_dir():
                shutil.copytree(path, destination, symlinks=True)
            else:
                shutil.copy2(path, destination)

        project_file = output / "UPSMonitor.xcodeproj" / "project.pbxproj"
        project_text = project_file.read_text(encoding="utf-8")
        app_id = bundle_id
        widget_id = f"{bundle_id}.widget"
        counts = {"App": 0, "Widget": 0}
        rewritten: list[str] = []
        for line in project_text.splitlines(keepends=True):
            if "PRODUCT_BUNDLE_IDENTIFIER =" not in line:
                rewritten.append(line)
                continue
            if "INFOPLIST_FILE = App/Info.plist;" in line:
                line, count = re.subn(r"PRODUCT_BUNDLE_IDENTIFIER = [^;]+;",
                                      f"PRODUCT_BUNDLE_IDENTIFIER = {app_id};", line)
                counts["App"] += count
            elif "INFOPLIST_FILE = Widget/Info.plist;" in line:
                line, count = re.subn(r"PRODUCT_BUNDLE_IDENTIFIER = [^;]+;",
                                      f"PRODUCT_BUNDLE_IDENTIFIER = {widget_id};", line)
                counts["Widget"] += count
            rewritten.append(line)
        if counts != {"App": 4, "Widget": 4}:
            raise ValueError(f"expected four app and four widget build settings; found {counts}")
        project_file.write_text("".join(rewritten), encoding="utf-8")
        print(f"Prepared isolated synthetic source copy ({app_id} / {widget_id}).")
    except Exception:
        shutil.rmtree(output, ignore_errors=True)
        raise


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-root", required=True, help="checkout containing Package.swift")
    parser.add_argument("--output-root", required=True, help="new isolated temporary source directory")
    parser.add_argument("--bundle-id", required=True, help="synthetic app ID ending in .synthetic")
    args = parser.parse_args()
    try:
        prepare(Path(args.source_root), Path(args.output_root), args.bundle_id)
    except (OSError, ValueError) as exc:
        print(f"FAIL: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
