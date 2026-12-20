#!/usr/bin/env python3
"""verify_test_proof.py — مراجعة إثبات التستات، قراءة فقط.

مبيكتبش حاجة على GitHub أبدًا: مفيش release edit، مفيش draft، مفيش رفع.
بيقرا إصدارات آخر N ساعة ويطلّع قايمة: إصدار · ريبو · الحالة.

  python3 tools/verify_test_proof.py --hours 24 --repo owner/name [--repo ...]
  python3 tools/verify_test_proof.py --hours 24 --all      # كل ريبوهات السجل

الحالة واحدة من:
  OK            الإثبات سليم ومتحقق
  DRAFT         الإصدار نفسه draft (مش منشور أصلًا)
  NO_PROOF      مفيش test-proof.json
  BAD_PROOF     الإثبات موجود وفيه مشكلة (السبب في العمود الأخير)
"""
import argparse
import datetime
import json
import os
import sys
import urllib.error
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import signing_guard as sg  # noqa: E402

API = "https://api.github.com"
REGISTRY = "https://raw.githubusercontent.com/AbdoAlaa2025/release-registry/main/signing-fingerprints.json"


def token():
    return os.environ.get("GITHUB_TOKEN") or os.environ.get("GH_TOKEN") or ""


def api(path):
    req = urllib.request.Request(API + path, headers={
        "Authorization": "Bearer " + token(),
        "Accept": "application/vnd.github+json",
        "User-Agent": "proof-audit"})
    raw = urllib.request.urlopen(req, timeout=60).read()
    return json.loads(raw) if raw.strip() else {}


def download_asset(asset_id, repo, cap=90 * 1024 * 1024):
    if (asset or {}).get("size", 0) > cap:
        return None
    req = urllib.request.Request(f"{API}/repos/{repo}/releases/assets/{asset_id}",
                                 headers={"Authorization": "Bearer " + token(),
                                          "Accept": "application/octet-stream",
                                          "User-Agent": "proof-audit"})
    return urllib.request.urlopen(req, timeout=180).read()


def check_release(repo, rel, registry):
    pkg_entries = registry.get("apps", {})
    proof_asset = next((a for a in rel["assets"] if a["name"] == "test-proof.json"), None)
    if not proof_asset:
        return "NO_PROOF", "مفيش test-proof.json", None
    try:
        req = urllib.request.Request(f"{API}/repos/{repo}/releases/assets/{proof_asset['id']}",
                                     headers={"Authorization": "Bearer " + token(),
                                              "Accept": "application/octet-stream",
                                              "User-Agent": "proof-audit"})
        proof = json.loads(urllib.request.urlopen(req, timeout=60).read())
    except Exception as e:
        return "BAD_PROOF", "الإثبات مش مقروء: %s" % str(e)[:60], None

    mode = proof.get("mode") or proof.get("proof_mode") or "ci"
    if mode == "local":
        url = str(proof.get("log_url") or "")
        if not url.startswith("http"):
            return "BAD_PROOF", "local من غير log_url", mode
        try:
            txt = sg._public(url)
        except Exception as e:
            return "BAD_PROOF", "اللوج مش بيتحمّل: %s" % str(e)[:50], mode
        count, fails, rc0 = sg._read_log(txt, None)
        if fails:
            return "BAD_PROOF", "اللوج فيه فشل: %s" % fails[0][:50], mode
        if not rc0:
            return "BAD_PROOF", "مفيش دليل نجاح في اللوج", mode
        declared = proof.get("tests_count")
        if count and declared != count:
            return "BAD_PROOF", "عدد التستات %s != %s" % (declared, count), mode
        if proof.get("dirty_files") not in ([],):
            return "BAD_PROOF", "dirty_files مش فاضية", mode
        if not proof.get("apk_sha256"):
            return "BAD_PROOF", "مفيش apk_sha256", mode
        return "OK", "لوج متحقق · %s تست" % (count or 0), mode

    # ci mode
    for k in ("run_id", "commit_sha", "repo", "workflow_name"):
        if not proof.get(k):
            return "BAD_PROOF", "ci ناقص %s" % k, mode
    try:
        run = sg._gh("/repos/%s/actions/runs/%s" % (proof["repo"], proof["run_id"]), token())
        if run.get("conclusion") != "success":
            return "BAD_PROOF", "الـrun %s" % run.get("conclusion"), mode
        if str(run.get("head_sha", "")).lower() != str(proof["commit_sha"]).lower():
            return "BAD_PROOF", "الـrun على كوميت تاني", mode
    except Exception as e:
        return "BAD_PROOF", "الـrun مش موجود: %s" % str(e)[:40], mode
    return "OK", "run %s" % proof["run_id"], mode


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--hours", type=int, default=24)
    ap.add_argument("--repo", action="append", default=[])
    ap.add_argument("--all", action="store_true", help="كل ريبوهات السجل")
    ap.add_argument("--json", action="store_true")
    a = ap.parse_args()

    registry = json.loads(urllib.request.urlopen(
        urllib.request.Request(REGISTRY, headers={"User-Agent": "proof-audit"}), timeout=60).read())
    repos = list(a.repo)
    if a.all:
        repos += sorted({e["repo"] for e in registry["apps"].values() if e.get("repo")})
        repos.append("pharmacy-releases")
    if not repos:
        repos = [os.environ.get("GITHUB_REPOSITORY", "")]
    owner = os.environ.get('AUDIT_OWNER') or (os.environ.get('GITHUB_REPOSITORY','').split('/')[0]) or 'AbdoAlaa2025'
    repos = [r if '/' in r else owner + '/' + r for r in dict.fromkeys(repos) if r]

    since = datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(hours=a.hours)
    rows = []
    for repo in repos:
        try:
            rels = api(f"/repos/{repo}/releases?per_page=100")
        except Exception as e:
            rows.append((repo, "-", "ERROR", str(e)[:40]))
            continue
        for rel in rels:
            created = rel.get("created_at", "")
            try:
                dt = datetime.datetime.strptime(created, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=datetime.timezone.utc)
            except Exception:
                continue
            if dt < since:
                continue
            if rel.get("draft"):
                rows.append((repo, rel["tag_name"], "DRAFT", "الإصدار نفسه draft"))
                continue
            status, why, mode = check_release(repo, rel, registry)
            rows.append((repo, rel["tag_name"], status, (mode or "-") + " · " + why))

    if a.json:
        print(json.dumps([{"repo": r, "tag": t, "status": s, "why": w} for r, t, s, w in rows],
                         ensure_ascii=False, indent=1))
    else:
        print("| ريبو | إصدار | الحالة | التفاصيل |")
        print("|---|---|---|---|")
        for r, t, s, w in rows:
            print(f"| {r} | {t} | **{s}** | {w} |")
        bad = [x for x in rows if x[2] not in ("OK", "DRAFT")]
        print("\n%d إصدار في آخر %d ساعة · %d مشكلة" % (len(rows), a.hours, len(bad)))

    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with open(summary, "a", encoding="utf-8") as f:
            f.write("### مراجعة إثبات التستات (قراءة فقط) — آخر %d ساعة\n\n" % a.hours)
            f.write("| ريبو | إصدار | الحالة | التفاصيل |\n|---|---|---|---|\n")
            for r, t, s, w in rows:
                f.write(f"| {r} | {t} | **{s}** | {w} |\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
