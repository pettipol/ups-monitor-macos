# Cooperative Stop source notices

The cooperative Stop changes are dated 2026-11-30.

- The native patch modifies the NUT-derived `drivers/main.c` under
  GPL-2.0-or-later. It admits a private inherited pipe in guarded operational
  v2 mode and observes write-end closure at the producer's existing stop
  checks. The upstream copyright and license notices are preserved.
- The runtime patch modifies `operational_capture.py` and
  `process_deadline.py`, which retain the project MIT license. These
  modules opt into the anonymous pipe and keep the bounded process-group
  cleanup path. This profile selects the existing MIT
  `managed_operational_entrypoint.py` at its pinned continuous hash.

The [first-IO source notices](../first-io-v1/NOTICE.md) record the earlier NUT
and project runtime deltas. HIDAPI 0.16.0 uses the [existing vendor notices](../hidapi-0.16/)
and the pinned eight-file vendor inventory.
