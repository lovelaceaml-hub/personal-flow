#!/bin/bash
# Add an iPhone in the family and install Personal Flow on it: add-family-phone.sh NAME
# Connect the iPhone with a cable and unlock it first. NAME stays in ~/.personal-flow/phones.json on this Mac.
#
# add-family-phone.sh --move NAME does it for the phone that had a family app of its own. The app goes over that one under
# the same ids, so its library and connection stay. No other phone is touched.
#
# add-family-phone.sh --remove ID takes a phone off the list, so that it gets no more updates.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
STATUS_DIR="$HOME/.personal-flow"
OLD="$HOME/Library/Application Support/Personal Flow Family Renewal"
decide() { python3 -B "$ROOT/scripts/iphone_signing.py" "$@"; }
if [ "${1:-}" = "--remove" ] && [ "$#" = 2 ]; then
  decide remove-phone "$STATUS_DIR/phones.json" "$2"
  exit
fi
MOVE=
if [ "${1:-}" = "--move" ]; then MOVE=1; shift; fi
if [ "$#" != 1 ] || [ -z "$1" ] || [ "${1#--}" != "$1" ]; then
  echo "Usage: $0 [--move] NAME | --remove ID" >&2
  exit 2
fi

umask 077
if [ -n "$MOVE" ]; then
  # The newest copy of the earlier app is the one its renewal used.
  build="$(python3 -c 'import json,sys; print(int(json.load(open(sys.argv[1]))["build"]))' "$OLD/iphone-signing-status.json")" || {
    echo "The earlier family app left no receipt on this Mac." >&2
    exit 1
  }
  ID="$(decide move-phone "$STATUS_DIR/phones.json" "$STATUS_DIR/iphone-signing-status.json" \
    "$OLD/iphone-signing-status.json" "$OLD/Source-$build/ios/Config/Shared.xcconfig" "$1")"
else
  DEVICES="$(mktemp -t pf-iphone-devices)"
  trap 'rm -f "$DEVICES"' EXIT
  xcrun devicectl list devices --timeout 20 --json-output "$DEVICES" >/dev/null
  TEAM="$(awk '$1 == "DEVELOPMENT_TEAM" {print $3}' "$ROOT/ios/Config/Shared.xcconfig")"
  ID="$(decide add-phone "$STATUS_DIR/phones.json" "$STATUS_DIR/iphone-signing-status.json" \
    "$OLD/iphone-signing-status.json" "$DEVICES" "$TEAM" "$1")"
fi
status=0
PF_PHONE="$ID" /bin/bash "$ROOT/scripts/resign-iphone.sh" --force || status=$?
# The Mac app reads this line to show the code for the right person.
echo "Family phone $ID"
exit "$status"
