# Testing a snapshot before promoting it

Every snapshot lands in **testing** first. Only promote to **stable** after this checklist passes. CI has already checked package resolution, signatures and that Nvidia modules match their kernels. This checklist covers what CI can't: real GPUs, real monitors and real games.

## 1. VM smoke test (about 15 minutes, every snapshot)

```bash
qemu-system-x86_64 -enable-kvm -m 8G -smp 4 -cpu host \
  -bios /usr/share/edk2/x64/OVMF.4m.fd \
  -drive file=disk.qcow2,if=virtio -cdrom apastron-*.iso -vga virtio
```

(Create the disk first with `qemu-img create -f qcow2 disk.qcow2 60G`.)

- [ ] Live session reaches Plasma, and the installer icon works
- [ ] Install completes. After reboot, the Limine menu shows **both kernels**
- [ ] `snapper list` shows the "Fresh install" snapshot
- [ ] Install a package (`sudo pacman -S cowsay`, without `-y`). A pre/post snapshot pair appears and shows in the Limine menu
- [ ] The boot menu shows the Nebula theme and starts **linux-cachyos** by itself after 5 seconds
- [ ] `apastron status` looks right. `apastron theme soft` changes the desktop **and the taskbar**; try all three
- [ ] Move the panel, run `apastron fix-desktop-layout`, then `apastron fix-desktop-layout --undo`
- [ ] `apastron report` saves a file, and no names or addresses are left in it
- [ ] `sudo ufw status` says **active** and lists the Steam rules; Firefox and Steam still get online
- [ ] A movie or cutscene plays in a non-Steam Windows game (Lutris or Heroic)
- [ ] Boot the LTS kernel entry, then boot a snapshot entry. Both reach the desktop.
- [ ] Boot menu snapshots show what they are for, and an update adds only one ("Before update to ...")
- [ ] In a booted snapshot, `apastron status` says it is a visit, and `apastron update` refuses
- [ ] In a booted snapshot, `apastron restore` works: after a normal start it is the old version, and `apastron update` still works
- [ ] Install from a real USB stick, not only a virtual DVD: on PCs with enough memory the live system runs from RAM
- [ ] Install to a real SSD, or tick "Solid-state Drive" on the VirtualBox disk: the installer has steps only for SSDs

## 2. Hardware matrix (every snapshot that changes the kernel, Nvidia, Mesa or Plasma)

The release notes list kernel and Nvidia versions; compare them with the previous snapshot.

| Machine | Must pass |
|---------|-----------|
| RTX (20-series or newer) | detect → `open`; desktop, 2 monitors, VRR, suspend/resume, Proton game, Steam session |
| GTX 1650/1660 | detect → `open` (Turing); desktop, game |
| GTX 10-series | detect → `580xx`; desktop, suspend/resume, game; `pacman -S nvidia-utils` is **blocked** |
| AMD (RDNA) | desktop, VRR, game, Steam session |
| Intel Arc (if supported) | desktop, game |

On each machine:

- [ ] **Update path:** start from the previous *stable* install and run `sudo apastron-update --channel testing && sudo apastron-update`. Reboot. Check for no black screen and that `apastron-update --status` shows no warnings.
- [ ] **Fresh install path:** install from the new ISO.
- [ ] **Mixed refresh rates:** multi-monitor with different refresh rates, which is where Wayland on Nvidia breaks first.
- [ ] **Suspend/resume:** sleep, then wake. The screen comes back without corruption.
- [ ] **Steam Big Picture session:** starts from the login screen, a game launches, and "Switch to Desktop" returns to the login screen.
- [ ] **Rollback drill:** boot the pre-update snapshot from Limine, and confirm it works.

## 3. Promote

Actions → **promote** → snapshot id → type `tested`.

If a snapshot fails, don't promote it. Fix what failed, then run **snapshot** again manually. Testing users already on the bad snapshot move forward with the next update, or roll back through the Limine menu.
