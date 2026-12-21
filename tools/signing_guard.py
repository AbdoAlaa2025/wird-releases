#!/usr/bin/env python3
# signing_guard.py — يفشل البناء قبل الرفع لو الختم مش مطابق للسجل المركزي
"""يفشل البناء لو التوقيع مش مطابق للمفتاح المسجّل، أو لو البصمة debug، أو debuggable/testOnly.
الاستخدام: verify_signing.py app.apk <EXPECTED_SHA256_HEX> [--manifest release.json]
"""
import sys,zipfile,struct,subprocess,hashlib,json,urllib.request,os

def der_to_fp(der):
    open('/tmp/_v.der','wb').write(der)
    out=subprocess.run(['openssl','x509','-inform','DER','-in','/tmp/_v.der','-noout','-fingerprint','-sha256','-subject'],capture_output=True,text=True).stdout
    fp=None; subj=''
    for line in out.splitlines():
        if line.startswith('sha256 Fingerprint='): fp=line.split('=',1)[1].replace(':','').lower()
        if line.startswith('subject='): subj=line.split('=',1)[1]
    return fp,subj


def _der_fp(der):
    open('/tmp/_v.der','wb').write(der)
    out=subprocess.run(['openssl','x509','-inform','DER','-in','/tmp/_v.der','-noout','-fingerprint','-sha256','-subject'],capture_output=True,text=True).stdout
    fp=None; subj=''
    for line in out.splitlines():
        if line.startswith('sha256 Fingerprint='): fp=line.split('=',1)[1].replace(':','').lower()
        if line.startswith('subject='): subj=line.split('=',1)[1]
    return fp,subj

def _seq(b,off):
    """بيقرا uint32 طول بعده بيانات — بيرجّع (البيانات, الموضع اللي بعده)."""
    ln=struct.unpack_from('<I',b,off)[0]
    return b[off+4:off+4+ln], off+4+ln


def _attrs(blob):
    """[(id, value)] من بلوب الخصائص.
    proof-of-rotation (0x3ba06f8c) قيمته بتمتد لآخر البلوب — مش length-prefixed."""
    out=[]; p=0
    while p+4 <= len(blob):
        aid=struct.unpack_from('<I',blob,p)[0]; p+=4
        if aid==0x3ba06f8c:
            out.append((aid, blob[p:])); break
        try:
            val,p = _seq(blob,p)
        except Exception:
            break
        out.append((aid,val))
    return out

def _signers(value, v3=False):
    """بيرجّع [(certs list, attrs list)] من بلوك v2/v3.
    بلوك v3 فيه min/max SDK (٨ بايت) قبل الخصائص — v2 مفيهوش."""
    out=[]
    try:
        signers, _ = _seq(value, 0)
        p=0
        while p < len(signers):
            signer, p = _seq(signers, p)
            signed, _ = _seq(signer, 0)
            digests, q = _seq(signed, 0)
            certs, q = _seq(signed, q)
            minmax = 8 if v3 else 0
            attrs, q2 = _seq(signed, q + minmax)
            cl=[]
            cp=0
            while cp < len(certs):
                c, cp = _seq(certs, cp)
                cl.append(c)
            if len(attrs)>=4 and struct.unpack_from('<I',attrs,0)[0]==len(attrs)-4:
                attrs=attrs[4:]      # apksigner بيلفّ الخصائص في ترميز طول زيادة
            al=_attrs(attrs)
            if not any(a[0]==0x3ba06f8c for a in al):
                # apksigner بيلفّ الخصائص في ترميز طول زيادة — بنفكّ طبقة ونحاول تاني
                try:
                    inner,_=_seq(attrs,0)
                    al2=_attrs(inner)
                    if any(a[0]==0x3ba06f8c for a in al2) or len(al2)>len(al):
                        al=al2
                except Exception:
                    pass
            out.append((cl, al))
    except Exception:
        pass
    return out

def _scan_certs(blob):
    """بيمشي على البلوب ويلقط شهادات DER صالحة بالترتيب.
    مش معتمد على تنسيق الأطوال بالظبط (apksigner بيختلف شكله) — بيتحقق بـopenssl."""
    out=[]; i=0; n=len(blob)
    while i < n-4:
        if blob[i]==0x30 and blob[i+1] in (0x81,0x82,0x83):
            if blob[i+1]==0x82:
                ln=(blob[i+2]<<8)|blob[i+3]; hdr=4
            elif blob[i+1]==0x81:
                ln=blob[i+2]; hdr=3
            else:
                ln=(blob[i+2]<<8)|blob[i+3] if i+3<n else 0; hdr=4
            der=blob[i:i+hdr+ln]
            if len(der)==hdr+ln and ln>200:
                fp,subj=_der_fp(der)
                if fp:
                    out.append((fp,subj,der)); i+=hdr+ln; continue
        i+=1
    return out

def _lineage(attrs):
    """سلسلة الشهادات (من الأقدم للأحدث) من proof-of-rotation، أو [] لو مفيش."""
    for aid, aval in attrs:
        if aid != 0x3ba06f8c:
            continue
        certs=_scan_certs(aval)
        if len(certs) >= 2:
            return certs
        return []
    return []


def chain_check(si):
    """فحص بنيوي للسلسلة: موقّع v2 لازم يكون أول عنصر فيها (المفتاح القديم).
    التحقق التشفيري من توقيع الـproof-of-rotation مش متطبق — مسجّل كقيد معروف."""
    lin=[(x or '').lower() for x in (si.get('lineage') or [])]
    v2=(si.get('v2') or '').lower()
    if len(lin) < 2 or not v2:
        return []
    if v2 != lin[0]:
        return ['موقّع v2 (%s) مش أول عنصر في السلسلة (%s) — السلسلة مش متسقة'%(v2[:16],lin[0][:16])]
    return []

def signing_info(path):
    """بيرجّع dict: identity · v3 · v2 · lineage (بصمات) · subjects."""
    b=open(path,'rb').read()
    info={'identity':None,'v3':None,'v2':None,'lineage':[],'subject':'','error':None}
    try:
        i=b.rfind(b'PK\x05\x06'); cd=struct.unpack_from('<I',b,i+16)[0]
        if b[cd-16:cd]!=b'APK Sig Block 42':
            raise ValueError('مفيش APK Signing Block')
        sz=struct.unpack_from('<Q',b,cd-24)[0]; st=cd-8-sz; p=st+8; pairs={}
        while p<cd-24:
            ln=struct.unpack_from('<Q',b,p)[0]; pid=struct.unpack_from('<I',b,p+8)[0]
            pairs[pid]=b[p+12:p+8+ln]; p+=8+ln
        # 0x7109871a = APK Signature Scheme v2 · 0xf05368c0 = v3 · 0x1b93ad61 = v3.1
        v2=pairs.get(0x7109871a)
        v3=pairs.get(0xf05368c0) or pairs.get(0x1b93ad61)
        if v3:
            for certs, attrs in _signers(v3, v3=True):
                if not certs: continue
                lin=_lineage(attrs)
                v3fp,v3subj=_der_fp(certs[0])
                info['v3']=v3fp
                if lin:
                    info['lineage']=[x[0] for x in lin]
                    info['identity']=info['lineage'][-1]
                    info['subject']=lin[-1][1]
                    info['lineage_subjects']=[x[1] for x in lin]
                    info['_lineage_der']=[x[2] for x in lin]
                if info['identity']: break
            if not info['identity'] and info['v3']:
                info['identity']=info['v3']
                info['subject']=v3subj if 'v3subj' in dir() else ''
        if v2 and not info['v2']:
            for certs, attrs in _signers(v2):
                if certs:
                    info['v2']=_der_fp(certs[0])[0]; break
        if not info['identity']:
            info['identity']=info['v2']
        if info['identity']:
            for c in ([] if not v3 else []):
                pass
        if info['identity']:
            info['subject']=info.get('subject') or ''
    except Exception as e:
        info['error']=str(e)[:80]
    return info


def identity_check(fp, si, debug_certs):
    """قاعدة الهوية: لو في سلسلة تدوير، الهوية آخر عنصر فيها، والأقدم مسموح يكون debug.
    آخر عنصر debug = مرفوض. مفيش سلسلة = الموقّع الوحيد لازم يطابق، وأي debug مرفوض."""
    errs=[]
    chain=[(x or '').lower() for x in (si.get('lineage') or [])]
    fp=(fp or '').lower()
    if chain:
        if chain[-1] in debug_certs:
            errs.append('آخر عنصر في سلسلة التدوير مفتاح debug (%s) — التدوير لازم ينتهي بمفتاح إصدار'%chain[-1][:16])
        if fp and fp!=chain[-1]:
            errs.append('هوية السلسلة (%s) مش الختم اللي اتقرا (%s)'%(chain[-1][:16],fp[:16]))
        # أصل debug في سلسلة سليمة = تدوير شرعي، مش خطأ
    elif fp and fp in debug_certs:
        errs.append('الختم %s ختم debug keystore معروف — مرفوض'%fp[:16])
    return errs

def cert_of(path):
    """(بصمة هوية التطبيق, subject) — الهوية من سلسلة التدوير أو موقّع v3."""
    si=signing_info(path)
    if si['identity']:
        return si['identity'], (si.get('subject') or '')
    z=zipfile.ZipFile(path)
    for n in z.namelist():
        if n.startswith('META-INF/') and n.upper().endswith(('.RSA','.DSA','.EC')):
            open('/tmp/_v.p7','wb').write(z.read(n))
            pem=subprocess.run(['openssl','pkcs7','-inform','DER','-in','/tmp/_v.p7','-print_certs'],capture_output=True).stdout
            open('/tmp/_v.pem','wb').write(pem)
            der=subprocess.run(['openssl','x509','-in','/tmp/_v.pem','-outform','DER'],capture_output=True).stdout
            return der_to_fp(der)
    return None,''

# ---- minimal AXML parser (inlined) ----
import struct,sys

def parse(b):
    # returns (strings, root_element) simplified
    strings=[]
    pos=8
    out=[]
    while pos < len(b):
        t,hs,sz=struct.unpack_from('<HHI',b,pos)
        if sz==0: break
        chunk=b[pos:pos+sz]
        if t==0x0001: # string pool
            cnt,scnt,flags,strstart,stystart=struct.unpack_from('<IIIII',chunk,8)
            utf8=bool(flags&0x100)
            offs=struct.unpack_from('<%dI'%cnt,chunk,28)
            for o in offs:
                p=strstart+o
                if utf8:
                    # u16len then u8len
                    l=chunk[p]; p+=1
                    if l&0x80: p+=1
                    l2=chunk[p]; p+=1
                    if l2&0x80:
                        l2=((l2&0x7f)<<8)|chunk[p]; p+=1
                    strings.append(chunk[p:p+l2].decode('utf-8','replace'))
                else:
                    l=struct.unpack_from('<H',chunk,p)[0]; p+=2
                    if l&0x8000:
                        l=((l&0x7fff)<<16)|struct.unpack_from('<H',chunk,p)[0]; p+=2
                    strings.append(chunk[p:p+l*2].decode('utf-16-le','replace'))
        elif t==0x0002: # resource map
            pass
        elif t==0x0102: # start element
            ns, name, astart, asize, acount = struct.unpack_from('<IIHHH',chunk,16)
            attrs=[]
            for i in range(acount):
                off=16+astart+i*asize
                ans,aname,araw,tsize,tres,ttype,tdata=struct.unpack_from('<IIIHBBI',chunk,off)
                attrs.append((aname,araw,ttype,tdata))
            out.append(('start',name,attrs))
        elif t==0x0103:
            out.append(('end',0,[]))
        pos+=sz
    return strings,out

def resolve(strings,idx):
    if idx<len(strings): return strings[idx]
    return ''

def get(b):
    strings,ev=parse(b)
    info={}
    for kind,name,attrs in ev:
        if kind!='start': continue
        el=resolve(strings,name)
        d={}
        for aname,araw,ttype,tdata in attrs:
            nm=resolve(strings,aname)
            if ttype==3: val=resolve(strings,tdata)
            elif ttype==0x10: val=tdata-(1<<32) if tdata>=2**31 else tdata
            elif ttype==0x11: val=tdata
            elif ttype==0x12: val=bool(tdata)
            elif ttype==0x01: val='@0x%08x'%tdata
            else: val='(t%d:%s)'%(tsize,tdata)
            d[nm]=val
        if el=='manifest': info['manifest']=d
        if el=='application': info['application']=d
        if el=='uses-sdk': info['uses-sdk']=d
    return info



def manifest_flags(path):
    z=zipfile.ZipFile(path); s,ev=parse(z.read('AndroidManifest.xml'))
    a={};m={}
    for k,n,at in ev:
        if k!='start': continue
        el=resolve(s,n)
        for an,ar,tt,td in at:
            v=resolve(s,td) if tt==3 else td
            if el=='application': a[resolve(s,an)]=v
            if el=='manifest': m[resolve(s,an)]=v
    return a.get('debuggable'),m.get('testOnly'),m.get('versionCode')


def preset_check(path):
    """يرفض export_presets.cfg فيه مفتاح debug."""
    errs=[]
    try:
        txt=open(path,encoding='utf-8',errors='replace').read()
    except Exception as e:
        return ['مش قادر أقرا %s: %s'%(path,e)]
    for line in txt.splitlines():
        k=line.strip()
        if k.startswith('keystore/debug=') and k.split('=',1)[1].strip().strip('"'):
            errs.append('export_presets.cfg فيه keystore/debug مش فاضي (%s)'%k[:80])
        if k.startswith('keystore/debug_user=') and 'androiddebugkey' in k:
            errs.append('export_presets.cfg بيستخدم androiddebugkey (debug keystore)')
    return errs


# ---------------------------------------------------------------- إثبات التستات
# إثبات التستات مايتقبلش مكتوب بالإيد. الحارس بيقراه من GitHub نفسه:
# run_id + commit_sha + repo + workflow_name، ويتأكد إن الـrun ده نجح على نفس
# الكوميت، وإنه شغّل خطوة تستات (أو بناء لو التطبيق مسجّل إن مالوش تستات).
GH="https://api.github.com"

def _gh(path,token):
    req=urllib.request.Request(GH+path,headers={
        'Authorization':'Bearer '+token,
        'Accept':'application/vnd.github+json',
        'User-Agent':'signing-guard'})
    return json.loads(urllib.request.urlopen(req,timeout=30).read())

def _steps(run_id,repo,token):
    out=[]; page=1
    while page<=5:
        j=_gh('/repos/%s/actions/runs/%s/jobs?per_page=100&page=%d'%(repo,run_id,page),token)
        jobs=j.get('jobs',[])
        for job in jobs:
            for st in job.get('steps') or []:
                out.append((job.get('name',''),st.get('name',''),st.get('conclusion')))
        if len(jobs)<100: break
        page+=1
    return out


def _download_artifact(url,token):
    """بينزّل artifact مع الحفاظ على التوكن بعيد عن رابط التخزين المؤقت."""
    import urllib.error
    class NoRedir(urllib.request.HTTPRedirectHandler):
        def redirect_request(self,req,fp,code,msg,headers,newurl): return None
    op=urllib.request.build_opener(NoRedir)
    req=urllib.request.Request(url,headers={'Authorization':'Bearer '+token,'User-Agent':'signing-guard'})
    try:
        return op.open(req,timeout=120).read()
    except urllib.error.HTTPError as e:
        loc=e.headers.get('Location')
        if not loc: raise
        return urllib.request.urlopen(loc,timeout=180).read()


import re as _re
_SUMMARY_PATS=[
    r'SUMMARY:[^\n]*?(\d+)\s+(?:checks?|tests?|assertions?)',
    r'Total (?:tests?|checks?):\s*(\d+)',
    r'Tests run:\s*(\d+)',
    r'Ran (\d+) tests?',
    r'(\d+)\s+tests?\s+completed',
    r'Tests:\s+(\d+)\s+passed',
    r'collected\s+(\d+)\s+items',
    r'OK \((\d+) tests?\)',
    r'(\d+)\s+tests?\s+(?:passed|executed)']
_COUNT_PATS=[r'(\d+)\s+tests?\s+completed', r'Tests run:\s*(\d+)', r'(\d+)\s+passing',
             r'Tests:\s+(\d+)\s+passed', r'(\d+)\s+passed', r'collected\s+(\d+)\s+items',
             r'(\d+)\s+tests?\s+(?:passed|run|executed|found)', r'Total tests?:\s*(\d+)',
             r'(\d+)\s+succeeded', r'OK \((\d+) tests?\)', r'Ran (\d+) tests?',
             r'(\d+)\s+checks?\b', r'(\d+)\s+assertions?\b']
_FAIL_PATS=[
    (r'BUILD FAILED',0),
    (r'Tests FAILED',0),
    (r'^\s*(?:FAILED|FAILURE:|\d+\))',_re.M),
    (r'\brc\s*=\s*1\b',0),
    (r'exit code 1\b',0),
    (r'FAILURES!!!',0)]


def count_tests(txt):
    """لو في سطر ملخّص صريح، رقمه هو الرقم. غير كده بنجمع أعداد السطور.
    (لوج فيه سطر لكل ملف + سطر SUMMARY لازم يتقرا مرة واحدة، مش مرتين.)"""
    summary=[]
    for p in _SUMMARY_PATS:
        for m in _re.finditer(p,txt,flags=_re.I):
            try: summary.append(int(m.group(1)))
            except Exception: pass
    if summary:
        return max(summary)
    per=[]
    for line in txt.splitlines():
        line_counts=[]
        for p in _COUNT_PATS:
            for m in _re.finditer(p,line,flags=_re.I):
                try: line_counts.append(int(m.group(1)))
                except Exception: pass
        if line_counts: per.append(max(line_counts))
    return sum(per) if per else 0

def run_logs(run_id,repo,token):
    """كل ملفات اللوج بتاعة الـrun: {اسم الملف: النص}."""
    import io
    data=_download_artifact('https://api.github.com/repos/%s/actions/runs/%s/logs'%(repo,run_id),token)
    z=zipfile.ZipFile(io.BytesIO(data))
    return {n:z.read(n).decode('utf-8','replace') for n in z.namelist() if not n.endswith('/')}

def parse_tests(logs):
    """بيرجّع (عدد التستات, أدلة الفشل, ملفات التستات)."""
    test_logs={n:t for n,t in logs.items() if 'test' in n.lower()}
    if not test_logs: return 0,[],'__none__'
    fails=[]; counts=[]
    for name,txt in test_logs.items():
        counts.append(count_tests(txt))
        for p in _FAIL_PATS:
            for m in _re.finditer(p,txt,flags=_re.I):
                fails.append('%s: %s'%(name.split('/')[-1],m.group(0)[:60]))
    return (max(counts) if counts else 0), fails[:5], ','.join(sorted(n.split('/')[-1] for n in test_logs))[:200]

def bind_apk_to_run(run_id,repo,token,want_sha):
    """بيربط الـAPK بالـrun: لازم الملف يبقى موجود بنفس البصمة جوه artifact من نفس الـrun."""
    import io,hashlib
    arts=_gh('/repos/%s/actions/runs/%s/artifacts?per_page=100'%(repo,run_id),token).get('artifacts',[])
    if not arts: return None,[],'الـrun %s مالوش artifacts — مش قادر أربط الـAPK بالكوميت'%run_id
    seen=[]; err=None
    for a in arts:
        if a.get('expired'): continue
        if (a.get('size_in_bytes') or 0) > 300*1024*1024: continue
        try:
            z=zipfile.ZipFile(io.BytesIO(_download_artifact(a['archive_download_url'],token)))
        except Exception as e:
            err='مش قادر أنزّل artifact %s (%s)'%(a.get('name'),str(e)[:60]); continue
        for n in z.namelist():
            if not n.lower().endswith('.apk'): continue
            h=hashlib.sha256(z.read(n)).hexdigest(); seen.append((a.get('name'),n,h))
            if h==want_sha: return (a.get('name'),n,h),seen,None
    if seen:
        return None,seen,'بصمة الـAPK (%s) مش مطابقة لأي APK جوه artifacts الـrun %s — الملف اللي بترفعه مش هو اللي الـrun بناه'%(want_sha[:12],run_id)
    return None,seen,('مفيش APK جوه artifacts الـrun %s — مش قادر أربط الـAPK بالكوميت'%run_id if not err else err)

def _public(url):
    """بينزّل لينك عام (اللوج المنشور) من غير أي توكن."""
    req=urllib.request.Request(url,headers={'User-Agent':'signing-guard'})
    return urllib.request.urlopen(req,timeout=60).read().decode('utf-8','replace')

def _read_log(txt,has_tests):
    """بيرجّع (عدد التستات, أدلة الفشل, هل فيه دليل rc=0).
    العلامة لازم تكون بنية لوج (BUILD FAILED / سطر بيبدأ FAILED / rc=1)،
    مش أي كلمة failure في نص سطر."""
    fails=[]
    for pat,flags in _FAIL_PATS:
        for m in _re.finditer(pat,txt,flags=flags):
            ls=txt.rfind('\n',0,m.start())+1
            le=txt.find('\n',m.start())
            if le<0: le=m.end()
            fails.append(txt[ls:le].strip()[:80])
    # أي سطر بيثبت إن التشغيل نجح — مش صيغة واحدة بعينها
    rc0=bool(_re.search(r'BUILD SUCCESSFUL|\brc\s*=\s*0\b|exit code 0\b|^OK$|RESULT:\s*PASS|SUMMARY:[^\n]*\b0 failed',txt,flags=_re.M|_re.I))
    return count_tests(txt), fails[:6], rc0

def verify_proof(proof_path,repo_expected,has_tests,token,mode='ci'):
    errs=[]; info={}
    try:
        p=json.load(open(proof_path,encoding='utf-8'))
    except Exception as e:
        return ['مش قادر أقرا إثبات التستات: %s'%e],info
    info['proof_mode']=mode

    apk_sha=str(p.get('apk_sha256') or '').lower()
    if len(apk_sha)!=64: errs.append('apk_sha256 ناقص في الإثبات')
    dirty=p.get('dirty_files')
    if not isinstance(dirty,list):
        errs.append('dirty_files ناقص في الإثبات (لازم لستة، وفاضية)')
    elif dirty:
        errs.append('في ملفات مش متكومتة وقت البناء: %s'%(', '.join(str(x) for x in dirty[:5])))
    tc=str(p.get('tests_cmd') or ''); bc=str(p.get('build_cmd') or '')
    if not bc: errs.append('build_cmd ناقص في الإثبات')
    if has_tests is not False and not tc: errs.append('tests_cmd ناقص في الإثبات')
    def _props(x):
        return sorted(set(_re.findall(r'-(?:P|D)[A-Za-z0-9_.]+(?:=[^\s"\']*)?',x or '')))
    if bc and tc and _props(tc)!=_props(bc):
        errs.append('خصائص البناء مختلفة عن التستات: تست=%s بناء=%s'%(_props(tc),_props(bc)))
    def _var(x):
        x=(x or '').lower()
        return 'release' if 'release' in x else ('debug' if 'debug' in x else None)
    if bc and tc and _var(tc) and _var(bc) and _var(tc)!=_var(bc):
        errs.append('نسخة التست (%s) مش نسخة البناء (%s)'%(_var(tc),_var(bc)))

    if mode=='local':
        if p.get('mode')!='local': errs.append('الإثبات لازم يقول mode: local')
        if p.get('local_build') is not True: errs.append('local_build: true ناقص في الإثبات')
        if not str(p.get('local_build_reason') or '').strip(): errs.append('سبب البناء المحلي (local_build_reason) ناقص')
        # log_url هو الاسم الأساسي، وtests_log مقبول كاسم بديل (نفس الشرط: لينك عام بينزّل ويتقرا)
        url=str(p.get('log_url') or p.get('tests_log') or '')
        info['log_field']='log_url' if p.get('log_url') else ('tests_log' if p.get('tests_log') else None)
        if not url.startswith('http'):
            return errs+['log_url ناقص — اللوج لازم يكون منشور على لينك عام'],info
        try:
            txt=_public(url)
        except Exception as e:
            return errs+['مش قادر أنزّل اللوج من %s (%s)'%(url,str(e)[:80])],info
        if len(txt)<80:
            return errs+['اللوج صغير/فاضي (%d بايت) — مش دليل'%len(txt)],info
        info['log_url']=url; info['log_bytes']=len(txt)
        count,fails,rc0=_read_log(txt,has_tests)
        info['tests_in_log']=count; info['fail_markers']=fails; info['log_says_rc0']=rc0
        if fails: errs.append('اللوج فيه علامات فشل: %s'%'; '.join(fails))
        if not rc0: errs.append('اللوج مفيهوش دليل نجاح (BUILD SUCCESSFUL / rc=0)')
        if has_tests is False:
            if p.get('tests_count') not in (0,None):
                errs.append('التطبيق مسجّل مالوش تستات، بس الإثبات بيقول tests_count=%s'%p.get('tests_count'))
        else:
            if count<=0: errs.append('اللوج مش بيوري أي تست اتشغّل (صفر تستات = رفض)')
            declared=p.get('tests_count')
            if not isinstance(declared,int): errs.append('tests_count ناقص في الإثبات')
            elif count>0 and declared!=count:
                errs.append('عدد التستات في الإثبات (%s) مش اللي في اللوج (%s)'%(declared,count))
        return errs,info

    # ---- وضع ci: ربط كامل بـGitHub
    run_id=p.get('run_id'); sha=str(p.get('commit_sha') or ''); repo=p.get('repo') or ''
    wf=p.get('workflow_name') or ''
    info.update({'run_id':run_id,'commit_sha':sha,'repo':repo,'workflow_name':wf})
    if not isinstance(run_id,int) or run_id<=0: errs.append('إثبات التستات مفيهوش run_id رقمي')
    if len(sha)!=40 or any(c not in '0123456789abcdef' for c in sha.lower()): errs.append('commit_sha في الإثبات مش SHA كامل (40 حرف)')
    if '/' not in repo: errs.append('repo في الإثبات مش بالشكل owner/name')
    if not wf: errs.append('workflow_name ناقص في الإثبات')
    if repo_expected and repo:
        if repo.lower().split('/')[-1]!=repo_expected.lower().split('/')[-1]:
            errs.append('الإثبات من ريبو تاني: %s != %s'%(repo,repo_expected))
    if errs: return errs,info
    if not token:
        return ['مفيش توكن GitHub — مش قادر أتأكد من الـrun'],info
    try:
        run=_gh('/repos/%s/actions/runs/%s'%(repo,run_id),token)
    except Exception as e:
        return ['مش لاقي الـrun %s في %s (%s)'%(run_id,repo,str(e)[:80])],info
    info['run_url']=run.get('html_url')
    if run.get('conclusion')!='success': errs.append('الـrun %s نتيجته %s مش success'%(run_id,run.get('conclusion')))
    if str(run.get('head_sha','')).lower()!=sha.lower():
        errs.append('الـrun %s اتعمل على كوميت %s مش %s'%(run_id,str(run.get('head_sha'))[:12],sha[:12]))
    if (run.get('name') or '')!=wf: errs.append('اسم الـworkflow في الإثبات (%s) مش اسم الـrun (%s)'%(wf,run.get('name')))
    steps=_steps(run_id,repo,token); info['steps']=[x[1] for x in steps]
    if has_tests is False:
        good=[x for x in steps if any(k in x[1].lower() for k in ('build','assemble','smoke','emulator','محاكي','تثبيت')) and x[2]=='success']
    else:
        good=[x for x in steps if 'test' in x[1].lower() and x[2]=='success']
    if not good: errs.append('الـrun %s مفيهوش خطوة %s ناجحة'%(run_id,'بناء/تثبيت' if has_tests is False else 'تستات'))
    else: info['proof_step']=good[0][1]
    if errs: return errs,info
    hit,seen,berr=bind_apk_to_run(run_id,repo,token,apk_sha)
    info['artifacts_checked']=[x[0] for x in seen]
    if hit: info['bound_artifact']={'artifact':hit[0],'file':hit[1]}
    else: errs.append(berr)
    return errs,info


def main():
    import argparse,json,sys,os
    ap=argparse.ArgumentParser()
    ap.add_argument('--apk',required=True)
    ap.add_argument('--registry',required=True,help='path or URL to signing-fingerprints.json')
    ap.add_argument('--preset',default=None,help='export_presets.cfg (اختياري) — يرفض أي مفتاح debug جواه')
    ap.add_argument('--proof',default=None,help='test-proof.json — إجباري قبل أي رفع')
    ap.add_argument('--repo',default=None,help='owner/name الريبو اللي بيستضيف الإصدار')
    ap.add_argument('--check-only',action='store_true',help='فحص توقيع بس، من غير إثبات تستات (للفحص اليدوي/الحجر)')
    ap.add_argument('--require-proof',action='store_true',help='(الافتراضي للرفع) الإثبات إجباري ومتحقق من GitHub')
    ap.add_argument('--run-id',type=int,default=None,help='مع --print-tests-count: يقرا لوج الـrun ويطبع عدد التستات')
    ap.add_argument('--log-url',default=None,help='مع --print-tests-count: يقرا لوج منشور ويطبع عدد التستات')
    ap.add_argument('--print-tests-count',action='store_true',help='يطبع عدد التستات من لوج الـrun')
    a=ap.parse_args()
    if a.registry.startswith('http'):
        import urllib.request
        reg=json.loads(urllib.request.urlopen(a.registry,timeout=30).read())
    else:
        reg=json.load(open(a.registry,encoding='utf-8'))
    apps=reg.get('apps',{})
    debug_certs=set(x.lower() for x in reg.get('_debug_certs',[]))
    pol=reg.get('_publish_policy') or {}
    if a.print_tests_count:
        import os as _os
        try:
            if a.log_url:
                txt=_public(a.log_url)
                c,f,rc0=_read_log(txt,False)
            else:
                tok=_os.environ.get('GITHUB_TOKEN') or _os.environ.get('GH_TOKEN') or ''
                if not a.run_id or not a.repo:
                    print('0'); sys.exit(2)
                c,f,w=parse_tests(run_logs(a.run_id,a.repo,tok))
        except Exception:
            print('0'); sys.exit(0)
        print(c)
        sys.exit(0)
    fp,subj=cert_of(a.apk)
    dbg,test,vc=manifest_flags(a.apk)
    # package name
    import zipfile
    z=zipfile.ZipFile(a.apk); s,ev=parse(z.read('AndroidManifest.xml'))
    pkg=None
    for k,n,at in ev:
        if k=='start' and resolve(s,n)=='manifest':
            for an,ar,tt,td in at:
                if resolve(s,an)=='package': pkg=resolve(s,td) if tt==3 else td
    errs=[]
    entry=apps.get(pkg)
    if not entry: errs.append('الحزمة %s مش مسجّلة في السجل — النشر يتوقف لحد ما تتسجل'%pkg)
    if not fp: errs.append('مفيش توقيع مقروء في الملف')
    if entry and fp and fp!=entry['sha256']:
        hist=[h.lower() for h in (entry.get('sha256_history') or [])]
        if fp in hist:
            errs.append('الختم ده قديم ومسجّل تاريخيًا للتطبيق (مش الختم الحالي %s) — التحديث مش هيتركب فوق النسخ الحالية'%entry['sha256'])
        else:
            errs.append('الختم غلط: الملف %s != المسجّل %s'%(fp,entry['sha256']))
    si=signing_info(a.apk)
    errs.extend(identity_check(fp, si, debug_certs))
    errs.extend(chain_check(si))
    if subj and 'Android Debug' in subj: errs.append('المفتاح مفتاح debug (%s)'%subj)
    if a.preset:
        errs.extend(preset_check(a.preset))
    if dbg not in (None,0): errs.append('debuggable=true')
    if test not in (None,0): errs.append('testOnly=true')

    info={}
    if a.check_only:
        pass
    elif not a.proof and not a.require_proof:
        info['note']='فحص توقيع بس — مفيش إثبات تستات (الرفع لازم --require-proof)'
    else:
        if not a.proof:
            errs.append('مفيش test-proof.json — أي رفع من غير إثبات تستات متحقق منه مرفوض')
        else:
            has_tests=(entry or {}).get('has_tests')
            token=os.environ.get('GITHUB_TOKEN') or os.environ.get('GH_TOKEN') or ''
            apk_sha=hashlib.sha256(open(a.apk,'rb').read()).hexdigest()
            mode=(entry or {}).get('proof_mode') or pol.get('proof_mode') or 'ci'
            perrs,pinfo=verify_proof(a.proof,a.repo or (entry or {}).get('repo'),has_tests,token,mode)
            proof=json.load(open(a.proof,encoding='utf-8')) if os.path.exists(a.proof) else {}
            if str(proof.get('apk_sha256') or '').lower()!=apk_sha:
                perrs.append('apk_sha256 في الإثبات مش بصمة الملف اللي بترفعه')
            info=pinfo; errs.extend(perrs)

    print(json.dumps({'package':pkg,'versionCode':vc,'cert':fp,'expected':(entry or {}).get('sha256'),
                      'lineage':si.get('lineage') or [],'v3':si.get('v3'),'v2':si.get('v2'),
                      'lineage_consistent':not chain_check(si),
                      'subject':subj,'has_tests':(entry or {}).get('has_tests'),
                      'test_proof':info,'ok':not errs,'errors':errs},ensure_ascii=False))
    sys.exit(0 if not errs else 1)

if __name__ == '__main__':
    main()
