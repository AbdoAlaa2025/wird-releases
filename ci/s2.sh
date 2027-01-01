#!/bin/bash
# WIRD build on a throwaway VM. Every step is written to build-state.txt and pushed to the
# releases repo, so the state survives the browser session dropping (the VM does not).
set -u
set -o pipefail
L=/tmp/b.log
: > $L
step() {
  echo "[$(date -u +%H:%M:%S)] $*" | tee -a $L
  printf '%s\n' "$*" > /tmp/state.txt
  printf '{"step":"%s","at":"%s"}\n' "$*" "$(date -u +%FT%TZ)" > /tmp/state.json
  curl -sS -X PUT -H "Authorization: token $T" -H 'Accept: application/vnd.github+json' \
    https://api.github.com/repos/AbdoAlaa2025/wird-releases/contents/build-state.json \
    -d "$(python3 -c "import json,base64;print(json.dumps({'message':'state','content':base64.b64encode(open('/tmp/state.json','rb').read()).decode(),'branch':'main',**({'sha':__import__('json').load(open('/tmp/sha.json'))['sha']} if __import__('os').path.exists('/tmp/sha.json') else {})}))")" -o /tmp/put.json >/dev/null 2>&1
  python3 -c "import json;d=json.load(open('/tmp/put.json'));open('/tmp/sha.json','w').write(json.dumps({'sha':d['content']['sha']}))" 2>/dev/null
}
step "start"
export JAVA_HOME=$(ls -d /tmp/jdk-17* 2>/dev/null | head -1)
if [ -z "${JAVA_HOME:-}" ] || [ ! -x "$JAVA_HOME/bin/java" ]; then
  step "jdk"
  curl -sSL -o /tmp/j.tgz "https://api.adoptium.net/v3/binary/latest/17/ga/linux/x64/jdk/hotspot/normal/eclipse" >>$L 2>&1
  mkdir -p /tmp/jdk && tar xzf /tmp/j.tgz -C /tmp/jdk --strip-components=1 >>$L 2>&1
  export JAVA_HOME=/tmp/jdk
fi
export PATH=$JAVA_HOME/bin:$PATH
if [ ! -x /tmp/sdk/build-tools/35.0.0/aapt2 ]; then
  step "sdk"
  curl -sSL -o /tmp/c.zip https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip >>$L 2>&1
  mkdir -p /tmp/cmdt && unzip -q -o /tmp/c.zip -d /tmp/cmdt >>$L 2>&1
  yes | /tmp/cmdt/cmdline-tools/bin/sdkmanager --sdk_root=/tmp/sdk --licenses >>$L 2>&1
  /tmp/cmdt/cmdline-tools/bin/sdkmanager --sdk_root=/tmp/sdk "platforms;android-35" "build-tools;35.0.0" >>$L 2>&1
fi
step "source $(curl -sS -H "Authorization: token $T" https://api.github.com/repos/AbdoAlaa2025/wird-android/branches/work/479-next | python3 -c 'import sys,json;print(json.load(sys.stdin)["commit"]["sha"][:7])' 2>/dev/null)"
if true; then
  rm -rf /tmp/w && mkdir -p /tmp/w && cd /tmp/w
  curl -sSL -H "Authorization: token $T" https://api.github.com/repos/AbdoAlaa2025/wird-android/tarball/work/479-next -o /tmp/s.tgz >>$L 2>&1
  tar xzf /tmp/s.tgz --strip-components=1 >>$L 2>&1
  echo "sdk.dir=/tmp/sdk" > local.properties
fi
cd /tmp/w
step "compile"
./gradlew :app:compileReleaseKotlin -PnoMinify --no-daemon --console=plain -g /tmp/.gradle >>$L 2>&1
RC=$?
step "compile_rc=$RC"
if [ "$RC" -ne 0 ]; then
  echo "COMPILE: FAIL" | tee -a $L
  step "COMPILE: FAIL"
  exit 1
fi
echo "COMPILE: PASS" | tee -a $L
step "tests"
./gradlew :app:testReleaseUnitTest -PnoMinify --no-daemon --console=plain -g /tmp/.gradle >>$L 2>&1 || exit 1
RC=$?
step "tests_rc=$RC"
COUNTS=$(python3 -c "
import glob,re
t=f=0
for p in glob.glob('/tmp/w/app/build/test-results/testReleaseUnitTest/*.xml'):
    s=open(p,encoding='utf-8',errors='replace').read(4000)
    m=re.search(r'<testsuite[^>]*tests=\"(\d+)\".*?failures=\"(\d+)\".*?errors=\"(\d+)\"', s, re.S)
    if m:
        t+=int(m.group(1)); f+=int(m.group(2))+int(m.group(3))
print(t, f)
" 2>/dev/null)
set -- ${COUNTS:-0 0}
# The JUnit XML is only written when the test task finishes cleanly; an OOM-killed executor (exit 137) leaves
# one file or none, so a count of 0 must never be reported as if the suite ran nothing. Fall back to the log.
if [ "$1" = "0" ]; then
  LF=$(grep -c " FAILED$" $L 2>/dev/null || echo 0)
  LC=$(grep -oE "^[A-Za-z0-9]+Test > " $L 2>/dev/null | sort -u | wc -l)
  echo "TESTS: FAIL (xml missing; log: $LF failed / $LC classes)" | tee -a $L
  step "TESTS: FAIL (log: $LF failed / $LC classes)"
  exit 1
fi
if [ "$RC" -ne 0 ]; then
  echo "TESTS: FAIL ($1 run, $2 failed/errored)" | tee -a $L
  step "TESTS: FAIL ($1 run, $2 failed/errored)"
  exit 1
fi
echo "TESTS: PASS ($1 tests)" | tee -a $L
step "TESTS: PASS ($1 tests)"
step "assemble"
# The build state in one fixed line (s3.sh prints the same form); the signing guard reads this exact wording.
echo "MINIFY: off (s2.sh always assembles with -PnoMinify)" | tee -a $L
./gradlew :app:assembleRelease -PnoMinify --no-daemon --console=plain -g /tmp/.gradle -x lintVitalAnalyzeRelease >>$L 2>&1
step "assemble_rc=$?"
A=/tmp/w/app/build/outputs/apk/release/app-release-unsigned.apk
if [ -f "$A" ]; then
  step "apk $(stat -c%s $A) bytes"
  TAG="tmp-apk-$(date -u +%H%M)"
  REL=$(curl -sS -X POST -H "Authorization: token $T" -H 'Accept: application/vnd.github+json' -d "{\"tag_name\":\"$TAG\",\"name\":\"$TAG\",\"body\":\"unsigned\",\"prerelease\":true}" https://api.github.com/repos/AbdoAlaa2025/wird-releases/releases)
  UP=$(echo "$REL" | python3 -c 'import sys,json;print(json.load(sys.stdin)["upload_url"].split("{")[0])')
  # الرفع مش بينجح بمجرد إن curl رجع: كود الخروج بتاعه بيضيع في الـpipe، والـHTTP code ممكن يكون 4xx/5xx.
  # بنقرا الكود، وبعدها بنتأكد إن الأصل موجود على الإصدار وحجمه مطابق للملف اللي رفعناه، قبل أي «uploaded».
  UPCODE="$(curl -sS -X POST -H "Authorization: token $T" -H 'Content-Type: application/octet-stream' --data-binary @"$A" "$UP?name=wird-512-unsigned.apk" -o /tmp/a.json -w '%{http_code}')"
  echo "upload http=$UPCODE" | tee -a $L
  ASIZE="$(stat -c%s "$A")"
  RSIZE="$(curl -sS -H "Authorization: token $T" -H 'Accept: application/vnd.github+json' \
           "https://api.github.com/repos/AbdoAlaa2025/wird-releases/releases/tags/$TAG" 2>/dev/null \
           | python3 -c 'import sys,json
try: d=json.load(sys.stdin)
except Exception: print(""); raise SystemExit
a=[x for x in d.get("assets",[]) if x["name"]=="wird-512-unsigned.apk"]
print(a[0]["size"] if a else "")' 2>/dev/null || true)"
  if [ "$UPCODE" != "201" ] || [ "$RSIZE" != "$ASIZE" ]; then
    echo "UPLOAD: FAIL http=$UPCODE remote=${RSIZE:-none} local=$ASIZE" | tee -a $L
    step "upload FAILED $TAG"
    exit 1
  fi
  echo "UPLOAD: OK $RSIZE bytes" | tee -a $L
  step "uploaded $TAG"
else
  step "no apk"
fi
step "done"
