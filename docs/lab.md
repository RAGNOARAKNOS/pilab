# pilab: how it fits together

A one-Pi Kubernetes homelab, for learning k3s and running small apps at home.
Last checked against the live lab: 2026-12-30.

In the diagrams, **solid lines exist today** and **dotted lines are planned**.
Decisions, open questions and working notes are in [CLAUDE.md](../CLAUDE.md).

The diagrams are Mermaid. To change one, edit its file in [diagrams/](diagrams), then run
`bash docs/sync.sh` to copy it into this page. Edits made to the copies here are overwritten.

## 1. The network

Everything runs on `flircpi`. At home, each app is opened by IP address and port.
The router forwards ports 80 and 443 to NPM, which decides what the internet can reach (see
section 5). The No-IP client only makes outgoing connections.

<!-- diagram: network -->
```mermaid
flowchart TB
  net(["Internet"])
  router["Home router"]
  dev["Any device at home<br/>browser"]
  pc["Windows PC<br/>this project"]

  subgraph pi["flircpi · 192.168.0.69"]
    public["NPM public entrance<br/>:8080 and :8443"]
    admin["NPM admin page<br/>:8181"]
    hum["Humbugs<br/>:8081"]
    kuma["Uptime Kuma<br/>:3001"]
    status["Status page<br/>:8082"]
    xmas["Christmas card<br/>:8083"]
    reg["Image registry<br/>:5000"]
    ssh["SSH<br/>:22"]
    duc["No-IP client<br/>no open port"]
  end

  net -->|"80 and 443"| router
  router -->|"8080 and 8443"| public
  dev --> admin & hum & kuma & status & xmas
  pc -->|"images, over SSH"| reg
  pc --> ssh
  duc -->|"reports the home IP"| net
```

Diagram source: [network.mmd](diagrams/network.mmd)

| What | Address | Login |
|---|---|---|
| Uptime Kuma | http://192.168.0.69:3001 | Yes |
| Humbugs | http://192.168.0.69:8081 | **None** at home, NPM password from the internet |
| Nginx Proxy Manager (NPM) admin | http://192.168.0.69:8181 | Yes |
| NPM public entrance | ports 8080 (HTTP) and 8443 (HTTPS) | Set per app in NPM |
| Status page | http://192.168.0.69:8082 | **None** at home, NPM password from the internet |
| Christmas card | http://192.168.0.69:8083 | **None** at home, NPM password from the internet |
| Image registry | 192.168.0.69:5000 | Yes, no web page |
| Traefik | ports 80 and 443 | No routes, so it returns 404 |
| Kubernetes API | port 6443 | Certificate |
| SSH | port 22 (`ssh flircpi`) | Key |

**Only 8080 and 8443 may ever be forwarded on the router.** The Pi's firewall is off, so
every port above is open to the home network. k3s also opens a spare port between 30000
and 32767 for each load-balanced app; don't forward those either.

## 2. Inside the cluster

Each app has its own namespace. A **Service** gives it a fixed address, a **Deployment**
keeps its pod running, and a **PVC** (storage claim) keeps its data when the pod is replaced.

<!-- diagram: cluster -->
```mermaid
flowchart LR
  lan(["Home network"])

  subgraph k3s["k3s on flircpi"]
    subgraph nk["namespace: uptime-kuma"]
      sk["Service uptime-kuma<br/>3001"] --> pk["Pod uptime-kuma"] --> dk[("PVC data<br/>2 GB")]
    end
    subgraph nh["namespace: humbugs"]
      shl["Service humbugs-lan<br/>8081"] --> ph["Pod humbugs<br/>dashboard"] --> dh[("PVC data<br/>1 GB")]
      shi["Service humbugs<br/>80, cluster only"] --> ph
      cj["CronJob scrape<br/>every 3 hours, reads<br/>ConfigMap coins"] --> dh
    end
    subgraph nn["namespace: nginx-proxy-manager"]
      sa["Service admin<br/>8181"] --> pn["Pod nginx-proxy-manager"] --> dn[("PVC data<br/>1 GB")]
      sp["Service public<br/>8080, 8443"] --> pn
    end
    subgraph ns["namespace: status"]
      ss["Service status<br/>8082"] --> ps["Pod status"]
    end
    subgraph nr["namespace: registry"]
      sr["Service registry<br/>5000"] --> pr["Pod registry"] --> dr[("PVC data<br/>2 GB")]
    end
    subgraph nx["namespace: xmas2026"]
      sx["Service xmas2026<br/>8083"] --> px["Pod xmas2026"]
    end
    subgraph ni["namespace: noip"]
      pi["Pod noip"]
    end
    api["k3s API"]
  end

  noip(["No-IP"])

  lan --> sk & shl & sa & sp & ss & sr & sx
  pk -->|"checks Humbugs"| shi
  ps -->|"lists apps, read-only"| api
  pi -->|"reports the home IP"| noip
```

Diagram source: [cluster.mmd](diagrams/cluster.mmd)

- **Between apps**, use cluster names: `http://humbugs.humbugs.svc.cluster.local`
  (service, then namespace).
- **Data** is on the Pi's SD card under `/var/lib/rancher/k3s/storage/`. Deleting a
  namespace deletes its data. Backups are described in section 6.
- **Set in each app's web page, not in this project:** logins, Uptime Kuma monitors and
  NPM proxy hosts. The project files don't contain them, but the backups do.

- **The No-IP client** has no Service because nothing connects to it, and no PVC because it
  stores nothing. Its login is the Secret `noip-login`, which it reads only when it starts.
- **The status page** may only list workloads, pods, services and jobs. It can't read Secrets or
  change anything. It reads the Pi's CPU, memory, disk and temperature from inside its own
  container, stores nothing, and forgets its one-hour chart when it restarts.

k3s also runs these in `kube-system`:

| Component | Job |
|---|---|
| ServiceLB | Puts an app's port on 192.168.0.69 |
| CoreDNS | Resolves cluster names |
| local-path-provisioner | Creates storage on the SD card |
| metrics-server | Powers `kubectl top` |
| Traefik | Web router, currently unused |

## 3. How Humbugs collects data

The scrape runs on the schedule `17 */3 * * *`: 17 minutes past the hour, every 3 hours.

<!-- diagram: humbugs-data -->
```mermaid
sequenceDiagram
  participant C as CronJob scrape
  participant M as Royal Mint website
  participant L as coins.yaml on PVC data
  participant D as humbugs.db on PVC data
  participant W as Humbugs dashboard
  participant B as Your browser

  B->>W: Add or remove a coin at /manage
  W->>L: Save the coin list
  Note over C: 17 minutes past, every 3 hours
  C->>L: Read the coin list
  loop Each coin, 3 seconds apart
    C->>M: Fetch the product page
    M-->>C: Stock and price
    C->>D: Save a snapshot
  end
  Note over C: Pod finishes and stops
  B->>W: Open port 8081
  W->>D: Read the history
  W-->>B: Stock levels and trend
```

Diagram source: [humbugs-data.mmd](diagrams/humbugs-data.mmd)

**The coin list** is changed at http://192.168.0.69:8081/manage and takes effect at the next scrape. A
removed coin keeps its history. The list is a file next to the database, because an app can't change a
ConfigMap. `apps/humbugs/coins.yaml` is only the starting list: when the app starts with no list, a
short-lived *init container* copies it in first. Editing it later changes nothing.

The page has no login of its own, so anyone on the home network can change the list. Humbugs does refuse
changes sent from other websites.

## 4. How changes reach the Pi

**Apps:** the project files are the source for what the cluster runs.

<!-- diagram: app-changes -->
```mermaid
flowchart LR
  apps["apps/<br/>app manifests"] --> apply["apps/apply.sh"]
  apply -->|"over SSH"| api
  subgraph pi["flircpi"]
    api["k3s API"] --> pods["Running apps"]
  end
```

Diagram source: [app-changes.mmd](diagrams/app-changes.mmd)

**Images built here:** the status page and the Christmas card are built on the PC and kept in
the Pi's private registry. The card's files come from the web export in its own project,
[xmas_2026_carla](https://github.com/RAGNOARAKNOS/xmas_2026_carla), next to this one on the PC.

<!-- diagram: image-release -->
```mermaid
flowchart LR
  code["apps/status/app/<br/>source code"] --> build["apps/release.sh<br/>builds in Docker"]
  card["xmas_2026_carla<br/>web export"] --> build
  build -->|"over SSH"| reg
  subgraph pi["flircpi"]
    reg["Image registry<br/>:5000"] --> page["Status page<br/>:8082"]
    reg --> xmas["Christmas card<br/>:8083"]
  end
```

Diagram source: [image-release.mmd](diagrams/image-release.mmd)

To release a change, raise the image version in the app's manifest (for example
`apps/status/status.yaml`), then run `bash apps/release.sh <app>`. It refuses to replace a
version that exists. For the card, export the web build from StoryFlow Editor first.
The registry's login is in `~/.pilab/registry-login` on the PC, outside this project.

**Checking for changes:** a read-only check compares the Pi and its cluster with a saved
baseline, and this document with what is running.

<!-- diagram: drift-check -->
```mermaid
flowchart LR
  session(["Claude Code session starts"]) --> check["drift/check.sh"]
  base["drift/baseline/"] --> check
  host["flircpi<br/>host setup and cluster"] -->|"over SSH"| check
  doc["docs/lab.md"] --> check
  check --> report["No drift, or<br/>a list of changes"]
```

Diagram source: [drift-check.mmd](diagrams/drift-check.mmd)

| To do this | Run in the project folder |
|---|---|
| Preview an app change | `bash apps/apply.sh humbugs --dry-run` |
| Apply an app change | `bash apps/apply.sh humbugs` |
| Release a new status page | `bash apps/release.sh status` |
| Release a new export of the Christmas card | `bash apps/release.sh xmas2026` |
| Check the No-IP client's updates | `ssh flircpi 'KUBECONFIG=~/.kube/config kubectl -n noip logs deploy/noip'` |
| Replace the No-IP key (Git Bash) | `bash apps/noip/setup.sh --new` |
| Back up now | `bash backup/backup.sh` |
| Save a zip to Dropbox now | `bash backup/offsite.sh` |
| Test the newest backup of an app | `bash backup/restore.sh humbugs --test` |
| Check the Pi, cluster and this document | `bash drift/check.sh` |
| Update the diagrams in this page | `bash docs/sync.sh` |
| Accept the Pi's current state | `bash drift/check.sh --accept` |
| See everything running | `ssh flircpi 'KUBECONFIG=~/.kube/config kubectl get pods -A'` |

The check can't read root-only files, and doesn't see settings made in an app's web page. It
also warns if this document is missing a running app version, port or schedule.

## 5. Access from the internet

`sudo.zapto.org` already points at the home IP, and the No-IP client in the cluster keeps it
there. The router forwards 80 to 8080 and 443 to 8443, so all outside traffic comes through NPM.
The router is set up once; each new public app is then added in NPM.

All these addresses share one NPM proxy host and one Let's Encrypt certificate. The three apps also
share one password (an NPM access list). They have no login of their own, so it is their only protection.

| Internet address | Leads to | Password |
|---|---|---|
| https://sudo.zapto.org/ | Status page, the default | Yes |
| https://sudo.zapto.org/xmas2026/ | Christmas card | Yes |
| https://sudo.zapto.org/humbugs/ | Humbugs. Its coin pages are under `/coin/` | Yes |
| https://sudo.zapto.org/github | Redirects to https://github.com/RAGNOARAKNOS | No |
| https://sudo.zapto.org/site | Redirects to https://www.lewisbowman.com/ | No |

<!-- diagram: internet-access -->
```mermaid
flowchart LR
  user(["You, away from home"])
  noip["No-IP<br/>sudo.zapto.org to home IP"]
  duc["No-IP client<br/>on flircpi"]
  router["Home router<br/>80 to 8080<br/>443 to 8443"]
  npm["NPM<br/>HTTPS, picks app by path,<br/>password for apps"]
  status["Status page<br/>:8082"]
  xmas["Christmas card<br/>:8083"]
  hum["Humbugs<br/>:8081"]
  ext(["GitHub and<br/>www.lewisbowman.com"])

  duc -->|"checks every 5 minutes"| noip
  user -->|"1. looks up name"| noip
  user -->|"2. connects"| router
  router --> npm
  npm -->|"/"| status
  npm -->|"/xmas2026/"| xmas
  npm -->|"/humbugs/, /coin/,<br/>/api/coin/ and /manage"| hum
  npm -->|"/github and /site<br/>redirect, no password"| ext
```

Diagram source: [internet-access.mmd](diagrams/internet-access.mmd)

The NPM admin page and every other port stay closed to the internet.

**Sharing the hostname:** the card is a custom location in NPM: location `/xmas2026/`, scheme `http`,
forward hostname `192.168.0.69/`, port `8083`. Both trailing slashes matter: they remove `/xmas2026`
before the request reaches the card. This only suits apps whose links are relative. The status page
and Uptime Kuma use links that start at `/`, so each needs to be the default of its own hostname.

**Humbugs** needs four custom locations, because its links also start at `/`. All use scheme `http`
and port `8081`:

| Location | Forward hostname | For |
|---|---|---|
| `/humbugs/` | `192.168.0.69/` | Main page |
| `/coin/` | `192.168.0.69` | Coin pages |
| `/api/coin/` | `192.168.0.69` | Chart data |
| `/manage` | `192.168.0.69` | Manage coins page. No slash at the end |

The last three have no slash after the hostname, so Humbugs receives the whole path. The `/coin/`
and `/manage` locations also need these lines in their own settings (gear icon). They point the "All coins" link at
Humbugs instead of the status page:

```nginx
sub_filter 'href="/"' 'href="/humbugs/"';
proxy_set_header Accept-Encoding "";
```

If a Humbugs release adds new addresses, they may need a location too. No other app on this hostname
can use `/coin/`, `/api/coin/` or `/manage`.

If a location is ever saved with a slash at the end by mistake, NPM sends browsers a permanent redirect,
and they remember it after the location is corrected. Clear the browser's cached files to forget it.

**Redirects:** `/github` and `/site` send the browser to another website, so that traffic doesn't pass
through the Pi. Each is one line in the proxy host's Advanced settings in NPM:

```nginx
location ~ ^/github/?$ { return 302 https://github.com/RAGNOARAKNOS; }
location ~ ^/site/?$   { return 302 https://www.lewisbowman.com/; }
```

`~` makes the path a pattern, and `/?$` lets it end with or without a slash. Nginx redirects before it checks the password, so never put anything private in these lines.

To add another public app:

1. If it needs its own hostname, create one at No-IP and link it to the same DDNS Key. The client
   then updates it too.
2. Add it in NPM with an HTTPS certificate, plus a password if it has no login.
3. Test from a phone on mobile data.

## 6. Backups

Once a day the PC collects a copy of each app's data. The PC starts it, so the Pi, which faces the
internet, never holds a login to the PC. The apps keep running.

<!-- diagram: backup -->
```mermaid
flowchart LR
  task(["Daily at 13:00<br/>Task Scheduler"]) --> script["backup/backup.sh"]
  subgraph pi["flircpi"]
    data[("Each app's<br/>PVC data")] --> pod["Backup pod<br/>copies the database safely,<br/>then is deleted"]
  end
  subgraph pc["Windows PC"]
    script
    store[("~/.pilab/backups<br/>7 daily, 4 weekly")]
  end
  script -->|"starts, over SSH"| pod
  pod -->|"compressed copy"| store
  store -. "backup/restore.sh, when needed" .-> data
```

Diagram source: [backup.mmd](diagrams/backup.mmd)

| Data | Backed up | Why |
|---|---|---|
| Nginx Proxy Manager | Yes, without its logs | Paths, passwords and certificates exist nowhere else |
| Uptime Kuma | Yes | Monitors and history |
| Humbugs | Yes, with its coin list | Price history can't be collected again |
| Image registry | No | `apps/release.sh` rebuilds the images |
| k3s and app setup | No | Recreated from this project and `~/.pilab` |

- **Where:** `C:\Users\ragno\.pilab\backups`, one folder per app, plus `backup.log`. The files hold
  certificate keys and login data, so keep them private.
- **When:** the Windows task `pilab backup`, at 13:00 while you are signed in. If the PC was off, it runs
  when it is next on. `backup/schedule.ps1` creates this task and the Dropbox one.
- **Kept:** the newest from each of the last 7 days with a backup, and from each of the last 4 weeks.
- **Checked:** each database is tested and each file compared with the original. A `[backup]` line
  appears at session start if an app has had no backup for 2 days.

**Second copy in Dropbox:** the Windows task `pilab offsite` runs every Sunday at 14:00. It saves all of
`~/.pilab` (logins and backups) and this project as `C:\Dropbox\Dropbox\pilab\pilab-<date>.zip`, and keeps
the newest 8.

<!-- diagram: offsite -->
```mermaid
flowchart LR
  task(["Sundays at 14:00<br/>Task Scheduler"]) --> script
  subgraph pc["Windows PC"]
    pilab[("~/.pilab<br/>logins and backups")] --> script["backup/offsite.sh"]
    project["This project<br/>Git history"] --> script
  end
  script -->|"one dated zip,<br/>no passphrase"| dropbox[("Dropbox<br/>newest 8")]
```

Diagram source: [offsite.mmd](diagrams/offsite.mmd)

- The project is in the zip as `pilab.bundle`, its full Git history. Uncommitted changes aren't included.
- **The zip has no passphrase.** Anyone who can open the Dropbox account or a device synced to it can read
  the logins and certificate keys. Keep two-step verification on, and never share the folder.
- A `[backup]` line appears at session start if the newest zip is over 9 days old.

**To test a backup**, run `bash backup/restore.sh <app> --test`. It starts the app from the backup in a
temporary namespace that can't contact anything, then removes it. The live app isn't touched.

**To restore**, run `bash backup/restore.sh <app>` in Git Bash. It asks first, stops the app, replaces
its data with the newest backup and starts it again. Add a file name to use an older backup.

**If the PC fails**, on a new one:

1. Install Git, Docker and Dropbox. Open the newest zip and copy its `.pilab` folder to `C:\Users\ragno`.
2. Get the project back: `git clone pilab.bundle pilab`, then `git remote remove origin` inside it.
3. Set up SSH as `flircpi` in `~/.ssh/config`. The SSH key isn't in the zip, so make a new one and add it to
   the Pi with its keyboard and screen, or its password if SSH allows that.
4. Run `pwsh -File backup\schedule.ps1` to create the backup tasks.

The Christmas card's own project isn't in the zip. It is on GitHub, without its web export.

**If the SD card fails:**

1. Install Ubuntu on a new card with the same address and SSH key, then k3s with `k3s/install.sh`.
2. Recreate the Secrets: `bash apps/registry/setup.sh status xmas2026`, then `bash apps/noip/setup.sh`.
3. Apply `registry`, `nginx-proxy-manager`, `uptime-kuma`, `humbugs` and `noip` with `apps/apply.sh`.
4. Release `status` and `xmas2026` with `apps/release.sh`.
5. Restore `nginx-proxy-manager`, `uptime-kuma` and `humbugs` with `backup/restore.sh`.

## 7. Configuration reference

**The Pi**

| Setting | Value |
|---|---|
| Hardware | Raspberry Pi 4 Model B Rev 1.4, 4 cores, 8 GB RAM |
| Storage | 128 GB SD card, the only disk |
| OS | Ubuntu 26.10, arm64. Upgrade to 27.04 before about July 2027 |
| Address | 192.168.0.69 on `eth0`, reserved on the router |
| Kubernetes | k3s v1.37.4+k3s1, single node, starts on boot |

**The apps**

| App | Image | Memory limit | Files |
|---|---|---|---|
| Uptime Kuma | `louislam/uptime-kuma:2.5.13-slim-rootless` | 512 MB | [apps/uptime-kuma](../apps/uptime-kuma) |
| Humbugs | `ghcr.io/ragnoaraknos/humbugs:0.3.0` | 256 MB | [apps/humbugs](../apps/humbugs) |
| Nginx Proxy Manager | `jc21/nginx-proxy-manager:2.17.1` | 512 MB | [apps/nginx-proxy-manager](../apps/nginx-proxy-manager) |
| Status page | `127.0.0.1:5000/pilab-status:0.1.0` | 64 MB | [apps/status](../apps/status) |
| Christmas card | `127.0.0.1:5000/xmas2026:1.0.0` | 64 MB | [apps/xmas2026](../apps/xmas2026) |
| No-IP client | `noipcom/noip-duc:3.3.0` | 64 MB | [apps/noip](../apps/noip) |
| Image registry | `registry:3.1.5` | 256 MB | [apps/registry](../apps/registry) |

**The project**

| Path | Purpose |
|---|---|
| `CLAUDE.md` | Goals, current state, decisions and open questions |
| `apps/` | One folder of manifests per app, and the script that applies them |
| `backup/` | The backup, restore and scheduling scripts |
| `drift/` | The drift check and the Pi's recorded baseline |
| `k3s/` | The scripts that installed k3s |
| `.claude/settings.json` | Runs the drift check at the start of each session |
| `docs/lab.md` | This document |
| `docs/diagrams/` | Mermaid source for each diagram |
