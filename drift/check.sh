#!/usr/bin/env bash
# Compare each Pi and its cluster with the recorded baseline, and docs/lab.md with
# what is running. Changes nothing on the Pi.
#   check.sh           report drift (run by the SessionStart hook)
#   check.sh --accept  record the current state as the new baseline
# To add a node, add its ssh alias to HOSTS and run --accept.
HOSTS="flircpi"
dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Warn about running versions, ports and schedules that docs/lab.md doesn't mention.
check_docs() {
  local doc="$dir/../docs/lab.md" fact missing=""
  while IFS= read -r fact; do
    [ -n "$fact" ] && ! grep -qwF -- "$fact" "$doc" && missing+="  $fact"$'\n'
  done < <(awk '
    /^os: /{sub(/^os: /,""); print}
    $1=="Node"{print $3}
    $1~/^(Deployment|StatefulSet|DaemonSet|CronJob)$/ && $2!="kube-system"{print $3; n=split($4,i,","); for(k=1;k<=n;k++) print i[k]}
    $1=="CronJob"{print $5,$6,$7,$8,$9}
    $1=="Service" && / LoadBalancer /{n=split($5,i,","); for(k=1;k<=n;k++) print i[k]}' <<<"$1" | sort -u)
  [ -n "$missing" ] && printf '[docs] docs/lab.md is OUT OF DATE for %s. Running but not mentioned:\n%s' "$2" "$missing"
}

for host in $HOSTS; do
  base="$dir/baseline/$host.txt"
  ok=1
  if ! now=$(tr -d '\r' <"$dir/snapshot.sh" | timeout 20 ssh -o BatchMode=yes -o ConnectTimeout=5 "$host" bash -s 2>&1) \
     || [ "$(tail -n 1 <<<"$now")" != "## end" ]; then
    ok=0
    echo "[drift] $host: CHECK FAILED, current state unknown. $(tail -n 3 <<<"$now")"
  elif [ "$1" = "--accept" ]; then
    printf '%s\n' "$now" >"$base" && echo "[drift] $host: baseline saved"
  elif [ ! -f "$base" ]; then
    echo "[drift] $host: no baseline yet; run drift/check.sh --accept"
  elif changes=$(diff -U0 --label baseline --label current <(tr -d '\r' <"$base") <(printf '%s\n' "$now")); then
    echo "[drift] $host: no drift"
  else
    echo "[drift] $host: DRIFT DETECTED (- baseline, + current). Tell the user, following 'Drift check' in CLAUDE.md."
    head -n 80 <<<"$changes"
    n=$(wc -l <<<"$changes"); [ "$n" -gt 80 ] && echo "... $((n - 80)) more lines; run drift/check.sh and diff for the rest"
  fi
  [ "$ok" = 1 ] && check_docs "$now" "$host"
done
bash "$dir/../docs/sync.sh" --check
bash "$dir/../backup/check.sh"
exit 0
