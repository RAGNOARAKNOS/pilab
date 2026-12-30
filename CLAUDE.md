# pilab

A small Raspberry Pi homelab.

## Intentions

- **Learn Kubernetes** by self-hosting it on real hardware.
- **Run small utility applications** for the home network.
- Keep it small. It starts with one Pi; more may be added.

Learning is a goal in itself: explain what a step does and why, and don't hide
Kubernetes concepts behind automation without saying so.

## Current state

_Last checked against the hardware: 2026-12-30_

Single-node k3s cluster on `flircpi`, tested end to end. No apps deployed yet.

### Nodes

| Host | Hardware | Storage | OS | Address | Role |
|---|---|---|---|---|---|
| `flircpi` | Pi 4 Model B Rev 1.4, 4 cores, 8 GB RAM | 128 GB SD card (~109 GB free) | Ubuntu 26.10, arm64 | 192.168.0.69 (eth0) | k3s server (also runs workloads) |

### Access

`ssh flircpi` from the Windows workstation (user `ragno`, key auth, configured in
`~/.ssh/config`).

sudo on the Pi needs a password, so Claude can't run root commands: prepare a script
and have the user run it with `ssh -t flircpi sudo ...` in their own terminal.

### Kubernetes

- **k3s v1.37.4+k3s1**, installed with `k3s/install.sh` (pins the version;
  `k3s/get-k3s.sh` is the unmodified upstream installer). A copy is in
  `~/k3s-install` on the Pi.
- Default components: Traefik (ingress, ports 80/443), ServiceLB, local-path storage
  (default StorageClass, data on the SD card), CoreDNS, metrics-server.
- `ragno` has cluster-admin through `~/.kube/config` on the Pi, which is effectively
  root there. Over non-interactive SSH, set it explicitly:
  `ssh flircpi 'KUBECONFIG=~/.kube/config kubectl get pods -A'`
- API on port 6443 and the kubelet on 10250 are reachable from the LAN; ufw is off.
  Never forward these on the router.
- `sudo k3s-uninstall.sh` removes k3s and all cluster data.

### Things to know

- **arm64**: container images must have an arm64 build.
- **SD card is the only disk**: Kubernetes datastores and databases write
  constantly, which wears cards out. Back up anything that matters.
- **Ubuntu 26.10 is an interim release** with about 9 months of support (to
  around July 2027). Upgrade to 27.04 before then; see Decisions.
- The cgroup v2 `memory` controller, which Kubernetes needs, is already enabled.
- No swap is configured.

### Services

No apps deployed.

## Decisions

Record as: date, decision, reason.

- **2026-12-30: Stay on Ubuntu 26.10** rather than reflash to 26.04 LTS. User's choice,
  made knowing it means upgrading through each interim release until 28.04 LTS.
- **2026-12-30: Use k3s**, with its default components. Light enough for one Pi and
  still standard Kubernetes.

## Open questions

- Is 192.168.0.69 reserved on the router? A cluster node needs a stable address.
- Which utility apps to run first?
- Should apps run in the cluster, or separately so that experiments can't break them?
- Add a USB SSD?
- How should cluster data be backed up? Nothing is backed up yet.

## Drift check

A SessionStart hook (`.claude/settings.json`) runs `drift/check.sh`, which compares
each Pi with `drift/baseline/<host>.txt` over SSH. It is read-only and uses no sudo,
so root-only files are listed but their contents aren't compared.

Claude, when the session starts with a `[drift]` line:

- **No drift**: carry on; no need to mention it.
- **Drift detected**: tell the user first, in plain words, what changed and the likely
  cause. Don't revert it or accept it until they say which is right.
- **Check failed**: say the Pi couldn't be checked; don't assume it is unchanged.

After a deliberate change to a Pi, update this file and run
`bash drift/check.sh --accept` in the same session. Look at the diff before accepting.
New nodes go in `HOSTS` in `drift/check.sh`. It covers the hosts, not what is running
inside the cluster.

## Keeping this file up to date

Claude: update this file in the same session as the change, without being asked, when:

- a node is added, removed, rebuilt, or changes address or role
- a service is deployed, moved or removed (record host, URL/port, and where its
  config and data live)
- a decision is made (log it, and remove the matching open question)
- the user's goals change
- something here turns out to be wrong

Describe what is actually true, verified on the host where possible; keep plans
under Open questions. Refresh the "Last checked" date only after checking the
hardware. Replace stale text rather than appending to it, and keep the file short.
Never put passwords, tokens, private keys or kubeconfig contents in this repo.
