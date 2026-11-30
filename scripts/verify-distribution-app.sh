#!/bin/bash
# Static recipient-side checks for an already extracted UPS Monitor app.
# Never launches or installs the app, contacts UPS hardware, or changes security settings.

set -euo pipefail
umask 077

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

if [[ "$#" -ne 1 ]]; then
  printf 'Usage: bash scripts/verify-distribution-app.sh "/path/to/UPS Monitor.app"\n' >&2
  exit 2
fi

APP_INPUT=$1
[[ "$APP_INPUT" == *.app ]] || fail 'argument must be an extracted .app bundle'
[[ -d "$APP_INPUT" && ! -L "$APP_INPUT" ]] || fail 'app bundle is missing, not a directory, or a symlink'
APP_PARENT=$(cd -P -- "$(dirname -- "$APP_INPUT")" 2>/dev/null && pwd) || fail 'cannot resolve app parent directory'
APP="$APP_PARENT/$(basename -- "$APP_INPUT")"
[[ -d "$APP/Contents" ]] || fail 'app bundle has no Contents directory'

for tool in /usr/bin/codesign /usr/bin/grep /usr/bin/sed /usr/bin/xcrun /usr/sbin/spctl; do
  [[ -x "$tool" ]] || fail 'required Apple verification tools are unavailable'
done

TMP_BASE=${TMPDIR:-/tmp}
TMP_ROOT=$(mktemp -d "${TMP_BASE%/}/ups-monitor-app-check.XXXXXXXX") || fail 'cannot create private temporary directory'
trap 'rm -rf -- "$TMP_ROOT"' EXIT HUP INT TERM

readonly DEVELOPER_ID_REQUIREMENT='anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists'

check_developer_id_runtime() {
  local code_path=$1
  local output_path=$2

  /usr/bin/codesign --display --verbose=4 "$code_path" >"$output_path" 2>&1 || return 1
  /usr/bin/grep -q '^Authority=Developer ID Application:' "$output_path" || return 1
  /usr/bin/grep -Eqi 'CodeDirectory.*flags=.*runtime' "$output_path" || return 1
  /usr/bin/grep -q '^TeamIdentifier=' "$output_path" || return 1
  return 0
}

verify_component() {
  local code_path=$1
  local label=$2
  local metadata_path="$TMP_ROOT/$label.txt"
  local team

  [[ -e "$code_path" && ! -L "$code_path" ]] || fail "required signed component is missing or a symlink: $label"
  check_developer_id_runtime "$code_path" "$metadata_path" || \
    fail "$label is not Developer ID Application with hardened runtime; stopped before notary/Gatekeeper checks"
  /usr/bin/codesign --verify --strict -R="$DEVELOPER_ID_REQUIREMENT" "$code_path" \
    >"$TMP_ROOT/$label-verify.txt" 2>&1 || fail "$label failed strict Developer ID requirement verification"

  team=$(/usr/bin/sed -n 's/^TeamIdentifier=//p' "$metadata_path" | /usr/bin/sed -n '1p')
  [[ "$team" == "$ROOT_TEAM" ]] || fail "$label team identifier differs from the app"
}

# This metadata preflight is local and runs first, so Apple Development,
# ad-hoc, and unsigned bundles stop before signature-chain, notary, or
# Gatekeeper assessment.
check_developer_id_runtime "$APP" "$TMP_ROOT/root.txt" || \
  fail 'root signature is not Developer ID Application with hardened runtime; stopped before notary/Gatekeeper checks'
ROOT_TEAM=$(/usr/bin/sed -n 's/^TeamIdentifier=//p' "$TMP_ROOT/root.txt" | /usr/bin/sed -n '1p')
[[ -n "$ROOT_TEAM" && "$ROOT_TEAM" != 'not set' ]] || fail 'root signature has no Developer ID team identifier'

# Deep strict verification is local. It covers additional nested code for
# which the project has no explicit identity/runtime policy below.
/usr/bin/codesign --verify --deep --strict "$APP" >"$TMP_ROOT/deep-verify.txt" 2>&1 || \
  fail 'deep strict code-signature verification failed'

# Verify the project's four signed code objects explicitly. Deep verification
# above covers any additional nested code without imposing project identity or
# hardened-runtime policy on every third-party library.
verify_component "$APP" 'app'
verify_component "$APP/Contents/PlugIns/UPSMonitorWidget.appex" 'widget'
verify_component "$APP/Contents/Helpers/UPSOperationalHelper.app" 'helper'
verify_component "$APP/Contents/MacOS/apcmicrolink-hidapi-operational" 'reader'

# These checks may consult Apple's services and only run after local identity
# and signature policy checks have passed.
/usr/bin/xcrun stapler validate "$APP" >"$TMP_ROOT/stapler.txt" 2>&1 || \
  fail 'notarization ticket validation failed'
/usr/sbin/spctl --assess --type execute "$APP" >"$TMP_ROOT/gatekeeper.txt" 2>&1 || \
  fail 'Gatekeeper assessment failed'

printf 'PASS: root, widget, helper, and reader signatures verified as Developer ID Application with hardened runtime.\n'
printf 'PASS: nested-code deep verification, stapled ticket, and Gatekeeper assessment passed.\n'
printf 'LIMIT: checks the extracted app only; it does not verify a ZIP digest or run the app.\n'
