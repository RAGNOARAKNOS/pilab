#!/usr/bin/env bash
# Save the No-IP DDNS Key and give it to the cluster. Run it in your own terminal:
#   bash apps/noip/setup.sh        ask for the key, or reuse the saved one
#   bash apps/noip/setup.sh --new  ask again, to replace the saved key
# The key is kept in ~/.pilab/noip-login on this PC, never in this project.
set -euo pipefail
file="$HOME/.pilab/noip-login"
if [ ! -s "$file" ] || [ "${1:-}" = "--new" ]; then
  [ -t 0 ] || { echo "Run this in your own terminal, so it can ask for the key."; exit 1; }
  read -rp "DDNS Key username: " user
  read -rsp "DDNS Key password (not shown): " pass; echo
  [ -n "$user" ] && [ -n "$pass" ] || { echo "Both are needed; nothing saved."; exit 1; }
  mkdir -p "$HOME/.pilab"
  (umask 077; printf 'NOIP_USERNAME=%s\nNOIP_PASSWORD=%s\n' "$user" "$pass" >"$file")
  echo "Saved in $file"
fi
# The key travels on stdin, so it never appears in a command line.
ssh -o BatchMode=yes flircpi 'set -e; export KUBECONFIG=~/.kube/config
  kubectl create namespace noip --dry-run=client -o yaml | kubectl apply -f - >/dev/null
  kubectl -n noip create secret generic noip-login --from-env-file=/dev/stdin --dry-run=client -o yaml | kubectl apply -f -
  # Pods read these values only when they start, so restart a running one.
  if kubectl -n noip get deployment noip >/dev/null 2>&1; then kubectl -n noip rollout restart deployment noip; fi' <"$file"
