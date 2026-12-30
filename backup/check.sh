#!/usr/bin/env bash
# Warn if an app has no backup from the last 2 days. Run at session start by drift/check.sh.
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
for app in $APPS; do
  f=$(newest "$app")
  if [ -z "$f" ]; then echo "[backup] $app has never been backed up. Run: bash backup/backup.sh"
  elif [ -z "$(find "$f" -mtime -2)" ]; then echo "[backup] $app was last backed up on $(date -r "$f" +%F). See ~/.pilab/backups/backup.log"
  fi
done
exit 0
