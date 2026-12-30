#!/usr/bin/env bash
# Apply an app's manifests to the cluster:  bash apps/apply.sh <app> [--dry-run]
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
app="${1:?Usage: apply.sh <app> [--dry-run]}"; app="${app%/}"
[ -f "$app/kustomization.yaml" ] || { echo "No such app: $app"; exit 1; }
dry=""; [ "${2:-}" = "--dry-run" ] && dry="--dry-run=client"
tar --exclude="$app/app" -cf - "$app" | ssh -o BatchMode=yes flircpi "set -e
  t=\$(mktemp -d); trap 'rm -rf \"\$t\"' EXIT; tar -xf - -C \"\$t\"
  KUBECONFIG=~/.kube/config kubectl apply $dry -k \"\$t/$app\""
