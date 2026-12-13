#!/usr/bin/env bash
# Build one frozen snapshot (safeguard 1).
#
# Runs as root inside an archlinux container (see .github/workflows/snapshot.yml).
#   1. Pins Arch to one day of the Arch Linux Archive.
#   2. Builds our own packages.
#   3. Resolves every package set and copies the CachyOS packages it needs.
#   4. Gates: refuses to publish if any Nvidia module doesn't exactly match its
#      kernel (safeguard 2), if a signature fails, or if anything won't resolve.
#   5. Writes out/repo (pacman repo for GitHub Releases) and out/manifest.json.
#
# Env:
#   SNAPSHOT_ID   default: today's date, YYYYMMDD
#   GPG_KEY_ID    optional; if set (key already in root's gpg), repo + our packages are signed
#   OUT_DIR       default: ./out

source "$(dirname "$0")/lib.sh"

SNAPSHOT_ID="${SNAPSHOT_ID:-$(date -u +%Y%m%d)}"
ARCH_DATE="$(date -u -d "-${ARCH_SNAPSHOT_LAG_DAYS} days" +%F)"
OUT_DIR="${OUT_DIR:-$PWD/out}"
WORK="$(mktemp -d /tmp/snapshot.XXXXXX)"
chmod 755 "$WORK"   # mktemp makes it root-only; the package builder user must get in
SIGNED="unsigned"; [[ -n "${GPG_KEY_ID:-}" ]] && SIGNED="signed"

[[ $EUID -eq 0 ]] || die "run as root (inside the build container)"
[[ "$SNAPSHOT_ID" =~ ^[0-9]{8}$ ]] || die "SNAPSHOT_ID must be YYYYMMDD"

log "Snapshot $SNAPSHOT_ID  (Arch archive date $ARCH_DATE, $SIGNED)"
rm -rf "$OUT_DIR"; mkdir -p "$OUT_DIR/repo"

# --- 1. Arch archive day must exist --------------------------------------
curl -fsI "$ARCH_ARCHIVE_URL/${ARCH_DATE//-//}/core/os/x86_64/core.db" >/dev/null \
    || die "Arch archive has no snapshot for $ARCH_DATE yet"

# --- 2. Build our own packages ---------------------------------------------
log "Building own packages"
id builder &>/dev/null || useradd -m builder
mkdir -p "$WORK/local-repo" "$WORK/build"
cp -a "$REPO_ROOT/packages/." "$WORK/build/"
# The system package ships the package sets (driver lists for hwdetect) and config.
cp -a "$REPO_ROOT/snapshot/package-sets" "$REPO_ROOT/config.env" "$WORK/build/$DISTRO_ID-system/"
if [[ "$SIGNED" == signed ]]; then
    # Ship our public key in apastron-keyring so systems trust our repo.
    kr="$WORK/build/$DISTRO_ID-keyring"
    gpg --batch --export "$GPG_KEY_ID" > "$kr/$DISTRO_ID.gpg"
    gpg --batch --with-colons --fingerprint "$GPG_KEY_ID" \
        | awk -F: '/^fpr/{print $10":4:"; exit}' > "$kr/$DISTRO_ID-trusted"
fi
chown -R builder: "$WORK/build" "$WORK/local-repo"
for pkgdir in "$WORK"/build/*/; do
    log "  makepkg $(basename "$pkgdir")"
    (cd "$pkgdir" && sudo -u builder env \
        PKGDEST="$WORK/local-repo" APASTRON_PKGVER="$SNAPSHOT_ID" \
        GITHUB_REPOSITORY="${GITHUB_REPOSITORY:-OWNER/REPO}" \
        makepkg -f --nodeps --noconfirm) || die "makepkg failed for $pkgdir"
done
if [[ "$SIGNED" == signed ]]; then
    for p in "$WORK"/local-repo/*.pkg.tar.zst; do
        gpg --batch --yes --local-user "$GPG_KEY_ID" --detach-sign "$p"
    done
fi
repo-add -q "$WORK/local-repo/ownbuild.db.tar.gz" "$WORK"/local-repo/*.pkg.tar.zst

# --- 3. Resolve every package set against live CachyOS + pinned Arch -------
cat > "$WORK/resolve.conf" <<EOF
[options]
Architecture = x86_64
SigLevel = Never
[ownbuild]
Server = file://$WORK/local-repo
[cachyos]
Server = $CACHYOS_MIRROR
[core]
Server = $(arch_archive_url "$ARCH_DATE")
[extra]
Server = $(arch_archive_url "$ARCH_DATE")
[multilib]
Server = $(arch_archive_url "$ARCH_DATE")
EOF
RPAC=(pacman --config "$WORK/resolve.conf" --dbpath "$WORK/db" --noconfirm)
mkdir -p "$WORK/db"
"${RPAC[@]}" -Sy >/dev/null

# Sets are resolved separately: the two Nvidia stacks conflict with each other.
SET_GROUPS=("system.txt postinstall.txt live.txt" "system.txt nvidia-open.txt" "system.txt nvidia-580xx.txt")
[[ -n "$(read_sets cachyos-extra.txt)" ]] && SET_GROUPS+=("cachyos-extra.txt")

: > "$WORK/resolved.txt"
for group in "${SET_GROUPS[@]}"; do
    log "Resolving: $group"
    # shellcheck disable=SC2086
    mapfile -t pkgs < <(read_sets $group)
    "${RPAC[@]}" -Sp --print-format '%r %n %l' "${pkgs[@]}" >> "$WORK/resolved.txt" \
        || die "could not resolve '$group' — a package is missing or renamed upstream"
done
sort -u "$WORK/resolved.txt" -o "$WORK/resolved.txt"
grep '^cachyos ' "$WORK/resolved.txt" | awk '{print $3}' > "$WORK/cachyos-urls.txt" || true
log "$(wc -l < "$WORK/cachyos-urls.txt") CachyOS packages to freeze"

# --- 4a. Gate: prebuilt Nvidia modules must match their kernel exactly -----
pkg_field() { # repo/pkg field
    "${RPAC[@]}" -Si "$1" 2>/dev/null | sed -n "s/^$2 *: //p" | head -n1
}
declare -A KVER
for k in $KERNELS; do
    KVER[$k]="$(pkg_field "cachyos/$k" Version)"
    [[ -n "${KVER[$k]}" ]] || die "kernel $k not found in CachyOS repo"
    for flavor in nvidia-open nvidia-580xx; do
        mod="$k-$flavor"
        deps="$(pkg_field "cachyos/$mod" 'Depends On')"
        [[ -n "$deps" ]] || die "$mod not found in CachyOS repo"
        [[ " $deps " == *" $k=${KVER[$k]} "* ]] \
            || die "$mod is built for a different kernel than $k ${KVER[$k]} (CachyOS mid-update?). Not publishing."
    done
    log "  $k ${KVER[$k]}: open + 580xx modules match"
done
check_utils() { # module-pkg utils-pkg
    local want have
    want="$(pkg_field "cachyos/$1" 'Depends On' | tr -s ' ' '\n' | grep "^$2=" | cut -d= -f2)"
    have="$(pkg_field "cachyos/$2" Version)"
    [[ -n "$want" && "$have" == "$want"* ]] \
        || die "$1 needs $2=$want but repo has $have. Not publishing."
    printf '%s' "$have"
}
NV_OPEN="$(check_utils linux-cachyos-nvidia-open nvidia-utils)"
NV_580="$(check_utils linux-cachyos-nvidia-580xx nvidia-580xx-utils)"
log "  nvidia-utils $NV_OPEN, nvidia-580xx-utils $NV_580"

# --- 4b. Download CachyOS packages and verify signatures --------------------
log "Downloading CachyOS packages"
mkdir -p "$WORK/dl"
while read -r url; do
    f="$WORK/dl/$(basename "$url")"
    curl -fsSL --retry 3 -o "$f" "$url"
    curl -fsSL --retry 3 -o "$f.sig" "$url.sig"
done < "$WORK/cachyos-urls.txt"

log "Verifying CachyOS signatures"
export GNUPGHOME="$WORK/cachyos-gnupg"; mkdir -p "$GNUPGHOME"; chmod 700 "$GNUPGHOME"
keyring_pkg="$(compgen -G "$WORK/dl/cachyos-keyring-*.pkg.tar.zst" | head -n1 || true)"
[[ -n "$keyring_pkg" ]] || die "cachyos-keyring not in snapshot"
bsdtar -xOf "$keyring_pkg" usr/share/pacman/keyrings/cachyos.gpg | gpg --batch --quiet --import
for f in "$WORK"/dl/*.pkg.tar.zst; do
    fpr="$(gpg --batch --status-fd 1 --verify "$f.sig" "$f" 2>/dev/null | awk '/VALIDSIG/{print $NF}')"
    ok=0
    for k in $CACHYOS_KEY_ID; do [[ "$fpr" == *"$k" ]] && ok=1; done
    [[ $ok -eq 1 ]] || die "bad or unexpected signature on $(basename "$f") (primary key: ${fpr:-none})"
done
unset GNUPGHOME

# --- 4c. Installer compatibility ---------------------------------------------
# CachyOS's installer (Calamares) is rebuilt less often than Arch updates Boost.
# If it was linked against an older Boost than this snapshot's Arch has, it can't
# start. Detect that and ship just the old Boost library files it needs, in a
# small live-ISO-only package.
INSTALLER_COMPAT=""
cal_pkg="$(compgen -G "$WORK/dl/cachyos-calamares*.pkg.tar.zst" | head -n1 || true)"
if [[ -n "$cal_pkg" ]]; then
    mkdir -p "$WORK/cal"
    bsdtar -xf "$cal_pkg" -C "$WORK/cal" usr 2>/dev/null || true
    mapfile -t cal_needed < <(find "$WORK/cal" -type f -exec readelf -d {} + 2>/dev/null \
        | grep -o 'libboost_[A-Za-z0-9_]*\.so\.[0-9.]*' | sort -u)
    arch_boost="$(pkg_field extra/boost-libs Version | cut -d- -f1)"
    mapfile -t stale < <(printf '%s\n' "${cal_needed[@]}" | grep -v "\.so\.${arch_boost}\$" || true)
    if (( ${#stale[@]} )); then
        want_boost="${stale[0]##*.so.}"
        log "Installer needs Boost $want_boost, Arch has $arch_boost: building compat package"
        old_pkg="$(curl -fsSL "$ARCH_PACKAGES_URL/b/boost-libs/" \
            | grep -o "boost-libs-${want_boost//./\\.}-[0-9.]*-x86_64\.pkg\.tar\.zst" | sort -uV | tail -n1)"
        [[ -n "$old_pkg" ]] || die "Arch archive has no boost-libs $want_boost"
        cdir="$WORK/compat/$DISTRO_ID-installer-compat"; mkdir -p "$cdir/libs"
        curl -fsSL --retry 3 -o "$WORK/compat/$old_pkg" "$ARCH_PACKAGES_URL/b/boost-libs/$old_pkg"
        for lib in "${stale[@]}"; do
            bsdtar -xf "$WORK/compat/$old_pkg" -C "$cdir/libs" --strip-components 2 "usr/lib/$lib" \
                || die "$lib not found in $old_pkg"
        done
        cat > "$cdir/PKGBUILD" <<PKG
pkgname=$DISTRO_ID-installer-compat
pkgver=${want_boost}
pkgrel=$SNAPSHOT_ID
pkgdesc="Old Boost libraries for the live installer only (removed after install)"
arch=('x86_64')
license=('BSL-1.0')
options=('!strip')
package() { install -Dm755 -t "\$pkgdir/usr/lib" "\$startdir"/libs/*; }
PKG
        chown -R builder: "$WORK/compat"
        (cd "$cdir" && sudo -u builder env PKGDEST="$WORK/local-repo" makepkg -f --nodeps --noconfirm) \
            || die "building installer compat package failed"
        if [[ "$SIGNED" == signed ]]; then
            for p in "$WORK"/local-repo/"$DISTRO_ID"-installer-compat-*.pkg.tar.zst; do
                gpg --batch --yes --local-user "$GPG_KEY_ID" --detach-sign "$p"
            done
        fi
        INSTALLER_COMPAT="$DISTRO_ID-installer-compat"
    fi
fi

# --- 5. Assemble the repo ----------------------------------------------------
log "Assembling repo"
for f in "$WORK"/local-repo/*.pkg.tar.zst* "$WORK"/dl/*.pkg.tar.zst*; do
    cp "$f" "$OUT_DIR/repo/$(safe_asset_name "$(basename "$f")")"
done
repo_add_args=(-q)
[[ "$SIGNED" == signed ]] && repo_add_args+=(--sign --key "$GPG_KEY_ID")
repo-add "${repo_add_args[@]}" "$OUT_DIR/repo/$DISTRO_ID.db.tar.gz" "$OUT_DIR"/repo/*.pkg.tar.zst
# GitHub Releases can't hold symlinks: replace them with real files.
for l in "$OUT_DIR"/repo/*; do
    [[ -L "$l" ]] && cp --remove-destination "$(readlink -f "$l")" "$l"
done

# --- 6. Gate: the finished repo + Arch archive must resolve every set -------
log "Final resolve check against the finished repo"
write_mirrorlists "$WORK/final-mirrors" "file://$OUT_DIR/repo" "$ARCH_DATE"
write_pacman_conf "$WORK/final.conf" "$WORK/final-mirrors" unsigned
FPAC=(pacman --config "$WORK/final.conf" --dbpath "$WORK/final-db" --noconfirm)
mkdir -p "$WORK/final-db"; "${FPAC[@]}" -Sy >/dev/null
: > "$WORK/final-resolved.txt"
for group in "${SET_GROUPS[@]}"; do
    # shellcheck disable=SC2086
    mapfile -t pkgs < <(read_sets $group)
    "${FPAC[@]}" -Sp --print-format '%r %n' "${pkgs[@]}" >> "$WORK/final-resolved.txt" \
        || die "finished repo does not resolve '$group'"
done
# Every package that came from CachyOS must now come from our repo.
while read -r _ name _; do
    grep -qx "$DISTRO_ID $name" "$WORK/final-resolved.txt" \
        || die "$name was a CachyOS package but isn't served from our repo"
done < <(grep '^cachyos ' "$WORK/resolved.txt")

# --- 7. Manifest -----------------------------------------------------------------
kernels_json="$(for k in $KERNELS; do printf '"%s":"%s",' "$k" "${KVER[$k]}"; done)"
cat > "$OUT_DIR/manifest.json" <<EOF
{
  "distro": "$DISTRO_ID",
  "snapshot_id": "$SNAPSHOT_ID",
  "arch_date": "$ARCH_DATE",
  "created": "$(date -u +%FT%TZ)",
  "signed": $([[ "$SIGNED" == signed ]] && echo true || echo false),
  "kernels": {${kernels_json%,}},
  "nvidia": {"open": "$NV_OPEN", "580xx": "$NV_580"},
  "cachyos_packages": $(wc -l < "$WORK/cachyos-urls.txt"),
  "installer_compat": "$INSTALLER_COMPAT",
  "git_commit": "${GITHUB_SHA:-$(git -C "$REPO_ROOT" rev-parse HEAD 2>/dev/null || echo unknown)}"
}
EOF
jq . "$OUT_DIR/manifest.json" >/dev/null || die "manifest is not valid JSON"
cp "$OUT_DIR/manifest.json" "$OUT_DIR/repo/manifest.json"
rm -rf "$WORK"
log "Snapshot $SNAPSHOT_ID ready in $OUT_DIR/repo ($(ls "$OUT_DIR/repo" | wc -l) files)"
