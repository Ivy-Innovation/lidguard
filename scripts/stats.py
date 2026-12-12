#!/usr/bin/env python3
"""Maintainer tool: daily download, repository and site-visit counts for lidguard, and a page that charts them.

    python3 scripts/stats.py collect --data DIR [--repo OWNER/NAME]
                                     [--gcp-project ID --log-bucket NAME --site NAME --account EMAIL]
    python3 scripts/stats.py page    --data DIR --out FILE

collect writes one snapshot a day under DIR (run it once a day; a second run the same day replaces that day's file):

  github/YYYY-MM-DD.json  release asset download counts, stars, forks, and the traffic API's 14 days of views,
                          clones, referrers and popular paths. GitHub only reports running totals for downloads and
                          keeps traffic for 14 days, so the daily snapshot is what makes a history.
  site/YYYY-MM-DD.json    totals for one complete UTC day of the site, counted from the hosting request log (Firebase
                          Hosting's Cloud Logging integration): page views, distinct visitors, clicks on the site's
                          download link, referring hosts and countries. Only these totals are written. Visitors are
                          told apart by a hash of address and browser with a salt that exists for one run only, so no
                          address, browser string or hash reaches the disk. Requests from anything that does not
                          present itself as a browser are counted as automated and left out of the visits.

It needs the gh command (signed in with push access to the repository, for the traffic API) and, for site days, the
gcloud command with read access to the log bucket. Days the log no longer holds are skipped, not invented.

Homebrew installs from this tap are not in Homebrew's public analytics (those cover the official taps only); they show
up here as downloads of the release tarball (the formula) and the app zip (the cask), and tap updates as clones.
"""
import argparse
import base64
import datetime as dt
import hashlib
import html
import json
import os
import pathlib
import re
import subprocess
import sys
import urllib.parse

ROOT = pathlib.Path(__file__).resolve().parent.parent
FONTS = ROOT / "site" / "public" / "fonts"
DOWNLOAD_PATH = "/download/lidguard.dmg"
PAGE_PATHS = {"/", "/index.html"}
AUTOMATED = re.compile(r"bot|crawl|spider|slurp|preview|monitor|uptime|headless|lighthouse|scanner|fetch|externalhit",
                       re.I)
UTC = dt.timezone.utc


# ---------------------------------------------------------------- collect

def gh(path: str, accept: str = "", paginate: bool = False):
    cmd = ["gh", "api", path]
    if accept:
        cmd += ["-H", f"Accept: {accept}"]
    if paginate:
        cmd += ["--paginate", "--slurp"]
    out = subprocess.run(cmd, check=True, capture_output=True, text=True).stdout
    data = json.loads(out)
    if paginate:
        data = [item for page in data for item in page]
    return data


def github_snapshot(repo: str) -> dict:
    info = gh(f"repos/{repo}")
    releases = gh(f"repos/{repo}/releases?per_page=100", paginate=True)
    stars = gh(f"repos/{repo}/stargazers?per_page=100", accept="application/vnd.github.star+json", paginate=True)
    return {
        "taken_at": dt.datetime.now(UTC).isoformat(timespec="seconds"),
        "repo": {k: info.get(k) for k in ("stargazers_count", "forks_count", "subscribers_count", "open_issues_count")},
        "assets": {f"{r['tag_name']}/{a['name']}": a["download_count"] for r in releases for a in r.get("assets", [])},
        "starred_at": sorted(s["starred_at"] for s in stars if s.get("starred_at")),
        "views": gh(f"repos/{repo}/traffic/views").get("views", []),
        "clones": gh(f"repos/{repo}/traffic/clones").get("clones", []),
        "referrers": gh(f"repos/{repo}/traffic/popular/referrers"),
        "paths": [{k: p[k] for k in ("path", "count", "uniques")} for p in gh(f"repos/{repo}/traffic/popular/paths")],
    }


def read_log_day(day: dt.date, args) -> list:
    start = dt.datetime.combine(day, dt.time(), UTC)
    end = start + dt.timedelta(days=1)
    query = (f'resource.type="firebase_domain" AND resource.labels.site_name="{args.site}" '
             f'AND timestamp>="{start.isoformat()}" AND timestamp<"{end.isoformat()}"')
    cmd = ["gcloud", "logging", "read", query, f"--project={args.gcp_project}", f"--bucket={args.log_bucket}",
           "--location=global", "--view=_AllLogs", "--format=json", "--limit=500000", "--order=asc"]
    if args.account:
        cmd.append(f"--account={args.account}")
    return json.loads(subprocess.run(cmd, check=True, capture_output=True, text=True).stdout or "[]")


def site_day(entries: list, salt: bytes) -> dict:
    views, clicks, automated, visitors = 0, 0, 0, set()
    referrers, countries, statuses = {}, {}, {}
    for e in entries:
        req = e.get("httpRequest", {})
        url = urllib.parse.urlsplit(req.get("requestUrl", ""))
        status = int(req.get("status", 0))
        statuses[str(status)] = statuses.get(str(status), 0) + 1
        agent = req.get("userAgent", "")
        if req.get("requestMethod") != "GET":
            continue
        is_page = url.path in PAGE_PATHS and status in (200, 304)
        is_click = url.path == DOWNLOAD_PATH and 300 <= status < 400
        if not (is_page or is_click):
            continue
        if not agent.startswith("Mozilla/") or AUTOMATED.search(agent):
            automated += 1
            continue
        if is_click:
            clicks += 1
            continue
        views += 1
        visitors.add(hashlib.sha256(salt + req.get("remoteIp", "").encode() + b"\0" + agent.encode()).digest())
        ref = urllib.parse.urlsplit(req.get("referer", "")).hostname or ""
        ref = "" if ref == url.hostname else ref
        referrers[ref or "(none)"] = referrers.get(ref or "(none)", 0) + 1
        country = (e.get("jsonPayload") or {}).get("remoteIpCountry") or "unknown"
        countries[country] = countries.get(country, 0) + 1
    return {"views": views, "visitors": len(visitors), "download_clicks": clicks, "automated": automated,
            "requests": len(entries), "referrers": referrers, "countries": countries, "statuses": statuses}


def write_json(path: pathlib.Path, data: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(data, indent=1, sort_keys=True) + "\n")
    tmp.replace(path)


def collect(args) -> int:
    data = pathlib.Path(args.data)
    today = dt.datetime.now(UTC).date()
    write_json(data / "github" / f"{today}.json", github_snapshot(args.repo))
    print(f"github snapshot {today}")
    if not args.gcp_project:
        return 0
    salt = os.urandom(32)  # lives for this run only
    for back in range(args.log_days, 0, -1):
        day = today - dt.timedelta(days=back)
        target = data / "site" / f"{day}.json"
        if target.exists():
            continue
        entries = read_log_day(day, args)
        if not entries:
            print(f"site {day}: no log entries, skipped")
            continue
        write_json(target, {"day": str(day), **site_day(entries, salt)})
        print(f"site {day}: {len(entries)} requests")
    return 0


# ---------------------------------------------------------------- page

def load(dirpath: pathlib.Path) -> dict:
    return {p.stem: json.loads(p.read_text()) for p in sorted(dirpath.glob("*.json"))} if dirpath.exists() else {}


def asset_kind(name: str) -> str:
    if name == "lidguard.dmg":
        return "lidguard.dmg (latest link)"
    if name.endswith(".tar.gz"):
        return "CLI tarball (formula)"
    if name.endswith(".zip"):
        return "App zip (cask)"
    if name.endswith(".dmg"):
        return "App dmg, versioned"
    return "Checksums"


KINDS = ["lidguard.dmg (latest link)", "App dmg, versioned", "App zip (cask)", "CLI tarball (formula)"]


def downloads_by_day(snaps: dict) -> tuple:
    """Per-day downloads per asset, from the difference between consecutive snapshots."""
    days, base = [], {}
    prev = prev_day = None
    for day, snap in snaps.items():
        if prev is None:
            base = dict(snap["assets"])
        else:
            delta = {}
            for key, count in snap["assets"].items():
                d = count - prev["assets"].get(key, 0)
                if d > 0:
                    delta[key] = d
            days.append((prev_day, delta))  # snapshots are taken early in the UTC day: credit the day before
        prev, prev_day = snap, day
    return base, days


def esc(s) -> str:
    return html.escape(str(s))


def font_face() -> str:
    faces = [("IBM Plex Sans", "ibm-plex-sans-latin.woff2", "100 700"), ("IBM Plex Mono", "ibm-plex-mono-400-latin.woff2", "400"),
             ("IBM Plex Mono", "ibm-plex-mono-500-latin.woff2", "500"), ("Pixelify Sans", "pixelify-sans-latin.woff2", "400 700")]
    out = []
    for family, file, weight in faces:
        p = FONTS / file
        if p.exists():
            b64 = base64.b64encode(p.read_bytes()).decode()
            out.append(f'@font-face{{font-family:"{family}";src:url(data:font/woff2;base64,{b64}) format("woff2");'
                       f'font-weight:{weight};font-display:swap}}')
    return "\n".join(out)


def bars(title: str, series: list, unit: str, stacks: list = None, colours: list = None) -> str:
    """series: [(label, value)] or, with stacks, [(label, [v1, v2, ...])]. Inline SVG with a hover title per bar."""
    if not series:
        return f'<figure class="chart"><figcaption>{esc(title)}</figcaption><p class="empty">No days recorded yet.</p></figure>'
    w, h, pad_l, pad_b, pad_t = 720, 180, 34, 22, 10
    totals = [sum(v) if stacks else v for _, v in series]
    top = max(max(totals), 1)
    step = (w - pad_l) / len(series)
    bw = max(2, min(28, step - 2))
    parts = []
    for gy in (0, top / 2, top):
        y = pad_t + (h - pad_t - pad_b) * (1 - gy / top)
        parts.append(f'<line class="grid" x1="{pad_l}" x2="{w}" y1="{y:.1f}" y2="{y:.1f}"/>'
                     f'<text class="axis" x="{pad_l - 6}" y="{y + 4:.1f}" text-anchor="end">{gy:g}</text>')
    scale = (h - pad_t - pad_b) / top
    for i, (label, v) in enumerate(series):
        x = pad_l + i * step + (step - bw) / 2
        y0 = h - pad_b
        values = v if stacks else [v]
        tip = f"{label}: " + (", ".join(f"{s} {n}" for s, n in zip(stacks, v) if n) or "0") if stacks else f"{label}: {v} {unit}"
        g = [f'<g class="bar"><title>{esc(tip)}</title>'
             f'<rect class="hit" x="{pad_l + i * step:.1f}" y="{pad_t}" width="{step:.1f}" height="{h - pad_t - pad_b}"/>']
        for j, n in enumerate(values):
            if n <= 0:
                continue
            bh = n * scale
            y0 -= bh
            fill = f' style="fill:var({colours[j]})"' if colours else ""
            g.append(f'<rect class="mark"{fill} x="{x:.1f}" y="{y0:.1f}" width="{bw:.1f}" height="{max(bh - 2, 1):.1f}" rx="2"/>')
        g.append("</g>")
        parts.append("".join(g))
        if len(series) <= 16 or i % max(1, len(series) // 8) == 0:
            parts.append(f'<text class="axis" x="{x + bw / 2:.1f}" y="{h - 6}" text-anchor="middle">{esc(label[5:])}</text>')
    legend = ""
    if stacks:
        legend = '<ul class="legend">' + "".join(
            f'<li><span class="swatch" style="background:var({c})"></span>{esc(s)}</li>' for s, c in zip(stacks, colours)) + "</ul>"
    return (f'<figure class="chart"><figcaption>{esc(title)}</figcaption>{legend}'
            f'<svg viewBox="0 0 {w} {h}" role="img" aria-label="{esc(title)}">{"".join(parts)}</svg></figure>')


def table(head: list, rows: list) -> str:
    if not rows:
        return '<p class="empty">Nothing yet.</p>'
    th = "".join(f"<th>{esc(c)}</th>" for c in head)
    body = "".join("<tr>" + "".join(f"<td>{esc(c)}</td>" for c in r) + "</tr>" for r in rows)
    return f'<div class="tablewrap"><table><thead><tr>{th}</tr></thead><tbody>{body}</tbody></table></div>'


def tiles(items: list) -> str:
    return '<div class="tiles">' + "".join(
        f'<div class="tile"><span class="k">{esc(k)}</span><span class="v">{esc(v)}</span><span class="n">{esc(n)}</span></div>'
        for k, v, n in items) + "</div>"


def page(args) -> int:
    data = pathlib.Path(args.data)
    snaps = load(data / "github")
    sites = load(data / "site")
    if not snaps:
        print("no github snapshots yet", file=sys.stderr)
        return 1
    last = snaps[max(snaps)]
    base, dl_days = downloads_by_day(snaps)
    total_dl = sum(last["assets"].values())
    by_kind_total = {}
    for key, n in last["assets"].items():
        k = asset_kind(key.split("/", 1)[1])
        by_kind_total[k] = by_kind_total.get(k, 0) + n

    dl_series = []
    dl_rows = []
    for day, delta in dl_days:
        per = {k: 0 for k in KINDS}
        for key, n in delta.items():
            k = asset_kind(key.split("/", 1)[1])
            if k in per:
                per[k] += n
            dl_rows.append((day, key, n))
        dl_series.append((day, [per[k] for k in KINDS]))

    views, clones = {}, {}
    for snap in snaps.values():
        for v in snap.get("views", []):
            views[v["timestamp"][:10]] = (v["count"], v["uniques"])
        for c in snap.get("clones", []):
            clones[c["timestamp"][:10]] = (c["count"], c["uniques"])

    stars_by_day = {}
    for t in last.get("starred_at", []):
        stars_by_day[t[:10]] = stars_by_day.get(t[:10], 0) + 1
    star_rows, running = [], 0
    for day in sorted(stars_by_day):
        running += stars_by_day[day]
        star_rows.append((day, stars_by_day[day], running))

    site_days = sorted(sites)
    site_series = [(d, sites[d]["views"]) for d in site_days]
    visitor_series = [(d, sites[d]["visitors"]) for d in site_days]
    click_series = [(d, sites[d]["download_clicks"]) for d in site_days]
    site_refs, site_countries = {}, {}
    for d in site_days:
        for k, n in sites[d]["referrers"].items():
            site_refs[k] = site_refs.get(k, 0) + n
        for k, n in sites[d]["countries"].items():
            site_countries[k] = site_countries.get(k, 0) + n
    last7 = site_days[-7:]

    colours = ["--s1", "--s2", "--s3", "--s4"]
    since = min(snaps)
    body = [
        '<header><p class="eyebrow">lidguard</p><h1>Downloads and visits</h1>'
        f'<p class="lede">Updated {esc(last["taken_at"].replace("T", " ")[:16])} UTC. Tracking since {esc(since)}; '
        'downloads before that day are counted in the totals but not spread over days.</p></header>',
        tiles([
            ("Downloads", total_dl, "all releases, all assets"),
            ("Site visits, 7 days", sum(sites[d]["views"] for d in last7), f'{sum(sites[d]["visitors"] for d in last7)} distinct visitors a day, summed'),
            ("Download clicks, 7 days", sum(sites[d]["download_clicks"] for d in last7), "on the site's download button"),
            ("Stars", last["repo"]["stargazers_count"], f'{last["repo"]["forks_count"]} forks, {last["repo"]["subscribers_count"]} watching'),
            ("Repo views, 14 days", sum(v["count"] for v in last.get("views", [])), f'{sum(v["uniques"] for v in last.get("views", []))} unique a day, summed'),
            ("Clones, 14 days", sum(c["count"] for c in last.get("clones", [])), "tap installs and brew update count here"),
        ]),
        '<section><h2>Downloads</h2>',
        bars("Downloads per day, by asset (from one early-morning snapshot to the next)", dl_series, "downloads", stacks=KINDS, colours=colours),
        table(["Asset kind", "All time"], sorted(by_kind_total.items(), key=lambda r: -r[1])),
        "<details><summary>Per day, per asset</summary>" + table(["Day", "Release / asset", "Downloads"], dl_rows[::-1]) + "</details>",
        "<details><summary>All-time totals per asset</summary>" + table(["Release / asset", "Downloads"], sorted(last["assets"].items())) + "</details>",
        '</section><section><h2>Site</h2>',
        bars("Page views per day (browsers only)", site_series, "views"),
        bars("Distinct visitors per day", visitor_series, "visitors"),
        bars("Download button clicks per day", click_series, "clicks"),
        '<div class="two"><div><h3>Referring sites</h3>' + table(["Host", "Views"], sorted(site_refs.items(), key=lambda r: -r[1])[:15]) +
        '</div><div><h3>Countries</h3>' + table(["Country", "Views"], sorted(site_countries.items(), key=lambda r: -r[1])[:15]) + '</div></div>',
        "<details><summary>Per day</summary>" + table(["Day", "Views", "Visitors", "Clicks", "Automated", "Requests"],
            [(d, sites[d]["views"], sites[d]["visitors"], sites[d]["download_clicks"], sites[d]["automated"], sites[d]["requests"]) for d in site_days[::-1]]) + "</details>",
        '</section><section><h2>Repository</h2>',
        bars("GitHub views per day", [(d, views[d][0]) for d in sorted(views)], "views"),
        bars("Clones per day", [(d, clones[d][0]) for d in sorted(clones)], "clones"),
        '<div class="two"><div><h3>Referrers, 14 days</h3>' + table(["Referrer", "Views", "Unique"], [(r["referrer"], r["count"], r["uniques"]) for r in last.get("referrers", [])]) +
        '</div><div><h3>Popular pages, 14 days</h3>' + table(["Path", "Views", "Unique"], [(p["path"].split("/", 3)[-1] or "/", p["count"], p["uniques"]) for p in last.get("paths", [])]) + '</div></div>',
        "<h3>Stars</h3>" + table(["Day", "New stars", "Total"], star_rows[::-1]),
        '</section><footer><p>Visits are counted from the host\'s request log; only daily totals are kept. Homebrew installs from this tap appear as '
        'tarball and app zip downloads. GitHub keeps traffic for 14 days; the daily snapshot keeps the rest.</p></footer>',
    ]
    out = pathlib.Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    tmp = out.with_suffix(".tmp")
    tmp.write_text(PAGE.replace("/*FONTS*/", font_face()).replace("<!--BODY-->", "\n".join(body)))
    os.chmod(tmp, 0o600)
    tmp.replace(out)
    print(f"page {out}")
    return 0


PAGE = """<!doctype html>
<html lang="en-GB"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex"><title>lidguard stats</title>
<style>
/*FONTS*/
:root{color-scheme:light dark;--bg:#F5F3EE;--surface:#FFFFFF;--ink:#12152A;--ink-2:#4A4E63;--ink-3:#6C7086;
--line:rgba(18,21,42,.12);--accent:#0B7F62;--tile:#E2F1EA;--s1:#2a78d6;--s2:#eb6834;--s3:#1baf7a;--s4:#eda100;
--sans:"IBM Plex Sans",-apple-system,BlinkMacSystemFont,"Helvetica Neue",Arial,sans-serif;
--mono:"IBM Plex Mono",ui-monospace,"SF Mono",Menlo,monospace;--pixel:"Pixelify Sans",var(--mono)}
@media (prefers-color-scheme:dark){:root{--bg:#0B0E1C;--surface:#151A33;--ink:#E8EAF4;--ink-2:#A6ACC6;--ink-3:#7D84A3;
--line:rgba(232,234,244,.1);--accent:#52E3B4;--tile:#222A4B;--s1:#3987e5;--s2:#d95926;--s3:#199e70;--s4:#c98500}}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--ink);font:16px/1.55 var(--sans)}
main{max-width:860px;margin:0 auto;padding:28px 16px 60px}
.eyebrow{font:500 13px var(--mono);color:var(--accent);letter-spacing:.06em;text-transform:uppercase;margin:0}
h1{font:600 30px/1.15 var(--sans);margin:4px 0 8px}h2{font:600 20px var(--sans);margin:36px 0 10px;border-top:1px solid var(--line);padding-top:20px}
h3{font:600 15px var(--sans);margin:18px 0 6px}.lede{color:var(--ink-2);margin:0 0 18px}
.tiles{display:grid;grid-template-columns:repeat(auto-fit,minmax(180px,1fr));gap:10px}
.tile{background:var(--surface);border:1px solid var(--line);border-radius:10px;padding:12px 14px;display:flex;flex-direction:column}
.tile .k{font:500 12px var(--mono);color:var(--ink-3);text-transform:uppercase;letter-spacing:.04em}
.tile .v{font:600 28px/1.2 var(--pixel);color:var(--ink)}.tile .n{font-size:13px;color:var(--ink-2)}
.chart{margin:14px 0;background:var(--surface);border:1px solid var(--line);border-radius:10px;padding:12px 12px 6px}
figcaption{font-weight:600;font-size:14px;margin-bottom:4px}svg{width:100%;height:auto;display:block}
.grid{stroke:var(--line);stroke-width:1}.axis{fill:var(--ink-3);font:11px var(--mono)}
.mark{fill:var(--accent)}.hit{fill:transparent}.bar:hover .hit{fill:var(--line)}
.legend{list-style:none;display:flex;flex-wrap:wrap;gap:4px 14px;padding:0;margin:0 0 6px;font-size:13px;color:var(--ink-2)}
.swatch{display:inline-block;width:10px;height:10px;border-radius:2px;margin-right:6px;vertical-align:-1px}
.tablewrap{overflow-x:auto}table{border-collapse:collapse;width:100%;font-size:14px}
th,td{text-align:left;padding:5px 8px;border-bottom:1px solid var(--line)}th{font:500 12px var(--mono);color:var(--ink-3);text-transform:uppercase}
td:not(:first-child),th:not(:first-child){text-align:right;font-family:var(--mono)}
details{margin:10px 0}summary{cursor:pointer;color:var(--accent);font-weight:500}
.two{display:grid;grid-template-columns:1fr 1fr;gap:18px}@media (max-width:640px){.two{grid-template-columns:1fr}}
.empty{color:var(--ink-3);font-size:14px}footer{margin-top:40px;color:var(--ink-3);font-size:13px}
</style></head><body><main>
<!--BODY-->
</main></body></html>
"""


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    sub = ap.add_subparsers(dest="cmd", required=True)
    c = sub.add_parser("collect")
    c.add_argument("--data", required=True)
    c.add_argument("--repo", default="Ivy-Innovation/lidguard")
    c.add_argument("--gcp-project")
    c.add_argument("--log-bucket", default="lidguard-hosting")
    c.add_argument("--site", default="lidguard")
    c.add_argument("--account")
    c.add_argument("--log-days", type=int, default=6, help="complete days to look back for site days not yet counted")
    p = sub.add_parser("page")
    p.add_argument("--data", required=True)
    p.add_argument("--out", required=True)
    args = ap.parse_args()
    return collect(args) if args.cmd == "collect" else page(args)


if __name__ == "__main__":
    sys.exit(main())
