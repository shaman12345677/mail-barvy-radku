#!/usr/bin/env python3
"""Bezpečné rozbalení zipu: zip-slip blokovaný; symlinky jen s cílem uvnitř dest."""
from __future__ import annotations

import os
import sys
import zipfile


def main() -> int:
    if len(sys.argv) != 3:
        print("Usage: safe-unzip.py <zip> <dest_dir>", file=sys.stderr)
        return 2
    src, dest = sys.argv[1], sys.argv[2]
    os.makedirs(dest, exist_ok=True)
    root = os.path.realpath(dest)

    def safe_join(base: str, name: str) -> tuple[str, list[str]]:
        name = name.replace("\\", "/")
        parts = [p for p in name.split("/") if p not in ("", ".")]
        if name.startswith("/") or any(p == ".." for p in parts):
            raise SystemExit("unsafe path: " + name)
        joined = os.path.realpath(os.path.join(base, *parts)) if parts else os.path.realpath(base)
        if not (joined == root or joined.startswith(root + os.sep)):
            raise SystemExit("escape: " + name)
        return joined, parts

    with zipfile.ZipFile(src) as zf:
        for info in zf.infolist():
            name = info.filename.replace("\\", "/")
            safe_join(dest, name)
            mode = (info.external_attr >> 16) & 0o170000
            if mode == 0o120000:
                link = zf.read(info).decode("utf-8", "surrogateescape")
                if link.startswith("/") or link.startswith("\\") or any(
                    p == ".." for p in link.replace("\\", "/").split("/")
                ):
                    raise SystemExit("symlink escape: " + name + " -> " + link)
                parent_parts = [p for p in name.split("/") if p not in ("", ".")][:-1]
                parent = os.path.join(dest, *parent_parts) if parent_parts else dest
                resolved = os.path.realpath(os.path.join(parent, link))
                if not (resolved == root or resolved.startswith(root + os.sep)):
                    raise SystemExit("symlink escape: " + name + " -> " + link)

        files: list[zipfile.ZipInfo] = []
        links: list[zipfile.ZipInfo] = []
        for info in zf.infolist():
            mode = (info.external_attr >> 16) & 0o170000
            if mode == 0o120000:
                links.append(info)
            else:
                files.append(info)

        for info in files:
            name = info.filename.replace("\\", "/")
            target, _parts = safe_join(dest, name)
            if info.is_dir() or name.endswith("/"):
                os.makedirs(target, exist_ok=True)
                continue
            os.makedirs(os.path.dirname(target), exist_ok=True)
            with zf.open(info, "r") as src_f, open(target, "wb") as out_f:
                out_f.write(src_f.read())
            mode = (info.external_attr >> 16) & 0o777
            if mode:
                try:
                    os.chmod(target, mode)
                except OSError:
                    pass

        for info in links:
            name = info.filename.replace("\\", "/")
            link = zf.read(info).decode("utf-8", "surrogateescape")
            parts = [p for p in name.split("/") if p not in ("", ".")]
            parent = os.path.join(dest, *parts[:-1]) if len(parts) > 1 else dest
            os.makedirs(parent, exist_ok=True)
            dest_link = os.path.join(parent, parts[-1])
            if os.path.lexists(dest_link):
                os.unlink(dest_link)
            os.symlink(link, dest_link)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())