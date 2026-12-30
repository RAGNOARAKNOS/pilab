#!/usr/bin/env bash
# Create the registry's login and share it with the namespaces that pull from it.
#   bash apps/registry/setup.sh [namespace ...]
# The login is kept in ~/.pilab/registry-login (user:password) on this PC, never in
# this project. Safe to run again: an existing login is reused.
set -euo pipefail
export MSYS_NO_PATHCONV=1
file="$HOME/.pilab/registry-login"
if [ ! -s "$file" ]; then
  mkdir -p "$HOME/.pilab"
  printf 'pilab:%s' "$(docker run --rm alpine:3 sh -c 'head -c 256 /dev/urandom | base64 | tr -dc A-Za-z0-9 | head -c 28')" >"$file"
  chmod 600 "$file"
  echo "New login saved in $file"
fi
login=$(cat "$file")
[[ "$login" =~ ^[a-z]+:[A-Za-z0-9]{20,}$ ]] || { echo "Unexpected contents in $file"; exit 1; }
k() { ssh -o BatchMode=yes flircpi "export KUBECONFIG=~/.kube/config; $1"; }
secret() { # namespace, name, extra kubectl arguments; the value arrives on stdin
  k "kubectl create namespace $1 --dry-run=client -o yaml | kubectl apply -f - >/dev/null
     kubectl -n $1 create secret generic $2 $3 --dry-run=client -o yaml | kubectl apply -f -"
}
hash=$(printf '%s' "${login#*:}" | docker run --rm -i httpd:2.4-alpine htpasswd -nBi "${login%%:*}" | tr -d '\r\n')
printf '%s\n' "$hash" | secret registry login "--from-file=htpasswd=/dev/stdin"
for ns in "$@"; do
  # 127.0.0.1:5000 is how the Pi itself reaches the registry.
  printf '{"auths":{"127.0.0.1:5000":{"auth":"%s"}}}' "$(printf '%s' "$login" | base64 -w0)" |
    secret "$ns" registry-login "--type=kubernetes.io/dockerconfigjson --from-file=.dockerconfigjson=/dev/stdin"
done
