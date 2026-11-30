#!/usr/bin/env python3
"""Select one uploaded fixed-name asset from a published release; never download."""
import json
import os
import sys
from typing import Any


def select_asset_id(release: Any, tag: str, name: str) -> int:
    """Allow companion assets while strictly validating the selected DMG metadata."""
    if not isinstance(release, dict) or release.get('tag_name') != tag:
        raise ValueError('release tag mismatch')
    if release.get('draft') is not False:
        raise ValueError('published release required; draft needs the acceptance URL')
    assets = release.get('assets')
    if not isinstance(assets, list) or not all(isinstance(asset, dict) for asset in assets):
        raise ValueError('invalid release asset list')
    matches = [asset for asset in assets if asset.get('name') == name]
    if len(matches) != 1 or matches[0].get('state') != 'uploaded':
        raise ValueError('release must contain exactly one uploaded fixed-name DMG')
    selected = matches[0]
    size = selected.get('size')
    asset_id = selected.get('id')
    # bool is an int subclass: explicitly reject booleans and numeric strings.
    if type(size) is not int or not 0 < size <= 2_000_000_000:
        raise ValueError('DMG size is outside the permitted range')
    if type(asset_id) is not int or not 0 < asset_id <= 9_223_372_036_854_775_807:
        raise ValueError('invalid DMG asset id')
    return asset_id


def main() -> int:
    try:
        result = select_asset_id(json.loads(os.environ['RELEASE_JSON']),
                                 os.environ['RELEASE_TAG'], os.environ['ASSET'])
    except (ValueError, KeyError):
        # No release JSON, URLs, credentials or response body in diagnostics.
        print('FAIL: public release asset selection failed.', file=sys.stderr)
        return 1
    print(result)
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
