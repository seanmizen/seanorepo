---
paths:
  - "utils/debbie/**"
  - "apps/cloudflared/**"
  - "scripts/promote-release.sh"
  - "**/docker-compose*.yml"
---

# Deployment

Production is the home server **asus** (`ROLE_WEBSERVER` and `ROLE_TUNNEL`).
**surface** is a second machine with no roles: it tracks `release` and serves
nothing. Both run the `utils/debbie/2026-09-17` generation. No machine uses
the names `debbie` or `trixie2` now.

The flow:

1. Merge to `main`. Nothing deploys.
2. `yarn release` (runs `scripts/promote-release.sh`) fast-forwards
   `origin/release` to `main`. Run it only when Sean asks.
3. On every machine, `custom-release-poll.timer` checks `origin/release`
   every two minutes. When it moves, the checkout moves and
   `custom-deploy.service` runs `utils/debbie/2026-09-17/services/deploy.sh`.
   That script runs `yarn prod:docker --since <last deployed commit>`, which
   builds only the apps that changed (REQ-DEPLOY-008). It restarts cloudflared
   only if `apps/cloudflared/config.yml` changed.

`scripts/select-apps.mjs` finds the inputs of each app in its compose file and
dockerfiles. A new app needs no list. Each other app starts with the image that
it has, and gets a changed secret file. It gets no new base image: run
`deploy.sh --force` for that.

Before you ask Sean to release, run `yarn prod:docker` locally, then
`scripts/test-deployment.sh`. If ports or hostnames changed,
update `apps/cloudflared/config.yml` in the same PR.

```bash
ssh srv@asus journalctl -u custom-release-poll.service -u custom-deploy.service -f
ssh srv@asus journalctl -u custom-deploy.service -p info    # the deploy's own lines
ssh srv@asus ~/projects/seanorepo/utils/debbie/2026-09-17/services/deploy.sh --force
```

Each deploy line has a level. Tool output is at debug. See
`.claude/rules/logging.md`.

Provisioning, roles, moving the tunnel between machines, and the VPN
(Tailscale, the only way in from outside the LAN) are all in
`utils/debbie/2026-09-17/README.md`. Read it before you change anything under
`utils/debbie/`.

Things that are not in git and live only on the machine: the app secret
files in `/etc/seanorepo/` (REQ-SERVER-021), the Cloudflare tunnel credential
in `apps/cloudflared/credentials/`, and the SQLite/upload Docker volumes.
Never `git clean` a server checkout. `deploy.sh` stops before
`yarn prod:docker` when a file in
`utils/debbie/2026-09-17/services/server-secrets.list` is missing. The
debbie README "Server secrets" table names each file.
