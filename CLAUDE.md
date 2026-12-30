# pilab

A small Raspberry Pi homelab.

## Intentions

- **Learn Kubernetes** by self-hosting it on real hardware.
- **Run small utility applications** for the home network.
- Keep it small. It starts with one Pi; more may be added.

Learning is a goal in itself: explain what a step does and why, and don't hide
Kubernetes concepts behind automation without saying so.

## Current state

Diagrams and a configuration reference are in [docs/lab.md](docs/lab.md).

_Last checked against the hardware: 2026-12-30_

Single-node k3s cluster on `flircpi`, running the apps under Services.

### Nodes

| Host | Hardware | Storage | OS | Address | Role |
|---|---|---|---|---|---|
| `flircpi` | Pi 4 Model B Rev 1.4, 4 cores, 8 GB RAM | 128 GB SD card (~109 GB free) | Ubuntu 26.10, arm64 | 192.168.0.69 (eth0, DHCP reservation on router) | k3s server (also runs workloads) |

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

Each app has a folder in `apps/` and its own namespace. Apply changes with
`bash apps/apply.sh <app>` (add `--dry-run` to check first).

| App | Address (home network) | Version | Notes |
|---|---|---|---|
| Uptime Kuma | http://192.168.0.69:3001 | 2.5.13-slim-rootless | SQLite; no built-in browser |
| Humbugs | http://192.168.0.69:8081 | 0.2.1 | User's own app, used as a test app. No login |
| Nginx Proxy Manager (NPM) admin | http://192.168.0.69:8181 | 2.17.1 | Never expose to the internet |
| NPM public entrance | ports 8080 (HTTP), 8443 (HTTPS) | | Not forwarded on the router yet |
| Status page | http://192.168.0.69:8082 | 0.1.0 | Built here, from `apps/status/app/`. No login, so never expose it |
| Christmas card (`xmas2026`) | http://192.168.0.69:8083 | 1.0.0 | Static site for Carla, from the `xmas_2026_carla` project. No login |
| Image registry | 192.168.0.69:5000 | 3.1.5 | Private, login needed, plain HTTP |

- **Releasing images built here** (`status`, `xmas2026`): raise the image tag in
  `apps/<app>/<app>.yaml`, then run `bash apps/release.sh <app>` (builds in Docker on the PC,
  pushes over SSH, deploys).
- **Christmas card**: a StoryFlow web export in the sibling folder `../xmas_2026_carla/build/web`,
  which Git ignores there. Re-export before a release. Another copy runs on the user's `k8splay`
  cluster on the PC; leave that alone.
- **Status page code**: no Node on the PC, so build and test in Docker. `DEMO=ok` or `DEMO=alert` runs it with sample data. The
  look is EVA-UI's `original` theme, copied into `app/web/src/components/evangelion`.
- The status page finds apps by itself and links to the first port of each LoadBalancer
  Service. Put the annotation `pilab/link: "none"` on Services with no web page.
- **Registry login**: `~/.pilab/registry-login` on the PC. Never copy it into this project or
  print it. `bash apps/registry/setup.sh <namespace>` lets a namespace pull; its pods
  then need `imagePullSecrets: registry-login` and images named `127.0.0.1:5000/<name>:<tag>`.
  Other devices must list `192.168.0.69:5000` in Docker's `insecure-registries`.
- **Data**: each app except the status page and Christmas card has a PVC named `data` in its namespace, stored on the Pi under
  `/var/lib/rancher/k3s/storage/`. Deleting the namespace or PVC deletes the data.
- **Humbugs coins**: edit `apps/humbugs/coins.yaml`, then `bash apps/apply.sh humbugs`.
  The `scrape` CronJob runs every 3 hours. To scrape now:
  `kubectl -n humbugs create job scrape-now-$(date +%s) --from=cronjob/scrape`
- **Between apps**, use cluster names, e.g. `http://humbugs.humbugs.svc.cluster.local`.
- Set `enableServiceLinks: false` on new apps: Kubernetes otherwise injects variables
  such as `UPTIME_KUMA_PORT` that can break them.
- Traefik holds ports 80/443 but has no routes.

### Planned: internet access

The user will add No-IP hostnames later (one per public app), then forward router ports
80 -> 8080 and 443 -> 8443 once, and add each app and its certificate in NPM. Only 8080
and 8443 may ever be forwarded.

## Decisions

Record as: date, decision, reason.

- **2026-12-30: Stay on Ubuntu 26.10** rather than reflash to 26.04 LTS. User's choice,
  made knowing it means upgrading through each interim release until 28.04 LTS.
- **2026-12-30: Private registry on the Pi instead of GitHub** for the status page's image.
  User's choice; open to the home network with a login.
- **2026-12-30: Use IP addresses and ports, not DNS names, at home** for now. User's
  choice; sslip.io was rejected.
- **2026-12-30: Use Nginx Proxy Manager as the single way in from the internet**, so the
  router is set up once. User's choice over the built-in Traefik.
- **2026-12-30: Run apps in the cluster**, one namespace each.
- **2026-12-30: Use k3s**, with its default components. Light enough for one Pi and
  still standard Kubernetes.

## Open questions

- Which apps should be public? Humbugs has no login, so it would need an NPM password.
- Can the router forward to a different internal port (80 to 8080)? If not, move Traefik
  off 80/443 and give those to NPM.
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
New nodes go in `HOSTS` in `drift/check.sh`. It ignores
the random loopback ports VS Code Remote opens.

The baseline also covers the cluster: k3s version, app images, services, ports, schedules
and storage. It doesn't cover settings made in an app's web page.

## Lab document

`docs/lab.md` documents the lab with diagrams. The same session-start check prints a
`[docs]` line when it falls behind. Claude, when that happens:

- **Out of date**: if the change was deliberate, update the document and diagrams without
  being asked, then tell the user. If it is unexplained drift, ask about that first.
- **Diagram differs**: find out which copy is right, then run `bash docs/sync.sh`.

The check only spots versions, ports, schedules and names missing from the document. After
any change, also read the affected text and diagrams, and remove what no longer exists.

Diagrams are Mermaid. Their source is `docs/diagrams/*.mmd`: edit those, never the copies in
`lab.md`, then run `bash docs/sync.sh`. A new diagram needs a `<!-- diagram: name -->` line
followed by an empty mermaid block in `lab.md`. Render changed diagrams to check them.

## Keeping this file up to date

Claude: update this file, and `docs/lab.md` where it is affected, in the same session as
the change, without being asked, when:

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
