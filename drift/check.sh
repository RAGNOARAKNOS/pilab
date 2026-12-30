#!/usr/bin/env bash
# Compare each Pi with its recorded baseline. Changes nothing on the Pi.
#   check.sh           report drift (run by the SessionStart hook)
#   check.sh --accept  record the current state as the new baseline
# To add a node, add its ssh alias to HOSTS and run --accept.
HOSTS="flircpi"
dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

for host in $HOSTS; do
  base="$dir/baseline/$host.txt"
  if ! now=$(tr -d '\r' <"$dir/snapshot.sh" | timeout 20 ssh -o BatchMode=yes -o ConnectTimeout=5 "$host" bash -s 2>&1) \
     || [ "$(tail -n 1 <<<"$now")" != "## end" ]; then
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
done
exit 0
