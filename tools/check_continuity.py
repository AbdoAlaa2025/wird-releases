#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""فحص التتابع الفعلي: قبل نشر إصدار، نزّل الـAPK المنشور اللي قبله لنفس التطبيق
وقارن: اسم الحزمة (applicationId) · شهادة التوقيع · رقم الإصدار · سلسلة التدوير.

الفكرة: السجل المركزي بيقول "الختم الصح للتطبيق". الفحص ده بيقول حاجة تانية:
"هل الجهاز اللي عليه النسخة القديمة هيقبل التحديث ده؟"

القواعد (أي واحدة تفشل = رفض النشر):
  1) applicationId زي ما هو بالحرف.
  2) شهادة التوقيع زي ما هي. لو مختلفة، لازم تكون سلسلة تدوير (v3 proof-of-rotation)
     بتوصل من شهادة النسخة القديمة للشهادة الجديدة — غير كده التحديث مش هيركب.
  3) versionCode أكبر من اللي قبله.
  4) لو فيه سلسلة، أول عنصر فيها = شهادة النسخة القديمة (التتابع متصل).

الاستخدام:
  python3 tools/check_continuity.py --apk app.apk --repo OWNER/REPO --tag v1.2.3 \
      [--registry URL|PATH] [--token T] [--json]
  # للمعاينة المحلية بدون GitHub:
  python3 tools/check_continuity.py --apk new.apk --previous-apk old.apk --json
"""
import argparse, json, os, struct, sys, tempfile, urllib.request, urllib.error, zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import importlib.util
_spec = importlib.util.spec_from_file_location('sg', os.path.join(HERE, 'signing_guard.py'))
sg = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(sg)

API = 'https://api.github.com'
DEF_REGISTRY = 'https://raw.githubusercontent.com/AbdoAlaa2025/release-registry/main/signing-fingerprints.json'


def _tok(a):
    return (a.token or os.environ.get('GITHUB_TOKEN') or os.environ.get('GH_TOKEN') or '').strip()


def _gh(path, token):
    req = urllib.request.Request(API + path, headers={
        'Authorization': 'Bearer ' + token,
        'Accept': 'application/vnd.github+json',
        'User-Agent': 'signing-guard'})
    return json.loads(urllib.request.urlopen(req, timeout=60).read() or b'{}')


def pkg_of(path):
    z = zipfile.ZipFile(path)
    s, ev = sg.parse(z.read('AndroidManifest.xml'))
    for k, n, at in ev:
        if k == 'start' and sg.resolve(s, n) == 'manifest':
            for an, ar, tt, td in at:
                if sg.resolve(s, an) == 'package':
                    return sg.resolve(s, td) if tt == 3 else td
    return None


def facts(path):
    f = {}
    f['package'] = pkg_of(path)
    dbg, test, vc = sg.manifest_flags(path)
    f['versionCode'] = vc
    f['debuggable'] = dbg
    si = sg.signing_info(path)
    f['cert'] = si.get('identity')
    f['lineage'] = [x.lower() for x in (si.get('lineage') or [])]
    f['v2'] = si.get('v2')
    f['v3'] = si.get('v3')
    return f


def list_apk_releases(repo, token, exclude_tag=None):
    out = []
    for page in (1, 2, 3):
        rels = _gh('/repos/%s/releases?per_page=100&page=%d' % (repo, page), token)
        if not rels:
            break
        for r in rels:
            if r.get('draft') or r.get('prerelease'):
                continue
            if exclude_tag and r.get('tag_name') == exclude_tag:
                continue
            apks = [a for a in r.get('assets', []) if a['name'].lower().endswith('.apk')]
            if apks:
                out.append({'tag': r['tag_name'], 'created_at': r['created_at'],
                            'asset': sorted(apks, key=lambda a: -a['size'])[0]})
    out.sort(key=lambda r: r['created_at'], reverse=True)
    return out


def download_asset(asset, token, dest):
    req = urllib.request.Request(asset['url'], headers={
        'Authorization': 'Bearer ' + token,
        'Accept': 'application/octet-stream',
        'User-Agent': 'signing-guard'})
    with urllib.request.urlopen(req, timeout=180) as r, open(dest, 'wb') as f:
        while True:
            b = r.read(1 << 20)
            if not b:
                break
            f.write(b)
    return dest


def find_previous(repo, token, tag, pkg, cand, workdir, registry):
    """أحدث إصدار منشور قبل الحالي فيه APK لنفس الحزمة.
    بيرجع (status, facts, tag, repo): status = 'ok' | 'none' (مفيش إصدارات خالص) | 'error'."""
    repos = [repo]
    if registry:
        try:
            reg = json.load(urllib.request.urlopen(registry, timeout=30)) if registry.startswith('http') else json.load(open(registry))
            alt = ((reg.get('apps') or {}).get(pkg) or {}).get('repo')
            if alt and alt.lower() != repo.lower():
                repos.append(alt)
        except Exception:
            pass
    saw_any = False
    problems = []
    read_fail = 0
    read_ok = 0
    for rp in repos:
        try:
            cands = list_apk_releases(rp, token, exclude_tag=tag)
        except Exception as e:
            problems.append('قائمة إصدارات %s: %s' % (rp, e))
            continue
        if not cands:
            continue
        saw_any = True
        for i, r in enumerate(cands[:3]):
            dest = os.path.join(workdir, 'prev-%d.apk' % i)
            try:
                download_asset(r['asset'], token, dest)
                pf = facts(dest)
            except Exception as e:
                read_fail += 1
                problems.append('قراءة %s/%s: %s' % (rp, r['tag'], e))
                continue
            if pf['package'] == pkg:
                return 'ok', pf, r['tag'], rp
            else:
                read_ok += 1
                problems.append('%s/%s حزمة تانية (%s)' % (rp, r['tag'], pf['package']))
    # مفيش إصدارات خالص، أو كل الإصدارات اتقرت ومالهاش نفس الحزمة => أول نشر للحزمة دي
    if read_fail == 0:
        return 'none', None, None, None
    return 'error', None, None, None


def compare(new, prev):
    """قواعد التتابع. بيرجع (errors, notes)."""
    errs, notes = [], []
    if not prev['package'] or not new['package']:
        errs.append('مش قادر أقرا اسم الحزمة من أحد الملفين — الفحص مرفوض')
        return errs, notes
    if new['package'] != prev['package']:
        errs.append('applicationId اتغيّر: المنشور %s · الجديد %s — ده تطبيق تاني مش تحديث'
                    % (prev['package'], new['package']))
        return errs, notes

    pv, nv = prev.get('versionCode'), new.get('versionCode')
    try:
        if int(nv) <= int(pv):
            errs.append('versionCode مش أكبر: المنشور %s · الجديد %s — الأجهزة اللي عليها النسخة القديمة مش هتشوف تحديث'
                        % (pv, nv))
    except Exception:
        errs.append('versionCode مش مقروء (المنشور %s · الجديد %s)' % (pv, nv))

    pc, nc = (prev.get('cert') or '').lower(), (new.get('cert') or '').lower()
    lin = [x.lower() for x in (new.get('lineage') or [])]
    if not nc:
        errs.append('مفيش توقيع مقروء في الملف الجديد')
    elif not pc:
        errs.append('مفيش توقيع مقروء في النسخة المنشورة اللي قبلها')
    elif nc == pc:
        notes.append('نفس شهادة التوقيع (%s)' % pc[:16])
    else:
        # مسموح بس لو سلسلة تدوير بتوصل من القديم للجديد
        if not lin:
            errs.append('شهادة التوقيع اتغيّرت من %s إلى %s ومفيش سلسلة تدوير (proof-of-rotation) — '
                        'أي جهاز عليه النسخة القديمة هيرفض التحديث («حزمة التعبئة تتعارض مع حزمة حالية») '
                        'وهيفقد بياناته لو شالها' % (pc[:16], nc[:16]))
        else:
            if pc not in lin:
                errs.append('سلسلة التدوير مش بتبدأ من شهادة النسخة المنشورة: السلسلة %s · المنشورة %s — '
                            'التحديث مش هيركب على الأجهزة الحالية'
                            % (' → '.join(x[:8] for x in lin), pc[:16]))
            elif lin[-1] != nc:
                errs.append('آخر عنصر في السلسلة (%s) مش شهادة التوقيع الفعلية (%s) — السلسلة مش متسقة'
                            % (lin[-1][:16], nc[:16]))
            elif not new.get('v3'):
                errs.append('في سلسلة تدوير بس مفيش بلوك توقيع v3 في الملف — التدوير مش هيتقرأ')
            else:
                notes.append('تدوير شرعي: %s → %s (يتركب على أندرويد 13+ فقط)'
                             % (pc[:8], nc[:8]))
    if lin and len(lin) >= 2:
        if lin[0] != (new.get('v2') or '').lower() and new.get('v2'):
            errs.append('موقّع v2 (%s) مش أول عنصر في السلسلة (%s) — السلسلة مش متسقة'
                        % ((new.get('v2') or '')[:16], lin[0][:16]))
    return errs, notes


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--apk', required=True, help='الملف الجديد اللي هيترفع')
    ap.add_argument('--repo', default=None, help='owner/name الريبو اللي فيه الإصدارات')
    ap.add_argument('--tag', default=None, help='تاج الإصدار الجديد (بيتخطى وقت البحث عن السابق)')
    ap.add_argument('--previous-apk', default=None, help='الـAPK المنشور السابق (فحص محلي بدون GitHub)')
    ap.add_argument('--registry', default=DEF_REGISTRY, help='السجل المركزي (لمعرفة ريبو التطبيق)')
    ap.add_argument('--token', default=None)
    ap.add_argument('--json', action='store_true')
    ap.add_argument('--fail-closed', action='store_true', default=True,
                    help='لو مش قادر تجيب النسخة السابقة: رفض (افتراضي)')
    ap.add_argument('--allow-first-release', action='store_true',
                    help='لو التطبيق مالوش أي إصدار منشور قبل كده: عدّي (أول إصدار)')
    a = ap.parse_args()

    new = facts(a.apk)
    res = {'new': new, 'previous': None, 'previous_tag': None, 'previous_repo': None,
           'ok': False, 'errors': [], 'notes': []}

    if a.previous_apk:
        prev = facts(a.previous_apk)
        res['previous'] = prev
        errs, notes = compare(new, prev)
        res['errors'], res['notes'] = errs, notes
        res['ok'] = not errs
    else:
        tok = _tok(a)
        if not a.repo:
            res['errors'].append('محتاج --repo (أو --previous-apk للفحص المحلي)')
        elif not tok:
            res['errors'].append('مفيش توكن GitHub — مش قادر أجيب الإصدار المنشور اللي قبله')
        else:
            work = tempfile.mkdtemp(prefix='cont-')
            status, prev, ptag, prepo = find_previous(a.repo, tok, a.tag, new['package'], new, work, a.registry)
            if status == 'none':
                if a.allow_first_release:
                    res['notes'].append('مفيش أي إصدار منشور قبل كده لنفس الحزمة — أول إصدار، التتابع مش منطبق')
                    res['ok'] = True
                else:
                    res['errors'].append('مفيش أي إصدار منشور قبل كده لنفس الحزمة — مفيش تتابع يتفحص (استخدم --allow-first-release لو ده أول نشر)')
            elif status == 'error' or prev is None:
                res['errors'].append('مش قادر أقرا الإصدار المنشور اللي قبله — الفحص مش مكتمل، والنشر متوقف')
            else:
                res['previous'], res['previous_tag'], res['previous_repo'] = prev, ptag, prepo
                errs, notes = compare(new, prev)
                res['errors'], res['notes'] = errs, notes
                res['ok'] = not errs

    out = {'ok': res['ok'],
           'package': new['package'], 'versionCode': new['versionCode'],
           'cert': new['cert'], 'lineage': new['lineage'],
           'previous_tag': res['previous_tag'],
           'previous_versionCode': (res['previous'] or {}).get('versionCode'),
           'previous_cert': (res['previous'] or {}).get('cert'),
           'errors': res['errors'], 'notes': res['notes']}
    if a.json:
        print(json.dumps(out, ensure_ascii=False))
    else:
        print('الحزمة: %s · versionCode %s · ختم %s' % (out['package'], out['versionCode'], (out['cert'] or '-')[:16]))
        if res['previous']:
            print('السابق: %s · versionCode %s · ختم %s'
                  % (res['previous_tag'], out['previous_versionCode'], (out['previous_cert'] or '-')[:16]))
        for n in out['notes']:
            print('  ✓ ' + n)
        for e in out['errors']:
            print('  ✗ ' + e)
        print('التتابع: ' + ('سليم' if out['ok'] else 'مرفوض'))
    sys.exit(0 if out['ok'] else 1)


if __name__ == '__main__':
    main()
