#!/usr/bin/env bash
# Build the live/installer ISO for one published snapshot.
#
#   ci/build-iso.sh <snapshot-id>
#
# Runs as root in a privileged archlinux container. Every package on the ISO
# comes from the frozen snapshot (our GitHub release + the Arch archive date in
# its manifest), so the ISO and installed systems match what CI tested.
# Env: GITHUB_REPOSITORY (owner/repo), OUT_DIR (default ./iso-out)

source "$(dirname "$0")/../snapshot/lib.sh"

SNAPSHOT_ID="${1:?usage: build-iso.sh <snapshot-id>}"
GH_REPO="${GITHUB_REPOSITORY:?set GITHUB_REPOSITORY=owner/repo}"
OUT_DIR="${OUT_DIR:-$PWD/iso-out}"
WORK="$(mktemp -d /tmp/iso.XXXXXX)"
PROFILE="$WORK/profile"
REPO_URL="$(snapshot_repo_url "$GH_REPO" "$SNAPSHOT_ID")"

[[ $EUID -eq 0 ]] || die "run as root"
command -v mkarchiso >/dev/null || pacman -S --noconfirm --needed archiso

log "Fetching manifest for snapshot $SNAPSHOT_ID"
curl -fsSL "$REPO_URL/manifest.json" -o "$WORK/manifest.json" || die "snapshot $SNAPSHOT_ID not published"
ARCH_DATE="$(jq -r .arch_date "$WORK/manifest.json")"
SIGNED="$(jq -r 'if .signed then "signed" else "unsigned" end' "$WORK/manifest.json")"

# --- Host keyring must trust CachyOS (+ our key) to verify snapshot packages ---
log "Trusting CachyOS and $DISTRO_NAME keys"
pacman-key --init >/dev/null 2>&1 || true
pacman-key --populate archlinux >/dev/null
write_mirrorlists "$WORK/bootstrap-mirrors" "$REPO_URL" "$ARCH_DATE"
write_pacman_conf "$WORK/bootstrap.conf" "$WORK/bootstrap-mirrors" unsigned
sed -i 's/^SigLevel *=.*/SigLevel = Never/' "$WORK/bootstrap.conf"   # only to fetch the keyrings
patient_conf "$WORK/bootstrap.conf"
mkdir -p "$WORK/bootstrap-db" "$WORK/bootstrap-cache"
with_retries pacman --config "$WORK/bootstrap.conf" --dbpath "$WORK/bootstrap-db" -Sy >/dev/null
with_retries pacman --config "$WORK/bootstrap.conf" --dbpath "$WORK/bootstrap-db" \
    --cachedir "$WORK/bootstrap-cache" -Sw --noconfirm cachyos-keyring "$DISTRO_ID-keyring" >/dev/null
pacman -U --noconfirm "$WORK"/bootstrap-cache/*keyring*.pkg.tar.zst >/dev/null
pacman-key --populate cachyos >/dev/null
[[ -f /usr/share/pacman/keyrings/$DISTRO_ID.gpg ]] && pacman-key --populate "$DISTRO_ID" >/dev/null

# --- Profile = Arch releng + our overlay --------------------------------------------
log "Assembling archiso profile"
cp -a /usr/share/archiso/configs/releng "$PROFILE"
rm -f "$PROFILE"/packages.x86_64 "$PROFILE"/bootstrap_packages*
AR="$PROFILE/airootfs"
# releng's networking (systemd-networkd/iwd) and console-installer bits clash with
# NetworkManager + Plasma: drop every enabled unit except pacman-init.
find "$AR/etc/systemd/system" -mindepth 1 -maxdepth 1 -name '*.wants' -type d | while read -r d; do
    find "$d" -mindepth 1 ! -name 'pacman-init.service' -delete
done
rm -rf "$AR/etc/systemd/network" "$AR/etc/systemd/system/systemd-networkd-wait-online.service.d" \
       "$AR/etc/xdg/reflector" "$AR/etc/systemd/system/cloud-init.target.wants" \
       "$AR/etc/systemd/system/systemd-networkd.socket.d" "$AR/etc/motd"
cp -a "$REPO_ROOT/archiso/." "$PROFILE/"
# The installer package owns files in /etc/calamares, so ship our config elsewhere;
# the live session copies it into place at boot (after packages are installed).
mkdir -p "$AR/usr/share/$DISTRO_ID"
mv "$AR/etc/calamares" "$AR/usr/share/$DISTRO_ID/calamares-config"
sed -i "s/@SNAPSHOT_ID@/$SNAPSHOT_ID/g" "$PROFILE/profiledef.sh"

# Packages: everything installed systems get, plus live-only tools.
read_sets system.txt live.txt > "$PROFILE/packages.x86_64"

# pacman: build-time config reads mirrorlists in the profile dir; the image gets
# the same config reading /etc/pacman.d. Both are pinned to this snapshot.
write_mirrorlists "$PROFILE/build-mirrors" "$REPO_URL" "$ARCH_DATE"
write_pacman_conf "$PROFILE/pacman.conf" "$PROFILE/build-mirrors" "$SIGNED"
write_mirrorlists "$AR/etc/pacman.d" "$REPO_URL" "$ARCH_DATE"
write_pacman_conf "$AR/etc/pacman.conf" /etc/pacman.d "$SIGNED"
mkdir -p "$AR/var/lib/$DISTRO_ID"
echo "$SNAPSHOT_ID" > "$AR/var/lib/$DISTRO_ID/current-snapshot"

# Packages installed only onto the target disk (see postinstall.txt): store them,
# plus any dependencies the live system doesn't already have, as files on the ISO.
log "Adding offline packages for the installer"
OFF="$AR/opt/$DISTRO_ID/offline"; mkdir -p "$OFF" "$WORK/off-db"
patient_conf "$PROFILE/pacman.conf"
OPAC=(pacman --config "$PROFILE/pacman.conf" --dbpath "$WORK/off-db" --noconfirm)
with_retries "${OPAC[@]}" -Sy >/dev/null
mapfile -t iso_pkgs  < <(read_sets system.txt live.txt)
mapfile -t post_pkgs < <(read_sets postinstall.txt)
"${OPAC[@]}" -Sp --print-format '%n' "${iso_pkgs[@]}" | sort -u > "$WORK/iso-closure.txt"
"${OPAC[@]}" -Sp --print-format '%n' "${iso_pkgs[@]}" "${post_pkgs[@]}" | sort -u > "$WORK/full-closure.txt"
mapfile -t extra < <(comm -13 "$WORK/iso-closure.txt" "$WORK/full-closure.txt")
(( ${#extra[@]} )) || die "postinstall packages resolved to nothing"
with_retries "${OPAC[@]}" -Sw -dd --cachedir "$OFF" "${extra[@]}" >/dev/null
log "  ${#extra[@]} offline package(s): ${extra[*]}"
# The package lists too (with their signatures). mkarchiso strips them from the
# image, and without them "pacman -S" finds nothing on a fresh install.
install -d "$OFF/lists"
install -m644 "$WORK"/off-db/sync/* "$OFF/lists/"
for r in "$DISTRO_ID" core extra multilib; do
    [[ -s "$OFF/lists/$r.db" ]] || die "package list $r.db is missing"
done

# --- Pre-download every package, retrying if the archive is slow --------------
# The Arch Linux Archive is a free community server and sometimes crawls. A
# failed download inside mkarchiso wastes the whole build, so fetch everything
# into the host package cache first (mkarchiso reuses that cache), with retries.
# Build-time only: stalled downloads wait instead of failing after 10 seconds.
log "Pre-downloading packages"
mapfile -t all_pkgs < <(read_sets system.txt live.txt)
mkdir -p "$WORK/dl-db"
fetched=0
for attempt in 1 2 3; do
    if pacman --config "$PROFILE/pacman.conf" --dbpath "$WORK/dl-db" --noconfirm \
            -Syw "${all_pkgs[@]}" >/dev/null; then
        fetched=1; break
    fi
    warn "package download failed (attempt $attempt of 3); the archive may be slow. Retrying in 2 minutes"
    sleep 120
done
(( fetched )) || die "could not download packages after 3 attempts (archive.archlinux.org slow or down?). Try again later."

# --- Build the installer against this exact snapshot ----------------------------
# Prebuilt installer packages go stale when Arch updates the libraries they
# link to. Building Calamares here, in a clean root made only from this
# snapshot's packages, means it always matches the live system it runs in.
log "Checking the installer settings against the installer's own rules"
cal_ver="$(bash -c 'source "$1"; echo "$pkgver"' _ "$REPO_ROOT/installer/calamares/PKGBUILD")"
with_retries git clone -q --depth 1 -b "v$cal_ver" https://github.com/calamares/calamares.git "$WORK/calamares-rules" \
    || die "could not download the installer's rules"
python3 "$REPO_ROOT/ci/check-installer-config.py" "$WORK/calamares-rules" || die "fix the installer settings listed above"

log "Building the Calamares installer against snapshot $SNAPSHOT_ID"
CH="$WORK/installer-root"; LOCAL="$WORK/installer-repo"
mkdir -p "$CH" "$LOCAL"
mapfile -t cal_deps < <(bash -c 'source "$1"; printf "%s\n" "${depends[@]}" "${makedepends[@]}"' _ \
    "$REPO_ROOT/installer/calamares/PKGBUILD")
pacstrap -C "$PROFILE/pacman.conf" -c -M "$CH" base-devel "${cal_deps[@]}" >/dev/null \
    || die "could not set up the installer build root"
mkdir -p "$CH/build"; cp -a "$REPO_ROOT/installer/calamares/." "$CH/build/"
# Show the build root's default compiler targets in the log (the PKGBUILD
# overrides them with generic x86-64, but this makes any surprise visible).
grep -h -E '^\s*(CFLAGS|CXXFLAGS)=' "$CH"/etc/makepkg.conf "$CH"/etc/makepkg.conf.d/*.conf 2>/dev/null \
    | sed 's/^/  build root default: /' || true
arch-chroot "$CH" bash -c 'useradd -m builder && chown -R builder /build &&
    cd /build && su builder -c "makepkg --noconfirm"' \
    || die "building Calamares failed (see the compiler output above)"
cp "$CH"/build/*.pkg.tar.zst "$LOCAL/"
repo-add -q "$LOCAL/$DISTRO_ID-installer.db.tar.gz" "$LOCAL"/*.pkg.tar.zst
{
    echo ""
    echo "# Installer built for this ISO only (not in the live system's own pacman.conf)."
    echo "[$DISTRO_ID-installer]"
    echo "SigLevel = Optional TrustAll"
    echo "Server = file://$LOCAL"
} >> "$PROFILE/pacman.conf"
echo "$DISTRO_ID-calamares" >> "$PROFILE/packages.x86_64"

# releng sets root's shell to zsh, which we don't ship.
sed -i 's#:/usr/bin/zsh$#:/bin/bash#' "$AR/etc/passwd"

# Live services
wants="$AR/etc/systemd/system/multi-user.target.wants"; mkdir -p "$wants"
ln -sf /usr/lib/systemd/system/NetworkManager.service "$wants/NetworkManager.service"
ln -sf /usr/lib/systemd/system/bluetooth.service      "$wants/bluetooth.service"
ln -sf /usr/lib/systemd/system/vboxservice.service    "$wants/vboxservice.service"
ln -sf /etc/systemd/system/apastron-live-setup.service "$wants/apastron-live-setup.service"
ln -sf /usr/lib/systemd/system/sddm.service "$AR/etc/systemd/system/display-manager.service"
ln -sf /usr/lib/systemd/system/graphical.target "$AR/etc/systemd/system/default.target"

# Live kernel is linux-cachyos, not Arch's 'linux'.
if [[ -f "$AR/etc/mkinitcpio.d/linux.preset" ]]; then
    sed -e 's/vmlinuz-linux/vmlinuz-linux-cachyos/g' -e 's/initramfs-linux\.img/initramfs-linux-cachyos.img/g' \
        "$AR/etc/mkinitcpio.d/linux.preset" > "$AR/etc/mkinitcpio.d/linux-cachyos.preset"
    rm "$AR/etc/mkinitcpio.d/linux.preset"
fi

# systemd-boot menu: rename, point at linux-cachyos, add a safe-graphics entry
# (nomodeset) for GPUs that don't work with the default nouveau/amdgpu/i915 path.
entries="$PROFILE/efiboot/loader/entries"
rm -f "$entries"/*speech*.conf
main_entry="$(compgen -G "$entries/*linux*.conf" | head -n1 || true)"
[[ -n "$main_entry" ]] || die "releng boot entry not found; archiso layout changed"
sed -i -e "s/^title.*/title    $DISTRO_NAME live ($SNAPSHOT_ID)/" \
       -e 's/vmlinuz-linux\b/vmlinuz-linux-cachyos/g' \
       -e 's/initramfs-linux\.img/initramfs-linux-cachyos.img/g' "$main_entry"
# Room for changes in the live session. The default, 256 MB, is nearly used up
# after a few minutes of Firefox. It only takes memory that is really used.
sed -i '/^options/ s/$/ cow_spacesize=2G/' "$main_entry"
grep -q '^options.*cow_spacesize=2G' "$main_entry" || die "no options line in the live boot entry"
safe_entry="$entries/03-$DISTRO_ID-safe-graphics.conf"
sed -e "s/^title.*/title    $DISTRO_NAME live, safe graphics (nomodeset)/" \
    -e '/^options/ s/$/ nomodeset/' "$main_entry" > "$safe_entry"

# --- Build ------------------------------------------------------------------------
log "Running mkarchiso"
# mkarchiso downloads the package lists itself, so a minute-long outage at
# archive.archlinux.org fails it even though every package is already cached.
# Retry from a clean work folder (packages come from the cache, so it's quick).
[[ "$WORK" == /tmp/iso.* ]] || die "unexpected work folder: $WORK"
built=0
for attempt in 1 2 3 4; do
    rm -rf "$OUT_DIR"; mkdir -p "$OUT_DIR"
    if mkarchiso -v -w "$WORK/work" -o "$OUT_DIR" "$PROFILE"; then
        built=1; break
    fi
    (( attempt < 4 )) || break
    warn "mkarchiso failed (attempt $attempt of 4); the Arch archive may be unreachable. Retrying in 2 minutes"
    # Undo anything a failed run left mounted inside its work folder, then clear it.
    findmnt -rn -o TARGET | grep "^$WORK/work/" | sort -r | xargs -r umount -l || true
    rm -rf -- "$WORK/work"
    sleep 120
done
(( built )) || die "mkarchiso failed 4 times (archive.archlinux.org unreachable?). Re-run the iso job later."

# Every key program in the live system must find all its libraries. Catches a
# package built against a different library version (e.g. the installer vs Boost)
# here, instead of on someone's screen.
log "Checking key programs for missing libraries"
airootfs="$WORK/work/x86_64/airootfs"
broken=0
for bin in /usr/bin/calamares /usr/bin/kwin_wayland /usr/bin/plasmashell /usr/bin/sddm \
           /usr/bin/snapper /usr/bin/gamescope /usr/bin/konsole /usr/bin/dolphin /usr/bin/pacman; do
    [[ -e "$airootfs$bin" ]] || { warn "$bin not in live system"; continue; }
    missing="$(chroot "$airootfs" ldd "$bin" 2>/dev/null | grep 'not found' || true)"
    if [[ -n "$missing" ]]; then
        printf '%s is missing libraries:\n%s\n' "$bin" "$missing" >&2
        broken=1
    fi
done
(( broken == 0 )) || die "live system has programs with missing libraries (see above). Not publishing this ISO."

iso="$(compgen -G "$OUT_DIR/*.iso" | head -n1)"
[[ -n "$iso" ]] || die "mkarchiso produced no ISO"
size=$(stat -c %s "$iso")
log "ISO: $(basename "$iso") ($((size / 1024 / 1024)) MiB)"
(cd "$OUT_DIR" && sha256sum "$(basename "$iso")" > "$(basename "$iso").sha256")

# GitHub release assets max out at 2 GiB.
if (( size >= 2147483648 )); then
    [[ "$ISO_OVERSIZE_ACTION" == split ]] || die "ISO exceeds 2 GiB"
    warn "ISO over 2 GiB: splitting into parts (rejoin with: cat $(basename "$iso").part-* > $(basename "$iso"))"
    (cd "$OUT_DIR" && split -b 1900M -d "$(basename "$iso")" "$(basename "$iso").part-" && rm "$(basename "$iso")")
fi
rm -rf "$WORK"
log "Done: $OUT_DIR"
