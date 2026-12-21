# ApastronOS roadmap

Ideas and planned work, so nothing gets lost. Check items off as they land.

## Next batch (after VM testing)

Bundle these with whatever changes come out of testing ApastronOS in the VM:
one commit, one snapshot.

- [ ] **Graphical updater with update notifications** (idea from Nobara's
      updater). Design: [`docs/design/updater/`](docs/design/updater/).
      A tray icon, a one-time notification and a small updater window on top
      of `apastron-update` (which already does the checking and updating):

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
- [ ] **Firewall on by default.** Add `ufw` (the Plasma firewall settings page is
      already installed but has nothing behind it) and enable it with sensible
      defaults: block incoming, allow outgoing.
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
- [ ] **GitHub social preview.** Upload `docs/logo/social-preview.png` in the
      repo's Settings → General → Social preview.
- [x] **Nebula color schemes.** Three Plasma schemes: Nebula Deep (default),
      Nebula Soft and Nebula Dusk, in System Settings → Colors. The panel
      follows the chosen scheme. Still to confirm in the VM.
- [x] **Boot menu theme.** Nebula Deep colors and a starfield behind the Limine
      menu, and the regular kernel selected and started after 5 seconds
      (before, the menu waited on the "ApastronOS" folder). Tested with Limine
      12.12 in an emulator; still to confirm in the VM.

      ![Boot menu](docs/design/boot-menu.png)

- [ ] **Login screen theme.** The SDDM Breeze theme shows our wallpaper; a
      matching custom theme could come later.

## Before anyone else installs ApastronOS

- [ ] **Repo signing key.** Run `bash tools/signing-key` once, then check that
      the next snapshot log says "Everything is signed". Installs made before
      the first signed snapshot don't know the key and can't update to it, so
      reinstall the test VMs from the first signed ISO.
- [ ] **First stable release.** Test a signed snapshot, then run the promote workflow.
- [ ] **New default packages reach existing installs.** `apastron-update`
      only upgrades what's installed, so packages later added to
      `system.txt` reach new installs only. Make the update tool also install
      anything on the default list that's missing (and say what it added).
- [ ] **Remove the "Not ready for use" warning** from the README.

## Security

Hardening that sets ApastronOS apart, without breaking games.

- [ ] **Security fast lane.** CI checks every snapshot against Arch's security
      advisories (`arch-audit`). When a serious fix lands for something we ship
      (Firefox, the kernel, ...), build an out-of-cycle snapshot and alert the
      maintainer, instead of waiting for the 1st/15th.
- [ ] **Sandbox for Windows games.** Windows malware running under Wine/Proton
      can read the whole home folder. Run non-Steam Windows games in a sandbox
      that only sees its own game folder.
- [ ] **Transparent snapshots.** Each release publishes what changed, every
      package version, and any known security issues still open (build on the
      manifest CI already writes).
- [ ] **Verified chain end to end.** Signed repo (above) plus signed ISO
      checksums, so downloads can be verified from build to install.
- [ ] **AppArmor on by default,** confining risky programs such as the browser.
- [ ] **Kernel hardening that doesn't affect games:** hide kernel addresses,
      restrict process inspection (ptrace), disable unprivileged BPF, etc.
      Test each against games and anti-cheat before shipping.
- [ ] **Privacy defaults:** encrypted DNS, Wi-Fi MAC address randomization,
      optional full-disk encryption in the installer.

## Game compatibility

Already in place: Steam's Proton, ProtonPlus (Proton-GE), Wine, Winetricks,
32-bit graphics drivers, GameMode, MangoHud, NTSync, CachyOS's game tweaks.

- [ ] **umu-launcher.** Lets Lutris and Heroic run non-Steam games through
      Proton plus the community's per-game fixes (protonfixes), so Epic, GOG
      and other games get the same fixes Steam games do. Probably the biggest
      compatibility win.
- [ ] **Proton-CachyOS** as an extra compatibility tool in Steam (already in
      the CachyOS repo we use).
- [ ] **32-bit media codecs** (`lib32-gst-plugins-base`, `-good`) so cutscenes
      in Windows games outside Steam don't play as black screens.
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
      "Skip setup" on the first, and reopenable from the app menu:
      1. *Welcome.*
      2. *Pick your colors:* Nebula Deep, Soft or Dusk, applied on click.
      3. *Graphics card:* the card, driver, Vulkan and backup kernel, using the
         same checks as `apastron status`. Needs a second version for when the
         driver isn't working, saying what's wrong and what to do.
      4. *Updates you can undo:* restore point, update, how to go back, and a
         switch for update notifications.

      ![Welcome](docs/design/welcome/1-welcome.png)
      ![Pick your colors](docs/design/welcome/2-colors.png)
      ![Graphics card](docs/design/welcome/3-graphics.png)
      ![Updates](docs/design/welcome/4-updates.png)
- [ ] **Make "keep this snapshot" easy.** Starting an older snapshot from the
      boot menu is temporary: system changes made in it are lost at restart, and
      the normal entry still starts the newer system. Check in the VM what
      limine-snapper-sync offers for restoring one for good, then make it a
      clear choice (also as an `apastron` recipe).
- [x] **Command helper** (idea from Bazzite's `ujust`): the `apastron` command,
      with `status`, `update`, `theme`, `fix-desktop-layout` (with `--undo`)
      and `report`. Each recipe says what it will do, asks first, backs up what
      it replaces and stops on errors. Still to confirm in the VM.
- [ ] **More `apastron` recipes:** `setup-controllers` (once the Xbox drivers
      are decided), performance mode while shaders compile.
- [ ] **Graphical rollback assistant:** browse snapshots and restore one
      without the boot menu or the terminal.
- [ ] **Layout and theme choices at first boot** (in the welcome app): a few
      ready-made Plasma layouts (Windows-like, macOS-like, minimal gaming) and
      theme options. Most of the "make it mine" benefit of extra desktops, for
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

## Ongoing practices

- **Urgent security fixes** (especially Firefox or the kernel): run the snapshot
  workflow manually instead of waiting for the 1st/15th, then test and promote
  quickly.
- **Done:** GitHub two-factor authentication and passkey enabled on the account
  that owns the repo.
