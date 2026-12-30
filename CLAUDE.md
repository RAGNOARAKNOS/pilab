# pilab

A small Raspberry Pi homelab.

## Intentions

- **Learn Kubernetes** by self-hosting it on real hardware.
- **Run small utility applications** for the home network.
- Keep it small. It starts with one Pi; more may be added.

Learning is a goal in itself: explain what a step does and why, and don't hide
Kubernetes concepts behind automation without saying so.

## Public repository

https://github.com/RAGNOARAKNOS/pilab is **public**, branch `master`, remote `origin`. Every push, including
its history, can be read by anyone, so check what a commit reveals before pushing. Push only when
the user asks. `README.md` is the short introduction: keep its app list and folders current.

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
| Humbugs | http://192.168.0.69:8081 | 0.3.0 | User's own app, used as a test app. No login of its own, and its `/manage` page edits the coin list |
| Nginx Proxy Manager (NPM) admin | http://192.168.0.69:8181 | 2.17.1 | Never expose to the internet |
| NPM public entrance | ports 8080 (HTTP), 8443 (HTTPS) | | Forwarded from router ports 80 and 443 |
| Status page | http://192.168.0.69:8082 | 0.1.0 | Built here, from `apps/status/app/`. No login of its own, so only expose it behind the NPM password |
| Christmas card (`xmas2026`) | http://192.168.0.69:8083 | 1.0.0 | Static site for Carla, from the `xmas_2026_carla` project. No login of its own |
| No-IP client (`noip`) | none, outgoing only | 3.3.0 | Keeps `sudo.zapto.org` on the home IP |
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
- **No-IP login**: a DDNS Key in `~/.pilab/noip-login` on the PC, copied to the Secret `noip-login`
  by `apps/noip/setup.sh` (`--new` replaces it). Never copy it into this project or print it.
  The client updates every hostname linked to the key. "Up" on the status page only means the pod
  runs; check updates with `kubectl -n noip logs deploy/noip`.
- In the user's PowerShell, plain `bash` is WSL. For scripts they run themselves, give
  `& "C:\Program Files\Git\bin\bash.exe" <script>`.
- **Data**: each app except the status page, Christmas card and No-IP client has a PVC named `data` in its namespace, stored on the Pi under
  `/var/lib/rancher/k3s/storage/`. Deleting the namespace or PVC deletes the data.
- **Humbugs coins**: add and remove them at http://192.168.0.69:8081/manage. The live list is
  `/data/coins.yaml` on the PVC, so it is app data and is in the backups. `apps/humbugs/coins.yaml` is only
  the starting list: an init container copies it in when the PVC has none. `serve` and `scrape` must use the
  same `--config`.
  The `scrape` CronJob runs every 3 hours. To scrape now:
  `kubectl -n humbugs create job scrape-now-$(date +%s) --from=cronjob/scrape`
- **Between apps**, use cluster names, e.g. `http://humbugs.humbugs.svc.cluster.local`.
- Set `enableServiceLinks: false` on new apps: Kubernetes otherwise injects variables
  such as `UPTIME_KUMA_PORT` that can break them.
- Traefik holds ports 80/443 but has no routes.

### Internet access

The router forwards 80 -> 8080 and 443 -> 8443 to NPM. Nothing else may ever be forwarded.
`sudo.zapto.org` is one NPM proxy host with a Let's Encrypt certificate and an access list
(password) covering its apps: `/` is the **status page**, and the custom location
`/xmas2026/` is the **Christmas card** (forward hostname `192.168.0.69/`; both trailing slashes
matter). **Humbugs** has four: `/humbugs/`, `/coin/`, `/api/coin/` and `/manage`, because its links start at
`/` (details in `docs/lab.md`; a new Humbugs address may need another). `/github` and `/site` redirect to the user's GitHub and www.lewisbowman.com without a
password, set in the proxy host's Advanced settings (lines in `docs/lab.md`). Paths
suit apps with relative links. The status page and Uptime Kuma must each be the default of a hostname:
add one at No-IP linked to the same DDNS Key, then a proxy host and certificate in NPM. NPM sees every
visitor as `10.42.0.1`, so its allow and deny lists by IP address can't work; use passwords.

Claude's own access list user, for testing these pages, is in `~/.pilab/npm-test-login` on the PC
(`user:password`). Never copy it into this project or print it. It isn't an NPM admin login: the user
makes changes in NPM.

## Decisions

Record as: date, decision, reason.

- **2026-12-30: Edit Humbugs' coins in its own web page**, so the list moved from a ConfigMap, which an app
  can't change, to the PVC. User's request. Anyone on the home network can edit it.
- **2026-12-30: Publish this project on GitHub under the MIT licence, with full history.** User's choice,
  made knowing it shows the hostname, network details and where backups are kept. A secret scan was clean.
- **2026-12-30: Save `~/.pilab` and this project to Dropbox weekly, as a zip with no passphrase.** User's
  choice, relying on Dropbox's own encryption.
- **2026-12-30: Back up app data daily to `~/.pilab/backups` on the PC**, 7 daily and 4 weekly. User's
  choice of folder. The PC pulls, so the Pi holds no login to it.
- **2026-12-30: Make the status page the default at `sudo.zapto.org`**, behind an NPM password.
  User's choice, replacing the earlier rule never to expose it.
- **2026-12-30: Run the No-IP client in the cluster**, using No-IP's own image and a DDNS Key
  rather than the account password. User's choice; the key can only update its own hostnames.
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

- Should the Christmas card open without the password? It shares the status page's for now.
- Add a USB SSD?

## Backups

`backup/backup.sh` copies the data of NPM, Uptime Kuma and Humbugs to `~/.pilab/backups`, run daily at
13:00 by the Windows task `pilab backup` (`backup/schedule.ps1`). Details and the rebuild steps are in
section 6 of `docs/lab.md`. Never copy backups into this project: they hold certificate keys and logins.

`backup/offsite.sh` then saves all of `~/.pilab` and this project's Git history as a dated zip in
`C:\Dropbox\Dropbox\pilab`, run on Sundays at 14:00 by the task `pilab offsite`. The zips hold readable
logins: never share that folder. Only committed work is included.

- A `[backup]` line at session start means an app or the zip has no recent backup: tell the user and look at
  `~/.pilab/backups/backup.log`. The full output of each task's last run is in `%TEMP%`, in
  `pilab-backup.txt` and `pilab-offsite.txt`.
- After changing the backup scripts, run `bash backup/restore.sh <app> --test` for each app. It uses a
  temporary namespace, `restore-test-<app>`.
- `restore.sh` without `--test` replaces live data and asks first, so the user runs it.
- A new app with data needs adding to `APPS` and `owner_of` in `backup/lib.sh`.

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
