#!/usr/bin/env bash
# Keeps replaced Mac apps for going back. Sourced by build-macapp.sh, never run.
PF_PREVIOUS_APPS="${PF_PREVIOUS_APPS:-$HOME/.personal-flow/previous-apps}"

# Usage: pf_keep_previous <app> -> copies it to "Personal Flow <version> build <build>.app", prints the path
# and keeps it with the three highest others. Only names of that shape, with or without a build, are removed.
pf_keep_previous() {
  local app="$1" version build kept partial old
  version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")" || return 1
  [[ "$version" =~ ^[0-9]+(\.[0-9]+)*$ ]] || return 1
  build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$app/Contents/Info.plist")" || return 1
  [[ "$build" =~ ^[0-9]+$ ]] || return 1
  kept="$PF_PREVIOUS_APPS/Personal Flow $version build $build.app"
  partial="$PF_PREVIOUS_APPS/.incoming-$$.app"
  mkdir -p "$PF_PREVIOUS_APPS" || return 1
  # ditto keeps signatures and links. The older copy goes only after the new one is complete.
  if ! ditto "$app" "$partial"; then rm -rf "$partial"; return 1; fi
  rm -rf "$kept"
  mv "$partial" "$kept" || return 1
  echo "Previous version kept: $kept"
  # The copy just made always stays, even when it is older than the others.
  { ls "$PF_PREVIOUS_APPS" | grep -E '^Personal Flow [0-9]+(\.[0-9]+)*( build [0-9]+)?\.app$' \
    | grep -vxF "${kept##*/}" || true; } | sort -rV | tail -n +4 | while IFS= read -r old; do
    rm -rf "${PF_PREVIOUS_APPS:?}/$old"
    echo "Removed older copy: $old"
  done
}
