#!/usr/bin/env bash
# Decode a .mobileprovision and print the facts the gates are judged on.
#
# A provisioning profile is a CMS-signed plist; `security cms -D` unwraps it. This is the
# only honest way to answer two questions:
#   - did Apple actually grant the App Groups entitlement?   (Phase 0B hard gate)
#   - when does the profile really expire?                   (Phase 0B 7-day reset proof,
#                                                             Phase 5 re-sign automation)
# Never trust Xcode's UI for either — the profile is the truth.
#
# Usage: scripts/decode-profile.sh [--summary] <path to .mobileprovision | path to .app or .appex>
set -euo pipefail

summary=0
if [[ "${1:-}" == "--summary" ]]; then
  summary=1
  shift
fi
target="${1:-}"
if [[ -z "$target" ]]; then
  echo "usage: $0 [--summary] <file.mobileprovision | Foo.app | Foo.appex>" >&2
  exit 2
fi

# Accept a built bundle and find the profile inside it.
if [[ -d "$target" ]]; then
  embedded="$target/embedded.mobileprovision"
  if [[ ! -f "$embedded" ]]; then
    echo "no embedded.mobileprovision inside $target" >&2
    echo "(a simulator build has none — this check only means anything for a device build)" >&2
    exit 3
  fi
  target="$embedded"
fi

plist="$(mktemp -t pf-profile)"
trap 'rm -f "$plist"' EXIT
security cms -D -i "$target" > "$plist" 2>/dev/null

get() { /usr/libexec/PlistBuddy -c "Print :$1" "$plist" 2>/dev/null || echo "-"; }

echo "profile:       $target"
echo "name:          $(get Name)"
echo "app id name:   $(get AppIDName)"
echo "team:          $(get TeamIdentifier:0) ($(get TeamName))"
echo "application-identifier: $(get 'Entitlements:application-identifier')"
echo "created:       $(get CreationDate)"
echo "expires:       $(get ExpirationDate)"
echo "ttl days:      $(get TimeToLive)"

keychain_groups="$(/usr/libexec/PlistBuddy -c "Print :Entitlements:keychain-access-groups" "$plist" 2>/dev/null \
  | tr '\n' ' ' | sed -E 's/[[:space:]]+/ /g; s/^ //; s/ $//' || true)"
if [[ -n "$keychain_groups" ]]; then
  echo "keychain groups: $keychain_groups"
else
  echo "keychain groups: -"
fi

devices="$(/usr/libexec/PlistBuddy -c "Print :ProvisionedDevices" "$plist" 2>/dev/null | grep -cE '^\s+[0-9A-Fa-f]' || true)"
echo "devices:       ${devices:-0}"

echo
echo "--- App Groups (the hard gate) ---"
if /usr/libexec/PlistBuddy -c "Print :Entitlements:com.apple.security.application-groups" "$plist" >/dev/null 2>&1; then
  /usr/libexec/PlistBuddy -c "Print :Entitlements:com.apple.security.application-groups" "$plist" \
    | sed -e 's/^/  /'
  echo "  VERDICT: GRANTED"
else
  echo "  (no com.apple.security.application-groups key in the profile's entitlements)"
  echo "  VERDICT: NOT GRANTED"
fi

if [[ "$summary" -eq 1 ]]; then
  exit 0
fi

echo
echo "--- all entitlements ---"
/usr/libexec/PlistBuddy -c "Print :Entitlements" "$plist"
