#!/usr/bin/env bash
# Remove a finished linked worktree together with its build folder under /tmp/pf-swiftpm.
#
#   clean-worktree.sh PATH                 remove the worktree, then its build folder
#   clean-worktree.sh --build-folder PATH  remove only the build folder and keep the checkout
#   clean-worktree.sh --list               show each build folder and the checkout it belongs to
#
# It stops for unsaved changes, ignored files that may matter (keys, recordings, databases), commits that are
# on no remote branch, and running builds. Branches stay.
# Folder names are one-way checksums, so --list only reports folders it cannot match. Look before removing one.
set -euo pipefail

BUILDS="${PF_BUILDS_ROOT:-/tmp/pf-swiftpm}"
usage() { sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }
stop() { echo "$1" >&2; exit 1; }
# The same rule as swift-scratch.sh.
folder_for() { local sum; sum="$(printf '%s' "$1" | cksum)"; printf '%s/%s' "$BUILDS" "${sum%% *}"; }

mode=worktree
case "${1:-}" in
  --list) [ "$#" -eq 1 ] || usage; mode=list ;;
  --build-folder) [ "$#" -eq 2 ] || usage; mode=folder; shift ;;
  ""|-*) usage ;;
  *) [ "$#" -eq 1 ] || usage ;;
esac

if [ "$mode" = list ]; then
  checkouts="$(git worktree list --porcelain | sed -n 's/^worktree //p')"
  for folder in "$BUILDS"/*/; do
    [ -d "$folder" ] || continue
    folder="${folder%/}"
    owner="no checkout of this repository"
    while IFS= read -r checkout; do
      if [ "$(folder_for "$checkout")" = "$folder" ]; then owner="$checkout"; fi
    done <<<"$checkouts"
    printf '%s KB\t%s\t%s\n' "$(du -sk "$folder" | cut -f1)" "$folder" "$owner"
  done
  exit 0
fi

[ -d "$1" ] || stop "No such folder: $1"
checkout="$(cd "$1" && pwd -P)"
[ "$(git -C "$checkout" rev-parse --show-toplevel 2>/dev/null)" = "$checkout" ] || stop "Not the top of a checkout: $checkout"
folder="$(folder_for "$checkout")"
if pgrep -f -- "$folder/" >/dev/null 2>&1; then stop "A build is using $folder. Nothing was removed."; fi
# The iPhone build works from the checkout's project and keeps its files elsewhere.
if pgrep -f -- "$checkout/ios/PersonalFlow.xcodeproj" >/dev/null 2>&1; then stop "An iPhone build is using $checkout. Nothing was removed."; fi

if [ "$mode" = worktree ]; then
  main="$(git -C "$checkout" worktree list --porcelain | sed -n '1s/^worktree //p')"
  [ "$checkout" != "$main" ] || stop "This is the main checkout. Nothing was removed."
  [ -z "$(git -C "$checkout" status --porcelain)" ] || stop "Unsaved changes in $checkout. Nothing was removed."
  ignored="$(git -C "$checkout" status --porcelain --ignored | sed -n 's/^!! //p' \
    | grep -Ev '(^|/)(\.DS_Store|__pycache__/|xcuserdata/|\.build/|\.swiftpm/|[^/]*\.pyc)$' || true)"
  [ -z "$ignored" ] || stop "Files Git ignores would be lost. Move or delete them first:
$ignored"
  [ -n "$(git -C "$checkout" branch -r --contains HEAD)" ] || stop "The last commit is on no remote branch. Nothing was removed."
  git -C "$main" worktree remove "$checkout"
  echo "Removed worktree: $checkout"
fi
if [ -d "$folder" ]; then
  rm -rf "$folder"
  echo "Removed build folder: $folder"
else
  echo "No build folder at $folder"
fi
