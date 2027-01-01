#!/bin/bash
# pipefail: من غيره كود الخروج بيبقى بتاع tail، وفشل gradle بيتبلع والسكربت بيرجع نجاح.
set -o pipefail
cd /tmp
export JAVA_HOME=$(ls -d /tmp/jdk-17* | head -1)
export PATH=$JAVA_HOME/bin:$PATH
rm -rf /tmp/w511 && mkdir -p /tmp/w511 && cd /tmp/w511
curl -sSL -H "Authorization: token $T" https://api.github.com/repos/AbdoAlaa2025/wird-android/tarball/5002ef2 -o /tmp/src511.tar.gz
tar xzf /tmp/src511.tar.gz --strip-components=1
echo "sdk.dir=/tmp/sdk" > local.properties
{
  echo "=== commit ==="
  echo "5002ef2 (511)"
  ./gradlew :app:testReleaseUnitTest --tests "com.aladdinadv.wird.DesignAShotsTest" --tests "com.aladdinadv.wird.GalleryPinTest" \
    -PnoMinify --no-daemon --console=plain -g /tmp/.gradle 2>&1 | tail -40 || exit 1
} > /tmp/chk.log 2>&1
echo "CHK_DONE"
REL=$(curl -sS -X POST -H "Authorization: token $T" -H 'Accept: application/vnd.github+json' \
  -d '{"tag_name":"tmp-chk-511","name":"tmp-chk-511","body":"test check on 511","prerelease":true}' \
  https://api.github.com/repos/AbdoAlaa2025/wird-releases/releases)
UP=$(echo "$REL" | python3 -c 'import sys,json;print(json.load(sys.stdin)["upload_url"].split("{")[0])')
curl -sS -X POST -H "Authorization: token $T" -H 'Content-Type: text/plain' \
  --data-binary @/tmp/chk.log "$UP?name=chk.log" -o /dev/null -w 'UPLOAD %{http_code}\n'
echo CHK_UPLOADED
