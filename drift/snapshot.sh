# Runs ON the Pi (piped over ssh by check.sh). Read-only, no sudo.
# Prints only facts that should stay the same between sessions.
export LC_ALL=C
echo "## system"
echo "model: $(tr -d '\0' </proc/device-tree/model)"
echo "hostname: $(hostname)"
echo "os: $(. /etc/os-release; echo "$PRETTY_NAME")"
echo "kernel: $(uname -r)"
echo "ram: $(awk '/MemTotal/{printf "%.0f GiB", $2/1048576}' /proc/meminfo)"
echo "swap: $(awk 'NR>1{print $1}' /proc/swaps | xargs)"
echo "eth0: $(ip -4 -o addr show eth0 | awk '{print $4}' | xargs)"
echo "## disks"
lsblk -rno NAME,SIZE,TYPE | awk '$3=="disk"||$3=="part"'
echo "## enabled services"
systemctl list-unit-files --type=service,timer --state=enabled --no-legend --no-pager | awk '{print $1}' | sort
echo "## listening tcp"
# VS Code Remote opens random loopback ports; skip those, matched by owning process.
ss -Htlnp | while read -r _ _ _ addr _ proc; do
  pid=$(sed -n 's/.*pid=\([0-9]*\).*/\1/p' <<<"$proc")
  case "$addr" in 127.*|"[::1]"*)
    [ -n "$pid" ] && case "$(readlink "/proc/$pid/exe")" in "$HOME"/.vscode-server/*) continue;; esac ;;
  esac
  echo "$addr"
done | sort -u
echo "## manually installed packages"
apt-mark showmanual | sort
echo "## snaps"
snap list 2>/dev/null | awk 'NR>1{print $1}' | sort
echo "## login users"
awk -F: '$3>=1000 && $3<65000{print $1}' /etc/passwd | sort
echo "## config checksums"
{
  ls -d /etc/fstab /etc/hosts /etc/ufw/ufw.conf /etc/sysctl.conf \
        /boot/firmware/config.txt /boot/firmware/cmdline.txt "$HOME/.ssh/authorized_keys" 2>/dev/null
  find /etc/ssh /etc/netplan /etc/sysctl.d /etc/modules-load.d /etc/apt/sources.list.d \
       /etc/systemd/system /etc/docker /etc/containerd /etc/rancher -type f ! -name "snap-*.mount" 2>/dev/null
} | sort -u | while IFS= read -r f; do
  if [ -r "$f" ]; then sha256sum "$f"; else echo "unreadable-without-root  $f"; fi
done
echo "## cluster"
export KUBECONFIG="$HOME/.kube/config"
if command -v kubectl >/dev/null; then
  kubectl get nodes --request-timeout=8s --no-headers -o custom-columns=:.kind,:.metadata.name,:.status.nodeInfo.kubeletVersion 2>/dev/null | xargs -rn3 echo || true
  # kind, namespace, name, images, schedule, service type, ports, storage size
  kubectl get deploy,sts,ds,cronjob,svc,ingress,pvc -A --request-timeout=8s --no-headers -o custom-columns=:.kind,:.metadata.namespace,:.metadata.name,:.spec.template.spec.containers[*].image,:.spec.jobTemplate.spec.template.spec.containers[*].image,:.spec.schedule,:.spec.type,:.spec.ports[*].port,:.spec.resources.requests.storage 2>/dev/null \
    | grep -v ' svclb-' | sed 's/<none>//g; s/  */ /g; s/ $//' | sort | grep . || echo "cluster not answering"
fi
echo "## end"
