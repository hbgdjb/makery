#!/usr/bin/env python3
"""Validate the bundled model catalog without network access."""
from __future__ import annotations

import json
import re
import sys
from pathlib import Path
from urllib.parse import urlparse

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_CATALOG = ROOT / "android" / "src" / "main" / "assets" / "model_catalog.json"
ID_RE = re.compile(r"^[A-Za-z0-9._-]{1,64}$")
SHA_RE = re.compile(r"^[a-fA-F0-9]{64}$")


def is_safe_path(name: str) -> bool:
    if not name or len(name) > 200:
        return False
    if name.startswith("/") or name.endswith("/"):
        return False
    if "\\" in name or ".." in name:
        return False
    segments = name.split("/")
    return bool(segments) and all(segment and segment != "." for segment in segments)


def check_file(errors: list[str], prefix: str, file_info: dict, allow_http: bool) -> None:
    name = file_info.get("name", "")
    if not is_safe_path(name):
        errors.append(f"{prefix}: unsafe file name {name!r}")
    size = file_info.get("size")
    if not isinstance(size, int) or size <= 0:
        errors.append(f"{prefix}: size must be a positive integer")
    sha = file_info.get("sha256")
    if sha is not None and not SHA_RE.match(sha):
        errors.append(f"{prefix}: sha256 must be 64 hex chars")
    for key in ("url", "mirrors"):
        values = [file_info.get("url")] if key == "url" else (file_info.get("mirrors") or [])
        for value in values:
            if value is None:
                continue
            parsed = urlparse(value)
            if parsed.scheme not in ("http", "https"):
                errors.append(f"{prefix}: {value!r} is not HTTP(S)")
            if parsed.scheme == "http" and not allow_http:
                errors.append(f"{prefix}: release entry uses HTTP {value!r}")
    if not file_info.get("url") and not (file_info.get("mirrors") or []):
        errors.append(f"{prefix}: no download source")


def main() -> int:
    path = Path(sys.argv[1]) if len(sys.argv) > 1 else DEFAULT_CATALOG
    if not path.is_file():
        print(f"catalog not found: {path}", file=sys.stderr)
        return 2
    data = json.loads(path.read_text(encoding="utf-8"))
    errors: list[str] = []
    if data.get("schemaVersion") != 1:
        errors.append("schemaVersion must be 1")

    shared = data.get("sharedFiles") or []
    shared_ids: set[str] = set()
    for index, item in enumerate(shared):
        prefix = f"sharedFiles[{index}]"
        shared_id = item.get("id", "")
        if not ID_RE.match(shared_id) or ".." in shared_id:
            errors.append(f"{prefix}: invalid id {shared_id!r}")
        if shared_id in shared_ids:
            errors.append(f"{prefix}: duplicate id {shared_id}")
        shared_ids.add(shared_id)
        if not item.get("name"):
            errors.append(f"{prefix}: name missing")
        check_file(
            errors,
            f"{prefix}.file",
            {
                "name": item.get("fileName"),
                "size": item.get("size"),
                "sha256": item.get("sha256"),
                "url": item.get("url"),
                "mirrors": item.get("mirrors"),
            },
            allow_http=False,
        )

    models = data.get("models")
    if not isinstance(models, list) or not models:
        errors.append("models must be a non-empty list")
        models = []
    ids: set[str] = set()
    for index, model in enumerate(models):
        prefix = f"models[{index}]"
        model_id = model.get("id", "")
        if not ID_RE.match(model_id) or ".." in model_id:
            errors.append(f"{prefix}: invalid id {model_id!r}")
        if model_id == "_shared":
            errors.append(f"{prefix}: id _shared is reserved")
        if model_id in ids:
            errors.append(f"{prefix}: duplicate id {model_id}")
        ids.add(model_id)
        license_info = model.get("license") or {}
        if not license_info.get("name"):
            errors.append(f"{prefix}: license.name missing")
        if "disabled" in model and not isinstance(model.get("disabled"), bool):
            errors.append(f"{prefix}: disabled must be a boolean")
        if model.get("disabled") and not model.get("disabledReason"):
            errors.append(f"{prefix}: disabled entry needs disabledReason")
        for shared_id in model.get("sharedFiles") or []:
            if shared_id not in shared_ids:
                errors.append(f"{prefix}: unknown shared file {shared_id}")
        files = model.get("files") or []
        if not isinstance(files, list):
            errors.append(f"{prefix}: files must be a list")
            continue
        for file_index, file_info in enumerate(files):
            check_file(
                errors,
                f"{prefix}.files[{file_index}]",
                file_info,
                allow_http=bool(model.get("debugOnly")),
            )

    verified = sum(1 for item in shared if item.get("sha256")) + sum(
        1
        for model in models
        for file_info in (model.get("files") or [])
        if file_info.get("sha256")
    )
    unverified = sum(1 for item in shared if not item.get("sha256")) + sum(
        1
        for model in models
        for file_info in (model.get("files") or [])
        if not file_info.get("sha256")
    )
    print(
        f"{len(models)} models, {len(shared)} shared files, "
        f"{verified} verified files, {unverified} unverified files"
    )
    disabled = sum(1 for model in models if model.get("disabled"))
    if disabled:
        print(f"{disabled} models are marked disabled (incomplete package or unusable format)")
    if errors:
        for error in errors:
            print(f"ERROR: {error}", file=sys.stderr)
        return 1
    print("catalog OK")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
