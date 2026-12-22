#!/usr/bin/env bash
# Check the snapshot people are using, and keep one GitHub issue up to date.
#   - urgent fix available -> open the issue, or comment when something new appears
#   - nothing urgent left  -> close it
# Urgent means used in real attacks, or severity 9 and up. See security-check.py.
# Needs: gh (GH_TOKEN), jq, plus what security-check.sh needs.

source "$(dirname "$0")/lib.sh"
: "${GITHUB_REPOSITORY:?owner/repo}"
R=(--repo "$GITHUB_REPOSITORY"); here="$REPO_ROOT/snapshot"; LABEL=security-check
W="$(mktemp -d /tmp/security.XXXXXX)"

channel_id() { # channel -> snapshot id, or nothing if the channel doesn't exist yet
    gh release download channels "${R[@]}" -p "$1.json" -O "$W/$1.json" --clobber 2>/dev/null || return 0
    jq -r .snapshot_id "$W/$1.json"
}
check() { # snapshot id
    mkdir -p "$W/$1"
    gh release download "snapshot-$1" "${R[@]}" -p packages.txt -O "$W/$1/packages.txt" --clobber \
        || die "snapshot $1 has no package list (built before package lists existed?). Run a new snapshot first."
    [[ -e "$W/$1/cache" ]] || { mkdir -p "$W/cache"; ln -s ../cache "$W/$1/cache"; }
    bash "$here/security-check.sh" "$W/$1/packages.txt" "$W/$1"
}
urgent() { jq -r '[.problems[] | select(.level == "urgent" and .ready) | .cve] | unique | .[]' "$W/$1/security.json"; }

testing="$(channel_id testing)"; stable="$(channel_id stable)"
main="${stable:-$testing}"; [[ "$main" =~ ^[0-9]{8}$ ]] || die "no published snapshot to check"
kind=testing; [[ -z "$stable" ]] || kind=stable
check "$main"
cves="$(urgent "$main")"
cat "$W/$main/security.md" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"

gh label create "$LABEL" "${R[@]}" --color B60205 --description "Opened by the daily security check" 2>/dev/null || true
issue="$(gh issue list "${R[@]}" --label "$LABEL" --state open --json number -q '.[0].number // empty')"

if [[ -z "$cves" ]]; then
    log "Nothing urgent in snapshot $main"
    [[ -z "$issue" ]] || gh issue close "$issue" "${R[@]}" --comment "Snapshot $main has no urgent problems left. Closing."
    exit 0
fi

todo="**What to do:** run the \`snapshot\` workflow now instead of waiting for the 1st or 15th (Actions → snapshot → Run workflow). Test it as usual before you promote it."
if [[ -n "$stable" && "$testing" =~ ^[0-9]{8}$ ]] && (( testing > stable )); then
    check "$testing"
    [[ -n "$(urgent "$testing")" ]] || todo="**What to do:** testing snapshot $testing already has these fixes. Test it, then promote it."
fi
{
    echo "Snapshot $main ($kind) has security problems that shouldn't wait for the next regular update."
    echo; echo "$todo"; echo
    cat "$W/$main/security.md"
    echo "<!-- urgent: $(tr '\n' ' ' <<<"$cves")-->"
} > "$W/body.md"
n="$(wc -l <<<"$cves")"
title="Security: $n urgent fix$( ((n == 1)) || echo es) waiting"

if [[ -z "$issue" ]]; then
    gh issue create "${R[@]}" --title "$title" --label "$LABEL" --assignee "${GITHUB_REPOSITORY%%/*}" --body-file "$W/body.md"
else
    gh issue view "$issue" "${R[@]}" --json body -q .body > "$W/old.md"
    new="$(while read -r c; do grep -q "urgent:.* $c " "$W/old.md" || echo "$c"; done <<<"$cves")"
    gh issue edit "$issue" "${R[@]}" --title "$title" --body-file "$W/body.md"
    # Edits don't send email, comments do: only comment when there's something new.
    [[ -z "$new" ]] || gh issue comment "$issue" "${R[@]}" --body "New since the last check: $(paste -sd, <<<"$new" | sed 's/,/, /g'). The list above is up to date."
fi
warn "$title"
