<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/logo/apastron-wordmark-dark.svg">
    <img src="docs/logo/apastron-wordmark-light.svg" alt="ApastronOS" width="420">
  </picture>
</p>

# ApastronOS

*Furthest from what breaks.*

> ⚠️ **Not ready for use.** ApastronOS is in early development. Current builds are
> test snapshots for the developer's own testing. Don't install them on
> anything you care about.

Planned work and ideas are tracked in [ROADMAP.md](ROADMAP.md).

A desktop gaming distro built on CachyOS and Arch. It uses KDE Plasma (Wayland) and is designed around one goal: **updates should never break your Nvidia, AMD or Intel graphics**.

## How it stays unbreakable

| # | Safeguard | Where |
|---|-----------|-------|
| 1 | **Frozen snapshots.** Users never pull from live mirrors. Every two weeks CI freezes Arch (one day of the Arch Linux Archive) and copies the CachyOS packages we use into a GitHub release. Systems are pinned to one snapshot and only move to snapshots you've promoted. | `snapshot/`, `.github/workflows/` |
| 2 | **Prebuilt Nvidia modules, gated in CI.** CachyOS's prebuilt modules are pinned to exact kernel versions. CI refuses to publish if any module doesn't match its kernel. Nothing compiles on the user's machine: a pacman hook blocks DKMS drivers and the wrong driver branch. | `make-snapshot.sh` §4a, `nvidia-guard` |
| 3 | **LTS fallback kernel.** `linux-cachyos-lts` and its own Nvidia module are always installed, each with a Limine boot entry. | `system.txt`, `apastron-postinstall` |
| 4 | **Bootable Btrfs snapshots.** snap-pac snapshots before and after every pacman run, and `apastron-update` takes one before each update. limine-snapper-sync puts them in the boot menu. `/home` is never rolled back. | `apastron-setup-snapper`, Calamares `mount.conf` |

### Graphics drivers

`apastron-hwdetect` reads the GPU's PCI ID and installs the matching driver:

| GPU | Driver |
|-----|--------|
| RTX 20/30/40/50, **GTX 16-series** | current branch, open modules (`linux-cachyos-nvidia-open`) |
| GTX 900 / GTX 10-series | 580 legacy branch (`linux-cachyos-nvidia-580xx`). Different package names, so it can never be upgraded onto 590+. |
| GTX 700 and older (Kepler) | unsupported, uses nouveau |
| AMD / Intel (incl. Arc) | Mesa + RADV/ANV, always installed. Old GCN 1/2 Radeons are switched from `radeon` to `amdgpu`. |

It also handles:

- early KMS
- `nvidia-drm.modeset=1 fbdev=1`
- keeping VRAM contents through suspend
- KWin's primary GPU when CPU graphics is left enabled

It runs again at every boot, so swapping your graphics card just works (one extra reboot). Exceptions go in `/etc/apastron/nvidia-overrides`.

### KDE

- **Plasma on Wayland only.** Plasma 6.8 drops the X11 session, and both Nvidia branches support explicit sync.
- **Lean package set:** no Discover (it would bypass the snapshot pipeline), and Baloo file indexing is off.
- **Tearing allowed for fullscreen games** that ask for it, for the lowest latency.
- **Login screen:** a Wayland SDDM greeter, plus a **Steam Big Picture** (Gamescope) session option.
- **Preinstalled:** Steam, Lutris, Heroic, ProtonPlus, umu-launcher, MangoHud and GameMode.
- **Three color schemes:** Nebula Deep (default), Nebula Soft and Nebula Dusk, plus five matching wallpapers.

### Gaming defaults

- **Bigger shader caches** (12 GB) for Nvidia and Mesa, so games stutter less.
- **Game audio without popping:** a larger minimum buffer for Proton and Wine games, and audio devices that stay awake.
- **Video codecs for Wine,** so cutscenes outside Steam can play.
- **Optional:** Proton-CachyOS, with `sudo pacman -S proton-cachyos-slr`.

### Security

- **Signed packages.** Systems installed from a signed ISO refuse packages or package lists that weren't signed by ApastronOS (or by CachyOS and Arch, for theirs).
- **Daily security check.** Snapshots are held back for testing, so a daily job looks for serious problems that shouldn't wait and opens an issue when a fix is ready. Urgent means used in real attacks, or severity 9 and up. It can't see inside bundles such as Steam, Proton or Heroic's built-in browser.
- **Firewall on by default.** Incoming connections are blocked. Steam Remote Play and local game transfers are open to the home network only.

## Layout

```
config.env                  names, upstream URLs, kernels (single source of truth)
snapshot/
  package-sets/*.txt        what gets installed and frozen (edit these to change packages)
  make-snapshot.sh          build + gate + assemble one snapshot repo
  write-channel.sh          point testing/stable at a snapshot (never backwards)
  release-notes.sh          write what changed since the last snapshot
  security-check.sh         list known security problems that already have a fix
  security-issue.sh         open, update or close the GitHub issue about urgent ones
packages/
  apastron-system/          apastron command, hwdetect, guard hooks, apastron-update, firewall, postinstall, snapper setup
  apastron-kde-settings/    Plasma defaults, SDDM, Steam session, startup splash
  apastron-branding/        Logo, icons, wallpapers, boot menu theme, fastfetch logo, system name
  apastron-keyring/         repo signing key
archiso/                    live ISO overlay (merged over Arch's releng) + Calamares config
ci/build-iso.sh             builds the ISO from a published snapshot
.github/workflows/          snapshot.yml (1st + 15th), promote.yml (manual), security.yml (daily)
tools/signing-key           create, check and restore the package signing key
tools/check-nothing-lost    compare a new copy with the repo before replacing it
docs/                       logo files and design mockups
```

## Getting started

1. **Create a GitHub repo** and push this project. Under Settings → Actions → General → Workflow permissions, choose **Read and write**.
2. **Make a signing key** (recommended; unsigned works for testing). Log in with `gh auth login`, then:
   ```bash
   bash tools/signing-key
   ```
   It creates the key, saves a locked backup, and gives GitHub only the signing part (secrets `GPG_PRIVATE_KEY` and `GPG_KEY_ID`). Keep the backup and its passphrase in separate places. `--check FILE` tests a backup and `--restore FILE` sends GitHub its part again. For a fork, set `APASTRON_REPO=owner/repo`.
3. **Run the `snapshot` workflow** manually (Actions → snapshot → Run). It publishes `snapshot-YYYYMMDD` with the repo and the ISO, and points the `testing` channel at it.
4. **Test it**, first in a VM, then on real hardware ([TESTING.md](TESTING.md)).
5. **Run `promote`** with that snapshot id. Stable users get it on their next `apastron-update`.

After that, snapshots arrive automatically on the 1st and 15th. You test and promote. Release notes write themselves: a testing snapshot is compared with the one before it, and a promoted one with the last stable. The "ApastronOS itself" part comes from commit messages, so write those for readers.

GitHub switches off scheduled jobs after 60 days without a commit. If that happens, turn them back on from the Actions tab.

## User commands

```bash
apastron status                 # version, updates, kernel, graphics, health
apastron update                 # install the newest tested update
apastron theme                  # switch between Nebula Deep, Soft and Dusk
apastron restore                # run inside a boot-menu snapshot to go back to it for good
apastron fix-desktop-layout     # default panel and desktop back (--undo to revert)
apastron report                 # collect logs into one file for troubleshooting
```

The tools behind it can also be used directly:

```bash
sudo apastron-update            # move to the newest tested snapshot (snapshot taken first)
apastron-update --status        # channel, snapshot, driver profile
sudo apastron-update --channel testing
apastron-hwdetect               # show detected GPUs and chosen driver
sudo apastron-hwdetect --install
```

Plain `sudo pacman -S <pkg>` works normally for installing software. `pacman -Syu` is harmless, but finds nothing new because the system is pinned.

**If an update breaks something:** reboot, open the Limine menu, and either pick the LTS kernel or boot the snapshot from before the update.

## Verify on your first build

These details couldn't be confirmed without building on Arch. Each one fails loudly if it's wrong:

- **Installer:** Calamares is built from the official source (`installer/calamares/`) during every ISO build, against that snapshot's libraries, so it can't go stale. To update it, change `pkgver` in its PKGBUILD to a newer upstream release tag.
- **Limine tooling:** `apastron-postinstall` probes for `limine-mkinitcpio` / `limine-update` and falls back to writing `limine.conf` itself. Check the `/etc/default/limine` keys against the installed `limine-mkinitcpio-hook`, and confirm snapshots appear in the boot menu.
- **CachyOS signing key:** `CACHYOS_KEY_ID` in `config.env`. The snapshot fails with the actual key fingerprint if it's different.
- **Arch Linux Archive:** fine while developing and for a small user base. If you grow, point `ARCH_ARCHIVE_URL` at your own mirror snapshot to avoid loading the archive.
