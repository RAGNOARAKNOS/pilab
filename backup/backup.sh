#!/usr/bin/env bash
# Copy each app's data from the Pi to ~/.pilab/backups on this PC. The apps keep running.
#   bash backup/backup.sh          all apps (Windows Task Scheduler runs this daily)
#   bash backup/backup.sh humbugs  one app
# Keeps the newest backup from each of the last 7 days, and from each of the last 4 weeks.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
umask 077
mkdir -p "$store"
log="$store/backup.log"
say() { # the log comes first: the scheduled task has no window to print to
  local line; line="$(date '+%F %T') $*"
  echo "$line" >>"$log"; echo "$line" 2>/dev/null || true
}

backup() ( # one app, in a subshell so its cleanup always runs
  set -e
  app="$1"; read -r uid gid < <(owner_of "$app")
  dir="$store/$app"; mkdir -p "$dir"
  file="$dir/$app-$(date +%Y-%m-%d_%H%M%S).tgz"
  trap 'rm -f "$file.part"; stop_pod "$app" backup || true' EXIT
  start_pod "$app" backup "$uid" "$gid" ""
  # Databases are copied with SQLite's own backup command, because copying a live
  # database file can give a broken copy. Everything else is copied as it is.
  sum=$(k "-n $app exec -i backup -- bash -s" <<'P'
set -euo pipefail
cd /src
mapfile -t dbs < <(find . -path ./.before-restore -prune -o -type f \( -name '*.db' -o -name '*.sqlite' \) -print)
[ "${#dbs[@]}" -gt 0 ] || { echo "no database found" >&2; exit 1; }
for db in "${dbs[@]}"; do
  mkdir -p "/out/db/$(dirname "$db")"
  sqlite3 "$db" ".timeout 20000" ".backup '/out/db/$db'"
  [ "$(sqlite3 "/out/db/$db" 'PRAGMA integrity_check')" = ok ] || { echo "$db failed its check" >&2; exit 1; }
done
tar -cf /out/backup.tar --exclude=./.before-restore --exclude='./data/logs/*' \
  --exclude='*.db' --exclude='*.sqlite' --exclude='*-wal' --exclude='*-shm' --exclude='*-journal' \
  -C /src .
# Added separately, because the excludes above would also skip these copies.
tar -rf /out/backup.tar -C /out/db "${dbs[@]}"
gzip /out/backup.tar && mv /out/backup.tar.gz /out/backup.tgz
tar -tzf /out/backup.tgz >/out/list
for db in "${dbs[@]}"; do grep -qxF -- "$db" /out/list || { echo "$db is missing from the backup" >&2; exit 1; }; done
sha256sum /out/backup.tgz | cut -d' ' -f1
P
  )
  k "-n $app exec backup -- cat /out/backup.tgz" >"$file.part"
  [ -n "$sum" ] && [ "$(sha256sum <"$file.part" | cut -d' ' -f1)" = "$sum" ] || { echo "the copy doesn't match the original" >&2; exit 1; }
  tar -tzf "$file.part" >/dev/null
  mv "$file.part" "$file"
)

prune() { # only looks at files this script named
  local f day week days=" " weeks=" " nd=0 nw=0 keep
  while IFS= read -r f; do
    day=$(basename "$f" | sed -nE "s/^$1-([0-9]{4}-[0-9]{2}-[0-9]{2})_[0-9]{6}\.tgz$/\1/p")
    [ -n "$day" ] || continue
    week=$(date -d "$day" +%G-%V); keep=0
    if [[ "$days" != *" $day "* ]]; then
      days+="$day "; nd=$((nd + 1)); [ "$nd" -le 7 ] && keep=1
      if [[ "$weeks" != *" $week "* ]]; then weeks+="$week "; nw=$((nw + 1)); [ "$nw" -le 4 ] && keep=1; fi
    fi
    [ "$keep" = 1 ] || rm -f -- "$f"
  done < <(ls -1 "$store/$1/$1"-*.tgz 2>/dev/null | sort -r)
}

run() {
  local app="$1" err rc
  err=$(backup "$app" 2>&1); rc=$? # not "if err=...": that would turn off set -e inside backup
  if [ "$rc" = 0 ]; then
    prune "$app"
    say "$app ok, $(du -h "$(newest "$app")" | cut -f1)"
  else
    say "$app FAILED: $(tail -n 3 <<<"${err:-a step failed, perhaps a lost connection}" | tr '\n' ' ')"
    return 1
  fi
}

apps="${1:-$APPS}"
for app in $apps; do owner_of "$app" >/dev/null || { echo "No backup is set up for: $app"; exit 1; }; done
failed=0; pids=()
for app in $apps; do run "$app" & pids+=($!); done # all at once
for pid in "${pids[@]}"; do wait "$pid" || failed=1; done
tail -n 500 "$log" >"$log.tmp" && mv "$log.tmp" "$log"
exit "$failed"
