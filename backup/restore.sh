#!/usr/bin/env bash
# Put an app's data back from a backup in ~/.pilab/backups.
#   bash backup/restore.sh humbugs --test           try the newest backup in a temporary namespace
#   bash backup/restore.sh humbugs                  REPLACE the live data with the newest backup
#   bash backup/restore.sh humbugs [--test] <file>  use a particular backup
# On a rebuilt Pi, apply the app first, so that its storage exists.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
app="${1:?Usage: restore.sh <app> [--test] [file]}"; shift
owner_of "$app" >/dev/null || { echo "No backup is set up for: $app"; exit 1; }
test=0; [ "${1:-}" = "--test" ] && { test=1; shift; }
file="${1:-$(newest "$app")}"
[ -s "$file" ] || { echo "No backup found for $app"; exit 1; }
tar -tzf "$file" >/dev/null
echo "Backup: $file"
manifest="$root/apps/$app/$app.yaml"
part() { tr -d '\r' <"$manifest" | awk -v kind="$1" 'BEGIN{RS="\n---\n"} $0 ~ "(^|\n)kind: " kind "(\n|$)" {print; print "---"}'; }

load() { # namespace: put the files into its storage, keeping the old ones until it works
  start_pod "$1" restore 0 0 "CHOWN, DAC_OVERRIDE, FOWNER"
  k "-n $1 exec -i restore -- sh -c 'cat >/out/backup.tgz'" <"$file"
  k "-n $1 exec -i restore -- bash -s" <<'P'
set -euo pipefail
cd /src; old=.before-restore
[ ! -e "$old" ] || { echo "$old from an earlier failed restore is still there; look at it first" >&2; exit 1; }
gzip -t /out/backup.tgz
mkdir "$old"
find . -mindepth 1 -maxdepth 1 ! -name "$old" -exec mv -t "$old" {} +
undo() { find . -mindepth 1 -maxdepth 1 ! -name "$old" -exec rm -rf {} +; find "$old" -mindepth 1 -maxdepth 1 -exec mv -t . {} +; rmdir "$old"; echo "Restore failed; the old data is back in place" >&2; }
trap undo ERR
tar -xpzf /out/backup.tgz -C /src
# Checked on copies, so that root leaves no files of its own beside the real databases.
find . -path "./$old" -prune -o -type f \( -name '*.db' -o -name '*.sqlite' \) -print >/out/dbs
[ -s /out/dbs ]
while IFS= read -r db; do
  cp "$db" /out/check.db
  result=$(sqlite3 /out/check.db 'PRAGMA integrity_check')
  [ "$result" = ok ]
  echo "  $db is sound: $(sqlite3 /out/check.db "select count(*) from sqlite_master where type='table'") tables"
done </out/dbs
trap - ERR
rm -rf "$old"
P
  k "-n $1 delete pod restore --wait" >/dev/null
}

if [ "$test" = 1 ]; then
  ns="restore-test-$app"
  k "get namespace $ns" >/dev/null 2>&1 && { echo "Namespace $ns already exists; is another test running?"; exit 1; }
  trap 'k "delete namespace $ns --wait=false" >/dev/null 2>&1; echo "Temporary namespace removed"' EXIT
  # The network policy stops the copy contacting anything, such as sending Uptime Kuma alerts.
  { printf 'apiVersion: v1\nkind: Namespace\nmetadata: {name: %s}\n---\n' "$ns"
    printf 'apiVersion: networking.k8s.io/v1\nkind: NetworkPolicy\nmetadata: {name: no-outgoing, namespace: %s}\nspec: {podSelector: {}, policyTypes: [Egress]}\n---\n' "$ns"
    part PersistentVolumeClaim | sed "s/namespace: $app\$/namespace: $ns/"; } | k "apply -f -" >/dev/null
  load "$ns"
  part Deployment | sed "s/namespace: $app\$/namespace: $ns/" | k "apply -f -" >/dev/null
  k "-n $ns rollout status deployment/$app --timeout=300s" >/dev/null
  echo "Test passed: $app started from this backup"
  exit
fi

[ -t 0 ] || { echo "Run this in your own terminal, so it can ask first."; exit 1; }
echo "This REPLACES all live data for $app. Anything newer than the backup is lost."
read -rp "Type $app to go ahead: " answer
[ "$answer" = "$app" ] || { echo "Nothing changed."; exit 1; }
cron=$(k "-n $app get cronjob -o name")
resume() {
  for c in $cron; do k "-n $app patch $c -p '{\"spec\":{\"suspend\":false}}'" >/dev/null; done
  k "-n $app scale deployment/$app --replicas=1" >/dev/null
}
trap 'stop_pod "$app" restore; resume' EXIT
for c in $cron; do k "-n $app patch $c -p '{\"spec\":{\"suspend\":true}}'" >/dev/null; done
k "-n $app scale deployment/$app --replicas=0" >/dev/null
echo "Waiting for $app to stop..."
for i in $(seq 60); do
  running=$(k "-n $app get pods --field-selector=status.phase!=Succeeded,status.phase!=Failed -o name")
  [ -z "$running" ] && break
  [ "$i" = 60 ] && { echo "Still running, nothing changed: $running"; exit 1; }
  sleep 5
done
load "$app"
resume; trap - EXIT
k "-n $app rollout status deployment/$app --timeout=300s"
echo "Restored $app"
