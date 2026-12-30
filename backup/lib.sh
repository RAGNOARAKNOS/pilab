# Shared by backup.sh, restore.sh, offsite.sh and check.sh. Not run on its own.
export MSYS_NO_PATHCONV=1
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
store="$HOME/.pilab/backups" # private: holds certificate keys and login data
offsite="${PILAB_OFFSITE:-/c/Dropbox/Dropbox/pilab}" # weekly zips; the variable is for testing
APPS="nginx-proxy-manager uptime-kuma humbugs"
# Uptime Kuma's image is already on the Pi and contains sqlite3 and tar.
image=$(tr -d '\r' <"$root/apps/uptime-kuma/uptime-kuma.yaml" | awk '$1=="image:"{print $2; exit}')

k() { ssh -o BatchMode=yes -o ConnectTimeout=10 flircpi "KUBECONFIG=~/.kube/config kubectl $1"; }
newest() { ls -1 "$store/$1/$1"-*.tgz 2>/dev/null | sort | tail -n 1; }

# The user and group that own each app's files.
owner_of() {
  case "$1" in
    nginx-proxy-manager) echo 0 0 ;;
    uptime-kuma) echo 1000 1000 ;;
    humbugs) echo 65532 65532 ;;
    *) return 1 ;;
  esac
}

# Start a short-lived pod with the app's storage at /src and scratch space at /out.
start_pod() { # namespace, pod name, user, group, extra capabilities (may be empty)
  k "-n $1 delete pod $2 --ignore-not-found --wait" >/dev/null
  k "apply -f -" >/dev/null <<Y
apiVersion: v1
kind: Pod
metadata: {name: $2, namespace: $1, labels: {app: $2}}
spec:
  restartPolicy: Never
  activeDeadlineSeconds: 900 # stops by itself if this PC disappears
  terminationGracePeriodSeconds: 0
  automountServiceAccountToken: false
  enableServiceLinks: false
  securityContext: {runAsUser: $3, runAsGroup: $4, seccompProfile: {type: RuntimeDefault}}
  containers:
    - name: $2
      image: $image
      command: [sleep, "900"]
      workingDir: /out
      securityContext: {allowPrivilegeEscalation: false, capabilities: {drop: [ALL], add: [$5]}}
      resources: {requests: {cpu: 10m, memory: 32Mi}, limits: {memory: 256Mi}}
      volumeMounts: [{name: data, mountPath: /src}, {name: out, mountPath: /out}]
  volumes:
    - {name: data, persistentVolumeClaim: {claimName: data}}
    - {name: out, emptyDir: {}}
Y
  k "-n $1 wait --for=condition=Ready pod/$2 --timeout=120s" >/dev/null
}
stop_pod() { k "-n $1 delete pod $2 --ignore-not-found --wait=false" >/dev/null 2>&1; }
