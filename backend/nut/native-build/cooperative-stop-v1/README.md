# Cooperative Stop source profile

`cooperative-stop-v1` pairs a native producer with the continuous Python runtime.
It extends an authenticated `first-io-v1` stage with a pinned NUT patch, a pinned
runtime patch and the pinned continuous entrypoint. The historical source profile
and its published inputs are available through their existing recipe.

The app sends its Stop request through the managed helper's control FIFO. In this
profile the helper starts the pinned producer in its own process group with a
private stdin pipe. The producer arms that input only in guarded operational v2
mode, with the marker set in the helper's child environment and stdin verified
as a pipe. The helper keeps the sole write end open and sends no bytes. Closing
the write end lets the producer's stop checks see a persistent hangup through a
nonblocking poll. Process exit also closes the write end.

HIDAPI 0.16.0 on macOS calls `IOHIDDeviceSetReport` synchronously on the caller
thread. Its separate HID thread receives input reports. A normal helper
cancellation sends no SIGTERM to either thread. The driver observes the request
at its existing stop checks. A write that has already started can return before
the next check. A failed or short result remains an I/O failure even if Stop
was requested during the write and the separate cleanup write succeeds.

The existing two-second supervisor grace uses a real monotonic clock. An owned
group that remains after grace is sent SIGKILL and follows the existing bounded
reap, drain, EOF and ownership checks. Startup and progress watchdogs retain their
TERM/KILL path. The child codes and terminal records still govern whether the
helper can report a clean Stop.

## Reconstruct the source pair

Obtain the source stage using the [first-IO recipe](../first-io-v1/README.md).
Set `FIRST_IO_STAGE` to its absolute canonical path and `WORK_PARENT` to an
absolute canonical, owner-private directory outside the checkout and the input
stage.

```sh
python3 -I -S -B backend/nut/cooperative_stop_source.py \
  --first-io-source-stage "$FIRST_IO_STAGE" --output-parent "$WORK_PARENT"
```

The command prints the authenticated candidate source-stage path. Set
`COOPERATIVE_STOP_STAGE` to that path. The stage contains 190 NUT project files,
eight HIDAPI files and nine runtime modules, including the continuous
entrypoint. See the [source notices](NOTICE.md) for the modified source
inventory and licensing.

## Build and stage the matching pair

Use the pinned developer kit, Autotools directory and macOS 27 arm64 build
environment from the [native build recipe](../README.md). Set `HOST_PYTHON`
to its Python 3.15.2 executable and use distinct private output locations.

```sh
"$HOST_PYTHON" -I -S -B backend/nut/build_fresh_hidapi_candidate.py \
  --kit "$DEVELOPER_KIT" --kit-sha256 "$DEVELOPER_KIT_SHA256" \
  --autotools-bin "$AUTOTOOLS_BIN" --developer-dir "$DEVELOPER_DIR" \
  --output-dir "$NATIVE_OUTPUT" \
  --cooperative-stop-source-stage "$COOPERATIVE_STOP_STAGE"
```

Use the frozen helper from the [frozen build recipe](../../../../docs/FROZEN_BUILD_RECIPE.md).
Sign a copy of the audited `PRODUCT` using the
[reader signing steps](../../../../docs/REAL_PREVIEW_PACKAGE.md). Set
`NATIVE_PRODUCER` and `NATIVE_SHA256` to the signed file and its digest.
The stager verifies its signature, removes that signature from a disposable
copy, and compares the result byte for byte with the audited unsigned build.

```sh
"$HOST_PYTHON" -I -S -B backend/nut/stage_frozen_operational_runtime.py \
  --helper-app "$HELPER_APP" \
  --native-producer "$NATIVE_PRODUCER" --native-sha256 "$NATIVE_SHA256" \
  --output-root "$PACKAGE_OUTPUT" \
  --cooperative-stop-source-stage "$COOPERATIVE_STOP_STAGE" \
  --cooperative-native-build "$NATIVE_OUTPUT"
```

## Synthetic verification

```sh
python3 -I -S -B backend/nut/test_cooperative_stop_profile.py \
  --source-stage "$COOPERATIVE_STOP_STAGE" -v
```

The test links the pinned native adapter and shared state machine with synthetic
HID symbols and the producer's verbatim pipe observer and signal handlers. A
barrier inside the fake `hid_write()` returns 64, 63 or -1 after observing the
pipe hangup. The replay also exercises cancellation before HID, a stuck write,
both watchdogs, signal escalation and EOF. Physical USB and IOKit behavior
remains unverified by this replay.
