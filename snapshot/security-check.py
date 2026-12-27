#!/usr/bin/env python3
"""List known security problems that a snapshot still has, although a fix exists.

Called by security-check.sh, which downloads the data. Sources:
  Debian's security tracker   which version of a program fixed which problem
  CISA's exploited list (KEV) problems already used in real attacks
  CVE records                 how severe a problem is; fixed version per kernel branch;
                              second opinion on every hit from Debian's data
(Arch's own tracker has been all but unmaintained since June 2025.)

Limits, on purpose: it only sees programs that Debian packages too, and nothing
bundled inside another program (Heroic's browser, Steam, Proton). When Debian
patched a program without a newer version, it can't tell whether we have the fix
and stays quiet.
"""
import argparse, json, re, sys, time
from concurrent.futures import ThreadPoolExecutor
from datetime import date, timedelta
from pathlib import Path
from http.client import HTTPException
from urllib.error import HTTPError
from urllib.request import urlopen

CVE_URL = "https://raw.githubusercontent.com/CVEProject/cvelistV5/main/cves/{y}/{n}xxx/{cve}.json"
MAX_RECORDS = 600
RETRY_WAITS = (5, 15, 45, 90)   # seconds; GitHub is sometimes briefly overloaded (503)
MAX_AGE_YEARS = 3           # older entries are nearly always a version-numbering mix-up
KERNELS = {"linux-cachyos": "Kernel", "linux-cachyos-lts": "Backup kernel (LTS)"}
# Several branches are maintained side by side: only compare within the same one.
BRANCHED = {"nvidia-utils", "nvidia-580xx-utils", "mbedtls3"}
# Branches again, but the CVE records name the fixed version for each: use those alone.
BY_RECORD = {"openssl", "openssl-3"}

# Arch package base -> Debian source name, where they differ.
ALIASES = {
    "freetype2": "freetype", "glib2": "glib2.0",
    "gnupg": "gnupg2", "gnutls": "gnutls28", "gst-libav": "gst-libav1.0", "gst-plugins-bad": "gst-plugins-bad1.0",
    "gst-plugins-base": "gst-plugins-base1.0", "gst-plugins-good": "gst-plugins-good1.0",
    "gst-plugins-ugly": "gst-plugins-ugly1.0", "gstreamer": "gstreamer1.0", "gtk3": "gtk+3.0",
    "json-glib": "json-glib", "libgcrypt": "libgcrypt20", "libpng": "libpng1.6", "libtiff": "tiff",
    "libxslt": "libxslt", "networkmanager": "network-manager", "nvidia-utils": "nvidia-graphics-drivers",
    "nvidia-580xx-utils": "nvidia-graphics-drivers", "polkit": "policykit-1", "python-pillow": "pillow",
    "python-requests": "requests", "python-idna": "python-idna", "sdl2": "libsdl2", "sdl3": "libsdl3",
    "sqlite": "sqlite3", "webkit2gtk-4.1": "webkit2gtk", "webkitgtk-6.0": "webkit2gtk",
    "wpa_supplicant": "wpa", "xorg-xwayland": "xwayland", "zstd": "libzstd", "fuse3": "fuse3", "p7zip": "7zip",
    "gd": "libgd2", "libjxl": "jpeg-xl",
    "xz": "xz-utils", "gdk-pixbuf2": "gdk-pixbuf", "pango": "pango1.0", "libcap": "libcap2", "libnl": "libnl3",
    "libtasn1": "libtasn1-6", "libusb": "libusb-1.0", "libnghttp2": "nghttp2", "libnghttp3": "nghttp3",
    "libngtcp2": "ngtcp2", "graphite": "graphite2", "cyrus-sasl": "cyrus-sasl2", "libsasl": "cyrus-sasl2",
    "libldap": "openldap", "smbclient": "samba", "lzo": "lzo2", "lm_sensors": "lm-sensors", "pcsclite": "pcsc-lite",
    "procps-ng": "procps", "pcre": "pcre3", "openal": "openal-soft", "leptonica": "leptonlib", "xorg-xauth": "xauth",
    "openssl-3": "openssl", "mbedtls3": "mbedtls", "python-lxml": "lxml", "python-pygments": "pygments",
    "python-numpy": "numpy", "python-setuptools": "setuptools", "python-pycurl": "pycurl", "python-yaml": "pyyaml",
    "python-dnspython": "dnspython", "python-fonttools": "fonttools", "python-cbor2": "cbor2",
    "python-matplotlib": "matplotlib", "python-markdown-it-py": "markdown-it-py", "python-dbus": "dbus-python",
}


def segments(v):
    return re.findall(r"\d+|[a-zA-Z]+", v)


def vercmp(a, b):
    """Compare upstream versions like pacman, except that a letter after the version only
    means "older" for real pre-releases: 1.0rc1 < 1.0, but sudo 1.9.17p2 > 1.9.17."""
    if a == b:
        return 0
    x, y = segments(a), segments(b)
    for p, q in zip(x, y):
        if p.isdigit() != q.isdigit():
            return 1 if p.isdigit() else -1
        if p.isdigit():
            p, q = int(p), int(q)
        if p != q:
            return 1 if p > q else -1
    if len(x) == len(y):
        return 0
    longer, sign = (x, 1) if len(x) > len(y) else (y, -1)
    extra = longer[min(len(x), len(y)):]
    pre = extra[0].lower() in ("rc", "pre", "alpha", "beta", "dev") or (extra[0].lower() in ("a", "b") and len(extra) > 1)
    return -sign if pre else sign


def upstream(v):
    """Arch or Debian version -> the program's own version."""
    v = v.split(":", 1)[-1]
    v = v.rsplit("-", 1)[0]
    if "really" in v:
        v = v.split("really", 1)[1]
    # Packager's marks, not part of the version: 7.1.0.r9.g54d9411 -> 7.1.0, 4.20.5.arch1 -> 4.20.5
    # Words that Debian or the project add: 2.1.13-stable, 7.2.24-dfsg
    v = re.sub(r"\.r\d+\..*|[.-]?arch\d+$", "", re.split(r"[+~]", v)[0])
    return re.sub(r"[-._](stable|dfsg|ds|release|final|orig|repack)\d*$", "", v)


def comparable(a, b):
    """Refuse to compare date-style with number-style versions (20260101 vs 1.2)."""
    big = lambda v: int((re.match(r"\d+", v) or [0])[0]) >= 1900
    return bool(a and b and a[0].isdigit() and b[0].isdigit() and big(a) == big(b))


def read_dbs(paths):
    """Lines "name base version" from pacman databases; the last file wins."""
    out = {}
    for line in Path(paths).read_text().splitlines():
        p = line.split()
        if len(p) == 3:
            out[p[0]] = (p[1], p[2])
    return out


def debian_name(base, version, debian):
    base = base.removeprefix("lib32-")
    if base == "python":
        base = "python" + ".".join(upstream(version).split(".")[:2])
    if base == "lua":
        base = "lua" + ".".join(upstream(version).split(".")[:2])
    for name in (ALIASES.get(base), base, base.lower(), "kf6-" + base):
        if name and name in debian:
            return name
    return None


def fetch_record(cve, cache):
    f = Path(cache) / f"{cve}.json"
    if not f.exists():
        _, y, n = cve.split("-")
        url = CVE_URL.format(y=y, n=n[:-3] or "0", cve=cve)
        for wait in (*RETRY_WAITS, None):
            try:
                with urlopen(url, timeout=30) as r:
                    text = r.read().decode()
                json.loads(text)                    # a cut-off download counts as a failure
                break
            except HTTPError as e:
                if e.code == 404:                   # no public record (yet)
                    text = "{}"
                    break
                if e.code < 500 and e.code not in (403, 408, 429):
                    raise
                problem = e
            except (OSError, HTTPException, ValueError) as e:
                problem = e
            if wait is None:
                sys.exit(f"couldn't download the record for {cve} after {len(RETRY_WAITS) + 1} tries: {problem}")
            time.sleep(wait)
        f.write_text(text)
    return json.loads(f.read_text())


def rate(rec):
    """-> (score 0-10 or None, exploited?)"""
    c = rec.get("containers", {})
    score, active = None, False
    for part in [c.get("cna", {})] + c.get("adp", []):
        for m in part.get("metrics", []):
            for key, val in m.items():
                if key.startswith("cvssV") and "baseScore" in val:
                    score = max(score or 0, float(val["baseScore"]))
            other = m.get("other", {}).get("content", {})
            if score is None and isinstance(other, dict) and str(other.get("value", "")).lower() == "critical":
                score = 9.0
            for o in other.get("options", []) if isinstance(other, dict) else []:
                active |= o.get("Exploitation") == "active"
    return score, active


def affected_ranges(rec):
    """[(first affected, end, end included?)] from a CVE record; end None = no upper end given."""
    out = []
    num = lambda v: re.sub(r"^\d+:", "", v.strip()).lstrip("v")
    for a in rec.get("containers", {}).get("cna", {}).get("affected", []):
        for v in a.get("versions") or []:
            if v.get("status") != "affected" or v.get("versionType") == "git":
                continue
            lo, hi, incl = v.get("version", ""), v.get("lessThan"), False
            if hi is None and v.get("lessThanOrEqual"):
                hi, incl = v["lessThanOrEqual"], True
            m = re.fullmatch(r"(?:>=?\s*([^\s,]+)\s*,\s*)?<(=?)\s*([^\s,]+)", lo.strip())
            if m:                                   # written out: ">= 2.2.0, < 2.2.2"
                lo, hi, incl = m[1] or "0", m[3], bool(m[2])
            elif hi is None:
                hi, incl = lo, True                 # a single version
            lo = num(lo) if num(lo)[:1].isdigit() else "0"
            hi = num(hi)
            out.append((lo, hi if hi[:1].isdigit() else None, incl))
    return out


def second_opinion(rec, ours):
    """What the program's own CVE record says: (True, fixed version), (False, None),
    or (None, None) when it doesn't settle it."""
    ranges = affected_ranges(rec)
    for lo, hi, incl in ranges:
        if hi and vercmp(ours, lo) >= 0 and vercmp(ours, hi) < (1 if incl else 0):
            return True, None if incl else hi
    # "Up to 1.2" or "found in 1.2" doesn't prove that 1.3 is fixed; "before 1.3" does.
    ends = [None if incl else hi for _, hi, incl in ranges]
    if not ends or None in ends:
        return None, None
    branch = lambda v: v.split(".")[:2]
    newer = lambda hi: vercmp(ours, hi) >= 0        # inside was ruled out above
    if all(map(newer, ends)) or any(branch(hi) == branch(ours) and newer(hi) for hi in ends):
        return False, None
    return None, None


def kernel_fix(rec, ours):
    """None if ours isn't affected, else the fixed version ("" if there's none for this branch).
    Raises LookupError when the record has no usable version list."""
    entries = [v for a in rec.get("containers", {}).get("cna", {}).get("affected", [])
               for v in a.get("versions", []) if v.get("versionType") != "git"]
    if not any(v.get("lessThanOrEqual") for v in entries):
        raise LookupError
    branch = ".".join(ours.split(".")[:2])
    later = ""
    for v in entries:
        if v.get("status") != "unaffected":
            continue
        if "lessThan" in v and v["version"] == "0" and vercmp(ours, v["lessThan"]) < 0:
            return None                         # older than the bug
        top = v.get("lessThanOrEqual")
        if top == branch + ".*":
            return None if vercmp(ours, v["version"]) >= 0 else v["version"]
        if top == "*":
            if vercmp(ours, v["version"]) >= 0:
                return None
            later = v["version"]
    return later


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--packages", required=True, help='"name version" per line: what the snapshot has')
    ap.add_argument("--available", required=True, help='"name base version" per line: what Arch and CachyOS have now')
    ap.add_argument("--debian", required=True)
    ap.add_argument("--kev", required=True)
    ap.add_argument("--cache", required=True, help="folder for CVE records")
    ap.add_argument("--today", default=date.today().isoformat())
    ap.add_argument("--out", required=True, help="JSON result")
    ap.add_argument("--markdown", required=True)
    a = ap.parse_args()
    today = date.fromisoformat(a.today)

    ours = dict(l.split() for l in Path(a.packages).read_text().splitlines() if len(l.split()) == 2)
    avail = read_dbs(a.available)
    debian = json.loads(Path(a.debian).read_text())
    kev = json.loads(Path(a.kev).read_text())

    # Never report "all clear" from data that is broken or no longer updated.
    if len(ours) < 50 or len(avail) < 1000:
        sys.exit(f"package lists look incomplete ({len(ours)} ours, {len(avail)} available)")
    kev_date = date.fromisoformat(kev["dateReleased"][:10])
    if today - kev_date > timedelta(days=45):
        sys.exit(f"the exploited-bugs list hasn't been updated since {kev_date}")
    year = str((today - timedelta(days=45)).year)
    if len(debian) < 1000 or not any(c.startswith(f"CVE-{year}-") for p in debian.values() for c in p):
        sys.exit("Debian's security data looks incomplete or outdated")
    exploited = {v["cveID"]: v["dateAdded"] for v in kev["vulnerabilities"]}

    unmatched = []
    found, checked, seen = [], 0, set()          # one entry per (program, CVE)
    for name, version in sorted(ours.items()):
        if name not in avail or name.startswith("linux-"):
            continue
        base, now = avail[name]
        src = debian_name(base, version, debian)
        if not src:
            unmatched.append(name)
            continue
        checked += 1
        key = base.removeprefix("lib32-")        # several packages can come from one program
        mine, new = upstream(version), upstream(now)
        for cve, info in debian[src].items():
            sid = info.get("releases", {}).get("sid", {})
            fixed = upstream(sid.get("fixed_version", "0"))
            if sid.get("status") != "resolved" or not re.fullmatch(r"CVE-\d{4}-\d{4,}", cve) \
                    or int(cve[4:8]) < today.year - MAX_AGE_YEARS or fixed == "0" \
                    or sid.get("urgency") == "unimportant" or not comparable(mine, fixed):
                continue
            if key in BY_RECORD:                # decided below, once we have the records
                if (src, mine, cve) not in seen:
                    seen.add((src, mine, cve))
                    found.append(dict(program=base.removeprefix("lib32-"), cve=cve, have=mine, fixed="", available=new,
                                      ready=False, by_record=True))
                continue
            if key in BRANCHED and mine.split(".")[0] != fixed.split(".")[0]:
                continue                        # another driver branch says nothing about ours
            if vercmp(mine, fixed) < 0 and (src, mine, cve) not in seen:
                seen.add((src, mine, cve))
                found.append(dict(program=base.removeprefix("lib32-"), cve=cve, have=mine, fixed=fixed, available=new,
                                  ready=vercmp(new, fixed) >= 0))
    if checked < 20:
        sys.exit(f"only {checked} packages could be matched with Debian's; not trusting that")

    recent = (today - timedelta(days=730)).isoformat()
    kernel_cves = [v["cveID"] for v in kev["vulnerabilities"]
                   if v["vendorProject"] == "Linux" and "Kernel" in v["product"] and v["dateAdded"] >= recent]
    # Worst known first, newest first, in case there are more than we fetch.
    found.sort(key=lambda f: (f["cve"] not in exploited, [-int(x) for x in f["cve"].split("-")[1:]]))
    want = list(dict.fromkeys(kernel_cves + [f["cve"] for f in found]))[:MAX_RECORDS]
    Path(a.cache).mkdir(parents=True, exist_ok=True)
    with ThreadPoolExecutor(4) as pool:
        records = dict(zip(want, pool.map(lambda c: fetch_record(c, a.cache), want)))

    kept, dropped = [], []
    for f in found:
        rec = records.get(f["cve"], {})
        if rec.get("cveMetadata", {}).get("state") == "REJECTED":
            continue
        hit, fixed = second_opinion(rec, f["have"])
        if f.pop("by_record", False):
            if hit:
                f.update(fixed=fixed or "", ready=second_opinion(rec, f["available"])[0] is not True)
                kept.append(f)
        elif hit is False:
            dropped.append(f"{f['program']} {f['have']} {f['cve']}")
        else:
            kept.append(f)
    found = kept
    if dropped:
        print(f"already fixed according to the CVE record ({len(dropped)}): " + "; ".join(dropped), file=sys.stderr)

    unclear = []
    for k, label in KERNELS.items():
        if k not in ours or k not in avail:
            sys.exit(f"{k} is missing from the package lists")
        checked += 1
        mine, new = upstream(ours[k]), upstream(avail[k][1])
        for cve in kernel_cves:
            try:
                fixed = kernel_fix(records[cve], mine)
                if fixed is not None:
                    found.append(dict(program=label, cve=cve, have=mine, fixed=fixed, available=new,
                                      ready=kernel_fix(records[cve], new) is None))
            except LookupError:
                unclear.append(cve)
    for f in found:
        score, active = rate(records.get(f["cve"], {}))
        f.update(score=score, exploited=f["cve"] in exploited or active)
        f["level"] = "urgent" if f["exploited"] or (score or 0) >= 9 else "serious" if (score or 0) >= 7 else "minor"
    order = {"urgent": 0, "serious": 1, "minor": 2}
    found.sort(key=lambda f: (order[f["level"]], not f["ready"], f["program"], f["cve"]))
    if unclear:
        print("no usable version list for: " + ", ".join(sorted(set(unclear))), file=sys.stderr)

    print(f"not in Debian's list under a name we know ({len(unmatched)}): " + " ".join(unmatched), file=sys.stderr)
    result = dict(date=a.today, checked=checked, packages=len(ours), problems=found)
    Path(a.out).write_text(json.dumps(result, indent=1))
    Path(a.markdown).write_text(markdown(result))
    n = {l: sum(f["level"] == l for f in found) for l in order}
    print(f"checked {checked} of {len(ours)} packages: {n['urgent']} urgent, {n['serious']} serious, {n['minor']} minor")


def markdown(r):
    def table(items):
        """One row per program, worst first."""
        rows, by = [], {}
        for f in items:
            by.setdefault((f["program"], f["have"]), []).append(f)
        for (prog, have), fs in by.items():
            fixes = [f["fixed"] for f in fs if f["fixed"]]
            top = fixes[0] if fixes else "no fix yet"
            for v in fixes:
                top = v if vercmp(v, top) > 0 else top
            links = ", ".join(f"[{f['cve']}](https://www.cve.org/CVERecord?id={f['cve']})" for f in fs[:4])
            links += f" and {len(fs) - 4} more" if len(fs) > 4 else ""
            why = "Used in real attacks" if any(f["exploited"] for f in fs) else f"Severity {max(f['score'] or 0 for f in fs):g} of 10"
            rows.append(f"| {prog} | {have} | {top} | {why} | {links} |")
        return ["| Program | This snapshot | Fixed in | Why it matters | Details |", "|---|---|---|---|---|", *rows, ""]

    big = [f for f in r["problems"] if f["level"] != "minor"]
    ready, waiting = [f for f in big if f["ready"]], [f for f in big if not f["ready"]]
    minor = len(r["problems"]) - len(big)
    md = []
    if ready:
        md += ["**A newer version with the fix is already available:**", "", *table(ready)]
    if waiting:
        md += ["**A fix exists, but Arch or CachyOS doesn't have that version yet:**", "", *table(waiting)]
    if not big:
        md += ["No serious known problems with an available fix.", ""]
    if minor:
        by = {}
        for f in r["problems"]:
            if f["level"] == "minor":
                by.setdefault((f["program"], f["have"], f["fixed"] or "no fix yet"), []).append(f["cve"])
        md += [f"<details><summary>{minor} less serious or unrated problem{'s have' if minor > 1 else ' has'} a fix too</summary>", "",
               "| Program | This snapshot | Fixed in | Problems |", "|---|---|---|---|",
               *(f"| {p} | {h} | {x} | {', '.join(c[:6])}{f' and {len(c) - 6} more' if len(c) > 6 else ''} |" for (p, h, x), c in sorted(by.items())),
               "", "</details>", ""]
    md += [f"<sub>Checked {r['checked']} of {r['packages']} packages on {r['date']} against Debian's security tracker "
           "and the list of bugs used in attacks. The other packages aren't covered by those lists, and this "
           "compares version numbers, so it can miss problems or flag one that's already fixed.</sub>", ""]
    return "\n".join(md)


if __name__ == "__main__":
    main()
