set -e
A=/tmp/w/app/build/outputs/apk/release/app-release-unsigned.apk
echo "APK $(stat -c%s $A) bytes"
REL=$(curl -sS -X POST -H "Authorization: token $T" -H 'Accept: application/vnd.github+json' \
  -d '{"tag_name":"tmp-apk-512","name":"tmp-apk-512","body":"temporary unsigned apk for signing","prerelease":true}' \
  https://api.github.com/repos/AbdoAlaa2025/wird-releases/releases)
UP=$(echo "$REL" | python3 -c 'import sys,json;print(json.load(sys.stdin)["upload_url"].split("{")[0])')
curl -sS -X POST -H "Authorization: token $T" -H 'Content-Type: application/octet-stream' \
  --data-binary @$A "$UP?name=app-512-unsigned.apk" -o /tmp/asset.json -w 'UPLOAD_HTTP %{http_code}\n'
echo "URL $(python3 -c 'import json;print(json.load(open("/tmp/asset.json"))["browser_download_url"])')"
echo UPLOAD_DONE
