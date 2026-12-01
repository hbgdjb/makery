#!/usr/bin/env python3
"""Fill the bundled model catalog from HuggingFace / ModelScope metadata.

The script never downloads model weights. It reads repository metadata and
writes exact file names, sizes and LFS SHA-256 values into the catalog. Run it
on a machine with access to huggingface.co or modelscope.cn:

    python tools/build_catalog.py --dry-run
    python tools/build_catalog.py

Entries whose metadata cannot be resolved keep sha256=null and are shown as
"未校验" in the app. Always re-run tools/validate_catalog.py afterwards.
"""
from __future__ import annotations

import argparse
import json
import sys
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_CATALOG = ROOT / "android" / "src" / "main" / "assets" / "model_catalog.json"
DEFAULT_SOURCES = Path(__file__).with_name("catalog_sources.json")
USER_AGENT = "DSHModelRuntimeCatalog/0.1 (+https://example.invalid)"


def fetch_json(url: str) -> dict:
    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(request, timeout=30) as response:
        return json.loads(response.read().decode("utf-8"))


def hf_metadata(repo: str, filename: str) -> tuple[int | None, str | None]:
    data = fetch_json(f"https://huggingface.co/api/models/{repo}")
    for sibling in data.get("siblings", []) or []:
        if sibling.get("rfilename") == filename:
            lfs = sibling.get("lfs") or {}
            sha = lfs.get("oid")
            size = sibling.get("size") or lfs.get("size")
            return size, sha
    return None, None


def modelscope_metadata(repo: str, filename: str) -> tuple[int | None, str | None]:
    url = (
        "https://www.modelscope.cn/api/v1/models/"
        f"{urllib.parse.quote(repo)}/repo/files?Revision=master&Recursive=true"
    )
    data = fetch_json(url)
    payload = data.get("Data") or {}
    files = payload.get("Files") or []
    for item in files:
        name = item.get("Path") or item.get("Name")
        if name == filename:
            size = item.get("Size")
            sha = item.get("Sha256") or item.get("SHA256")
            return size, sha
    return None, None


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--catalog", type=Path, default=DEFAULT_CATALOG)
    parser.add_argument("--sources", type=Path, default=DEFAULT_SOURCES)
    parser.add_argument("--offline", action="store_true", help="Only validate existing entries")
    parser.add_argument("--dry-run", action="store_true", help="Print changes, do not write")
    args = parser.parse_args()

    if not args.catalog.is_file():
        print(f"catalog not found: {args.catalog}", file=sys.stderr)
        return 2
    if not args.sources.is_file():
        print(f"sources not found: {args.sources}", file=sys.stderr)
        return 2

    catalog = json.loads(args.catalog.read_text(encoding="utf-8"))
    sources = json.loads(args.sources.read_text(encoding="utf-8"))
    by_id = {entry.get("id"): entry for entry in catalog.get("models", [])}
    shared_by_id = {
        entry.get("id"): entry for entry in catalog.get("sharedFiles", [])
    }
    changed = 0
    unresolved = 0

    for source in sources:
        model_id = source.get("id")
        repo = source.get("repo")
        filename = source.get("file")
        if not model_id or not repo or not filename:
            print(f"skip malformed source entry: {source}")
            continue
        is_shared = bool(source.get("shared"))
        if is_shared:
            target = shared_by_id.get(model_id)
            if target is None:
                print(f"skip shared {model_id}: not in catalog")
                continue
            file_index = 0
        else:
            model = by_id.get(model_id)
            if model is None:
                print(f"skip {model_id}: not in catalog")
                continue
            files = model.get("files") or []
            file_index = int(source.get("fileIndex", 0))
            if not files:
                files = [{"name": source.get("name") or filename}]
                model["files"] = files
            if file_index >= len(files):
                print(f"skip {model_id}: fileIndex {file_index} not present")
                continue
            target = files[file_index]
        if args.offline:
            continue
        size = None
        sha = None
        try:
            if source.get("host", "hf") == "modelscope":
                size, sha = modelscope_metadata(repo, filename)
            else:
                size, sha = hf_metadata(repo, filename)
        except Exception as error:  # noqa: BLE001 - network best effort
            print(f"metadata failed for {model_id}: {error}")
        if size is None:
            try:
                size, sha = modelscope_metadata(repo, filename)
            except Exception:  # noqa: BLE001
                pass
        if is_shared:
            target["fileName"] = source.get("name") or filename
        else:
            target["name"] = source.get("name") or filename
        if size:
            target["size"] = int(size)
        if sha:
            target["sha256"] = sha.lower()
        target["url"] = source.get("url") or f"https://hf-mirror.com/{repo}/resolve/main/{filename}"
        target["mirrors"] = source.get("mirrors") or [
            f"https://huggingface.co/{repo}/resolve/main/{filename}",
            f"https://www.modelscope.cn/models/{repo}/resolve/master/{filename}",
        ]
        label = f"shared:{model_id}" if is_shared else f"{model_id}[{file_index}]"
        if not sha:
            unresolved += 1
            print(f"unverified: {label} ({filename})")
        else:
            changed += 1
            print(f"updated: {label} size={size} sha256={sha[:12]}…")

    catalog["updatedAt"] = "2026-11-16"
    text = json.dumps(catalog, ensure_ascii=False, indent=2) + "\n"
    if args.dry_run:
        print(text)
    else:
        args.catalog.write_text(text, encoding="utf-8")
    print(f"done: {changed} verified, {unresolved} unverified, catalog={args.catalog}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
