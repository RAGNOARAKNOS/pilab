#!/usr/bin/env bash
# Save ~/.pilab (logins and Pi backups) and this project's Git history as one dated zip in Dropbox.
#   bash backup/offsite.sh    (Windows Task Scheduler runs this every Sunday)
# Keeps the newest 8. The zip isn't encrypted, so never share the Dropbox folder.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
umask 077
log="$store/backup.log"
say() { # the log comes first: the scheduled task has no window to print to
  local line; line="$(date '+%F %T') offsite $*"
  mkdir -p "$store"; echo "$line" >>"$log"; echo "$line" 2>/dev/null || true
}
tmp=$(mktemp -d)
why="a step failed; run bash backup/offsite.sh to see why"
trap 'rc=$?; rm -rf "$tmp"; [ "$rc" = 0 ] || say "FAILED: $why"' EXIT
fail() { why="$*"; exit 1; }

[ -d "$offsite" ] || fail "$offsite doesn't exist"
name="pilab-$(date +%F).zip"
project=$(cygpath -m "$root"); bundle=$(cygpath -m "$tmp/pilab.bundle") # Windows paths, for Git
git -C "$project" bundle create -q "$bundle" --all
git -C "$project" bundle verify -q "$bundle" >/dev/null || fail "the project's Git bundle is not valid"

# Windows' own tar can write zips; Git Bash's can't. Built here, so Dropbox never sees half a zip.
# Skipped: half-written backups, and the work folder release.sh uses.
wintar=/c/Windows/System32/tar.exe
"$wintar" -a -cf "$(cygpath -m "$tmp/$name")" --exclude '*.part' --exclude '.pilab/release.*' \
  -C "$(cygpath -m "$HOME")" .pilab -C "$(cygpath -m "$tmp")" pilab.bundle
"$wintar" -xOf "$(cygpath -m "$tmp/$name")" >/dev/null || fail "the new zip can't be read back"
"$wintar" -tf "$(cygpath -m "$tmp/$name")" | tr -d '\r' >"$tmp/list"
for need in pilab.bundle .pilab/registry-login .pilab/noip-login; do
  grep -qxF "$need" "$tmp/list" || fail "$need is missing from the zip"
done
for app in $APPS; do grep -q "^\.pilab/backups/$app/.*\.tgz$" "$tmp/list" || fail "no $app backup in the zip"; done
mv -f "$tmp/$name" "$offsite/$name"

# Only looks at files this script named.
ls -1 "$offsite" | grep -E '^pilab-[0-9]{4}-[0-9]{2}-[0-9]{2}\.zip$' | sort -r | tail -n +9 |
  while IFS= read -r old; do rm -f -- "$offsite/$old"; done || true
note=""; [ -z "$(git -C "$project" status --porcelain)" ] || note=" (the project has uncommitted changes, which aren't included)"
say "ok, $name, $(du -h "$offsite/$name" | cut -f1)$note"
