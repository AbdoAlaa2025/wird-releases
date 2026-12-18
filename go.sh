#!/bin/bash
cd /tmp
echo "=== build state ==="
grep -c BUILD_DONE b.log 2>/dev/null || echo "no BUILD_DONE"
tail -4 b.log 2>/dev/null
A=/tmp/w/app/build/outputs/apk/release/app-release-unsigned.apk
if [ ! -f "$A" ]; then echo "NO APK YET"; exit 0; fi
echo "=== apk ==="
ls -la "$A"
A2=/tmp/sdk/build-tools/35.0.0/aapt2
if [ -x "$A2" ]; then "$A2" dump badging "$A" 2>/dev/null | head -1; fi
echo "ogg: $(unzip -l $A | grep -c 'assets/readingschool/audio/.*\.ogg')"
echo "wav: $(unzip -l $A | grep -c 'assets/readingschool/audio/.*\.wav')"
echo "tafsir-in-apk: $(unzip -l $A | grep -c 'assets/tafsir/.*\.txt\.gz')"
echo "=== upload ==="
REL=$(curl -sS -X POST -H "Authorization: token $T" -H 'Accept: application/vnd.github+json' \
  -d '{"tag_name":"tmp-apk-512","name":"tmp-apk-512","body":"temporary unsigned apk for signing","prerelease":true}' \
  https://api.github.com/repos/AbdoAlaa2025/wird-releases/releases)
UP=$(echo "$REL" | python3 -c 'import sys,json;print(json.load(sys.stdin)["upload_url"].split("{")[0])')
curl -sS -X POST -H "Authorization: token $T" -H 'Content-Type: application/octet-stream' \
  --data-binary @$A "$UP?name=app-512-unsigned.apk" -o /tmp/asset.json -w 'UPLOAD_HTTP %{http_code}\n'
echo "URL $(python3 -c 'import json;print(json.load(open("/tmp/asset.json"))["browser_download_url"])')"
echo GO_DONE
