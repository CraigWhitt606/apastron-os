#!/usr/bin/env bash
# Write the release notes for a snapshot: what changed since the one before.
#   release-notes.sh <snapshot-id> <testing|stable> <output.md> [previous-id|none]
#
# testing: run right after make-snapshot.sh, reads ./out. Compares with the newest
#          earlier snapshot. Never fails: if the comparison can't be made, it
#          writes shorter notes, because notes must not stop a good snapshot.
# stable:  run by promote.yml, downloads everything. Fails if it can't.
# Needs: gh (GH_TOKEN), jq, python3, git history. Only the notes file is written.

source "$(dirname "$0")/lib.sh"

ID="${1:?snapshot id}"; CHANNEL="${2:?testing or stable}"; NOTES="${3:?output file}"; PREV="${4:-}"
: "${GITHUB_REPOSITORY:?owner/repo}"
[[ "$CHANNEL" == testing || "$CHANNEL" == stable ]] || die "channel must be testing or stable"
W="$(mktemp -d /tmp/notes.XXXXXX)"
here="$REPO_ROOT/snapshot"

asset() { # snapshot-id file destination
    gh release download "snapshot-$1" --repo "$GITHUB_REPOSITORY" -p "$2" -O "$3" --clobber 2>/dev/null && [[ -s "$3" ]]
}

# "name version" for every package in a pacman database.
db_versions() {
    bsdtar -xOf "$1" '*/desc' | awk '/^%NAME%$/{getline n} /^%VERSION%$/{getline v; print n, v}'
}

# Snapshots from before packages.txt existed: rebuild their list from the Arch
# archive for that day plus our own database, which takes priority.
old_list_from_databases() { # snapshot-id manifest output
    local date repo
    date="$(jq -r .arch_date "$2")"
    command -v bsdtar >/dev/null || return 1
    : > "$W/dbs.txt"
    for repo in multilib extra core; do
        curl -fsSL --retry 3 --retry-all-errors --retry-delay 15 --max-time 180 -o "$W/$repo.db" \
            "$ARCH_ARCHIVE_URL/${date//-//}/$repo/os/x86_64/$repo.db" || return 1
        db_versions "$W/$repo.db" >> "$W/dbs.txt" || return 1
    done
    asset "$1" "$DISTRO_ID.db" "$W/own.db" || return 1
    db_versions "$W/own.db" >> "$W/dbs.txt" || return 1
    awk '{v[$1]=$2} END {for (n in v) print n, v[n]}' "$W/dbs.txt" | sort > "$3"
}

[[ "$CHANNEL" == stable && "$PREV" == "$ID" ]] && die "$ID is already the stable snapshot; keeping its notes"
args=(--repo "$GITHUB_REPOSITORY" --channel "$CHANNEL")
if [[ "$CHANNEL" == testing ]]; then
    man="$PWD/out/manifest.json"; list="$PWD/out/repo/packages.txt"
else
    man="$W/manifest.json"; list="$W/packages.txt"
    asset "$ID" manifest.json "$man" || die "snapshot $ID has no manifest"
    asset "$ID" packages.txt "$list" || die "snapshot $ID was built before package lists existed"
fi
args+=(--manifest "$man" --packages "$list")

if [[ -z "$PREV" ]]; then
    PREV="$(gh release list --repo "$GITHUB_REPOSITORY" --limit 200 --json tagName -q '.[].tagName' 2>/dev/null \
        | sed -n 's/^snapshot-\([0-9]\{8\}\)$/\1/p' | awk -v id="$ID" '$1 < id' | sort | tail -n1 || true)"
fi

compare=()
if [[ "$PREV" =~ ^[0-9]{8}$ && "$PREV" != "$ID" ]] && asset "$PREV" manifest.json "$W/old-manifest.json"; then
    log "Comparing with snapshot $PREV"
    if asset "$PREV" packages.txt "$W/old.txt"; then
        compare=(--old-manifest "$W/old-manifest.json" --old-packages "$W/old.txt")
    elif old_list_from_databases "$PREV" "$W/old-manifest.json" "$W/old.txt"; then
        compare=(--old-manifest "$W/old-manifest.json" --old-packages "$W/old.txt" --old-is-full)
    else
        warn "couldn't get the package list of snapshot $PREV; writing notes without a comparison"
    fi
    from="$(jq -r .git_commit "$W/old-manifest.json")"; to="$(jq -r .git_commit "$man")"
    if (( ${#compare[@]} )) && git -C "$REPO_ROOT" log --no-merges --format=%s "$from..$to" > "$W/commits.txt" 2>/dev/null; then
        compare+=(--commits "$W/commits.txt")
    fi
else
    log "No earlier snapshot to compare with"
fi

log "Checking for known security problems"
if ! bash "$here/security-check.sh" "$list" "$W/sec"; then
    warn "the security check couldn't run; the notes will say so"
    mkdir -p "$W/sec"; echo "The security check couldn't run when this was written, so this isn't an all-clear." > "$W/sec/security.md"
fi
args+=(--security "$W/sec/security.md")

if ! python3 "$here/release-notes.py" "${args[@]}" "${compare[@]}" --out "$W/notes.md"; then
    [[ "$CHANNEL" == testing ]] || die "could not write the notes"
    warn "could not write full release notes; using a short version"
    jq -r '"Kernels: \(.kernels | to_entries | map("\(.key) \(.value)") | join(", "))\nNvidia: open \(.nvidia.open), 580xx \(.nvidia["580xx"])\nArch archive date: \(.arch_date)"' "$man" > "$W/notes.md"
fi
cp "$W/notes.md" "$NOTES"
log "Release notes written to $NOTES"
