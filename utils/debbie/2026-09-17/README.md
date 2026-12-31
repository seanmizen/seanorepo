# debbie — 2026-09-17

This generation installs Debian 13 on a target machine, configures it as a
debbie server, and checks the result. It works the same way on real hardware
and in a local VM, so you can test a change in the VM before it reaches a real
machine.

Both target machines run this generation. asus is production, with the
webserver and tunnel roles. surface has no roles. Older generations are in
[`../archive/`](../archive/).

The rules a target machine must follow are in
[`requirements/`](./requirements/). Each requirement states its reason and
names the check that proves it. CI checks them on every PR. This README
tells you how to use the generation. The reasons live in the requirements and
in the comments of each script.

## Layout

| Folder | Contents | Runs on |
|---|---|---|
| `scripts/` | What you run: `1-build-iso/`, `2-serve-preseed/`, `3-provision/`, `test-vm/`. `1-build-iso/` holds one `.env` for every machine. The other steps hold one `<machine>.env` each. `lib.sh` holds the functions they share. | your computer |
| `payload/` | What the scripts send to a target machine: `preseed.cfg` (installer answers), `setup-developer-environment.sh` (toolchain and shell), `setup-server-environment.sh` (server configuration), `assert.sh` (checks). | the installer, then the target machine |
| `services/` | What runs on a target machine all the time: `release-poll.sh`, `deploy.sh`, `host-tools.sh` and `net-failover.sh`, with the systemd unit beside each. It also holds the units for cloudflared and the gated vendor upgrade. systemd starts the first three scripts from the `release` checkout. `setup-server-environment.sh` installs `net-failover.sh` in `/usr/local/lib/seanorepo`. | the target machine |
| `working/` | Output: ISOs, the SSH key, VM images. Gitignored. | — |

## Test a change in the VM

Install the tools once:

- **macOS:** `brew install qemu coreutils`
- **Linux or WSL2 on Windows 11:** `sudo apt install qemu-system-x86 qemu-system-arm qemu-utils ovmf qemu-efi-aarch64 curl python3`. On WSL2, also set `nestedVirtualization=true` in `.wslconfig` and add yourself to the `kvm` group.

Then run:

```bash
./scripts/test-vm/test-vm.sh --full      # install, configure, check (about 10 minutes)
./scripts/test-vm/test-vm.sh --assert    # reuse the cached install: configure and check
./scripts/test-vm/test-vm.sh --install   # install only
./scripts/test-vm/test-vm.sh --clean     # delete the cached images
```

The exit code is the result: `0` pass, `1` a check failed, `2` the install
failed, `3` no SSH or no proven reboot, `124` a time limit. Read the skipped
checks too. A skip names what the VM could not test.

The VM runs the architecture of your computer: arm64 on a Mac, amd64 on Linux.
debbie hardware is amd64, so a real machine tests amd64 installs. On Windows 10,
or across architectures, QEMU has no acceleration and an install takes one to
two hours.

The VM console password is `debbie`. Real target machines use your own hash.

### What a VM run cannot test

Test these on a real target machine:

- wifi: association, WPA2, and wifi after a reboot
- the real NIC and wifi drivers, and real UEFI firmware behaviour
- amd64-specific boot: BIOS/CSM, Secure Boot, `grub-efi-amd64`, CPU microcode
- disk layouts other than one virtio disk
- mDNS from another machine on the LAN, and a published port refused from another machine
- a Cloudflare tunnel that connects (no VM has credentials)
- the VPN's tailnet login and its route (no VM is on the tailnet).
  `ROLE_VPN=yes ./scripts/test-vm/test-vm.sh --assert` tests the rest of the
  VPN role. Its three login checks fail there by design: "this machine is on
  the tailnet", "it advertises the LAN subnet" and "the tailnet routes the LAN
  subnet through it".
- an unattended security update that installs, which takes weeks and a real advisory
- the deploy units with the scripts under test: the units in the VM run the
  scripts from the guest's `release` checkout, and `assert.sh` runs the scripts
  under test only against a scratch repo

## Install and configure a target machine

Follow [`scripts/README.md`](./scripts/README.md). In short:

1. `1-build-iso/build-iso.sh` builds a USB installer. **One stick installs any
   machine**, so this step runs once and never again.
2. `2-serve-preseed/serve-preseed.sh <machine>` serves the installer's answers
   while the target machine installs from the USB stick.
3. `3-provision/provision.sh <machine>` configures the target machine and
   checks it. Run it again whenever its configuration or roles change.

## Set up a Mac

`payload/setup-developer-environment.sh` installs the toolchain and shell that
every machine of Sean's gets. Target machines run it first, before the server
setup. A Mac runs it on its own:

```bash
git clone https://github.com/seanmizen/seanorepo ~/projects/seanorepo
bash ~/projects/seanorepo/utils/debbie/2026-09-17/payload/setup-developer-environment.sh
```

Do not use sudo: Homebrew refuses to run as root. It installs Homebrew,
zsh with oh-my-zsh and the shared prompt, Node and Yarn, fnm, Docker,
shist, the seanorepo clone, the git config from
`utils/config-anywhere`, and Ghostty with its config.

It rewrites `~/.zshrc` and `~/.config/ghostty/config.ghostty` on every run.
Put your own settings in `~/.zshrc.local` and `~/.config/ghostty/config.local`.
It is safe to run again whenever the file changes.

### Two Node layers

- **The system Node** comes from the package manager: Homebrew's `node`, or
  Debian's `nodejs`. It runs the system Yarn. On a server it runs the units
  and the deploy. Nothing pins its version.
- **The development Node** comes from [fnm](https://github.com/Schniz/fnm), on
  the Mac and WSL only. Each run installs the newest Node LTS and makes it the
  default. In a new zsh, `node` and `npm` run on that Node. On Debian, `yarn`
  does too, because apt's `yarnpkg` starts with `#!/usr/bin/env node`. When you
  `cd` into a project that names a Node in `engines.node`, `.node-version` or
  `.nvmrc`, fnm selects an installed Node that matches. If no installed Node
  matches, run `fnm install <version>`.

A server gets no fnm, so a deploy from an SSH prompt runs on `/usr/bin/node`,
the same as the timer (REQ-DEPLOY-004). `nvm` is a zsh function that prints a
message, because nvm is not installed. On WSL, the generated `~/.zshrc`
removes the Windows Node directories (nvm-windows and the Node.js installer)
from `PATH`, and keeps the other Windows entries.

fnm does not manage npm, and each Node includes its own npm. A project that
needs a newer npm runs `npm install --global npm@<major>` in its fnm Node.
Do it again after fnm installs a new patch of that Node.

## Roles

Roles set what a target machine does. Set them in
`scripts/3-provision/<machine>.env`. **An unset role is off.** Each run of
`provision.sh` makes the target machine match the file.

| Roles | The target machine | Sites published on | How many |
|---|---|---|---|
| none | tracks `release`. From outside the LAN, reachable through a `ROLE_VPN` machine | — | any |
| `ROLE_WEBSERVER=yes` | also runs the sites | the LAN | any |
| `ROLE_WEBSERVER=yes` and `ROLE_TUNNEL=yes` | also runs the Cloudflare tunnel | loopback only | exactly one |
| `ROLE_VPN=yes` (with any other roles) | also routes the LAN for the owner's Tailscale devices | — | one or more (failover) |

asus has all three roles. The tunnel needs the webserver role on the same
machine. The VPN needs no other role. A LAN webserver keeps
its own data, separate from the public machine's. To see a machine's roles:
`ssh srv@<name>.local ls /etc/seanorepo/roles`.

### Move the tunnel from machine A to machine B

A runs the sites and the tunnel. B has whatever roles you gave it. This moves
the public traffic to B with no gap, and keeps A one command from taking it back.

Ordering matters more than anything else here. **The tunnel must not start
before the sites are up.** `provision.sh` enables the tunnel and reboots, but
the sites arrive when the release poller fires at `OnBootSec=3min`. Give B the
tunnel role and walk away, and for three minutes it holds the tunnel with
nothing behind it, while Cloudflare balances half your traffic into it.

#### 1. Make B serve everything, on the LAN

`ROLE_WEBSERVER=yes` and **no** `ROLE_TUNNEL` in `3-provision/<B>.env`.

```bash
scripts/3-provision/provision.sh <B>
```

Without the tunnel role B publishes on the LAN, so you can see it.

#### 2. Copy what does not travel in git

The tunnel credential is host-specific and in no repository:

```bash
scp apps/cloudflared/credentials/<uuid>.json srv@<B>.local:/tmp/
ssh srv@<B>.local 'install -d -m 0700 ~/projects/seanorepo/apps/cloudflared/credentials \
  && install -m 0600 /tmp/<uuid>.json ~/projects/seanorepo/apps/cloudflared/credentials/ && rm /tmp/<uuid>.json'
```

Check the `uuid` matches `tunnel:` in `apps/cloudflared/config.yml`, or B
serves a different tunnel and every hostname moves with it.

Then each file in [Server secrets](#server-secrets), and any site data.
Without a file on the list, the deploy on B stops and names the file.

The crm streams its database to R2 (`apps/crm/README.md`, "Backups"). Two
machines must never stream to the same bucket. On B, remove `CRM_R2_BUCKET`
from `/etc/seanorepo/crm-r2.env` until A stops the crm. Keep the file: the
deploy needs it. To get the data on B, run the restore commands with
`-e CRM_R2_BUCKET=crm` after `run`.

#### 3. Deploy, and prove B on the LAN

```bash
ssh srv@<B>.local '~/projects/seanorepo/utils/debbie/2026-09-17/services/deploy.sh --force'
for p in 4000 4020 4021 4030 4042 4060 4100; do printf "%s " "$(curl -s -m5 -o /dev/null -w %{http_code} http://<B-ip>:$p/)"; done
```

Click the sites. Check the data. This is the last moment anything is cheap.

#### 4. Give B the tunnel role

`ROLE_TUNNEL=yes` in `3-provision/<B>.env`, then:

```bash
scripts/3-provision/provision.sh <B>
```

The reboot starts the tunnel, and the changed boot id makes B deploy again -
this time publishing on **loopback only**, because a tunnel machine must not
answer on the LAN (REQ-SERVER-002). The LAN addresses stop working. That is
the intended result.

**Watch for the three-minute window.** If B holds the tunnel before its
containers are up, take it out until they are:

```bash
ssh -t srv@<B>.local sudo systemctl stop custom-cloudflared.service
# ...wait for the deploy, then:
ssh -t srv@<B>.local sudo systemctl start custom-cloudflared.service
```

#### 5. Both machines serve. Check, then stop A

Cloudflare balances across both connections, so there is no gap. Probe each
hostname more than once - a single 200 does not prove both machines answer:

```bash
for u in seanmizen.com carolinemizen.art planning-poker.seanmizen.com inside.seanmizen.com crm.seanmizen.com
do printf "%-26s " "$u"; for i in 1 2 3; do printf "%s " "$(curl -s -m12 -o /dev/null -w %{http_code} https://$u)"; done; echo; done
```

Take no admin writes in this window: a write can land on either machine.

```bash
ssh -t srv@<A>.local sudo systemctl disable --now custom-cloudflared.service
```

The unit is `custom-cloudflared.service` on a machine that runs this
generation, and `cloudflared-custom.service` on a machine that runs the archived
2025-10-08b generation. `systemctl list-units "*cloudflared*"` names it.

#### Rollback

One command on each machine, while A runs:

```bash
ssh -t srv@<A>.local sudo systemctl enable --now custom-cloudflared.service
ssh -t srv@<B>.local sudo systemctl stop custom-cloudflared.service
```

Leave A powered for a week. That is also what keeps any data you did not copy.

#### Things that bite

- **A secret file edited for a LAN test survives every deploy.** `deploy.sh`
  never changes a file in `/etc/seanorepo/`. A `CORS_ORIGIN` pointed at a LAN
  address gives a public site that refuses its own frontend. Put it back
  before step 4.
- **A frontend rebuilt with a LAN `API_URL` does not survive** - `deploy.sh
  --force` rebuilds it with `/api`. Run it anyway, to be sure.
- **`working/id_ed25519` is not the admin key.** A machine installed by this
  generation trusts `payload/seanorepo-admin.pub`. On a machine that trusts a
  different key, add the new key beside the old one. Prove that it works
  **before** you remove anything. sshd refuses passwords, so a wrong
  `authorized_keys` leaves only the console.

## Server secrets

Each app secret file on a target machine is in `/etc/seanorepo/`
(REQ-SERVER-021). The directory is `root:srv`, mode 0750.
`setup-server-environment.sh` makes it. Each file is `root:srv`, mode 0640:
root writes it, and `srv` reads it, because `docker compose` runs as `srv`.
No file is in git, and no script writes one.

`services/server-secrets.list` names the files that a machine with
`ROLE_WEBSERVER=yes` must have. Before `yarn prod:docker`, `deploy.sh` stops
with an error that names each missing file (REQ-SERVER-022). The crm demo
files are optional: without `crm-demo.env`, the demo is off. `house.env`
is optional too.

| File | Values | Read by | Issue a value again |
|---|---|---|---|
| `autosam.env` | `AUTOSAM_EDIT_KEY` | autosam (`frontend`) | `openssl rand -hex 32`. Give the new key to each editor. |
| `caroline.env` | `JWT_SECRET`, `COOKIE_SECRET`, `SMTP_HOST`, `SMTP_PORT`, `SMTP_USER`, `SMTP_PASS`, `ADMIN_EMAILS`, `FRONTEND_URL`, `CORS_ORIGIN`, `UPLOADS_URL`, and the other keys in `caroline-be/.env.example` | caroline-be (`backend`) | `JWT_SECRET`, `COOKIE_SECRET`: `openssl rand -base64 32`. A new value signs each admin out. `SMTP_PASS`: a Gmail app password of `9mazes@gmail.com` (Google account → Security → App passwords). Revoke the old one there. |
| `cron.env` | `SMTP_HOST`, `SMTP_PORT`, `SMTP_USER`, `SMTP_PASS`, `CRON_EMAIL_TO` | cron (`cron`) | `SMTP_*`: the same lines as `caroline.env`. `CRON_EMAIL_TO`: the address that gets the job emails. `apps/cron/README.md` has the values. |
| `crm.env` | `CRM_ADMIN_EMAIL`, `SMTP_HOST`, `SMTP_PORT`, `SMTP_USER`, `SMTP_PASS` | crm (`crm`) | `SMTP_PASS`: the same Gmail app password as `caroline.env`. |
| `crm-r2.env` | `CRM_R2_BUCKET`, `CRM_R2_ENDPOINT`, `LITESTREAM_ACCESS_KEY_ID`, `LITESTREAM_SECRET_ACCESS_KEY` | the crm Litestream sidecar (`litestream`) | Cloudflare dashboard → R2 → Manage API tokens → Create API token, *Object Read & Write*, the bucket `crm` only. Delete the old token. |
| `inside.env` | `JWT_SECRET`, `COOKIE_SECRET`, `SMTP_HOST`, `SMTP_PORT`, `SMTP_USER`, `SMTP_PASS`, `ADMIN_EMAILS`, `SITE_NAME`, `FRONTEND_URL`, `CORS_ORIGIN`, and the other keys in `inside-be/.env.example` | inside-be (`backend`) | As `caroline.env`. |
| `house.env` (optional) | `HOUSE_ACCESS_TEAM_DOMAIN`, `HOUSE_ACCESS_AUD` | house-be (`backend`) | No secret. The team domain of Cloudflare Zero Trust, and the output `house_admin_access_aud` of `infra/cloudflare`. Without the file, the house admin routes answer 503. |
| `habits.env` | `SMTP_HOST`, `SMTP_PORT`, `SMTP_USER`, `SMTP_PASS` | habits-be (`backend`) | `SMTP_*`: the same lines as `caroline.env`. |
| `crm-demo.env` (optional) | `CRM_ADMIN_EMAIL`, `CRM_UNSAFE_DEMO_LOGIN` | the crm demo (`crm-demo`) | No secret. `apps/crm/README.md`, "Demo", has the values. |
| `crm-demo-r2.env` (optional) | the four values of `crm-r2.env`, for the bucket `crm-demo` | the demo Litestream sidecar (`litestream-demo`) | As `crm-r2.env`, for the bucket `crm-demo` only. Never the key of `crm`. |

Each app README names its values. The services are in each app's
`docker-compose.yml`. Each dev service reads its own file in the checkout.

Add or change a file:

```bash
ssh -t srv@<name>.local
sudoedit /etc/seanorepo/<file>.env
sudo chown root:srv /etc/seanorepo/<file>.env && sudo chmod 0640 /etc/seanorepo/<file>.env
cut -d= -f1 /etc/seanorepo/<file>.env    # the names, with no values
~/projects/seanorepo/utils/debbie/2026-09-17/services/deploy.sh --force
```

`/etc/seanorepo/` also holds the role flags (`roles/`). A file that only a
root service reads is `root:root`, mode 0600.

## Operate a target machine

All commands run from your computer. Replace `<name>` with the target machine's
`SERVER_NAME`.

| To | Run |
|---|---|
| follow the release poller and deploys | `ssh srv@<name>.local journalctl -u custom-release-poll.service -u custom-deploy.service -f` |
| see the deploy's own lines only (started, failed, done) | `ssh srv@<name>.local journalctl -u custom-deploy.service -p info` |
| see the deploy failures only, with the output of each failed tool | `ssh srv@<name>.local journalctl -u custom-deploy.service -p err` |
| see which apps a deploy built or did not build, and why | `ssh srv@<name>.local journalctl -u custom-deploy.service -p info \| grep prod-docker-all` |
| build and start every app now, whatever changed | `ssh srv@<name>.local ~/projects/seanorepo/utils/debbie/2026-09-17/services/deploy.sh --force` |
| check whether an update needs a reboot | `ssh srv@<name>.local cat /var/run/reboot-required` |
| see recent security updates | `ssh srv@<name>.local 'journalctl -u unattended-upgrades --no-pager \| tail -40'` |
| reboot or power off | `ssh srv@<name>.local sudo systemctl reboot` (or `poweroff`) |
| check the tunnel | `ssh srv@<name>.local systemctl status custom-cloudflared.service` |

The power button does nothing (REQ-SERVER-001). If SSH does not answer, hold
the power button for four seconds. The firmware then cuts the power.

Security updates install automatically. The target machine never reboots on
its own, so a kernel fix waits until you reboot it.

### Which apps a deploy builds

A deploy builds only the apps that changed since the last deployed commit
(REQ-DEPLOY-008). It does every app after a reboot, after a failed deploy, and
when it cannot be sure. To see the selection for a commit, run this in a
checkout. It builds nothing:

```bash
echo "apps/habits habits" | node scripts/select-apps.mjs --since <sha>
```

An app with no change starts with the image that it has. So a deploy also
applies a changed file in `/etc/seanorepo`, and starts a container that somebody
stopped. A change to such a file does not start a deploy. To apply it now, run
this on the machine:

```bash
cd ~/projects/seanorepo && yarn workspace <app> prod:docker
```

**Run `deploy.sh --force` at intervals, for example one time each month.** An
app that the deploy does not build gets no new base image, so it also gets no
security fix from that image.

At its end, each deploy trims the Docker build cache to 20 GB
(REQ-DEPLOY-009).

### Change a file that setup writes

Line 1 of most files that setup writes under `/etc` is a `# Managed by` header
(`//` in an apt file). Setup replaces such a file when its content is
different. To keep your own version, delete the header line. Setup then
leaves the file as it is, and logs its name (REQ-NETWORK-003). To give the
file back to setup, delete it. The next provisioning run writes it again.

A hand-written Wi-Fi stanza in `/etc/network/interfaces.d/<iface>` is the
usual example. Give it no header, so that setup keeps its `wpa-conf` line.

### Upgrade or roll back cloudflared

`custom-vendor-upgrade.timer` updates it, once a day at about 05:30. It
installs a version only when it has been the newest version for 7 days
(REQ-SERVER-015). After the install it restarts the tunnel.

```bash
# what the timer did, and what it waits for
ssh srv@<name>.local journalctl -u custom-vendor-upgrade.service -n 20
```

To upgrade now, without the wait:

```bash
ssh -t srv@<name>.local 'sudo apt-get update && sudo apt-get install --only-upgrade cloudflared \
  && sudo systemctl restart custom-cloudflared.service'
```

**Roll back.** Hold the package after the rollback, or the timer upgrades it
again after 7 days. `sudo apt-mark unhold cloudflared` ends the hold.
Cloudflare's apt repository holds only the newest version, so apt cannot
install an older one. Use the `.deb` from the GitHub release:

```bash
ssh -t srv@<name>.local 'v=<version>; a=$(dpkg --print-architecture); \
  curl -fsSLO https://github.com/cloudflare/cloudflared/releases/download/$v/cloudflared-linux-$a.deb \
  && sudo dpkg -i cloudflared-linux-$a.deb && sudo apt-mark hold cloudflared \
  && sudo systemctl restart custom-cloudflared.service'
```

The unit runs `/usr/bin/cloudflared`, the path that the package installs.
dpkg replaces a binary in one step, so there is no moment when the unit
points at a missing file.

### Set up the Cloudflare tunnel

Only the machine with `ROLE_TUNNEL=yes` needs this. The credentials are in no
repository.

1. On a computer with a Cloudflare login:
   ```bash
   cloudflared tunnel login
   cloudflared tunnel create debbie                    # writes ~/.cloudflared/<uuid>.json
   ```
   Do not use `cloudflared tunnel route dns`. The DNS records are in
   `infra/cloudflare/` (OpenTofu). Add the tunnel and its records there.
2. Copy the credentials to the target machine, as `srv`:
   ```bash
   install -m 600 <uuid>.json ~/projects/seanorepo/apps/cloudflared/credentials/<uuid>.json
   ```
3. Make `apps/cloudflared/config.yml` name the same tunnel:
   ```yaml
   tunnel: <uuid>
   credentials-file: ./credentials/<uuid>.json
   ```
4. Run `provision.sh <machine>` again. It enables the tunnel when the machine
   has the tunnel role and the credentials are present.

### VPN (Tailscale)

The tailnet is the only way to reach a target machine over SSH from outside
the LAN (REQ-NETWORK-005). The machine with `ROLE_VPN=yes` (asus) is a
Tailscale subnet router (REQ-NETWORK-006). A device on the owner's tailnet
reaches every LAN device at its LAN address, for example
`ssh srv@<LAN address>` or the router's admin page, from any network. The
`ROLE_VPN` machine itself answers at its tailnet name: `ssh srv@<name>`. It
opens no port: tailscaled dials out, and uses Tailscale's relay on 443/tcp
when no direct path exists.

A machine without `ROLE_VPN` is reachable from outside the LAN only while a
`ROLE_VPN` machine is up. A second `ROLE_VPN` machine gives failover (see
"More than one VPN machine" below).

The tailnet uses a personal login on the free Personal plan. A tailnet on a
custom domain counts as business use and starts a paid trial.

**Limit.** `<name>.local` names do not resolve through the VPN, because mDNS
does not cross a router. Use the LAN address, or the host's tailnet name.

#### Set it up, once

1. Provision with `ROLE_VPN=yes` in `3-provision/<name>.env`. At the end, the
   run prints the login command with the LAN subnet in it.
2. Run that command, and open the URL that it prints. Approve the machine as
   the tailnet owner:

   ```bash
   ssh -t srv@<name>.local sudo tailscale up --advertise-routes=<LAN subnet>
   ```

3. In the admin console (`login.tailscale.com/admin/machines`), for the
   machine:
   - **Edit route settings**: approve the LAN subnet.
   - **Disable key expiry**. Without this, the machine leaves the tailnet after
     180 days.
4. Check: `./provision.sh <name> --assert`. The VPN section passes only after
   steps 2 and 3.

#### Add a device

Install the Tailscale app and sign in with the tailnet owner's login. A phone
uses the LAN route with no setting. On a laptop that is on the LAN itself,
leave **Use Tailscale subnets** off at home.

#### More than one VPN machine

Any machine can have `ROLE_VPN=yes`, and more than one can at the same time.
Set up each one with the steps above. Each one advertises the same LAN subnet.
Tailscale sends all traffic through the router that joined the tailnet first.
When that router is out of contact for more than 15 seconds, traffic moves to
another one. You cannot choose the primary. So a second VPN machine keeps the
LAN reachable when the first one is down. asus is the primary.

#### Move the role to another machine

Provision the old machine without `ROLE_VPN`: it logs out and removes
tailscale. Then set up the new machine. Remove the old machine in the admin
console.
