#!/usr/bin/env python3
"""The download button must serve the APK the manifest describes.

The button is the fixed path /wird.apk on the Pages site. Cloudflare Pages takes the FIRST matching
rule in _redirects, and ten /wird.apk lines had piled up over the releases, so the button kept
serving 0.47.55 (189,475,464 bytes) while version.json and the newest release were 0.47.63
(162,940,400 bytes). A user pressing the button got a different build than the app was told to
download.

This check follows the button and compares the landing asset and its size with version.json. Exit 1
when they disagree. Run it after every publish.
"""
import json, sys, urllib.error, urllib.request

SITE = "https://wird-download.pages.dev"


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a, **k):
        return None


UA = {"User-Agent": "wird-download-check/1"}  # Cloudflare answers a bare urllib agent with 403


def get(url, method="GET"):
    return urllib.request.urlopen(urllib.request.Request(url, headers=UA, method=method), timeout=60)


def head(url):
    return get(url, "HEAD")


def main():
    manifest = json.load(get(SITE + "/version.json"))
    opener = urllib.request.build_opener(NoRedirect)
    opener.addheaders = list(UA.items())
    try:
        opener.open(SITE + "/wird.apk", timeout=30)
        print("FAIL: /wird.apk did not redirect at all")
        return 1
    except urllib.error.HTTPError as e:
        if e.code not in (301, 302, 307, 308):
            print("FAIL: /wird.apk answered %s" % e.code)
            return 1
        location = e.headers.get("Location", "")
    want = manifest.get("apk", "")
    if location.rstrip("/") != want.rstrip("/"):
        print("FAIL: the button goes to\n  %s\nbut version.json says\n  %s" % (location, want))
        return 1
    size = head(location).headers.get("Content-Length")
    if size is not None and int(size) != int(manifest["size"]):
        print("FAIL: the button serves %s bytes, version.json says %s" % (size, manifest["size"]))
        return 1
    print("OK: /wird.apk -> %s (%s bytes, sha %s...)" % (want, manifest["size"], manifest["sha256"][:12]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
