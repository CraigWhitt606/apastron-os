#!/usr/bin/env python3
"""Write a snapshot's release notes (Markdown) by comparing two package lists.

Called by release-notes.sh. A package list has one "name version" per line.
Only reads the files it is given and writes --out.
"""
import argparse, json, re, sys
from datetime import datetime
from pathlib import Path

# What people care about first: (package, plain name). Everything else goes in
# the full list. A package that isn't in the snapshot is left out.
SECTIONS = [
    ("Graphics", [
        ("nvidia-utils", "Nvidia driver, RTX and GTX 16 series"),
        ("nvidia-580xx-utils", "Nvidia driver, GTX 900 and 10 series"),
        ("mesa", "AMD and Intel driver (Mesa)"),
    ]),
    ("System", [
        ("linux-cachyos", "Kernel"),
        ("linux-cachyos-lts", "Backup kernel (LTS)"),
        ("plasma-desktop", "KDE Plasma desktop"),
        ("pipewire", "Sound (PipeWire)"),
        ("limine", "Boot menu (Limine)"),
        ("firefox", "Firefox"),
    ]),
    ("Games", [
        ("steam", "Steam"),
        ("lutris", "Lutris"),
        ("heroic-games-launcher", "Heroic"),
        ("protonplus", "ProtonPlus"),
        ("umu-launcher", "umu-launcher"),
        ("proton-cachyos-slr", "Proton-CachyOS (optional)"),
        ("wine", "Wine"),
        ("gamescope", "Gamescope"),
        ("mangohud", "MangoHud"),
    ]),
]
KERNELS = ("linux-cachyos", "linux-cachyos-lts")
DRIVERS = ("nvidia-utils", "nvidia-580xx-utils", "mesa")
MAX_BODY = 120_000      # GitHub refuses notes over 125,000 characters


def read_list(path):
    out = {}
    for line in Path(path).read_text().splitlines():
        parts = line.split()
        if len(parts) == 2:
            out[parts[0]] = parts[1]
    return out


def short(version):
    """1:26.3.2-3 -> 26.3.2 (drop the packaging numbers around the version)."""
    return re.sub(r"-[^-]*$", "", version.split(":", 1)[-1])


def day(snapshot_id):
    d = datetime.strptime(snapshot_id, "%Y%m%d")
    return f"{d:%B} {d.day}, {d.year}"


def safe(text):
    """Commit titles are free text: keep them from pinging people or adding HTML."""
    text = re.sub(r"([\\`*_\[\]<>|~])", r"\\\1", text)
    return re.sub(r"@(?=\w)", "@\u200b", text)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--manifest", required=True)
    ap.add_argument("--packages", required=True)
    ap.add_argument("--old-manifest")
    ap.add_argument("--old-packages")
    ap.add_argument("--old-is-full", action="store_true",
                    help="the old list holds whole repos, so removals can't be told")
    ap.add_argument("--security", help="Markdown from security-check.sh")
    ap.add_argument("--commits", help="file with one commit title per line")
    ap.add_argument("--repo", required=True)
    ap.add_argument("--channel", choices=("testing", "stable"), default="testing")
    ap.add_argument("--out", required=True)
    a = ap.parse_args()

    man = json.loads(Path(a.manifest).read_text())
    sid = man["snapshot_id"]
    new = read_list(a.packages)
    if len(new) < 50:
        sys.exit(f"package list looks wrong: only {len(new)} packages")
    old = read_list(a.old_packages) if a.old_packages else None
    old_id = json.loads(Path(a.old_manifest).read_text())["snapshot_id"] if a.old_manifest else None
    if old is not None and (len(old) < 50 or not old_id):
        sys.exit("the earlier package list looks wrong")

    own = lambda n: n.startswith(man["distro"] + "-")     # rebuilt every time; see the commit list
    changed = {n: (old[n], v) for n, v in new.items() if n in old and old[n] != v and not own(n)} if old else {}
    added = {n: v for n, v in new.items() if n not in old} if old else {}
    removed = {} if (old is None or a.old_is_full) else {n: v for n, v in old.items() if n not in new}
    # Paperwork (roadmap, docs) isn't news to someone installing an update.
    commits = [c for c in Path(a.commits).read_text().splitlines()
               if c.strip() and not re.match(r"(roadmap|docs|readme)\b", c, re.I)] if a.commits else []

    md = []
    if a.channel == "testing":
        md += ["**Testing snapshot.** It hasn't been tried on real computers yet, so it may have problems.", ""]
    if old is not None:
        md += [f"## What changed since {day(old_id)}", ""]
        if not (changed or added or removed or commits):
            md += ["Nothing. This snapshot has the same software as the last one.", ""]
        tips = []
        if any(k in changed for k in KERNELS + DRIVERS):
            tips.append("Restart after updating, because the kernel or a graphics driver changed.")
        if any(d in changed for d in DRIVERS):
            tips.append("Games may rebuild their shaders once, so the first launch can be slower.")
        if tips:
            md += [f"- {t}" for t in tips] + [""]
    else:
        md += ["## What's in this snapshot", ""]

    for title, items in SECTIONS:
        rows = []
        for pkg, label in items:
            if pkg not in new:
                continue
            ver = short(new[pkg])
            if old is None:
                rows.append(f"| {label} | {ver} |")
            elif pkg in added:
                rows.append(f"| {label} | **{ver}** | New |")
            elif pkg in changed:
                was = short(changed[pkg][0])
                rows.append(f"| {label} | **{ver}** | " + ("Rebuilt, same version |" if was == ver else f"Was {was} |"))
            else:
                rows.append(f"| {label} | {ver} | No change |")
        if rows:
            head = ["| | Version |", "|---|---|"] if old is None else ["| | Version | Change |", "|---|---|---|"]
            md += [f"### {title}", "", *head, *rows, ""]

    if commits:
        md += ["### ApastronOS itself", ""] + [f"- {safe(c)}" for c in commits[:25]]
        if len(commits) > 25:
            md.append(f"- and {len(commits) - 25} more")
        md.append("")

    if a.security:
        md += ["## Known security issues", "", Path(a.security).read_text().strip(), ""]

    iso = f"{man['distro']}-{sid}-x86_64.iso"
    tail = [
        "## Get this update", "",
        "On an installed system, run `apastron update`. It makes a restore point first."
        + (" You need to be on the testing channel." if a.channel == "testing" else ""), "",
        "<details><summary>Install from scratch</summary>", "",
        "Download every file below with `.iso` in its name into one empty folder. "
        "Then open a terminal in that folder and run:", "",
        "```bash", f"cat {iso}.part-* > {iso} && sha256sum -c {iso}.sha256", "```", "",
        "It should end with `OK`. Write the finished `.iso` to a USB drive.", "", "</details>", "",
        "<details><summary>Technical details</summary>", "",
        "- Kernels: " + ", ".join(f"{k} {v}" for k, v in man["kernels"].items()),
        f"- Nvidia: open {man['nvidia']['open']}, 580xx {man['nvidia']['580xx']}",
        f"- Arch archive date: {man['arch_date']}",
        f"- Packages: {'signed' if man['signed'] else 'NOT signed'}",
        f"- Every package and version: [packages.txt](https://github.com/{a.repo}/releases/download/snapshot-{sid}/packages.txt)",
        "", "</details>", "",
    ]

    full = []
    if changed or added or removed:
        counts = [f"{len(x)} {w}" for x, w in ((changed, "updated"), (added, "added"), (removed, "removed")) if x]
        rows = [(n, o, v) for n, (o, v) in changed.items()] + [(n, "", v) for n, v in added.items()] \
             + [(n, v, "removed") for n, v in removed.items()]
        full = [f"<details><summary>All package changes ({', '.join(counts)})</summary>", "",
                "| Package | Before | Now |", "|---|---|---|",
                *(f"| {n} | {o or 'new'} | {v} |" for n, o, v in sorted(rows)), "", "</details>", ""]
    body = "\n".join(md + full + tail)
    if len(body) > MAX_BODY and full:
        body = "\n".join(md + [f"{full[0].split('>')[2].split('<')[0]}. Too many to list here; see packages.txt.", ""] + tail)
    Path(a.out).write_text(body)


if __name__ == "__main__":
    main()
