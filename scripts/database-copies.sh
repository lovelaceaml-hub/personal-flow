#!/usr/bin/env bash
# Copies the library before an install and clears old copies. Sourced by build-macapp.sh, never run.
# The copies hold dictated text, so they stay private and few: the last two, none older than 30 days.
PF_DATABASE="${PF_DATABASE:-$HOME/.personal-flow/personal-flow.db}"
PF_DATABASE_COPIES="${PF_DATABASE_COPIES:-$HOME/.personal-flow/backups}"

# Usage: pf_copy_database <label> -> writes before-mac-<label>-<time>.db, checks it and removes older ones.
# Only names of that shape are removed, and nothing is removed unless the new copy is good.
pf_copy_database() {
  local label="$1" copy partial old
  [[ "$label" =~ ^[0-9A-Za-z.-]+$ ]] || return 1
  if [ ! -f "$PF_DATABASE" ]; then echo "No library to copy yet."; return 0; fi
  mkdir -p "$PF_DATABASE_COPIES" || return 1
  chmod 700 "$PF_DATABASE_COPIES" || return 1
  copy="$PF_DATABASE_COPIES/before-mac-$label-$(date +%Y%m%d-%H%M%S).db"
  partial="$PF_DATABASE_COPIES/.incoming-$$.db"
  # One plain file, without the side files of a live database. The original is only read.
  if ! (umask 077 && sqlite3 "$PF_DATABASE" ".timeout 5000" ".backup '$partial'") ||
     [ "$(sqlite3 "$partial" 'pragma journal_mode=delete; pragma integrity_check;')" != $'delete\nok' ] ||
     ! mv "$partial" "$copy"; then
    rm -f "$partial" "$partial-wal" "$partial-shm" "$partial-journal"
    return 1
  fi
  rm -f "$partial-wal" "$partial-shm"
  echo "Library copied: $copy"
  {
    ls -t "$PF_DATABASE_COPIES" | { grep -E '^before-mac-.*\.db$' | grep -vxF "${copy##*/}" || true; } | tail -n +2
    find "$PF_DATABASE_COPIES" -maxdepth 1 -name 'before-mac-*.db' -mmin +43200 | sed 's|.*/||'
  } | sort -u | while IFS= read -r old; do
    rm -f "${PF_DATABASE_COPIES:?}/$old" "$PF_DATABASE_COPIES/$old-wal" "$PF_DATABASE_COPIES/$old-shm"
    echo "Removed older copy: $old"
  done
}
