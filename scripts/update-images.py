#!/usr/bin/env python3
"""Refresh images.json from upstream and report what changed.

For every tracked tag this resolves the current digest of Immich's image and the PostGIS package
version that the image's apt sources offer (by running apt inside it, so Docker is needed). It
rewrites images.json when either one moved. It also lists Immich tags newer than the tracked ones,
such as a new VectorChord or pgvector release or a new PostgreSQL major. Those need a person to
decide, so they're only reported.

Outputs, as `key=value` lines on stdout and in $GITHUB_OUTPUT when that's set:
  changed  JSON list of the tags whose digest or PostGIS version changed
  newer    JSON list of {"tracked": <tag or null>, "upstream": <newer Immich tag>}

Only the GitHub Container Registry's anonymous token flow is implemented, which is all that Immich's
images need.
"""

import json
import os
import re
import subprocess
import sys
import urllib.parse
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
IMAGES = os.path.join(ROOT, "images.json")
TAG_RE = re.compile(r"^(\d+)-vectorchord(\d+(?:\.\d+)*)-pgvector(\d+(?:\.\d+)*)$")
ACCEPT = ", ".join(
    [
        "application/vnd.oci.image.index.v1+json",
        "application/vnd.docker.distribution.manifest.list.v2+json",
        "application/vnd.oci.image.manifest.v1+json",
        "application/vnd.docker.distribution.manifest.v2+json",
    ]
)
IN_ACTIONS = os.environ.get("GITHUB_ACTIONS") == "true"


def warn(message):
    print(f"::warning::{message}" if IN_ACTIONS else f"warning: {message}", file=sys.stderr)


class Registry:
    def __init__(self, image):
        self.host, _, self.repo = image.partition("/")
        scope = urllib.parse.quote(f"repository:{self.repo}:pull", safe=":/")
        with urllib.request.urlopen(f"https://{self.host}/token?scope={scope}", timeout=30) as r:
            self.token = json.load(r)["token"]

    def _open(self, path, method="GET"):
        url = path if path.startswith("https://") else f"https://{self.host}{path}"
        headers = {"Authorization": f"Bearer {self.token}", "Accept": ACCEPT}
        return urllib.request.urlopen(urllib.request.Request(url, method=method, headers=headers), timeout=30)

    def digest(self, tag):
        with self._open(f"/v2/{self.repo}/manifests/{tag}", "HEAD") as r:
            return r.headers["Docker-Content-Digest"]

    def tags(self):
        found, path = [], f"/v2/{self.repo}/tags/list?n=1000"
        while path:
            with self._open(path) as r:
                found += json.load(r).get("tags") or []
                link = r.headers.get("Link", "")
            match = re.search(r'<([^>]+)>;\s*rel="next"', link)
            path = match.group(1) if match else None
        return found


def postgis_candidate(ref):
    """The postgresql-<major>-postgis-3 version apt would install in this image (amd64)."""
    script = 'apt-get update -qq >/dev/null && apt-cache policy "postgresql-$PG_MAJOR-postgis-3"'
    result = subprocess.run(
        ["docker", "run", "--rm", "--pull=missing", "--platform=linux/amd64", "--entrypoint", "sh", ref, "-c", script],
        check=True,
        capture_output=True,
        text=True,
    )
    match = re.search(r"^\s*Candidate:\s*(\S+)", result.stdout, re.MULTILINE)
    if not match or match.group(1) == "(none)":
        sys.exit(f"{ref}: apt offers no PostGIS package for this PostgreSQL major")
    return match.group(1)


def version_key(version):
    return tuple(int(part) for part in version.split("."))


def combo_key(tag):
    _, vchord, pgvector = TAG_RE.match(tag).groups()
    return version_key(vchord), version_key(pgvector)


def newer_upstream(tracked, upstream_tags):
    """Immich tags that are newer than the tracked ones, at most one per major."""
    upstream = [t for t in upstream_tags if TAG_RE.match(t)]
    tracked_majors = {int(TAG_RE.match(t).group(1)): t for t in tracked}
    newest_per_major = {}
    for tag in upstream:
        major = int(TAG_RE.match(tag).group(1))
        if major not in newest_per_major or combo_key(tag) > combo_key(newest_per_major[major]):
            newest_per_major[major] = tag
    found = []
    for major, tag in sorted(newest_per_major.items()):
        if major in tracked_majors:
            if combo_key(tag) > combo_key(tracked_majors[major]):
                found.append({"tracked": tracked_majors[major], "upstream": tag})
        elif major > max(tracked_majors):
            found.append({"tracked": None, "upstream": tag})
    return found


def main():
    with open(IMAGES, encoding="utf-8") as f:
        data = json.load(f)
    registry = Registry(data["base"])

    changed = []
    for image in data["images"]:
        tag = image["tag"]
        if not TAG_RE.match(tag):
            sys.exit(f"images.json: unexpected tag format {tag!r}")
        digest = registry.digest(tag)
        for alias in image.get("aliases", []):
            if registry.digest(alias) != digest:
                warn(f"Immich's {alias} no longer points at the same image as {tag}; check which tag it follows now")
        postgis = postgis_candidate(f"{data['base']}:{tag}@{digest}")
        if (digest, postgis) != (image.get("base_digest"), image.get("postgis")):
            print(f"{tag}: base {image.get('base_digest') or '-'} -> {digest}", file=sys.stderr)
            print(f"{tag}: postgis {image.get('postgis') or '-'} -> {postgis}", file=sys.stderr)
            image["base_digest"], image["postgis"] = digest, postgis
            changed.append(tag)

    newer = newer_upstream([i["tag"] for i in data["images"]], registry.tags())
    for item in newer:
        warn(f"Immich publishes {item['upstream']} (tracking: {item['tracked'] or 'nothing for that major'})")

    if changed:
        with open(IMAGES, "w", encoding="utf-8") as f:
            json.dump(data, f, indent=2)
            f.write("\n")

    outputs = {"changed": json.dumps(changed), "newer": json.dumps(newer)}
    for key, value in outputs.items():
        print(f"{key}={value}")
    if "GITHUB_OUTPUT" in os.environ:
        with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as f:
            for key, value in outputs.items():
                f.write(f"{key}={value}\n")


if __name__ == "__main__":
    main()
