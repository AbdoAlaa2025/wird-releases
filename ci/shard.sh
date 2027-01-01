#!/bin/bash
# shard.sh — WIRD test suite in pieces that fit a Colab session.
# mode=prime : download JDK+SDK, compile, then upload the caches to a release so later sessions skip the setup.
# mode=shard : restore the caches, run one shard of test classes, upload the shard log + junit xml.
# The notebook cell runs ci/s3.sh; s3.sh delegates here when shard-request.json exists.
set -u
L=/tmp/b.log
: > $L
echo "[$(date -u +%H:%M:%S)] shard.sh start" >> $L
REPO=AbdoAlaa2025/wird-releases
SRC=AbdoAlaa2025/wird-android
CACHE_TAG=${CACHE_TAG:-wird-test-cache}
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

pushlog() {
  local content sha payload
  content=$(base64 -w0 < $L 2>/dev/null)
  sha=$(curl -sS -H "Authorization: token $T" "https://api.github.com/repos/$REPO/contents/shard-log.txt" 2>/dev/null | python3 -c 'import sys,json
try: print(json.load(sys.stdin).get("sha",""))
except Exception: print("")' 2>/dev/null)
  payload=$(python3 -c 'import json,sys
c,s=sys.argv[1],sys.argv[2]
d={"message":"shard log","content":c,"branch":"main"}
if s: d["sha"]=s
print(json.dumps(d))' "$content" "$sha" 2>/dev/null)
  [ -n "$payload" ] && curl -sS -X PUT -H "Authorization: token $T" -H "Accept: application/vnd.github+json" -d "$payload" \
    "https://api.github.com/repos/$REPO/contents/shard-log.txt" >/dev/null 2>&1
}
step() { echo "[$(date -u +%H:%M:%S)] $*" | tee -a $L; pushlog; }
api() { curl -sS -H "Authorization: token $T" -H 'Accept: application/vnd.github+json' "$@"; }

req=$(api "https://api.github.com/repos/$REPO/contents/shard-request.json")
MODE=$(echo "$req" | python3 -c "import sys,json,base64;d=json.load(sys.stdin);print(json.loads(base64.b64decode(d['content']).decode()).get('mode',''))" 2>/dev/null)
SHARD=$(echo "$req" | python3 -c "import sys,json,base64;d=json.load(sys.stdin);print(json.loads(base64.b64decode(d['content']).decode()).get('shard',0))" 2>/dev/null)
FORK=$(echo "$req" | python3 -c "import sys,json,base64;d=json.load(sys.stdin);print(json.loads(base64.b64decode(d['content']).decode()).get('fork',''))" 2>/dev/null)
[ -n "$FORK" ] && FORKARG="-PforkEvery=$FORK" || FORKARG=""
ONLYONE=$(echo "$req" | python3 -c "import sys,json,base64;d=json.load(sys.stdin);print(json.loads(base64.b64decode(d['content']).decode()).get('only',''))" 2>/dev/null)
PART=$(echo "$req" | python3 -c "import sys,json,base64;d=json.load(sys.stdin);print(json.loads(base64.b64decode(d['content']).decode()).get('part',0))" 2>/dev/null)
PART=${PART:-0}
SLICE=$(echo "$req" | python3 -c "import sys,json,base64;d=json.load(sys.stdin);print(json.loads(base64.b64decode(d['content']).decode()).get('slice',''))" 2>/dev/null)
REQ_TIMEOUT=$(echo "$req" | python3 -c "import sys,json,base64;d=json.load(sys.stdin);print(json.loads(base64.b64decode(d['content']).decode()).get('timeout',''))" 2>/dev/null)
step "mode=$MODE shard=$SHARD req_len=${#req}"
step "shard.sh $(stat -c%s /tmp/shard.sh 2>/dev/null || echo 0) bytes"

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

# Every release in this repo ends up as a draft (a workflow flips it), and releases/tags/<tag>
# cannot see drafts. Resolve through the list endpoint. NOTE: a heredoc beats a pipe for stdin,
# so the JSON is written to a file and read with python3 -c.
find_rel() {
  api "https://api.github.com/repos/$REPO/releases?per_page=100" -o /tmp/rels.json
  python3 -c 'import json,sys
tag=sys.argv[1]
try: d=json.load(open("/tmp/rels.json"))
except Exception: d=[]
for r in d:
    if r.get("tag_name")==tag:
        print(r["id"], r.get("upload_url","").split("{")[0]); break' "$CACHE_TAG"
}
find_asset() {
  # 514: today's test-report releases pushed the cache release past the first page of the listing, and a 100-item
  # first page then reported "missing asset cache-sdk.tgz" for every run. Walk the pages until the asset is found.
  T="$T" REPO="$REPO" CACHE_TAG="$CACHE_TAG" ASSET="$1" python3 - <<'PY'
import json, os, urllib.request
tok = os.environ["T"]; repo = os.environ["REPO"]; tag = os.environ["CACHE_TAG"]; name = os.environ["ASSET"]
up = ""
for page in range(1, 9):
    u = f"https://api.github.com/repos/{repo}/releases?per_page=100&page={page}"
    r = urllib.request.Request(u, headers={"Authorization": "token " + tok})
    try:
        rels = json.load(urllib.request.urlopen(r))
    except Exception:
        break
    if not rels:
        break
    for rel in rels:
        if rel.get("tag_name") != tag:
            continue
        if not up:
            up = rel.get("upload_url", "").split("{")[0]
        for a in rel.get("assets", []):
            if a["name"] == name:
                print(a["id"], up)
                raise SystemExit
print("", up)
PY
}

ensure_release() {
  local rel; rel=$(find_rel)
  if [ -z "$rel" ]; then
    api -X POST -d "{\"tag_name\":\"$CACHE_TAG\",\"name\":\"$CACHE_TAG\",\"body\":\"build caches for sharded test runs\",\"draft\":false,\"prerelease\":true}" \
      "https://api.github.com/repos/$REPO/releases" >/dev/null
    rel=$(find_rel)
  fi
  step "cache release: ${rel%% *}"
}
upload() { # file name
  local out id up
  out=$(find_asset "$2"); id=${out%% *}; up=${out##* }
  [ -n "$id" ] && api -X DELETE "https://api.github.com/repos/$REPO/releases/assets/$id" >/dev/null
  [ -z "$up" ] && { step "no upload url for $2"; return 1; }
  # -T streams the file from disk; --data-binary loaded the whole build cache (1.1 GB) into memory and died with
  # "out of memory" on every run, so the cache was never written.
  curl -sS -X POST -H "Authorization: token $T" -H 'Content-Type: application/octet-stream' \
    -T "$1" "$up?name=$2" -o /tmp/up.json -w "upload $2 %{http_code} %{size_upload}\n" | tee -a $L
}
download() { # name dest
  local out id
  out=$(find_asset "$1"); id=${out%% *}
  [ -z "$id" ] && { step "missing asset $1"; return 1; }
  curl -sSL -H "Authorization: token $T" -H 'Accept: application/octet-stream' \
    "https://api.github.com/repos/$REPO/releases/assets/$id" -o "$2" -w "download $1 %{http_code} %{size_download}\n" | tee -a $L
}

setup_jdk_sdk() {
  export JAVA_HOME=$(ls -d /tmp/jdk-17* 2>/dev/null | head -1)
  if [ -z "${JAVA_HOME:-}" ] || [ ! -x "$JAVA_HOME/bin/java" ]; then
    step "jdk"; curl -sSL -o /tmp/j.tgz "https://api.adoptium.net/v3/binary/latest/17/ga/linux/x64/jdk/hotspot/normal/eclipse" >>$L 2>&1
    mkdir -p /tmp/jdk && tar xzf /tmp/j.tgz -C /tmp/jdk --strip-components=1 >>$L 2>&1
    export JAVA_HOME=/tmp/jdk
  fi
  export PATH=$JAVA_HOME/bin:$PATH
  if [ ! -x /tmp/sdk/build-tools/35.0.0/aapt2 ]; then
    step "sdk"; curl -sSL -o /tmp/c.zip https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip >>$L 2>&1
    mkdir -p /tmp/cmdt && unzip -q -o /tmp/c.zip -d /tmp/cmdt >>$L 2>&1
    yes | /tmp/cmdt/cmdline-tools/bin/sdkmanager --sdk_root=/tmp/sdk --licenses >>$L 2>&1
    /tmp/cmdt/cmdline-tools/bin/sdkmanager --sdk_root=/tmp/sdk "platforms;android-35" "build-tools;35.0.0" >>$L 2>&1
  fi
}

fetch_src() {
  rm -rf /tmp/w && mkdir -p /tmp/w && cd /tmp/w
  curl -sSL -H "Authorization: token $T" "https://api.github.com/repos/$SRC/tarball/work/479-next" -o /tmp/s.tgz >>$L 2>&1
  tar xzf /tmp/s.tgz --strip-components=1 >>$L 2>&1
  echo "sdk.dir=/tmp/sdk" > local.properties
}

ship_log() {
  local R=/tmp/report; rm -rf $R; mkdir -p $R
  cp $L $R/build.log 2>/dev/null
  cp /tmp/w/app/build/test-results/testReleaseUnitTest/*.xml $R/ 2>/dev/null
cp /tmp/w/ads/build/test-results/testDebugUnitTest/*.xml $R/ 2>/dev/null
echo "ADS_RC=$ADS_RC" >> $R/ads.txt 2>/dev/null
  grep -A8 " FAILED$" $L > $R/failures.txt 2>/dev/null
  (cd $R && zip -q -r /tmp/report.zip .)
  local TAG="diag-$(date -u +%Y%m%d-%H%M)"
  local REL; REL=$(api -X POST -d "{\"tag_name\":\"$TAG\",\"name\":\"$TAG\",\"body\":\"diag\",\"prerelease\":true}" "https://api.github.com/repos/$REPO/releases")
  local UP; UP=$(echo "$REL" | python3 -c 'import sys,json;print(json.load(sys.stdin).get("upload_url","").split("{")[0])' 2>/dev/null)
  UPCODE="$(curl -sS -X POST -H "Authorization: token $T" -H 'Content-Type: application/zip' --data-binary @/tmp/report.zip "$UP?name=report.zip" -o /tmp/a.json -w '%{http_code}')"
  echo "report.zip http=$UPCODE" | tee -a $L
  if [ "$UPCODE" != "201" ]; then echo "UPLOAD: FAIL http=$UPCODE" | tee -a $L; exit 1; fi
}

if [ "$MODE" = "prime" ]; then
  ensure_release
  setup_jdk_sdk
  # The cache carries the JDK too: the adoptium download is the one external dependency a run can die on.
  step "tar sdk"; tar czf /tmp/cache-sdk.tgz -C /tmp sdk jdk 2>>$L; step "sdk tar $(stat -c%s /tmp/cache-sdk.tgz)"
  upload /tmp/cache-sdk.tgz cache-sdk.tgz
  step "prime done"; echo "PRIME: OK" | tee -a $L; exit 0
fi

if [ "$MODE" = "build" ]; then
  ensure_release
  download cache-sdk.tgz /tmp/cache-sdk.tgz || { echo "BUILD: NO_SDK_CACHE" | tee -a $L; ship_log; exit 3; }
  tar xzf /tmp/cache-sdk.tgz -C /tmp >>$L 2>&1
  export JAVA_HOME=/tmp/jdk; export PATH=$JAVA_HOME/bin:$PATH
  step "restored sdk $(date -u +%H:%M:%S)"
  fetch_src
  step "compile"
  ./gradlew :app:compileReleaseUnitTestKotlin -PnoMinify --no-daemon --console=plain -g /tmp/.gradle >>$L 2>&1
  RC=$?; step "compile_rc=$RC"
  [ "$RC" -ne 0 ] && { echo "COMPILE: FAIL" | tee -a $L; ship_log; exit 1; }
  echo "COMPILE: PASS" | tee -a $L
  step "tar build cache"
  tar czf /tmp/cache-build.tgz --exclude='*/build/test-results' --exclude='*/build/reports' -C /tmp .gradle w/app/build 2>>$L
  step "build tar $(stat -c%s /tmp/cache-build.tgz 2>/dev/null || echo 0)"
  upload /tmp/cache-build.tgz cache-build.tgz
  echo "BUILD: OK" | tee -a $L
  ship_log
  exit 0
fi

# ---- shard mode -------------------------------------------------------------------
step "restore"
if ! download cache-sdk.tgz /tmp/cache-sdk.tgz; then echo "SHARD: NO_CACHE" | tee -a $L; ship_log; exit 3; fi
tar xzf /tmp/cache-sdk.tgz -C /tmp >>$L 2>&1
export JAVA_HOME=$(ls -d /tmp/jdk-17* 2>/dev/null | head -1)
if [ -z "${JAVA_HOME:-}" ] || [ ! -x "$JAVA_HOME/bin/java" ]; then
  step "jdk"; ensure_jdk || { echo "SHARD: JDK_FAIL" | tee -a $L; ship_log; exit 3; }; step "jdk $JAVA_HOME"
fi
export PATH=$JAVA_HOME/bin:$PATH
step "restored $(date -u +%H:%M:%S)"
fetch_src
step "source $(curl -sS -H "Authorization: token $T" https://api.github.com/repos/$SRC/branches/work/479-next | python3 -c 'import sys,json;print(json.load(sys.stdin)["commit"]["sha"][:7])')"
HAVE_BUILD_CACHE=0
if download cache-build.tgz /tmp/cache-build.tgz; then
  tar xzf /tmp/cache-build.tgz -C /tmp >>$L 2>&1 && HAVE_BUILD_CACHE=1
fi
step "build cache: $HAVE_BUILD_CACHE"
FILTER=$(PART="$PART" SLICE="$SLICE" python3 - "$SHARD" <<'PY'
import sys, os, glob, hashlib
n = int(sys.argv[1]); total = int(os.environ.get('SHARDS', '5'))
# The filter needs the fully qualified name. A bare basename matched nothing for every class in a
# subpackage (audio/, content/, util/, extra/, ...): 82 classes / 467 tests never ran in any shard.
ROOT = '/tmp/w/app/src/test/java/'
classes = sorted({p[len(ROOT):-3].replace('/', '.') for p in glob.glob(ROOT + '**/*Test.kt', recursive=True)})
buckets = [[] for _ in range(total)]
for c in classes:
    buckets[int(hashlib.md5(c.encode()).hexdigest(), 16) % total].append(c)
mine = buckets[n]
sl = os.environ.get('SLICE', '') or ''
if sl and '-' in sl:
    # A bisect slice, 1-based and inclusive, over the shard's own class list: used to find the one
    # class that never returns without re-running the whole shard each time.
    a, b = sl.split('-', 1)
    mine = mine[max(0, int(a) - 1):int(b)]
    print('SLICE=%s of %d' % (sl, len(mine)), file=sys.stderr)
part = int(os.environ.get('PART', '0') or 0)
if part in (1, 2) and len(mine) > 1:
    # A shard that runs longer than a browser session is split in two: same classes, same total,
    # just two runs that each finish before the session is released for being idle.
    half = len(mine) // 2
    mine = mine[:half] if part == 1 else mine[half:]
    print('PART=%d of %d' % (part, len(mine)), file=sys.stderr)
print(' '.join('--tests ' + c for c in mine))
print('SHARD_CLASSES=%d' % len(mine), file=sys.stderr)
PY
)
if [ -n "$ONLYONE" ]; then
  # `only` may name more than one class, comma separated, so a diagnostic run can put a class next to the class that
  # runs before it in a shard and reproduce an order-dependent failure.
  FILTER=""
  for c in $(echo "$ONLYONE" | tr ',' ' '); do
    case "$c" in *.*) FILTER="$FILTER --tests $c";; *) FILTER="$FILTER --tests com.aladdinadv.wird.$c";; esac
  done
  echo "ONLY: $ONLYONE" | tee -a $L
fi
echo "SHARD: $SHARD of ${SHARDS:-5} — $(echo $FILTER | wc -w) filters" | tee -a $L
step "compile"
./gradlew :app:compileReleaseUnitTestKotlin -PnoMinify --no-daemon --console=plain -g /tmp/.gradle >>$L 2>&1
RC=$?; step "compile_rc=$RC"
[ "$RC" -ne 0 ] && { echo "COMPILE: FAIL" | tee -a $L; exit 1; }
echo "COMPILE: PASS" | tee -a $L
if [ "$HAVE_BUILD_CACHE" = "0" ]; then
  step "tar build cache"
  tar czf /tmp/cache-build.tgz --exclude='*/build/test-results' --exclude='*/build/reports' -C /tmp .gradle w/app/build 2>>$L
  step "build tar $(stat -c%s /tmp/cache-build.tgz 2>/dev/null || echo 0)"
  upload /tmp/cache-build.tgz cache-build.tgz
fi
step "tests"
# shellcheck disable=SC2086
# A restored build cache can leave another shard's XMLs in test-results; the count below globs that directory, so
# it must start empty or the number belongs to a different shard.
rm -rf /tmp/w/app/build/test-results /tmp/w/app/build/reports
RC=0
# سقف زمني للرن كله: كلاس بيهنج ما يصحّ يوقف الشارد ويعطّل كل اللي بعده. لما السقف يضرب،
# السطر اللي بعده بيطبع اسم الكلاس اللي مالوش XML — يعني اللي علّق.
TEST_TIMEOUT=${TEST_TIMEOUT:-${REQ_TIMEOUT:-600}}
if [ -n "$ONLYONE" ]; then
  # A hung class prints nothing, so a TIMEOUT line alone never names the blocking frame. Run the single class in the
  # background and dump the Gradle test worker's threads while it hangs.
  # The dump runs in a subshell of its own so the test command below stays in the foreground and carries its own
  # exit code on the line itself: the publish gate refuses a test command whose rc is not handled where it runs.
  (
    sleep 150
    DUMPED=0
    PIDS=$("$JAVA_HOME/bin/jps" -l 2>/dev/null | awk '/GradleWorkerMain/{print $1}')
    [ -z "$PIDS" ] && PIDS=$(pgrep -f GradleWorkerMain 2>/dev/null)
    for p in $PIDS; do
      echo "DUMP: worker $p" | tee -a $L
      "$JAVA_HOME/bin/jstack" "$p" >>$L 2>&1 && DUMPED=1
    done
    [ "$DUMPED" = "0" ] && echo "DUMP: no test worker process found" | tee -a $L
  ) &
  DUMPER=$!
  timeout -s KILL "$TEST_TIMEOUT" ./gradlew :app:testReleaseUnitTest --rerun -PnoMinify --no-daemon --console=plain -g /tmp/.gradle $FORKARG $FILTER >>$L 2>&1 || { RC=$?; }
  wait $DUMPER 2>/dev/null || true
else
  timeout -s KILL "$TEST_TIMEOUT" ./gradlew :app:testReleaseUnitTest --rerun -PnoMinify --no-daemon --console=plain -g /tmp/.gradle $FORKARG $FILTER >>$L 2>&1 || { RC=$?; }
fi
if [ "$RC" = "137" ] || [ "$RC" = "124" ]; then
  echo "TESTS: TIMEOUT after ${TEST_TIMEOUT}s - the classes below never wrote a result; the first one hung" | tee -a $L
  for c in $(echo $FILTER | tr ' ' '\n' | grep -v '^--tests$'); do
    [ -f "/tmp/w/app/build/test-results/testReleaseUnitTest/TEST-$c.xml" ] || echo "HANGING: $c" | tee -a $L
  done
fi
RC=${RC:-0}
# The build cache carries app/build with it, so a restored cache can let Gradle answer :app:testReleaseUnitTest
# FROM-CACHE - a real number from an older run. That is not a run, so it stops here instead of printing one.
if grep -qE ":app:testReleaseUnitTest (FROM-CACHE|UP-TO-DATE)" $L; then
  echo "TESTS: NOT RUN - the test task was served from cache, the number would be stale" | tee -a $L
  exit 1
fi
ADS_RC=0
if [ "$SHARD" = "0" ]; then
  step "ads tests"
  ./gradlew :ads:testDebugUnitTest --rerun -PnoMinify --no-daemon --console=plain -g /tmp/.gradle >>$L 2>&1 || { ADS_RC=$?; }
  ADS_RC=${ADS_RC:-0}
  [ "$ADS_RC" -ne 0 ] && RC=1
fi
COUNTS=$(SHARD="$SHARD" python3 -c "
import glob,re,os
t=f=0
dirs=['/tmp/w/app/build/test-results/testReleaseUnitTest']
if os.environ.get('SHARD')=='0': dirs.append('/tmp/w/ads/build/test-results/testDebugUnitTest')
for d in dirs:
  for p in glob.glob(d+'/*.xml'):
    s=open(p,encoding='utf-8',errors='replace').read(4000)
    m=re.search(r'<testsuite[^>]*tests=\"(\d+)\".*?failures=\"(\d+)\".*?errors=\"(\d+)\"', s, re.S)
    if m: t+=int(m.group(1)); f+=int(m.group(2))+int(m.group(3))
print(t, f)" 2>/dev/null)
set -- ${COUNTS:-0 0}
echo "SHARD: $SHARD tests=$1 failed=$2 rc=$RC" | tee -a $L
echo "$1 tests completed, $2 failed" | tee -a $L
# ship the shard result
R=/tmp/report; rm -rf $R; mkdir -p $R
cp /tmp/w/app/build/test-results/testReleaseUnitTest/*.xml $R/ 2>/dev/null
cp /tmp/w/ads/build/test-results/testDebugUnitTest/*.xml $R/ 2>/dev/null
echo "ADS_RC=$ADS_RC" >> $R/ads.txt 2>/dev/null
cp $L $R/build.log 2>/dev/null
grep -A8 " FAILED$" $L > $R/failures.txt 2>/dev/null
(cd $R && zip -q -r /tmp/report.zip .)
TAG="shard-$SHARD-$(date -u +%Y%m%d-%H%M)"
REL=$(api -X POST -d "{\"tag_name\":\"$TAG\",\"name\":\"$TAG\",\"body\":\"shard $SHARD\",\"prerelease\":true}" "https://api.github.com/repos/$REPO/releases")
UP=$(echo "$REL" | python3 -c 'import sys,json;print(json.load(sys.stdin).get("upload_url","").split("{")[0])')
UPCODE="$(curl -sS -X POST -H "Authorization: token $T" -H 'Content-Type: application/zip' --data-binary @/tmp/report.zip "$UP?name=report.zip" -o /tmp/a.json -w '%{http_code}')"
echo "report.zip http=$UPCODE" | tee -a $L
if [ "$UPCODE" != "201" ]; then echo "UPLOAD: FAIL http=$UPCODE" | tee -a $L; exit 1; fi
step "done"; exit $RC
