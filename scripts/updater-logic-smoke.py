#!/usr/bin/env python3
"""Smoke test logiky updateru (zrcadlí Swift opravy v GitHubAnonymousReleases)."""
from __future__ import annotations

import sys
from urllib.parse import urlparse

OWNER = "shaman12345677"
REPO = "mail-barvy-radku"


def tag_from_releases_url(raw: str) -> str:
    path = urlparse(raw).path
    marker = "/releases/tag/"
    idx = path.find(marker)
    if idx < 0:
        raise ValueError(f"no tag in {raw}")
    rest = path[idx + len(marker) :]
    tag = rest.split("/")[0]
    if not tag:
        raise ValueError("empty tag")
    return tag


def assert_repo_scoped(raw: str) -> None:
    u = urlparse(raw)
    if u.scheme != "https":
        raise ValueError("not https")
    host = (u.hostname or "").lower()
    parts = [p for p in u.path.split("/") if p]
    if host == "api.github.com":
        if len(parts) >= 3 and parts[0].lower() == "repos":
            o, r = parts[1].lower(), parts[2].lower().removesuffix(".git")
            if o != OWNER.lower() or r != REPO.lower():
                raise ValueError(f"api scope mismatch: {raw}")
        return
    if host == "github.com":
        if len(parts) >= 2:
            o, r = parts[0].lower(), parts[1].lower().removesuffix(".git")
            if o != OWNER.lower() or r != REPO.lower():
                raise ValueError(f"github scope mismatch: {raw}")
        return
    if host.endswith(".githubusercontent.com"):
        return
    raise ValueError(f"host not allowed: {host}")


def simulate_latest_redirect(final_tag_url: str) -> str:
    """URLSession auto-follow: výsledek je finální URL, ne …/latest."""
    latest = f"https://github.com/{OWNER}/{REPO}/releases/latest"
    candidates = [final_tag_url, latest]
    for url in candidates:
        try:
            return tag_from_releases_url(url)
        except ValueError:
            continue
    raise ValueError("no tag from candidates")


def main() -> int:
    final = f"https://github.com/{OWNER}/{REPO}/releases/tag/v1.0.1"
    assert tag_from_releases_url(final) == "v1.0.1"
    assert simulate_latest_redirect(final) == "v1.0.1"
    try:
        tag_from_releases_url(
            f"https://github.com/{OWNER}/{REPO}/releases/latest"
        )
    except ValueError:
        pass
    else:
        print("latest URL must not yield tag without redirect", file=sys.stderr)
        return 1

    assert_repo_scoped(
        f"https://api.github.com/repos/{OWNER}/{REPO}/releases/latest"
    )
    assert_repo_scoped(
        f"https://github.com/{OWNER}/{REPO}/releases/download/v1.0.1/SHA256SUMS"
    )
    try:
        assert_repo_scoped("https://api.github.com/repos/other/evil/releases/latest")
    except ValueError:
        pass
    else:
        print("evil api repo must fail", file=sys.stderr)
        return 1

    print("updater-logic-smoke: OK")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())