# REQ-NETTHINGS — the netthings tablet image

One image runs on each ex-NetThings A23 wall tablet. The image is generic:
it holds nothing that belongs to one house. Each tablet keeps its own
settings on its NAND. One script installs a tablet from a PC.

---

## REQ-NETTHINGS-001 — A generic image, with the settings on the NAND

- **Status:** active
- **Source:** sean
- **Origin:** #1302
- **Type:** constraint
- **Priority:** P2
- **Statement:** The netthings image shall hold no Wi-Fi settings, no panel
  token, no SSH host key and no SSH login key.
- **Rationale:** Sean gives tablets to other people. The person who sets up
  a tablet types the Wi-Fi details on its screen. An image with Sean's
  details or keys would give them to each person who has a tablet. Each
  tablet keeps its settings in the UBI volume `cfg` on its NAND. An image
  update does not touch that volume, so the settings stay.
- **Verification:** Inspection — `utils/netthings/initramfs/build-initramfs.sh`
- **Relations:** none

## REQ-NETTHINGS-002 — One script installs a tablet, and checks each write

- **Status:** active
- **Source:** sean
- **Origin:** #1302
- **Type:** functional
- **Priority:** P2
- **Statement:** When a person runs `install.sh` with a tablet on the PC's
  USB, the netthings installer shall erase the NAND, write each part of the
  system, read each part back, and write the SPL last.
- **Rationale:** Sean must be able to install many tablets with no manual
  steps. The SPL is last because a tablet with no SPL goes to FEL at
  power-on, so a failed install can always run again.
- **Verification:** Inspection — `utils/netthings/initramfs/nt-install`
- **Relations:** none

## REQ-NETTHINGS-003 — Each tablet has its own name and its own host key

- **Status:** active
- **Source:** sean
- **Origin:** #1302
- **Type:** functional
- **Priority:** P2
- **Statement:** The netthings tablet shall name itself
  `netthings-<the last 4 hex digits of its Wi-Fi MAC address>`, and make its
  SSH host key at its first boot and keep it in its settings.
- **Rationale:** With one name and one host key for all tablets, a person
  cannot tell the tablets apart on a network, and SSH warns at each
  connection to a different tablet.
- **Verification:** Inspection — `utils/netthings/initramfs/init`
- **Relations:** none

## REQ-NETTHINGS-004 — A new kernel boots as a trial, and a power cut never stops the boot

- **Status:** active
- **Source:** sean
- **Origin:** #1302
- **Type:** constraint
- **Priority:** P1
- **Statement:** The netthings boot shall boot a new kernel (slot kernel-b)
  at most two times as a trial, and keep the old kernel (slot kernel-a)
  until a trial boot reaches the panel's server.
- **Rationale:** The tablets are on walls in other houses. A bad update or
  a power cut must not make a tablet that only a PC with FEL can repair.
  `nt-promote` erases kernel-b only after kernel-a holds its copy, so a
  power cut at any time leaves a kernel that boots.
- **Verification:** Inspection — `utils/netthings/initramfs/nt-promote`
- **Relations:** none

## REQ-NETTHINGS-007 — The image version is a semver from a git tag

- **Status:** active
- **Source:** sean
- **Origin:** #1317
- **Type:** constraint
- **Priority:** P1
- **Statement:** The netthings image shall carry a semver version from the
  newest `netthings-v*` git tag in `/etc/netthings-version`.
- **Rationale:** Sean wants semver. A tag marks a tablet release, so pushes
  that do not concern the tablets make no new version. A build after the
  tag shows the count of commits after it (`v0.1.0+3`), and a build with
  local changes shows `+dirty`.
- **Verification:** Inspection — `utils/netthings/build.sh`,
  `utils/netthings/initramfs/build-initramfs.sh`
- **Relations:** none
