"""Owner-dispatched Google Play verification and testing-track promotion for 17001."""
import base64
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
from urllib.parse import quote

from google.auth.transport.requests import AuthorizedSession
from google.oauth2.service_account import Credentials
import requests

APP = "com.prismplural.prism"
BASE = f"https://androidpublisher.googleapis.com/androidpublisher/v3/applications/{APP}"
APK = "Prism-0.17.0+17001-android.apk"
BUNDLE_SHA = "c0942f23c1022fd81833e112502fcd684ea24731449eb722dbdb2a9def8c0844"
NOTES = "Prism 0.17.0 makes Prism Sync more reliable and gives you up to five minutes to pair a new device. We fixed a problem where devices could say “Connected” but miss changes after a signing key changed. Linking a member to PluralKit now keeps different descriptions separate. You can also type a colon and an emoji name in chat. Back up first, update without uninstalling and don’t downgrade to 0.16.0."
TARGETS = ("alpha", "beta")


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def play(path, method="GET", body=None, binary=False):
    response = session.request(method, BASE + path, json=body, timeout=120)
    if not response.ok:
        raise RuntimeError(f"Play {method} {path.split('/')[1]} failed ({response.status_code})")
    if binary:
        return response.content
    return response.json() if response.content else {}


def universal(version):
    items = [v for v in play("/generatedApks/" + version)["generatedApks"]
             if v.get("generatedUniversalApk")]
    require(len(items) == 1, "Expected exactly one universal APK")
    item = items[0]
    value = item["certificateSha256Hash"]
    if re.fullmatch(r"[a-fA-F0-9]{64}", value.replace(":", "")):
        digest = bytes.fromhex(value.replace(":", ""))
    else:
        digest = base64.b64decode(value + "=" * (-len(value) % 4), altchars=b"-_", validate=True)
    require(len(digest) == 32, "Invalid Play SHA-256 length")
    print("Play", version, "fingerprint length", len(value), "SHA-256", digest.hex())
    return digest.hex(), quote(item["generatedUniversalApk"]["downloadId"], safe="")


def verify():
    signer, key = universal("17001")
    require(signer == universal("16004")[0], "Play signing certificate changed")
    apk = Path(APK)
    apk.write_bytes(play(f"/generatedApks/17001/downloads/{key}:download?alt=media", binary=True))
    tools = max((p for p in (Path(os.environ["ANDROID_HOME"]) / "build-tools").iterdir()
                 if re.fullmatch(r"\d+\.\d+\.\d+", p.name)),
                key=lambda p: tuple(map(int, p.name.split("."))))
    certs = subprocess.check_output([tools / "apksigner", "verify", "--print-certs", apk], text=True)
    for line in certs.splitlines():
        if "certificate SHA-256 digest:" in line:
            print(line)
    actual = re.findall(r"^Signer #\d+ certificate SHA-256 digest:\s*([0-9a-fA-F]{64})$", certs, re.M)
    require([value.lower() for value in actual] == [signer],
            "APK signer does not match Play")
    package = subprocess.check_output([tools / "aapt", "dump", "badging", apk], text=True).splitlines()[0]
    require(package.startswith(f"package: name='{APP}' versionCode='17001' versionName='0.17.0'"),
            "Wrong Android package or version")
    subprocess.run([tools / "zipalign", "-c", "-P", "16", "4", apk], check=True)
    sha = hashlib.sha256(apk.read_bytes()).hexdigest()
    print("Verified", APK, sha, "Play signer", signer, flush=True)
    return {"apk": APK, "sha256": sha, "certificate": signer, "build_tools": tools.name}


def tracks(edit):
    return {t["track"]: t.get("releases", []) for t in play(edit + "/tracks")["tracks"]}


def summary(state):
    return {k: [(r["status"], sorted(r.get("versionCodes", []))) for r in v]
            for k, v in state.items() if k in (*TARGETS, "production", "internal")}


def check(state, original):
    for name in TARGETS:
        require(summary(state)[name] == [("completed", ["17001"])], "Unexpected beta version")
        require(state[name][0]["releaseNotes"] == [{"language": "en-US", "text": NOTES}],
                "Unexpected English notes")
    require({k: v for k, v in state.items() if k not in TARGETS} ==
            {k: v for k, v in original.items() if k not in TARGETS}, "Other tracks changed")


def promote(receipt):
    release = requests.get("https://api.github.com/repos/prismplural/prism-app/releases/latest",
                           timeout=30)
    release.raise_for_status()
    public = release.json()
    require(public["tag_name"] == "v0.17.0" and not public["draft"] and
            [a["digest"] for a in public["assets"] if a["name"] == APK] ==
            ["sha256:" + receipt["sha256"]], "Published APK missing or different")
    edit = "/edits/" + play("/edits", "POST", {})["id"]
    before = tracks(edit)
    receipt["before"] = summary(before)
    print("Before", receipt["before"], flush=True)
    bundles = play(edit + "/bundles").get("bundles", [])
    require([b["sha256"] for b in bundles if str(b["versionCode"]) == "17001"] == [BUNDLE_SHA],
            "Bundle digest mismatch")
    require(not before.get("production"), "Unexpected production release")
    for name in TARGETS:
        current = summary(before)[name]
        require(("completed", ["16004"]) in current and
                all(r == ("completed", ["16004"]) or
                    (name == "alpha" and r == ("draft", ["17001"])) for r in current),
                "Unexpected initial testing track")
    for name in TARGETS:
        data = {"name": "0.17.0 (17001)", "versionCodes": ["17001"], "status": "completed",
                "releaseNotes": [{"language": "en-US", "text": NOTES}]}
        play(edit + "/tracks/" + name, "PUT", {"track": name, "releases": [data]})
    play(edit + ":validate", "POST")
    check(tracks(edit), before)
    play(edit + ":commit", "POST")
    print("Play edit committed", flush=True)
    readback = "/edits/" + play("/edits", "POST", {})["id"]
    try:
        after = tracks(readback)
        receipt["after"] = summary(after)
        print("Readback", receipt["after"], flush=True)
        check(after, before)
    finally:
        play(readback, "DELETE")


if __name__ == "__main__":
    action = os.environ["OPERATION"]
    require(action in ("verify", "promote"), "Unsupported operation")
    credentials = Credentials.from_service_account_info(
        json.loads(os.environ.pop("PLAY_CREDENTIALS")),
        scopes=["https://www.googleapis.com/auth/androidpublisher"])
    session = AuthorizedSession(credentials)
    result = verify()
    output = Path("verified")
    output.mkdir()
    if action == "promote":
        promote(result)
    else:
        Path(APK).rename(output / APK)
        (output / (APK + ".sha256")).write_text(result["sha256"] + "  " + APK + "\n")
    (output / "verification.json").write_text(json.dumps(result, indent=2) + "\n")
