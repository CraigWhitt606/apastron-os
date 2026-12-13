# ApastronOS roadmap

Ideas and planned work, so nothing gets lost. Check items off as they land.

## Next batch (after VM testing)

Bundle these with whatever changes come out of testing ApastronOS in the VM:
one commit, one snapshot.

- [ ] **Update notifications.** A background check (e.g. daily) that shows a KDE
      notification when a new stable snapshot is available, with an "Update"
      button. `apastron-update --check` already does the checking; this needs a
      systemd user timer plus the notification.
- [ ] **Firewall on by default.** Add `ufw` (the Plasma firewall settings page is
      already installed but has nothing behind it) and enable it with sensible
      defaults: block incoming, allow outgoing.
- [ ] **Firefox: decide regular or Flatpak.** Firefox is the most exposed program
      and gets frequent security fixes. The Flatpak version updates itself
      independently of the two-week snapshots; the regular package waits for the
      next snapshot.

## Branding

- [ ] **Logo.** Design an ApastronOS logo. The name suggests an idea: a binary
      star, two stars on their orbits at their farthest apart. Needed as a square
      icon (SVG, plus PNGs at 256 and 512 px) and a wide version with the name.
      Places it goes:
      - Installer: `archiso/airootfs/etc/calamares/branding/apastron/`
        (`logo.png`, `welcome.png`; currently a placeholder "A")
      - App launcher button on the panel (Kickoff's "start-here" icon)
      - Login screen (SDDM) and the Plasma startup splash
      - System info (`/etc/os-release` LOGO field, shown by fastfetch and
        System Settings → About this System)
      - GitHub repo social preview image and README header

## Before anyone else installs ApastronOS

- [ ] **Repo signing key.** Create the GPG key, add the `GPG_PRIVATE_KEY` and
      `GPG_KEY_ID` secrets to GitHub (see README → Getting started).
- [ ] **First stable release.** Test a signed snapshot, then run the promote workflow.
- [ ] **Remove the "Not ready for use" warning** from the README.

## Later / optional

- [ ] **Xbox controller drivers (low priority).** PlayStation controllers and
      Xbox controllers over USB or Bluetooth already work through the kernel.
      Missing: the Xbox Wireless USB dongle (needs `xone`) and fuller Xbox
      Bluetooth support (rumble, all buttons: `xpadneo`). Both are DKMS drivers
      upstream, which compile on the user's machine and can break on kernel
      updates. Build them per kernel in CI instead, like the Nvidia modules,
      and gate snapshots on them building.

- [ ] **Secure Boot support.** Sign the kernels and bootloader with our own keys.
      Mainly matters for users who need Secure Boot switched on.

## Ongoing practices

- **Urgent security fixes** (especially Firefox or the kernel): run the snapshot
  workflow manually instead of waiting for the 1st/15th, then test and promote
  quickly.
- **Done:** GitHub two-factor authentication and passkey enabled on the account
  that owns the repo.
