#!/bin/bash
# WIRD build on a throwaway VM, with the test evidence carried off the box.
# Difference from s2.sh: (1) ONLY=<space separated classes> runs just those classes, so a failure
# can be re-checked in minutes instead of a two hour suite; (2) the JUnit XML and every failure
# message are zipped and attached to a prerelease, so nothing depends on the terminal staying alive.
set -u
L=/tmp/b.log
: > $L
step() {
  echo "[$(date -u +%H:%M:%S)] $*" | tee -a $L
  printf '{"step":"%s","at":"%s"}\n' "$*" "$(date -u +%FT%TZ)" > /tmp/state.json
  SHA=""
  [ -f /tmp/sha.json ] && SHA=$(python3 -c "import json;print(json.load(open('/tmp/sha.json')).get('sha',''))" 2>/dev/null)
  if [ -z "$SHA" ]; then
    SHA=$(curl -sS -H "Authorization: token $T" https://api.github.com/repos/AbdoAlaa2025/wird-releases/contents/build-state.json 2>/dev/null | python3 -c "import sys,json;print(json.load(sys.stdin).get('sha',''))" 2>/dev/null)
  fi
  curl -sS -X PUT -H "Authorization: token $T" -H 'Accept: application/vnd.github+json' \
    https://api.github.com/repos/AbdoAlaa2025/wird-releases/contents/build-state.json \
    -d "$(python3 - "$SHA" <<'PY'
import json,base64,sys
body={'message':'state','content':base64.b64encode(open('/tmp/state.json','rb').read()).decode(),'branch':'main'}
if sys.argv[1]: body['sha']=sys.argv[1]
print(json.dumps(body))
PY
)" -o /tmp/put.json >/dev/null 2>&1
  python3 -c "import json;d=json.load(open('/tmp/put.json'));open('/tmp/sha.json','w').write(json.dumps({'sha':d['content']['sha']}))" 2>/dev/null
}

# ---- storage: clean at the START of every run -------------------------------------------------
# The runner's /workspace has a 1 GB budget and run 30 hit it in the middle of a build. Cleaning when the warning
# appears is too late, so every run starts by removing the previous run's leftovers. What this run downloads for
# itself comes after this point, and the running script plus the log are left alone.
clean_previous_run() {
  local p b
  for p in /workspace/*; do
    [ -e "$p" ] || continue
    b=$(basename "$p")
    case "$b" in s3.sh|s2.sh|shard.sh|*.log) continue;; esac
    rm -rf "$p" 2>/dev/null || true
  done
  rm -rf /tmp/w /tmp/report /tmp/report.zip 2>/dev/null || true
  rm -f /tmp/cache-sdk.tgz /tmp/cache-build.tgz /tmp/s.tgz 2>/dev/null || true
  df -h /workspace /tmp 2>/dev/null | sed 's/^/   /'
}
step "clean"; clean_previous_run >>$L 2>&1; step "clean done"

# Java 17 is needed by Gradle 8.11. The adoptium download failed twice on 24 Dec (an HTML body instead of a gzip),
# which killed two runs at the first Gradle call, so it is now retried, checked for a real gzip, and falls back to the
# distribution's own package before the run gives up with a named reason.
ensure_jdk() {
  local cand i magic
  for cand in /tmp/jdk /tmp/jdk-17* /usr/lib/jvm/java-17* /usr/lib/jvm/java-17-openjdk-amd64; do
    [ -x "$cand/bin/java" ] && { export JAVA_HOME="$cand"; return 0; }
  done
  for i in 1 2 3; do
    rm -rf /tmp/jdk /tmp/j.tgz
    curl -fsSL --retry 2 --max-time 600 -o /tmp/j.tgz "https://api.adoptium.net/v3/binary/latest/17/ga/linux/x64/jdk/hotspot/normal/eclipse" >>$L 2>&1 || true
    magic=$(head -c2 /tmp/j.tgz 2>/dev/null | od -An -tx1 2>/dev/null | tr -d ' \n')
    if [ "$magic" = "1f8b" ]; then
      mkdir -p /tmp/jdk && tar xzf /tmp/j.tgz -C /tmp/jdk --strip-components=1 >>$L 2>&1 && [ -x /tmp/jdk/bin/java ] && { export JAVA_HOME=/tmp/jdk; rm -f /tmp/j.tgz; return 0; }
    fi
    echo "JDK: attempt $i failed (magic=${magic:-none} size=$(stat -c%s /tmp/j.tgz 2>/dev/null || echo 0))" >>$L
    sleep 5
  done
  if command -v apt-get >/dev/null 2>&1; then
    echo "JDK: falling back to apt-get openjdk-17-jdk-headless" >>$L
    (apt-get update -qq && apt-get install -y -qq openjdk-17-jdk-headless) >>$L 2>&1 || true
    for cand in /usr/lib/jvm/java-17-openjdk-amd64 /usr/lib/jvm/java-17*; do
      [ -x "$cand/bin/java" ] && { export JAVA_HOME="$cand"; return 0; }
    done
  fi
  echo "JDK: FAIL - no Java 17 (adoptium download and apt both failed)" | tee -a $L
  return 1
}

# ---- collect and ship the evidence ------------------------------------------------
ship_report() {
  R=/tmp/report; rm -rf $R; mkdir -p $R
  cp /tmp/w/app/build/test-results/testReleaseUnitTest/*.xml $R/ 2>/dev/null
  cp $L $R/build.log 2>/dev/null
  cp /tmp/w/app/build/shots/*.png $R/ 2>/dev/null   # screenshots a render test drew, so they leave the box
  grep -A8 " FAILED$" $L > $R/failures.txt 2>/dev/null
  python3 - <<'PY' > $R/summary.txt 2>&1
import glob,re,html
for p in sorted(glob.glob('/tmp/report/*.xml')):
    s=open(p,encoding='utf-8',errors='replace').read()
    for m in re.finditer(r'<testcase name="([^"]+)" classname="([^"]+)"[^>]*>(.*?)</testcase>', s, re.S):
        body=m.group(3)
        if '<failure' in body or '<error' in body:
            msg=re.search(r'<failure[^>]*message="([^"]*)"', body) or re.search(r'<error[^>]*message="([^"]*)"', body)
            typ=re.search(r'<failure[^>]*type="([^"]*)"', body) or re.search(r'<error[^>]*type="([^"]*)"', body)
            print('%s.%s | %s | %s' % (m.group(2).split('.')[-1], m.group(1), (typ.group(1) if typ else '?'), html.unescape(msg.group(1))[:300] if msg else ''))
PY
  (cd $R && zip -q -r /tmp/report.zip .)
  step "report $(stat -c%s /tmp/report.zip) bytes"
  TAG="test-report-$(date -u +%Y%m%d-%H%M)"
  REL=$(curl -sS -X POST -H "Authorization: token $T" -H 'Accept: application/vnd.github+json' \
    -d "{\"tag_name\":\"$TAG\",\"name\":\"$TAG\",\"body\":\"test evidence\",\"prerelease\":true}" \
    https://api.github.com/repos/AbdoAlaa2025/wird-releases/releases)
  UP=$(echo "$REL" | python3 -c 'import sys,json;print(json.load(sys.stdin).get("upload_url","").split("{")[0])')
  if [ -n "$UP" ]; then
    curl -sS -X POST -H "Authorization: token $T" -H 'Content-Type: application/zip' \
      --data-binary @/tmp/report.zip "$UP?name=report.zip" -o /tmp/a.json -w "report upload %{http_code}\n" | tee -a $L
    step "report_tag=$TAG"
  fi
}

# ---- sharded suite (Colab) ---------------------------------------------------------
# shard-request.json switches the run to ci/shard.sh. The marker is read with a tolerant
# check: curl -f treats a 403 (secondary rate limit) as failure, and that silently sent a
# sharded run down the full-suite path. Every branch writes build-state so progress is visible.
step "start"
SR=$(curl -sS -H "Authorization: token $T" "https://api.github.com/repos/AbdoAlaa2025/wird-releases/contents/shard-request.json" 2>/dev/null)
step "marker len=${#SR}"
# the contents API returns the file's metadata with the body base64-encoded, so the
# marker is the file name in the metadata, not the literal JSON.
if echo "$SR" | grep -q 'shard-request.json'; then
  step "shard mode"
  curl -sSL -H "Authorization: token $T" -H "Accept: application/vnd.github.raw" "https://api.github.com/repos/AbdoAlaa2025/wird-releases/contents/ci/shard.sh?ref=main" -o /tmp/shard.sh >>$L 2>&1
  step "shard fetched $(stat -c%s /tmp/shard.sh 2>/dev/null || echo 0) bytes"
  bash /tmp/shard.sh >>$L 2>&1
  step "shard exit $?"
  ship_report
  exit 0
fi
step "normal path"

export JAVA_HOME=$(ls -d /tmp/jdk-17* 2>/dev/null | head -1)
if [ -z "${JAVA_HOME:-}" ] || [ ! -x "$JAVA_HOME/bin/java" ]; then
  step "jdk"
  ensure_jdk || { echo "JDK: FAIL" | tee -a $L; exit 1; }
  step "jdk $JAVA_HOME"
fi
export PATH=$JAVA_HOME/bin:$PATH
if [ ! -x /tmp/sdk/build-tools/35.0.0/aapt2 ]; then
  step "sdk"
  curl -sSL -o /tmp/c.zip https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip >>$L 2>&1
  mkdir -p /tmp/cmdt && unzip -q -o /tmp/c.zip -d /tmp/cmdt >>$L 2>&1
  yes | /tmp/cmdt/cmdline-tools/bin/sdkmanager --sdk_root=/tmp/sdk --licenses >>$L 2>&1
  /tmp/cmdt/cmdline-tools/bin/sdkmanager --sdk_root=/tmp/sdk "platforms;android-35" "build-tools;35.0.0" >>$L 2>&1
fi
HEAD=$(curl -sS -H "Authorization: token $T" https://api.github.com/repos/AbdoAlaa2025/wird-android/branches/work/479-next | python3 -c 'import sys,json;print(json.load(sys.stdin)["commit"]["sha"][:7])' 2>/dev/null)
step "source $HEAD"
rm -rf /tmp/w && mkdir -p /tmp/w && cd /tmp/w
curl -sSL -H "Authorization: token $T" https://api.github.com/repos/AbdoAlaa2025/wird-android/tarball/work/479-next -o /tmp/s.tgz >>$L 2>&1
tar xzf /tmp/s.tgz --strip-components=1 >>$L 2>&1
echo "sdk.dir=/tmp/sdk" > local.properties

# ---- 513: emulator proof build -----------------------------------------------------------------------------------
# When emu-request.json exists in this repo, build a DEBUG apk (no release key, no signing config) and host it as a
# release asset of the public proof harness so an emulator job can install it. The asset is deleted after the run.
if curl -sf -H "Authorization: token $T" -o /dev/null https://api.github.com/repos/AbdoAlaa2025/wird-releases/contents/emu-request.json; then
  step "emu debug apk"
  ./gradlew :app:assembleDebug -PnoMinify --no-daemon --console=plain -g /tmp/.gradle >>$L 2>&1
  A=/tmp/w/app/build/outputs/apk/debug/app-debug.apk
  if [ ! -f "$A" ]; then echo "EMU: BUILD FAILED" | tee -a $L; step "emu_failed"; ship_report; exit 1; fi
  echo "EMU: $(stat -c%s "$A") bytes sha256=$(sha256sum "$A" | cut -d' ' -f1)" | tee -a $L
  TAG="wird-debug-$(date -u +%Y%m%d-%H%M)"
  REL=$(curl -sS -X POST -H "Authorization: token $T" -H 'Accept: application/vnd.github+json' \
    -d "{\"tag_name\":\"$TAG\",\"name\":\"$TAG\",\"body\":\"WIRD debug test build for the emulator dialog proof - deleted after the run\",\"prerelease\":true}" \
    https://api.github.com/repos/AbdoAlaa2025/update-notify-proof/releases)
  UP=$(echo "$REL" | python3 -c 'import sys,json;print(json.load(sys.stdin).get("upload_url","").split("{")[0])')
  echo "EMU upload url: $UP" >>$L
  curl -sS -X POST -H "Authorization: token $T" -H 'Content-Type: application/vnd.android.package-archive' \
    --data-binary @"$A" "$UP?name=app-debug.apk" -o /tmp/emu_up.json -w "emu upload %{http_code}\n" | tee -a $L
  step "emu_apk=$TAG"
  exit 0
fi

# ---- 513: an explicit APK-only request ------------------------------------------------------------
# When apk-request.json exists in this repo the run skips the suite and only assembles the release APK. It exists so a
# build can be shipped while a failing suite is still being analysed; the log says APK_ONLY and the proof carries the
# test evidence from the last full run.
APK_ONLY=${APK_ONLY:-0}
WANT_APK=${WANT_APK:-0}
if curl -sf -H "Authorization: token $T" -o /tmp/ar.json https://api.github.com/repos/AbdoAlaa2025/wird-releases/contents/apk-request.json; then
  WANT_APK=1
  if grep -q '"only"[[:space:]]*:[[:space:]]*true' /tmp/ar.json; then APK_ONLY=1; fi
  # 519: a run can ask for the minified build (R8 + resource shrinking). Off by default: the published build stays the
  # proven one until a minified APK has been built, inspected and shipped once.
  if grep -q '"minify"[[:space:]]*:[[:space:]]*true' /tmp/ar.json; then MIN_FLAG=""; echo "APK_REQUEST: minify on (R8 + resource shrinking)" | tee -a $L; fi
  echo "APK_REQUEST: build the apk too (only=$APK_ONLY)" | tee -a $L
  step "APK_REQUEST want_apk=1 only=$APK_ONLY"
fi
if [ "$APK_ONLY" != "1" ]; then
step "compile"
./gradlew :app:compileReleaseUnitTestKotlin -PnoMinify --no-daemon --console=plain -g /tmp/.gradle >>$L 2>&1
RC=$?
step "compile_rc=$RC"
if [ "$RC" -ne 0 ]; then echo "COMPILE: FAIL" | tee -a $L; ship_report; exit 1; fi
echo "COMPILE: PASS" | tee -a $L

FILTER=""
for c in ${ONLY:-}; do FILTER="$FILTER --tests com.aladdinadv.wird.$c"; done
step "tests${ONLY:+ only: $ONLY}"
# shellcheck disable=SC2086
run_suite() {
  # shellcheck disable=SC2086
  ./gradlew :app:testReleaseUnitTest -PnoMinify -PforkEvery=1 --no-daemon --console=plain -g /tmp/.gradle $FILTER >>$L 2>&1 || return 1
}
# The ads module has its own tests and no CI command ever ran them (main's note, 22 Dec). They run here, after the app
# suite, and a failure counts as a failed run.
run_ads() {
  ./gradlew :ads:testDebugUnitTest --rerun -PnoMinify --no-daemon --console=plain -g /tmp/.gradle >>$L 2>&1 || return 1
}
if run_suite; then RC=0; else RC=1; fi
step "tests_rc=$RC"
ADS_RC=0
if run_ads; then echo "ADS: PASS" | tee -a $L; else ADS_RC=1; echo "ADS: FAIL" | tee -a $L; RC=1; fi
step "ads_rc=$ADS_RC"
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
# سطر صريح: الرن ده كامل ولا مخصص. بوابة النشر (tools/verify_suite_full.py) بتقراه
# ومبتقبلش أي رن مخصص كإثبات — رن 18 كلاس مش سويت كامل.
if [ -z "${ONLY:-}" ]; then
  echo "SUITE: FULL · $1 tests" | tee -a $L
else
  echo "SUITE: TARGETED · ${ONLY} · $1 tests" | tee -a $L
fi
# A green number only means something next to how much of the suite it covered: 82 classes in subpackages never
# ran in a shard, and the total still looked green. So the log carries the class count that actually ran against
# the count the source has, and the publish gate compares the two.
# Class coverage as sets, not counts: every test class on disk must appear in the results, with an inner class folded
# back into its outer one so it cannot inflate the number. A class that never ran is named, and the run fails.
CLASS_SETS=$(python3 - <<'PYKL'
import glob, os, re
root = '/tmp/w/app/src/test/java/'
# What actually ran: one XML per class, with an inner class folded back into the outer one that declares it.
ran = set()
for p in glob.glob('/tmp/w/app/build/test-results/testReleaseUnitTest/TEST-*.xml'):
    ran.add(os.path.basename(p)[5:-4].split('$')[0])
# What must run: every concrete test class the sources declare, named by its own package and class - not by its file
# path. Files here hold several classes (KidsGamesAShotTest.kt declares the w320 and w411 variants), some hold a
# differently named class (CollectionsTest.kt declares CollectionsDataTest), one sits in a directory its package does
# not match, and one test is Java. Abstract bases are excluded: they never produce a result of their own.
MOD = r'(?:internal|open|sealed|abstract|public|final|private|protected)\s+'
expected = set()
for pattern in ('**/*.kt', '**/*.java'):
    for p in glob.glob(root + pattern, recursive=True):
        src = open(p, encoding='utf-8', errors='replace').read()
        if '@Test' not in src:
            continue
        pkg = re.search(r'^\s*package\s+([\w.]+)', src, re.M)
        pkg = pkg.group(1) if pkg else ''
        for line in src.splitlines():
            m = re.match(r'\s*(?:' + MOD + r')*class\s+(\w+)', line)
            if not m or 'abstract' in line.split('class')[0]:
                continue
            name = m.group(1)
            if not (name.endswith('Test') or name.endswith('Tests')):
                continue
            expected.add((pkg + '.' + name) if pkg else name)
missing = sorted(expected - ran)
print('%d %d %s' % (len(ran & expected), len(expected), ','.join(missing)))
PYKL
)
RAN_CLASSES=$(echo "$CLASS_SETS" | cut -d' ' -f1)
EXPECTED_CLASSES=$(echo "$CLASS_SETS" | cut -d' ' -f2)
MISSING_CLASSES=$(echo "$CLASS_SETS" | cut -d' ' -f3-)
echo "CLASSES: $RAN_CLASSES of $EXPECTED_CLASSES ran" | tee -a $L
if [ -n "${MISSING_CLASSES:-}" ]; then
  echo "MISSING: $MISSING_CLASSES" | tee -a $L
  echo "TESTS: FAIL - $((EXPECTED_CLASSES - RAN_CLASSES)) test classes never produced a result" | tee -a $L
  RC=1
fi
if [ "$RC" -ne 0 ]; then
  ship_report
  echo "TESTS: FAIL ($1 run, $2 failed/errored)" | tee -a $L; step "TESTS: FAIL"
  if [ "${FORCE_APK:-0}" != "1" ]; then exit 1; fi
  echo "FORCE_APK: the suite failed and the build continues to the APK (every remaining failure is listed in the proof)" | tee -a $L
fi
if [ "$RC" -eq 0 ]; then echo "TESTS: PASS ($1 tests)" | tee -a $L; step "TESTS: PASS ($1 tests)"; fi
# The count in the standard form the release guard reads, taken from the JUnit XML above (never typed by hand).
echo "$1 tests completed, $2 failed" | tee -a $L
fi
if [ -z "${ONLY:-}" ] || [ "$APK_ONLY" = "1" ] || [ "${FORCE_APK:-0}" = "1" ] || { [ "$WANT_APK" = "1" ] && [ "${RC:-1}" -eq 0 ]; }; then
  step "assemble"
  ./gradlew :app:assembleRelease ${MIN_FLAG:--PnoMinify} --no-daemon --console=plain -g /tmp/.gradle -x lintVitalAnalyzeRelease >>$L 2>&1
  step "assemble_rc=$?"
  A=/tmp/w/app/build/outputs/apk/release/app-release-unsigned.apk
  if [ -f "$A" ]; then
    step "apk $(stat -c%s $A) bytes"
    TAG="tmp-apk-$(date -u +%H%M)"
    REL=$(curl -sS -X POST -H "Authorization: token $T" -H 'Accept: application/vnd.github+json' -d "{\"tag_name\":\"$TAG\",\"name\":\"$TAG\",\"body\":\"unsigned\",\"prerelease\":true}" https://api.github.com/repos/AbdoAlaa2025/wird-releases/releases)
    UP=$(echo "$REL" | python3 -c 'import sys,json;print(json.load(sys.stdin)["upload_url"].split("{")[0])')
    curl -sS -X POST -H "Authorization: token $T" -H 'Content-Type: application/octet-stream' --data-binary @"$A" "$UP?name=wird-513-unsigned.apk" -o /tmp/a.json -w "upload %{http_code}\n" | tee -a $L
    step "uploaded $TAG"
  fi
fi
# Ship the report here as well: the copy taken before the TESTS line stopped at tests_rc and never carried the
# pass line or the apk facts, and the published proof needs a log that says how the run ended.
ship_report
step "done"
