#!/usr/bin/env bash
# Write a channel file (testing.json / stable.json) that points systems at a snapshot.
#   write-channel.sh <testing|stable> <manifest.json> <owner/repo> <output.json>
#
# Installed systems read this file in '<id>-update' to learn which snapshot to move to.
# Channels only ever move forward: refusing to publish an older snapshot prevents
# accidental mass downgrades.

source "$(dirname "$0")/lib.sh"

channel="${1:?channel}"; manifest="${2:?manifest}"; gh_repo="${3:?owner/repo}"; out="${4:?output}"
[[ "$channel" == testing || "$channel" == stable ]] || die "channel must be testing or stable"

id="$(jq -r .snapshot_id "$manifest")"
arch_date="$(jq -r .arch_date "$manifest")"
signed="$(jq -r .signed "$manifest")"

if [[ -f "$out" ]]; then
    prev="$(jq -r .snapshot_id "$out")"
    [[ "$id" -ge "$prev" ]] || die "refusing to move $channel backwards ($prev -> $id)"
fi

jq -n --arg ch "$channel" --arg id "$id" --arg ad "$arch_date" \
      --arg url "$(snapshot_repo_url "$gh_repo" "$id")" \
      --arg notes "https://github.com/$gh_repo/releases/tag/snapshot-$id" \
      --argjson signed "$signed" --arg now "$(date -u +%FT%TZ)" \
      '{channel:$ch, snapshot_id:$id, arch_date:$ad, repo_url:$url,
        signed:$signed, notes_url:$notes, published:$now}' > "$out"
log "$channel -> snapshot $id"
