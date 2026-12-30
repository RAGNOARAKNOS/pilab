#!/usr/bin/env bash
# Warn about overdue backups: 2 days for an app, 9 days for the zip in Dropbox.
# Run at session start by drift/check.sh.
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
for app in $APPS; do
  f=$(newest "$app")
  if [ -z "$f" ]; then echo "[backup] $app has never been backed up. Run: bash backup/backup.sh"
  elif [ -z "$(find "$f" -mtime -2)" ]; then echo "[backup] $app was last backed up on $(date -r "$f" +%F). See ~/.pilab/backups/backup.log"
  fi
done
f=$(ls -1 "$offsite"/pilab-????-??-??.zip 2>/dev/null | sort | tail -n 1)
if [ -z "$f" ]; then echo "[backup] There is no zip in $offsite. Run: bash backup/offsite.sh"
elif [ -z "$(find "$f" -mtime -9)" ]; then echo "[backup] The newest zip in Dropbox is $(basename "$f"). See ~/.pilab/backups/backup.log"
fi
exit 0
