# NUT Client Completion Qualification

Date: 2026-10-08. Scope: actual `upsc` binary and synthetic ephemeral loopback
server. No UPS driver, existing NUT server, daemon or USB device was accessed.

## Reproduced Upstream Issue

At upstream revision `1a8369f8688443a500527059167d2f66ca27535f`,
[`list_vars()`](https://github.com/networkupstools/nut/blob/1a8369f8688443a500527059167d2f66ca27535f/clients/upsc.c)
discards the final error result from `upscli_list_next()`. It then closes the
JSON object and the client exits successfully. The library also accepts an
`END LIST` marker without validating the rest of that marker against the query.

The unmodified, locally compiled binary accepted all five invalid cases below
as successful JSON. This is a reproduced behavior of this revision, not an
unverified claim about all stable NUT releases.

| Synthetic server response | Unmodified client | Patched client |
|---|---|---|
| Complete list with matching end marker | Exit 0, accepted | Exit 0, accepted |
| EOF after two variables, no end marker | Exit 0, accepted incorrectly | Exit 1, rejected |
| `ERR DATA-STALE` after two variables | Exit 0, accepted incorrectly | Exit 1, rejected |
| End marker naming a different UPS | Exit 0, accepted incorrectly | Exit 1, rejected |
| Incomplete `END LIST` marker | Exit 0, accepted incorrectly | Exit 1, rejected |
| End marker with an extra argument | Exit 0, accepted incorrectly | Exit 1, rejected |

All six scenarios observed only `LIST VAR fixture` from the client. No
authentication or modifying protocol command was observed in these tests.
This does not prove credential opt-out under every build/configuration.

## Narrow Patch

`backend/nut/nut-upsc-completion.patch` changes only `clients/upsc.c` and
`clients/upsclient.c`: a failed variable-list read terminates with failure,
and the end marker must match the requested list exactly. It preserves
upstream GPL-2.0-or-later licensing, as specified in both source headers;
the application's MIT license does not relicense this patch.

The patch passed `git apply --check` against the pristine pinned source, and
the patched `upsc` plus client library compiled. It is separate from the
experimental USB-driver guards and can be reviewed independently. It has not
been submitted or accepted upstream. Other listing modes and the full NUT
client-library suite are not qualified by these six tests.

The [upstream list container specification](https://github.com/networkupstools/nut/blob/1a8369f8688443a500527059167d2f66ca27535f/docs/net-protocol.txt#L284-L287)
requires the original query on both BEGIN and END markers; the marker check
enforces that existing protocol contract.

## Reproduction

Run from the application checkout with an explicitly built binary/library:

```sh
python3 backend/nut/check_upsc_completion.py \
  --binary /path/to/nut-build/clients/.libs/upsc \
  --libraries /path/to/nut-build/clients/.libs
```

The test owns a fresh loopback port, temporary HOME and short-lived client
process per scenario. It never discovers or connects to an existing service.
It is a bounded synthetic conformance check, not the app's process runner or
a production NUT server. The diagnostic build has TLS disabled; passing this
check does not qualify remote transport or production distribution.

Verified SHA-256 values:

| Artifact | SHA-256 |
|---|---|
| Client patch | `8a92a55bc571f333e1d021ac8144dbe01d3cbac51f8ffd5a91e828748323346d` |
| Patched diagnostic upsc | `0a579d4a15f7a0a4da027cf32c77cf1e48dd7888e9898dd475b36b66a11b5e62` |
| Patched diagnostic libupsclient.7.dylib | `ee0657d4096405102022f61ec246d59de543b191d28eec299047da6f4d9a9e76` |

Binary hashes identify local evidence, not portable or signed release artifacts.

## Swift Adapter Interoperability

The opt-in `UPSCInteropTests.testPatchedUPSCCompletesOnlyWholeSyntheticLists`
also passed all six scenarios through the actual `NUTClient` adapter. It
accepted the complete snapshot and returned typed process failures for each
incomplete or mismatched list. The fixture recorded only the expected read
request. No inherited HOME or DYLD environment was added to production code.

For this test only, a copy of `upsc` was relocated to use an adjacent copy of
`libupsclient.7.dylib` through `@executable_path`, then ad-hoc re-signed and
checked with `codesign --verify --strict`. No system installation, Developer ID
certificate, notarization or change to macOS security policy was involved.
The relocated executable SHA-256 is
`9498d891e68f0f21d349629d10b256385fe98e5defa43d825f6b9fb50e38dad6`.

Run the opt-in suite using explicit paths to this kind of qualified fixture
bundle and a Python interpreter:

```sh
UPS_TEST_UPSC=/path/to/client-fixture-bundle/upsc \
UPS_TEST_UPSC_SHA256="$(shasum -a 256 /path/to/client-fixture-bundle/upsc | cut -d ' ' -f 1)" \
UPS_TEST_PYTHON=/path/to/python3 \
swift test --filter UPSCInteropTests
```

The digest identifies the exact already-qualified executable; computing a hash
does not establish trust in an arbitrary binary. Both interop tests require all
three variables: `UPS_TEST_UPSC`, `UPS_TEST_UPSC_SHA256`, and `UPS_TEST_PYTHON`.
With all three unset, both tests are skipped. A partial or invalid configuration
fails preflight before either test starts its synthetic fixture. Ordinary unit
tests must not discover or connect to an installed NUT service.
An initial test failure was caused by the fixture waiting for 32 startup bytes
when only a port line was sent. The corrected bounded newline handshake plus
fixture watchdog removed that harness error; no production security relaxation
was needed. TLS, real-server authentication, production packaging and actual
UPS compatibility remain outside this synthetic qualification.

## Refresh Qualification: 2026-10-11

`swift test --jobs 2 --filter UPSCInteropTests` passed both opt-in test methods:
two tests, zero failures, independently repeated with the same result. Together
they exercised seven fixture runs per invocation: one
complete response through the runtime reader and six direct-client cases
(complete, truncated list, server error, wrong end marker, short end marker,
and extra end-marker argument). Each fixture bound only `127.0.0.1` on an
ephemeral port. The direct-client cases each issued exactly one `LIST VAR
fixture`; the adapter case allowed only `STARTTLS` and `LIST VAR fixture`.

All UPS data came from synthetic protocol fixtures: on-line status, 73% charge,
231.5 V input, 230.2 V output, 180 W, 220 VA, and an estimated runtime. The
fixture serial sentinel was checked not to appear in the encoded application
snapshot. These values and the serial-filter assertion are test data, not
observations of a physical UPS.

The run used Swift 6.4, Xcode 27.0, target `arm64-apple-macosx27.0.0`, and
Python 3.14.8. No dependency update was performed. The evidence remains limited
to the completion-hardened client and adapter against owned synthetic loopback
fixtures; it does not qualify TLS transport, real-server authentication,
production packaging, or compatibility with an attached UPS.

## Rebuild the test client from the preview.6 source companion

The [preview.6 release](https://github.com/pettipol/ups-monitor-macos/releases/tag/v0.1.0-preview.6) includes `ups-monitor-macos-preview6-complete-source.tar.gz`, SHA-256 `23e6d8e5fd96a367d3adb7da09860867a0f2266204ed6ecc9872f6a3a9eef8c7`. Its complete NUT source tree is based on `73c4502191d025e35122463986a80c676e734b04`. The client patch and Swift tests are in the same archive.

On Apple silicon, set `COMPANION_ARCHIVE` to the absolute path of the downloaded archive. Use Xcode and Python 3, with GNU Autoconf 2.73, Automake 1.19, GNU M4 1.4.21 and Libtool 2.6.2 available to the build. The [toolchain notes](NUT_FEASIBILITY.md) list the pinned sources. Set `M4` and `LIBTOOLIZE` to the GNU M4 and glibtoolize executables and `ACLOCAL_PATH` to the directory containing the Libtool macros. Put the Autoconf and Automake commands on `PATH`.

```sh
set -eu
: "${COMPANION_ARCHIVE:?Set the path to the preview.6 complete source archive}"
: "${M4:?Set the path to GNU M4}" "${LIBTOOLIZE:?Set the path to GNU libtoolize}"
: "${ACLOCAL_PATH:?Set the Libtool aclocal macro directory}"
export M4 LIBTOOLIZE ACLOCAL_PATH
expected=23e6d8e5fd96a367d3adb7da09860867a0f2266204ed6ecc9872f6a3a9eef8c7
actual=$(shasum -a 256 < "$COMPANION_ARCHIVE" | awk '{print $1}')
[ "$actual" = "$expected" ] || { echo "Unexpected source archive digest" >&2; exit 1; }

work=$(mktemp -d "${TMPDIR:-/tmp}/upsc-preview6.XXXXXX")
tar -xzf "$COMPANION_ARCHIVE" -C "$work"
root="$work/ups-monitor-macos-preview6-source-only"
app="$root/app-source"
src="$root/complete-nut-source"
kit="$work/client-bundle"
(cd "$root" && shasum -a 256 -c SHA256SUMS > /dev/null)
mkdir "$work/build" "$kit"

export WITHOUT_NUT_AUGEAS=true
PYTHON=$(python3 -c 'import sys; print(sys.executable)')
export PYTHON
(cd "$src" && patch -F 0 -p1 < "$app/backend/nut/nut-upsc-completion.patch" && ./autogen.sh)
(cd "$work/build" && "$src/configure" --without-all --with-ssl=no --prefix="$work/prefix" && make -C clients upsc)

cp "$work/build/clients/.libs/upsc" "$work/build/clients/.libs/libupsclient.7.dylib" "$kit/"
lib='@executable_path/libupsclient.7.dylib'
install_name_tool -id "$lib" "$kit/libupsclient.7.dylib"
install_name_tool -change "$work/prefix/lib/libupsclient.7.dylib" "$lib" "$kit/upsc"
for file in "$kit/libupsclient.7.dylib" "$kit/upsc"; do
    codesign --force --sign - "$file"
    codesign --verify --strict "$file"
done

python3 "$app/backend/nut/check_upsc_completion.py" --binary "$kit/upsc" --libraries "$kit"
export UPS_TEST_UPSC="$kit/upsc"
UPS_TEST_UPSC_SHA256=$(shasum -a 256 < "$UPS_TEST_UPSC" | awk '{print $1}')
export UPS_TEST_UPSC_SHA256
export UPS_TEST_PYTHON="$PYTHON"
(cd "$app" && swift test --filter UPSCInteropTests)
```

The loopback validator should accept the complete list and reject all five incomplete or inconsistent responses. The Swift filter should run both interoperability tests with zero skips. These tests cover client parsing and mapping into the app's data model. Physical UPS behavior, TLS and connections to a production server require separate checks.
