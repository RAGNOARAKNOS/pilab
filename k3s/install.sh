#!/usr/bin/env bash
# Install a pinned, single-node k3s on a Pi. Run ON the Pi with sudo, from a copy
# of this folder. get-k3s.sh is the unmodified installer from https://get.k3s.io.
# Undo everything, including all cluster data: sudo k3s-uninstall.sh
set -euo pipefail
export INSTALL_K3S_VERSION="v1.37.4+k3s1"

[ "$(id -u)" -eq 0 ] || { echo "Run with sudo."; exit 1; }
user="${SUDO_USER:?Run with sudo from your normal account}"
[ "$user" != root ] || { echo "Run with sudo from your normal account, not root."; exit 1; }
home="$(getent passwd "$user" | cut -d: -f6)"
cd "$(dirname "${BASH_SOURCE[0]}")"

sh ./get-k3s.sh

# Let this user run kubectl without sudo. This file is a cluster-admin credential.
install -d -m 700 -o "$user" -g "$(id -g "$user")" "$home/.kube"
if [ -e "$home/.kube/config" ] && ! cmp -s /etc/rancher/k3s/k3s.yaml "$home/.kube/config"; then
  cp -p "$home/.kube/config" "$home/.kube/config.bak"
fi
install -m 600 -o "$user" -g "$(id -g "$user")" /etc/rancher/k3s/k3s.yaml "$home/.kube/config"
grep -q 'KUBECONFIG=' "$home/.bashrc" || echo 'export KUBECONFIG="$HOME/.kube/config"' >>"$home/.bashrc"

echo "Waiting for the node to register..."
for _ in $(seq 60); do k3s kubectl get nodes --no-headers 2>/dev/null | grep -q . && break; sleep 2; done
k3s kubectl wait --for=condition=Ready node --all --timeout=180s
k3s kubectl get nodes -o wide
echo "DONE: k3s is installed."
