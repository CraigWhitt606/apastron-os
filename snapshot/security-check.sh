#!/usr/bin/env bash
# Check a snapshot's packages for known security problems that have a fix.
#   security-check.sh <packages.txt> <output folder>
# Writes security.json and security.md there. Fails if any source is down or
# outdated, so "nothing found" always means the check really ran.
# Needs an Arch container: bsdtar, curl, python3. Data is kept in the output
# folder's cache/, so a second run in the same job doesn't download it again.

source "$(dirname "$0")/lib.sh"

LIST="${1:?packages.txt}"; OUT="${2:?output folder}"
[[ -s "$LIST" ]] || die "$LIST is missing or empty"
C="$OUT/cache"; mkdir -p "$C"

get() { # url file
    [[ -s "$2" ]] || { curl -fsSL --compressed --retry 4 --retry-all-errors --retry-delay 20 --max-time 300 -o "$2.part" "$1" && mv "$2.part" "$2"; } \
        || die "couldn't download $1"
}
get "https://security-tracker.debian.org/tracker/data/json" "$C/debian.json"
get "https://raw.githubusercontent.com/cisagov/kev-data/develop/known_exploited_vulnerabilities.json" "$C/kev.json"

# What Arch and CachyOS offer right now. CachyOS goes last because it wins.
if [[ ! -s "$C/available.txt" ]]; then
    for r in multilib extra core; do
        get "https://geo.mirror.pkgbuild.com/$r/os/x86_64/$r.db" "$C/$r.db"
    done
    get "$CACHYOS_MIRROR/cachyos.db" "$C/cachyos.db"
    for r in multilib extra core cachyos; do
        bsdtar -xOf "$C/$r.db" '*/desc' | awk '
            /^%NAME%$/{getline n; b=n} /^%BASE%$/{getline b} /^%VERSION%$/{getline v; print n, b, v}'
    done > "$C/available.part"
    mv "$C/available.part" "$C/available.txt"
fi

python3 "$REPO_ROOT/snapshot/security-check.py" --packages "$LIST" --available "$C/available.txt" \
    --debian "$C/debian.json" --kev "$C/kev.json" --cache "$C/cve" \
    --out "$OUT/security.json" --markdown "$OUT/security.md" >&2 || die "security check failed"
