#!/bin/bash
# WIRD build on a throwaway VM. Every step is written to build-state.txt and pushed to the
# releases repo, so the state survives the browser session dropping (the VM does not).
set -u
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
step "compile_rc=$?"
step "tests"
./gradlew :app:testReleaseUnitTest -PnoMinify --no-daemon --console=plain -g /tmp/.gradle >>$L 2>&1
step "tests_rc=$?"
step "assemble"
./gradlew :app:assembleRelease -PnoMinify --no-daemon --console=plain -g /tmp/.gradle -x lintVitalAnalyzeRelease >>$L 2>&1
step "assemble_rc=$?"
A=/tmp/w/app/build/outputs/apk/release/app-release-unsigned.apk
if [ -f "$A" ]; then
  step "apk $(stat -c%s $A) bytes"
  TAG="tmp-apk-$(date -u +%H%M)"
  REL=$(curl -sS -X POST -H "Authorization: token $T" -H 'Accept: application/vnd.github+json' -d "{\"tag_name\":\"$TAG\",\"name\":\"$TAG\",\"body\":\"unsigned\",\"prerelease\":true}" https://api.github.com/repos/AbdoAlaa2025/wird-releases/releases)
  UP=$(echo "$REL" | python3 -c 'import sys,json;print(json.load(sys.stdin)["upload_url"].split("{")[0])')
  curl -sS -X POST -H "Authorization: token $T" -H 'Content-Type: application/octet-stream' --data-binary @"$A" "$UP?name=wird-512-unsigned.apk" -o /tmp/a.json -w "upload %{http_code}\n" | tee -a $L
  step "uploaded $TAG"
else
  step "no apk"
fi
step "done"
