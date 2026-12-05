"""Verify the two independent R4 GitHub release tags before advertising an update."""
import hashlib
import json
import re
import urllib.parse
import urllib.request

REPO = "haohongfei2001-png/nearpane"
WEB = "https://github.com/" + REPO
API = "https://api.github.com/repos/" + REPO
HOSTS = {"github.com", "release-assets.githubusercontent.com", "objects.githubusercontent.com"}


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


class DistributionRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, url):
        dest = urllib.parse.urlsplit(url)
        require(dest.scheme == "https" and dest.hostname in HOSTS and not dest.username and not dest.password,
                "Release download redirected outside public GitHub distribution")
        return super().redirect_request(req, fp, code, msg, headers, url)


def open_public(url):
    return urllib.request.build_opener(DistributionRedirect).open(
        urllib.request.Request(url, headers={"User-Agent": "Nearpane-R4-release-verifier"}), timeout=75)


def github(path):
    with open_public(API + path) as response:
        data = response.read(2_000_001)
        require(response.status == 200 and len(data) <= 2_000_000, "Invalid public GitHub metadata response")
        return json.loads(data)


def readback(tag, source, assets, *, prerelease):
    require(re.fullmatch("[0-9a-f]{40}", source), "Missing exact frozen source SHA")
    metadata = github("/releases/tags/" + tag)
    reference = github("/git/ref/tags/" + tag)
    require(reference.get("ref") == "refs/tags/" + tag, "Unexpected public tag ref")
    obj = reference["object"]
    for _ in range(3):
        if obj.get("type") != "tag":
            break
        require(re.fullmatch("[0-9a-f]{40}", obj.get("sha", "")), "Malformed annotated public tag")
        obj = github("/git/tags/" + obj["sha"])["object"]
    require(obj.get("type") == "commit" and obj.get("sha") == source
            and metadata.get("tag_name") == tag and metadata.get("target_commitish") == source
            and metadata.get("draft") is False and metadata.get("prerelease") is prerelease
            and metadata.get("published_at") and type(metadata.get("id")) is int and metadata["id"] > 0
            and metadata.get("html_url") == WEB + "/releases/tag/" + tag, "Wrong public Release, source or tag")
    items = metadata.get("assets")
    require(isinstance(items, list) and len(items) == len(assets) and {a.get("name") for a in items} == set(assets),
            "Missing, duplicate or unexpected asset on public R4 tag")
    checked = {}
    for item in items:
        name = item["name"]
        expected = assets[name]
        url = f"{WEB}/releases/download/{tag}/{name}"
        require(item.get("state") == "uploaded" and type(item.get("id")) is int and item["id"] > 0
                and type(item.get("size")) is int and item["size"] == expected["byteCount"]
                and item.get("browser_download_url") == url
                and item.get("digest") == "sha256:" + expected["sha256"], "Changed public R4 asset identity: " + name)
        count = 0
        observed = hashlib.sha256()
        with open_public(url) as response:
            final = urllib.parse.urlsplit(response.url)
            require(response.status == 200 and final.scheme == "https" and final.hostname in HOSTS,
                    "Expected public R4 asset download")
            for chunk in iter(lambda: response.read(1024 * 1024), b""):
                count += len(chunk)
                require(count <= expected["byteCount"], "Oversized public R4 asset: " + name)
                observed.update(chunk)
        require(count == expected["byteCount"] and observed.hexdigest() == expected["sha256"],
                "Anonymous R4 asset bytes differ: " + name)
        checked[name] = {"releaseID": metadata["id"], "assetID": item["id"], "url": url,
                         "sha256": observed.hexdigest(), "byteCount": count, "anonymousReadback": "PASS"}
    return {"tag": tag, "sourceRevision": source, "releaseID": metadata["id"], "assets": checked}


def website_readback(expected_sha):
    url = "https://nearpane.com/release.json"
    with open_public(url) as response:
        raw = response.read(2_000_001)
        require(response.status == 200 and response.url == url and 0 < len(raw) <= 2_000_000
                and hashlib.sha256(raw).hexdigest() == expected_sha, "Published website manifest differs from reviewed main")
    return {"url": url, "byteCount": len(raw), "sha256": expected_sha,
            "status": json.loads(raw)["status"], "anonymousReadback": "PASS"}
