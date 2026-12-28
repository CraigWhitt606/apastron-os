# ApastronOS roadmap

Ideas and planned work, so nothing gets lost. A box is checked once the feature
is built into ApastronOS. Bigger features list their steps, so a finished design
shows as done even while the feature itself is still being built.

## Next batch (after VM testing)

Bundle these with whatever changes come out of testing ApastronOS in the VM:
one commit, one snapshot.

- [ ] **Graphical updater with update notifications** (idea from Nobara's
      updater). Design: [`docs/design/updater/`](docs/design/updater/).
      A tray icon, a one-time notification and a small updater window on top
      of `apastron-update` (which already does the checking and updating).
      - [x] Design and mockups
      - [ ] Build it
      - [ ] Test in the VM

      The plan:

      - **Tray icon:** the small logo with a corner badge for its state. Plain
        logo when up to date (hidden in the tray overflow by default), teal
        arrow when an update is ready, spinning ring while updating, amber
        badge when something needs attention (pacnew file, failed download).
      - **Notification:** shown once when a new snapshot is ready, with
        "Update now" and "Later", and a note that a restore point is made
        first. A systemd user timer runs `apastron-update --check` daily.
      - **Updater window** (opened from the tray icon or "Update now"), three
        stages:
        1. *Ready:* snapshot date, notable changes in plain language (Nvidia
           driver, KDE version, Steam/Proton, package count), download size,
           time estimate, whether a restart is needed.
        2. *Updating:* progress bar and steps: restore point created,
           downloading, installing packages, checking graphics drivers (the
           Nvidia module gate, shown so people see it's handled).
        3. *Done:* restart prompt, one line on how to roll back from the
           boot menu's Snapshots list, and a gentle note for settings files
           that have a new version (yours is always kept).

      ![Tray icon states and notification](docs/design/updater/tray-and-notification.png)

      ![Updater window: ready, updating, done](docs/design/updater/updater-window.png)
- [x] **Firewall on by default.** `ufw`: incoming blocked, outgoing allowed,
      with Steam Remote Play and local game transfers open to the home network
      only. Set up once on first start (`apastron-firewall`); an existing
      firewall setup is left alone. Confirmed in the VM.
- [ ] **Firefox: decide regular or Flatpak.** Firefox is the most exposed program
      and gets frequent security fixes. The Flatpak version updates itself
      independently of the two-week snapshots; the regular package waits for the
      next snapshot.

## Branding

- [x] **Logo.** Two stars at opposite ends of a tilted orbit, in the Nebula
      colors (pink #FF6FA8, teal #45E0C8, orbit #9A86C8 on #1A1030). Files in
      `docs/logo/` and the `apastron-branding` package. Now used by the
      installer, app launcher button, startup splash, About this System,
      fastfetch and `/etc/os-release`.
- [x] **Wallpapers.** Five Nebula wallpapers (Nebula is the default; Orbit is
      used for the login and lock screens), chosen in Desktop and Wallpaper settings.
- [x] **Nebula color schemes.** Three Plasma schemes: Nebula Deep (default),
      Nebula Soft and Nebula Dusk, in System Settings → Colors. The panel
      follows the chosen scheme. Confirmed in the VM; Deep and Soft were then made
      bolder because the panels looked too alike.
- [x] **Boot menu theme.** Nebula Deep colors and a starfield behind the Limine
      menu, and the regular kernel selected and started after 5 seconds
      (before, the menu waited on the "ApastronOS" folder). Tested with Limine
      12.12 in an emulator; still to confirm in the VM.

      ![Boot menu](docs/design/boot-menu.png)
- [x] **GitHub social preview.** Uploaded.
- [ ] **Login screen theme.** The SDDM Breeze theme shows our wallpaper; a
      matching custom theme could come later.

## Before anyone else installs ApastronOS

- [x] **Repo signing key.** Created with `tools/signing-key`; the first signed
      snapshot was built on December 21, 2026. Installs made before it don't know the key and can't update to it, so reinstall the
      test VMs from a signed ISO.
- [ ] **First stable release.** Test a signed snapshot, then run the promote workflow.
- [x] **New default packages reach existing installs.** `apastron-update`
      installs what was added to the default list since the last update and says
      what it added. Default apps the user removed stay removed.
- [ ] **Remove the "Not ready for use" warning** from the README.

## Security

Hardening that sets ApastronOS apart, without breaking games.

- [x] **Security fast lane.** A daily check compares the published snapshot with
      known security problems. When an urgent fix is out, it opens a GitHub issue
      so the maintainer can run a snapshot early, instead of waiting for the
      1st/15th. (Uses Debian's tracker and CISA's list of bugs used in attacks,
      because Arch's own tracker is barely updated since June 2025.)
      - [x] Daily check and GitHub issue
      - [x] Confirmed on GitHub with live data, and tuned (false alarms removed)
- [ ] **Sandbox for Windows games.** Windows malware running under Wine/Proton
      can read the whole home folder. Run non-Steam Windows games in a sandbox
      that only sees its own game folder.
- [x] **Transparent snapshots.** Each release publishes what changed, every
      package version, and any known security issues still open.
      - [x] Release notes: what changed since the last snapshot
      - [x] List of every package and version (`packages.txt`)
      - [x] Known security issues in the release notes
- [ ] **Verified chain end to end,** so downloads can be checked from build to
      install.
      - [x] Signed packages and package list
      - [ ] Signed ISO checksums
- [ ] **AppArmor on by default,** confining risky programs such as the browser.
- [ ] **Kernel hardening that doesn't affect games:** hide kernel addresses,
      restrict process inspection (ptrace), disable unprivileged BPF, etc.
      Test each against games and anti-cheat before shipping.
- [ ] **Privacy defaults:** encrypted DNS, Wi-Fi MAC address randomization,
      optional full-disk encryption in the installer.

## Game compatibility

Already in place: Steam's Proton, ProtonPlus (Proton-GE), Wine, Winetricks,
32-bit graphics drivers, GameMode, MangoHud, NTSync, CachyOS's game tweaks.

- [x] **umu-launcher.** Lets Lutris and Heroic run non-Steam games through
      Proton plus the community's per-game fixes. Installed by default. Check on
      a real install that both launchers pick it up.
- [x] **Proton-CachyOS** as an optional extra (`sudo pacman -S proton-cachyos-slr`).
      Not installed by default because it takes about 1.6 GB.
- [x] **Video codecs for Wine games** (GStreamer base, good, bad, ugly, libav) so
      cutscenes outside Steam don't play as black screens. 64-bit, because
      Arch's Wine no longer uses 32-bit libraries.
- [x] **Bigger shader caches** for Nvidia and Mesa (12 GB each, Nvidia cleanup
      off) in `/usr/lib/environment.d/50-apastron-shader-cache.conf`.
- [x] **No popping or crackling in game audio.** Larger minimum audio buffer
      for Proton/Wine games (`pipewire-pulse.conf.d/50-apastron-gaming.conf`)
      and audio outputs kept awake (`wireplumber.conf.d/50-apastron-no-suspend.conf`),
      which also stops USB headsets and DACs from being power-saved. Still to
      confirm on real hardware with a USB headset (HyperX Cloud III).
- [ ] **More threads for Steam's shader processing.** Steam reads
      `unShaderBackgroundProcessingThreads N` from `~/.steam/steam/steam_dev.cfg`.
      Set N from the CPU's core count on first login, without pre-creating
      Steam's folders (that could confuse Steam's own setup). Test in the VM first.
- [ ] **Full CPU speed while shaders compile.** GameMode already boosts the CPU
      during games, but not during Steam's pre-game shader step. Option: a
      command-helper recipe or welcome-app tip to switch the Plasma power
      profile to Performance.
- [ ] **Fewer Nvidia/Mesa cache wipes.** Each driver update invalidates every
      shader cache. Consider moving GPU drivers forward only when a snapshot
      brings a real fix or new hardware support, not every two weeks.
- [ ] **Windows fonts on request.** Some launchers and older games expect
      Microsoft's fonts, which can't be shipped for licensing reasons; offer a
      one-click per-game install through Winetricks.
- [ ] **Verify CachyOS game tweaks are active** (memory-map limit, split-lock
      setting, etc.) on a real install.

## User experience

- [ ] **Welcome app** on first login. Design:
      [`docs/design/welcome/`](docs/design/welcome/). Four short screens, with
      "Skip setup" on the first, and reopenable from the app menu.
      - [x] Design and mockups
      - [ ] Build it
      - [ ] Test in the VM

      The screens:
      1. *Welcome.*
      2. *Pick your colors:* Nebula Deep, Soft or Dusk, applied on click.
      3. *Graphics card:* the card, driver, Vulkan and backup kernel, using the
         same checks as `apastron status`. Needs a second version for when the
         driver isn't working, saying what's wrong and what to do.
      4. *Updates you can undo:* restore point, update, how to go back, and a
         switch for update notifications. Consider the update channel (stable
         or testing) here too.

      ![Welcome](docs/design/welcome/1-welcome.png)
      ![Pick your colors](docs/design/welcome/2-colors.png)
      ![Graphics card](docs/design/welcome/3-graphics.png)
      ![Updates](docs/design/welcome/4-updates.png)
- [x] **Snapshots you can start from the boot menu.** The first one is made at
      install, and they start to a working desktop. Confirmed in the VM.
- [x] **Clearer snapshot names in the boot menu,** such as "Fresh install" or
      "Before update to 20261228", next to the date. An update now makes one
      restore point instead of five, so older ones stay in the menu longer, and
      updating from inside a restore point is blocked. Still to confirm in the VM.
- [x] **Make "keep this snapshot" easy.** Starting an older snapshot from the
      boot menu is only a visit. `apastron restore` makes it the normal system
      again: it explains what happens, keeps the system being left as a restore
      point, and stops if anything is unexpected. Tested against the real
      limine-snapper-sync on a Btrfs test disk; its own popup was confirmed in
      the VM. Still to confirm in the VM: the command itself.
      - [ ] Have the "Restore this snapshot now!" popup open `apastron restore`
      - [ ] Clean up old "System before going back" restore points, which are
            kept until deleted by hand
- [x] **Command helper** (idea from Bazzite's `ujust`): the `apastron` command,
      with `status`, `update`, `theme`, `fix-desktop-layout` (with `--undo`)
      and `report`. Each recipe says what it will do, asks first, backs up what
      it replaces and stops on errors. Confirmed in the VM (all but `update` and
      `report`).
- [ ] **More `apastron` recipes:** `setup-controllers` (once the Xbox drivers
      are decided), `switch-channel` (stable or testing), performance mode while
      shaders compile.
- [ ] **Graphical rollback assistant:** browse snapshots and restore one
      without the boot menu or the terminal.
- [ ] **Layout choices at first login** (in the welcome app, next to the color
      choice): a few ready-made Plasma layouts (Windows-like, macOS-like,
      minimal gaming). Most of the "make it mine" benefit of extra desktops, for
      little extra testing.

## Decided against

- **OBS and streaming/creator tools preinstalled.** ApastronOS is for playing
  games; anyone who streams can install OBS themselves.
- **Async DXVK (gplasync) by default.** Hides shader stutter but has been
  flagged by some anti-cheat systems. Users can pick it per game in ProtonPlus.
- **Handheld features** (TDP, fan control, handheld controller daemons).
  Desktop-only distro.

## Later / optional

- [ ] **More desktop editions (GNOME, COSMIC, Hyprland, ...).** Each edition is
      its own ISO, defaults and Steam-session setup, and multiplies the testing
      every snapshot needs. Add them one at a time, only once the KDE edition
      and the testing routine are stable: GNOME first (mature, easiest),
      COSMIC once it settles, Hyprland last (fast-moving and hand-configured,
      hardest to ship tested defaults for).

- [ ] **Xbox controller drivers (low priority).** PlayStation controllers and
      Xbox controllers over USB or Bluetooth already work through the kernel.
      Missing: the Xbox Wireless USB dongle (needs `xone`) and fuller Xbox
      Bluetooth support (rumble, all buttons: `xpadneo`). Both are DKMS drivers
      upstream, which compile on the user's machine and can break on kernel
      updates. Build them per kernel in CI instead, like the Nvidia modules,
      and gate snapshots on them building.

- [ ] **Secure Boot support.** Sign the kernels and bootloader with our own keys.
      Mainly matters for users who need Secure Boot switched on.

- [ ] **Arch news, only where it helps (low priority).** Snapshots already keep
      most of it away from users, so this may not be worth building.
      - [ ] For the maintainer: list Arch news since the last snapshot in the
            release notes, to spot trouble before promoting.
      - [ ] For users: a short, plain notice in `apastron update`, only when they
            have to do something themselves.

## Ongoing practices

- **Urgent security fixes** (especially Firefox or the kernel): run the snapshot
  workflow manually instead of waiting for the 1st/15th, then test and promote
  quickly.
- **Done:** GitHub two-factor authentication and passkey enabled on the account
  that owns the repo.
