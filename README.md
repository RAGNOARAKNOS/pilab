# pilab

A small home Kubernetes lab: [k3s](https://k3s.io) on one Raspberry Pi 4. It exists to learn
Kubernetes on real hardware and to run a few small apps for the home network.

## What runs on it

- **Status page**: shows the health of the cluster and its apps. Built here, in Go and React.
- **[Humbugs](https://github.com/RAGNOARAKNOS/Humbugs)**: my own app.
- **Uptime Kuma**: uptime monitoring.
- **Nginx Proxy Manager**: the only way in from the internet.
- **Image registry**, **No-IP client** and a **Christmas card** site.

## What's here

| Folder | Contents |
|---|---|
| `apps/` | Kubernetes manifests, one folder per app. Deploy with `bash apps/apply.sh <app>` |
| `backup/` | Daily backups to a PC, a weekly off-site copy, and restore |
| `drift/` | Compares the Pi with a recorded baseline |
| `k3s/` | Pinned k3s install |
| `docs/` | Documentation and diagrams |

Start with [docs/lab.md](docs/lab.md). [CLAUDE.md](CLAUDE.md) holds the working notes and decisions
used by Claude Code. Addresses and paths are specific to my network, so treat this as an example
rather than something to install as is. Logins are never stored here.

## Licence

[MIT](LICENSE), except for:

- [EVA-UI](https://www.ff.bio/ui/evangelion) by Soham Waychal, in `apps/status/app/web/src/components/evangelion`:
  [MIT](apps/status/app/web/src/components/evangelion/LICENSE)
- `k3s/get-k3s.sh`, the unmodified [k3s](https://github.com/k3s-io/k3s) installer: Apache 2.0
