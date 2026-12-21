#!/bin/bash
cd /tmp
L=/tmp/run.log
: > $L
say(){ echo "$@" | tee -a $L; }
up(){ # up <tag> <file> <name> <ctype>
  REL=$(curl -sS -X POST -H "Authorization: token $T" -H 'Accept: application/vnd.github+json' \
    -d "{\"tag_name\":\"$1\",\"name\":\"$1\",\"body\":\"temporary\",\"prerelease\":true}" \
    https://api.github.com/repos/AbdoAlaa2025/wird-releases/releases)
  UP=$(echo "$REL" | python3 -c 'import sys,json;print(json.load(sys.stdin)["upload_url"].split("{")[0])' 2>/dev/null)
  [ -z "$UP" ] && { say "upload url failed for $1"; return 1; }
  curl -sS -X POST -H "Authorization: token $T" -H "Content-Type: $4" \
    --data-binary @"$2" "$UP?name=$3" -o /dev/null -w "UPLOAD $3 %{http_code}\n" | tee -a $L
}
export JAVA_HOME=$(ls -d /tmp/jdk-17* | head -1)
export PATH=$JAVA_HOME/bin:$PATH
if [ ! -x /tmp/sdk/build-tools/35.0.0/aapt2 ]; then
  say "sdk missing"
  curl -sSL -o /tmp/c.zip https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip
  unzip -q -o /tmp/c.zip -d /tmp/cmdt
  yes | /tmp/cmdt/cmdline-tools/bin/sdkmanager --sdk_root=/tmp/sdk --licenses >/dev/null 2>&1
  /tmp/cmdt/cmdline-tools/bin/sdkmanager --sdk_root=/tmp/sdk "platforms;android-35" "build-tools;35.0.0" >>$L 2>&1
fi
say "=== 512: fetch source"
rm -rf /tmp/w && mkdir -p /tmp/w && cd /tmp/w
curl -sSL -H "Authorization: token $T" https://api.github.com/repos/AbdoAlaa2025/wird-android/tarball/work/479-next -o /tmp/s.tar.gz
tar xzf /tmp/s.tar.gz --strip-components=1
echo "sdk.dir=/tmp/sdk" > local.properties
say "=== 512: compile"
./gradlew :app:compileReleaseKotlin -PnoMinify --no-daemon --console=plain -g /tmp/.gradle >>$L 2>&1
RC=$?; say "compile rc=$RC"; [ "$RC" -eq 0 ] || { say "STOP: compile failed"; exit 1; }
say "=== 512: tests"
./gradlew :app:testReleaseUnitTest -PnoMinify --no-daemon --console=plain -g /tmp/.gradle >>$L 2>&1 || exit 1
RC=$?; say "tests rc=$RC"; [ "$RC" -eq 0 ] || { say "STOP: tests failed"; exit 1; }
say "=== 512: apk"
./gradlew :app:assembleRelease -PnoMinify --no-daemon --console=plain -g /tmp/.gradle >>$L 2>&1
A=/tmp/w/app/build/outputs/apk/release/app-release-unsigned.apk
if [ -f "$A" ]; then
  say "APK $(stat -c%s $A)"
  /tmp/sdk/build-tools/35.0.0/aapt2 dump badging "$A" 2>/dev/null | head -1 | tee -a $L
  say "ogg $(unzip -l $A | grep -c 'assets/readingschool/audio/.*\.ogg')"
  say "tafsir_in_apk $(unzip -l $A | grep -c 'assets/tafsir/.*\.txt\.gz')"
  up tmp-apk-512 "$A" app-512-unsigned.apk application/octet-stream
else
  say "NO APK"
fi
say "=== 511 check"
rm -rf /tmp/w511 && mkdir -p /tmp/w511 && cd /tmp/w511
curl -sSL -H "Authorization: token $T" https://api.github.com/repos/AbdoAlaa2025/wird-android/tarball/5002ef2 -o /tmp/s511.tar.gz
tar xzf /tmp/s511.tar.gz --strip-components=1
echo "sdk.dir=/tmp/sdk" > local.properties
./gradlew :app:testReleaseUnitTest --tests "com.aladdinadv.wird.DesignAShotsTest" --tests "com.aladdinadv.wird.GalleryPinTest" -PnoMinify --no-daemon --console=plain -g /tmp/.gradle >>$L 2>&1 || exit 1
RC=$?; say "check511 rc=$RC"; [ "$RC" -eq 0 ] || { say "STOP: check511 failed"; exit 1; }
up tmp-chk-511 /tmp/run.log run.log text/plain
up tmp-run-log /tmp/run.log run.log text/plain
say ALL_DONE
