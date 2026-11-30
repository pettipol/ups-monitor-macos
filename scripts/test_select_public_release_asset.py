"""Offline synthetic release metadata; no GitHub request or binary download."""
import copy
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import unittest

spec = importlib.util.spec_from_file_location('selector', Path(__file__).with_name('select-public-release-asset.py'))
selector = importlib.util.module_from_spec(spec)
spec.loader.exec_module(selector)
TAG = 'v0.1.0-preview.4'
NAME = 'UPS-Monitor-0.1.0-preview.4-macOS-arm64.dmg'


class AssetSelectionTests(unittest.TestCase):
    def setUp(self):
        self.release = {'tag_name': TAG, 'draft': False, 'assets': [
            {'name': NAME, 'state': 'uploaded', 'id': 42, 'size': 12345678}]}

    def selected(self, release=None):
        return selector.select_asset_id(self.release if release is None else release, TAG, NAME)

    def test_single_dmg(self):
        self.assertEqual(self.selected(), 42)

    def test_isolated_cli_emits_only_valid_id_or_generic_failure(self):
        command = [sys.executable, '-I', '-S', '-B', str(Path(__file__).with_name('select-public-release-asset.py'))]
        environment = dict(os.environ, RELEASE_TAG=TAG, ASSET=NAME, RELEASE_JSON=json.dumps(self.release))
        result = subprocess.run(command, env=environment, capture_output=True, text=True, timeout=10)
        self.assertEqual((result.returncode, result.stdout, result.stderr), (0, '42\n', ''))
        environment['RELEASE_JSON'] = '{private invalid response'
        result = subprocess.run(command, env=environment, capture_output=True, text=True, timeout=10)
        self.assertEqual(result.returncode, 1)
        self.assertEqual(result.stdout, '')
        self.assertEqual(result.stderr, 'FAIL: public release asset selection failed.\n')

    def test_modeled_actual_companion_names_are_accepted(self):
        release = json.loads((Path(__file__).parent / 'fixtures/distributed-release-preview4.json').read_text())
        self.assertEqual(self.selected(release), 42)
        self.assertEqual(len(release['assets']), 5)

    def test_zero_and_duplicate_fixed_names_are_rejected(self):
        self.release['assets'] = []
        with self.assertRaises(ValueError): self.selected()
        asset = {'name': NAME, 'state': 'uploaded', 'id': 42, 'size': 1}
        self.release['assets'] = [asset, dict(asset, id=43)]
        with self.assertRaises(ValueError): self.selected()
        self.release['assets'][1]['state'] = 'new'
        with self.assertRaises(ValueError): self.selected()

    def test_draft_missing_and_nonboolean_published_flags_rejected(self):
        for value in [True, None, 0, 'false']:
            with self.subTest(value=value):
                self.release['draft'] = value
                with self.assertRaises(ValueError): self.selected()
        del self.release['draft']
        with self.assertRaises(ValueError): self.selected()

    def test_wrong_state_rejected(self):
        for value in ['new', 'starter', '', None, True]:
            with self.subTest(value=value):
                self.release['assets'][0]['state'] = value
                with self.assertRaises(ValueError): self.selected()

    def test_size_and_id_types_and_bounds(self):
        for field, invalid in [('size', [0, -1, 2000000001, True, 1.0, '1', None]),
                               ('id', [0, -1, 2**63, True, 1.0, '42', None])]:
            for value in invalid:
                with self.subTest(field=field, value=value):
                    release = copy.deepcopy(self.release)
                    release['assets'][0][field] = value
                    with self.assertRaises(ValueError): self.selected(release)
            release = copy.deepcopy(self.release)
            del release['assets'][0][field]
            with self.assertRaises(ValueError): self.selected(release)
        self.release['assets'][0].update(size=2000000000, id=2**63-1)
        self.assertEqual(self.selected(), 2**63-1)

    def test_tag_and_schema_mismatch_rejected(self):
        for release in [None, [], {}, dict(self.release, tag_name='v0.1.0-preview.5'),
                        dict(self.release, assets=None), dict(self.release, assets=[None])]:
            with self.subTest(release=release):
                with self.assertRaises(ValueError): selector.select_asset_id(release, TAG, NAME)


if __name__ == '__main__':
    unittest.main()
