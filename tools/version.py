#!/usr/bin/env python3
"""Single source of truth for DSH Mobile versioning.

Usage:
  python tools/version.py show
  python tools/version.py check
  python tools/version.py next [--write]
  python tools/version.py bump patch|minor|major
  python tools/version.py stamp --edition standard|special --abi arm64|x64

Build numbers are YYYYMMDDnn (10 digits) and are used directly as Android
versionCode. A build number is never reused for the same edition+ABI: build
scripts call ensure_unique_build(), which advances it when needed.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import sys
from datetime import datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
APP = ROOT / "app"
DIST = ROOT / "dist"
ARCHIVE = DIST / "archive"
VERSION_FILE = ROOT / "version.json"
VERSION_ASSET = APP / "assets" / "version.json"
PUBSPEC = APP / "pubspec.yaml"
GATEWAY_PKG = ROOT / "plugin" / "package.json"
RUNTIME_KT = (
    APP
    / "android"
    / "app"
    / "src"
    / "main"
    / "kotlin"
    / "com"
    / "dshmobile"
    / "dsh_mobile"
    / "runtime"
    / "DshRuntime.kt"
)
MANIFEST = DIST / "manifest.json"
CHANGELOG = ROOT / "CHANGELOG.md"
BUILD_RE = re.compile(r"build(\d{10})")
CHANGELOG_SECTION_RE = re.compile(r"^## \[(\d+\.\d+\.\d+)\][^\n]*$", re.MULTILINE)
CORE_KEYS = ("app", "build", "gateway", "runtime", "dsh")


def now_iso() -> str:
    return datetime.now().astimezone().isoformat(timespec="seconds")


def load() -> dict:
    data = json.loads(VERSION_FILE.read_text(encoding="utf-8"))
    missing = [key for key in CORE_KEYS if key not in data]
    if missing:
        raise SystemExit(f"version.json 缺少字段: {', '.join(missing)}")
    data["build"] = int(data["build"])
    return data


def save(data: dict) -> None:
    payload = {key: data[key] for key in CORE_KEYS}
    VERSION_FILE.write_text(
        json.dumps(payload, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
        newline="\n",
    )


def read_manifest() -> dict:
    if not MANIFEST.is_file():
        return {"artifacts": {}}
    try:
        data = json.loads(MANIFEST.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return {"artifacts": {}}
    data.setdefault("artifacts", {})
    return data


def write_manifest(data: dict) -> None:
    MANIFEST.parent.mkdir(parents=True, exist_ok=True)
    MANIFEST.write_text(
        json.dumps(data, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
        newline="\n",
    )


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def _known_builds(data: dict | None = None) -> list[int]:
    builds: list[int] = []
    if data is not None:
        builds.append(int(data.get("build", 0)))
    for entry in read_manifest().get("artifacts", {}).values():
        try:
            builds.append(int(entry.get("build", 0)))
        except (TypeError, ValueError):
            pass
    candidates = list(DIST.glob("*.apk"))
    if ARCHIVE.is_dir():
        candidates.extend(ARCHIVE.glob("*.apk"))
    for path in candidates:
        match = BUILD_RE.search(path.name)
        if match:
            builds.append(int(match.group(1)))
    return builds


def next_build(data: dict | None = None, day: str | None = None) -> int:
    """Return the next unused YYYYMMDDnn build number for the given day."""
    day = day or datetime.now().strftime("%Y%m%d")
    same_day = [value for value in _known_builds(data) if str(value).startswith(day)]
    sequences = []
    for value in same_day:
        tail = str(value)[len(day):]
        if tail.isdigit():
            sequences.append(int(tail))
    sequence = max(sequences, default=0) + 1
    if sequence > 99:
        raise SystemExit(f"{day} 的构建序号已用完（最多 99 个）")
    return int(f"{day}{sequence:02d}")


def ensure_unique_build(edition: str, abi: str) -> dict:
    """Load version data, advancing build if this edition+ABI already used it."""
    data = load()
    key = f"{edition}/{abi}"
    entry = read_manifest().get("artifacts", {}).get(key)
    if entry is not None and int(entry.get("build", 0)) == data["build"]:
        data["build"] = next_build(data)
        save(data)
        _update_pubspec(data)
        print(f"构建号已被 {key} 使用，自动递增为 {data['build']}")
    return data


def stamp_asset(edition: str, abi: str, data: dict | None = None) -> dict:
    """Write app/assets/version.json for the build being produced."""
    data = data or load()
    payload = {
        "app": data["app"],
        "build": data["build"],
        "gateway": data["gateway"],
        "runtime": data["runtime"],
        "dsh": data["dsh"],
        "edition": edition,
        "abi": abi,
        "builtAt": now_iso(),
    }
    VERSION_ASSET.parent.mkdir(parents=True, exist_ok=True)
    VERSION_ASSET.write_text(
        json.dumps(payload, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
        newline="\n",
    )
    return payload


def write_sums() -> None:
    """Write dist/SHA256SUMS for all top-level APK/ZIP artifacts."""
    lines = []
    for path in sorted(list(DIST.glob("*.apk")) + list(DIST.glob("*.zip"))):
        lines.append(f"{sha256_file(path)}  {path.name}")
    (DIST / "SHA256SUMS").write_text("\n".join(lines) + ("\n" if lines else ""), encoding="utf-8", newline="\n")


def record_artifact(
    edition: str,
    abi: str,
    apk_path: Path,
    digest: str,
    data: dict | None = None,
) -> None:
    data = data or load()
    manifest = read_manifest()
    key = f"{edition}/{abi}"
    manifest["app"] = data["app"]
    manifest["build"] = data["build"]
    manifest["gateway"] = data["gateway"]
    manifest["runtime"] = data["runtime"]
    manifest["dsh"] = data["dsh"]
    manifest["generatedAt"] = now_iso()
    manifest.setdefault("artifacts", {})[key] = {
        "edition": edition,
        "abi": abi,
        "app": data["app"],
        "build": data["build"],
        "gateway": data["gateway"],
        "runtime": data["runtime"],
        "dsh": data["dsh"],
        "file": apk_path.name,
        "sha256": digest,
        "size": apk_path.stat().st_size,
        "builtAt": now_iso(),
    }
    write_manifest(manifest)
    write_sums()


def _update_pubspec(data: dict) -> None:
    text = PUBSPEC.read_text(encoding="utf-8")
    replacement = f"version: {data['app']}+{data['build']}"
    text, count = re.subn(r"^version:\s*\S+\s*$", replacement, text, count=1, flags=re.MULTILINE)
    if count != 1:
        raise SystemExit("pubspec.yaml 中找不到 version 行")
    PUBSPEC.write_text(text, encoding="utf-8", newline="\n")


def changelog_sections(text: str) -> list[tuple[str, str]]:
    """Return (version, section_text) pairs for `## [x.y.z]` headings."""
    matches = list(CHANGELOG_SECTION_RE.finditer(text))
    sections: list[tuple[str, str]] = []
    for index, match in enumerate(matches):
        end = matches[index + 1].start() if index + 1 < len(matches) else len(text)
        sections.append((match.group(1), text[match.start():end]))
    return sections


def ensure_changelog_section(app_version: str) -> None:
    """Ensure CHANGELOG.md has a section for the bumped app version."""
    if not CHANGELOG.is_file():
        return
    text = CHANGELOG.read_text(encoding="utf-8")
    if any(version == app_version for version, _ in changelog_sections(text)):
        return
    today = datetime.now().strftime("%Y-%m-%d")
    section = (
        f"## [{app_version}] - {today}\n\n"
        "### 待补充\n\n"
        "- 待补充：本版本新增/变更/修复内容。\n\n"
    )
    first = CHANGELOG_SECTION_RE.search(text)
    if first is None:
        text = text.rstrip() + "\n\n" + section
    else:
        text = text[: first.start()] + section + text[first.start():]
    CHANGELOG.write_text(text, encoding="utf-8", newline="\n")


def check_changelog(data: dict, errors: list[str]) -> None:
    """Validate that the changelog's top section matches this app/build."""
    if not CHANGELOG.is_file():
        errors.append("CHANGELOG.md 不存在")
        return
    text = CHANGELOG.read_text(encoding="utf-8")
    sections = changelog_sections(text)
    if not sections:
        errors.append("CHANGELOG.md 缺少 `## [x.y.z]` 版本 section")
        return
    version, section = sections[0]
    if version != data["app"]:
        errors.append(f"CHANGELOG.md 首版本={version} != version.json app={data['app']}")
    if str(data["build"]) not in section:
        errors.append(
            f"CHANGELOG.md 的 [{version}] section 未记录当前构建 {data['build']}"
        )
    if "待补充" in section:
        errors.append(f"CHANGELOG.md 的 [{version}] section 仍有“待补充”内容")


def bump(part: str) -> dict:
    data = load()
    match = re.fullmatch(r"(\d+)\.(\d+)\.(\d+)", str(data["app"]))
    if not match:
        raise SystemExit(f"app 版本不是 SemVer: {data['app']}")
    major, minor, patch = (int(value) for value in match.groups())
    if part == "major":
        major, minor, patch = major + 1, 0, 0
    elif part == "minor":
        minor, patch = minor + 1, 0
    elif part == "patch":
        patch += 1
    else:
        raise SystemExit(f"未知版本段: {part}")
    data["app"] = f"{major}.{minor}.{patch}"
    data["build"] = next_build(data)
    save(data)
    _update_pubspec(data)
    ensure_changelog_section(data["app"])
    current = {}
    if VERSION_ASSET.is_file():
        try:
            current = json.loads(VERSION_ASSET.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            current = {}
    stamp_asset(current.get("edition", "standard"), current.get("abi", "arm64"), data)
    print(f"版本更新为 {data['app']} ({data['build']})")
    return data


def check() -> int:
    errors: list[str] = []
    try:
        data = load()
    except (OSError, json.JSONDecodeError, SystemExit) as error:
        print(f"ERROR version.json: {error}")
        return 1

    pubspec = PUBSPEC.read_text(encoding="utf-8")
    match = re.search(r"^version:\s*([0-9.]+)\+(\d+)\s*$", pubspec, re.MULTILINE)
    if not match:
        errors.append("app/pubspec.yaml 缺少 version: X.Y.Z+BUILD")
    else:
        if match.group(1) != data["app"]:
            errors.append(f"pubspec app={match.group(1)} != version.json {data['app']}")
        if int(match.group(2)) != data["build"]:
            errors.append(f"pubspec build={match.group(2)} != version.json {data['build']}")

    gateway = json.loads(GATEWAY_PKG.read_text(encoding="utf-8")).get("version")
    if gateway != data["gateway"]:
        errors.append(f"plugin/package.json={gateway} != version.json {data['gateway']}")

    runtime_kt = RUNTIME_KT.read_text(encoding="utf-8")
    if f'RUNTIME_VERSION = "{data["runtime"]}"' not in runtime_kt:
        errors.append("DshRuntime.kt RUNTIME_VERSION 与 version.json 不一致")

    if not VERSION_ASSET.is_file():
        errors.append("app/assets/version.json 不存在（运行 stamp）")
    else:
        asset = json.loads(VERSION_ASSET.read_text(encoding="utf-8"))
        for key in CORE_KEYS:
            if str(asset.get(key)) != str(data.get(key)):
                errors.append(f"assets/version.json {key}={asset.get(key)} != {data.get(key)}")

    check_changelog(data, errors)

    if errors:
        for error in errors:
            print(f"ERROR {error}")
        return 1
    print(
        f"version check OK: app={data['app']} build={data['build']} "
        f"gateway={data['gateway']} runtime={data['runtime']}"
    )
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)

    sub.add_parser("show", help="打印 version.json")
    sub.add_parser("check", help="校验 version.json 与各构建文件一致")

    next_parser = sub.add_parser("next", help="计算下一个构建号")
    next_parser.add_argument("--write", action="store_true", help="写回 version.json")

    bump_parser = sub.add_parser("bump", help="升级应用版本并生成新构建号")
    bump_parser.add_argument("part", choices=["patch", "minor", "major"])

    stamp_parser = sub.add_parser("stamp", help="写入 app/assets/version.json")
    stamp_parser.add_argument("--edition", choices=["standard", "special"], required=True)
    stamp_parser.add_argument("--abi", choices=["arm64", "x64"], required=True)

    args = parser.parse_args()
    if args.command == "show":
        print(json.dumps(load(), ensure_ascii=False, indent=2))
        return 0
    if args.command == "check":
        return check()
    if args.command == "next":
        data = load()
        value = next_build(data)
        if args.write:
            data["build"] = value
            save(data)
            _update_pubspec(data)
            print(f"build={value}（已写入 version.json 和 pubspec.yaml）")
        else:
            print(value)
        return 0
    if args.command == "bump":
        bump(args.part)
        return 0
    if args.command == "stamp":
        payload = stamp_asset(args.edition, args.abi)
        print(json.dumps(payload, ensure_ascii=False, indent=2))
        return 0
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
