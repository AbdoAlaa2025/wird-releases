set -e
cd /tmp
echo "[1] jdk"
curl -sSL -o j.tgz https://api.adoptium.net/v3/binary/latest/17/ga/linux/x64/jdk/hotspot/normal/eclipse
tar xzf j.tgz
export JAVA_HOME=$(ls -d /tmp/jdk-17* | head -1)
export PATH=$JAVA_HOME/bin:$PATH
echo "[2] cmdline-tools"
curl -sSL -o c.zip https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip
unzip -q -o c.zip -d /tmp/cmdt
echo "[3] licenses"
yes | /tmp/cmdt/cmdline-tools/bin/sdkmanager --sdk_root=/tmp/sdk --licenses > /dev/null 2>&1 || true
echo "[4] sdk"
/tmp/cmdt/cmdline-tools/bin/sdkmanager --sdk_root=/tmp/sdk "platforms;android-35" "build-tools;35.0.0" > /tmp/sdk.log 2>&1
echo "[5] source"
mkdir -p /tmp/w && cd /tmp/w
curl -sSL -H "Authorization: token $T" https://api.github.com/repos/AbdoAlaa2025/wird-android/tarball/work/479-next -o /tmp/src.tar.gz
tar xzf /tmp/src.tar.gz --strip-components=1
echo "sdk.dir=/tmp/sdk" > local.properties
echo "[6] compile only (fast fail)"
./gradlew :app:compileReleaseKotlin -PnoMinify --no-daemon --console=plain -g /tmp/.gradle
echo "[7] tests + apk"
./gradlew :app:testReleaseUnitTest :app:assembleRelease -PnoMinify --no-daemon --console=plain -g /tmp/.gradle
echo BUILD_DONE
A=/tmp/w/app/build/outputs/apk/release/app-release-unsigned.apk
echo "APK $(stat -c%s $A) bytes"
echo "[8] upload (no browser needed)"
TAG="tmp-apk-$(date +%H%M)"
REL=$(curl -sS -X POST -H "Authorization: token $T" -H 'Accept: application/vnd.github+json' \
  -d "{\"tag_name\":\"$TAG\",\"name\":\"$TAG\",\"body\":\"temporary unsigned apk for signing\",\"prerelease\":true}" \
  https://api.github.com/repos/AbdoAlaa2025/wird-releases/releases)
UP=$(echo "$REL" | python3 -c 'import sys,json;print(json.load(sys.stdin)["upload_url"].split("{")[0])')
curl -sS -X POST -H "Authorization: token $T" -H 'Content-Type: application/octet-stream' \
  --data-binary @$A "$UP?name=app-unsigned.apk" -o /tmp/asset.json -w 'UPLOAD_HTTP %{http_code}\n'
echo "URL $(python3 -c 'import json;print(json.load(open("/tmp/asset.json"))["browser_download_url"])')"
echo UPLOAD_DONE
