#!/usr/bin/env python3
# signing_guard.py — يفشل البناء قبل الرفع لو الختم مش مطابق للسجل المركزي
"""يفشل البناء لو التوقيع مش مطابق للمفتاح المسجّل، أو لو البصمة debug، أو debuggable/testOnly.
الاستخدام: verify_signing.py app.apk <EXPECTED_SHA256_HEX> [--manifest release.json]
"""
import sys,zipfile,struct,subprocess,hashlib,json,urllib.request

def der_to_fp(der):
    open('/tmp/_v.der','wb').write(der)
    out=subprocess.run(['openssl','x509','-inform','DER','-in','/tmp/_v.der','-noout','-fingerprint','-sha256','-subject'],capture_output=True,text=True).stdout
    fp=None; subj=''
    for line in out.splitlines():
        if line.startswith('sha256 Fingerprint='): fp=line.split('=',1)[1].replace(':','').lower()
        if line.startswith('subject='): subj=line.split('=',1)[1]
    return fp,subj

def cert_of(path):
    b=open(path,'rb').read()
    try:
        i=b.rfind(b'PK\x05\x06'); cd=struct.unpack_from('<I',b,i+16)[0]
        if b[cd-16:cd]==b'APK Sig Block 42':
            sz=struct.unpack_from('<Q',b,cd-24)[0]; st=cd-8-sz; p=st+8; pairs={}
            while p<cd-24:
                ln=struct.unpack_from('<Q',b,p)[0]; pid=struct.unpack_from('<I',b,p+8)[0]
                pairs[pid]=b[p+12:p+8+ln]; p+=8+ln
            for pid in (0x7109871a,0xf05368c0):
                if pid in pairs:
                    val=pairs[pid]; s=struct.unpack_from('<I',val,0)[0]; sg=val[4:4+s]
                    sl=struct.unpack_from('<I',sg,0)[0]; signer=sg[4:4+sl]
                    sdl=struct.unpack_from('<I',signer,0)[0]; signed=signer[4:4+sdl]
                    dl=struct.unpack_from('<I',signed,0)[0]
                    cl=struct.unpack_from('<I',signed,4+dl)[0]; certs=signed[8+dl:8+dl+cl]
                    ln=struct.unpack_from('<I',certs,0)[0]
                    return der_to_fp(certs[4:4+ln])
    except Exception: pass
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

def verify_proof(proof_path,repo_expected,has_tests,token):
    """يرجّع (errors, info). errors فاضية = الإثبات متحقق."""
    errs=[]; info={}
    try:
        p=json.load(open(proof_path,encoding='utf-8'))
    except Exception as e:
        return ['مش قادر أقرا إثبات التستات: %s'%e],info
    run_id=p.get('run_id'); sha=str(p.get('commit_sha') or ''); repo=p.get('repo') or ''
    wf=p.get('workflow_name') or ''
    info.update({'run_id':run_id,'commit_sha':sha,'repo':repo,'workflow_name':wf})
    if not isinstance(run_id,int) or run_id<=0: errs.append('إثبات التستات مفيهوش run_id رقمي')
    if len(sha)!=40 or any(c not in '0123456789abcdef' for c in sha.lower()): errs.append('commit_sha في الإثبات مش SHA كامل (40 حرف)')
    if '/' not in repo: errs.append('repo في الإثبات مش بالشكل owner/name')
    if not wf: errs.append('workflow_name ناقص في الإثبات')
    apk_sha=str(p.get('apk_sha256') or '').lower()
    if len(apk_sha)!=64: errs.append('apk_sha256 ناقص في الإثبات — لازم بصمة الملف اللي بيترفع')
    if repo_expected and repo:
        a=repo.lower().split('/')[-1]; b=repo_expected.lower().split('/')[-1]
        if a!=b: errs.append('الإثبات من ريبو تاني: %s != %s'%(repo,repo_expected))
    if errs: return errs,info
    if not token:
        return ['مفيش توكن GitHub (GITHUB_TOKEN/GH_TOKEN) — مش قادر أتأكد من الـrun بنفسي، والإثبات المكتوب بالإيد مش دليل'],info
    try:
        run=_gh('/repos/%s/actions/runs/%s'%(repo,run_id),token)
    except Exception as e:
        return ['مش لاقي الـrun %s في %s (%s) — إثبات مش متحقق'%(run_id,repo,str(e)[:80])],info
    info['run_url']=run.get('html_url')
    if run.get('conclusion')!='success':
        errs.append('الـrun %s نتيجته %s مش success'%(run_id,run.get('conclusion')))
    if str(run.get('head_sha','')).lower()!=sha.lower():
        errs.append('الـrun %s اتعمل على كوميت %s مش %s'%(run_id,str(run.get('head_sha'))[:12],sha[:12]))
    if (run.get('name') or '')!=wf:
        errs.append('اسم الـworkflow في الإثبات (%s) مش اسم الـrun (%s)'%(wf,run.get('name')))
    steps=_steps(run_id,repo,token)
    info['steps']=[s[1] for s in steps]
    if has_tests is True:
        good=[s for s in steps if 'test' in s[1].lower() and s[2]=='success']
        if not good: errs.append('الـrun %s مفيهوش خطوة تستات ناجحة — التطبيق مسجّل إن عنده تستات'%run_id)
        else: info['proof_step']=good[0][1]
    elif has_tests is False:
        pat=('build','assemble','smoke','emulator','محاكي','تثبيت')
        good=[s for s in steps if any(k in s[1].lower() for k in pat) and s[2]=='success']
        if not good: errs.append('الـrun %s مفيهوش خطوة بناء ناجحة — التطبيق مسجّل إنه مالوش تستات فالبناء هو الإثبات'%run_id)
        else: info['proof_step']=good[0][1]
    else:
        errs.append('حالة التستات للتطبيق مش مسجّلة في السجل (has_tests) — لازم تتحدد الأول')
    if not errs:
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
    a=ap.parse_args()
    if a.registry.startswith('http'):
        import urllib.request
        reg=json.loads(urllib.request.urlopen(a.registry,timeout=30).read())
    else:
        reg=json.load(open(a.registry,encoding='utf-8'))
    apps=reg.get('apps',{})
    debug_certs=set(x.lower() for x in reg.get('_debug_certs',[]))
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
    if fp and fp in debug_certs:
        errs.append('الختم %s ختم debug keystore معروف — مرفوض'%fp)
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
            perrs,pinfo=verify_proof(a.proof,a.repo or (entry or {}).get('repo'),has_tests,token)
            proof=json.load(open(a.proof,encoding='utf-8')) if os.path.exists(a.proof) else {}
            if str(proof.get('apk_sha256') or '').lower()!=apk_sha:
                perrs.append('apk_sha256 في الإثبات مش بصمة الملف اللي بترفعه')
            info=pinfo; errs.extend(perrs)

    print(json.dumps({'package':pkg,'versionCode':vc,'cert':fp,'expected':(entry or {}).get('sha256'),
                      'subject':subj,'has_tests':(entry or {}).get('has_tests'),
                      'test_proof':info,'ok':not errs,'errors':errs},ensure_ascii=False))
    sys.exit(0 if not errs else 1)

main()
