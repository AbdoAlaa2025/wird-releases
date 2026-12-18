set -e
cd /tmp/w
A=app/build/outputs/apk/release/app-release-unsigned.apk
echo "APK $A $(stat -c%s $A)"
echo "ogg inside: $(unzip -l $A | grep -c '\.ogg')"
echo "wav inside: $(unzip -l $A | grep -c '\.wav')"
echo "webp inside: $(unzip -l $A | grep -c '\.webp')"
REL=$(curl -sS -X POST -H "Authorization: token $T" -H 'Accept: application/vnd.github+json' \
  -d '{"tag_name":"tmp-apk-511","name":"tmp-apk-511","body":"temporary unsigned apk for signing"}' \
  https://api.github.com/repos/AbdoAlaa2025/wird-releases/releases)
UP=$(echo "$REL" | python3 -c 'import sys,json;print(json.load(sys.stdin)["upload_url"].split("{")[0])')
curl -sS -X POST -H "Authorization: token $T" -H 'Content-Type: application/octet-stream' \
  --data-binary @$A "$UP?name=app-unsigned.apk" -o /tmp/asset.json -w 'UPLOAD_HTTP %{http_code}\n'
echo DONE_UPLOAD
