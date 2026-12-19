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

def main():
    import argparse,json,sys
    ap=argparse.ArgumentParser()
    ap.add_argument('--apk',required=True)
    ap.add_argument('--registry',required=True,help='path or URL to signing-fingerprints.json')
    ap.add_argument('--preset',default=None,help='export_presets.cfg (اختياري) — يرفض أي مفتاح debug جواه')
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
    print(json.dumps({'package':pkg,'versionCode':vc,'cert':fp,'expected':(entry or {}).get('sha256'),'subject':subj,'ok':not errs,'errors':errs},ensure_ascii=False))
    sys.exit(0 if not errs else 1)

main()
