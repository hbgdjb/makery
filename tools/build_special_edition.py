#!/usr/bin/env python3
"""Build the special-edition APK with fixed providers and model subsets.

Each provider reads its own key file from .secrets/ (or from the provider's
`keyFile` field). Keys are written only into a temporary Android asset, never
printed and never written to source files.

Config (default .secrets/special-edition.json):
{
  "version": 2,
  "appLabel": "DSH Mobile 特别版",
  "defaultModel": "deepseek-v4.1-flash",
  "providers": [
    {
      "id": "open-design",
      "name": "Open Design",
      "baseURL": "https://amr-link.open-design.ai/v1",
      "api": "openai-completions",
      "keyFile": ".secrets/special-key.txt",
      "models": ["DeepSeek V4.1 Flash"]
    },
    {
      "id": "agnes",
      "name": "Agnes",
      "baseURL": "...",
      "api": "openai-completions",
      "keyFile": ".secrets/agnes-key.txt",
      "maxTokens": 65536,
      "models": ["agnes-3.0-flash"]
    }
  ]
}

Model entries may be display aliases or exact IDs. Unless --skip-discovery is
given, the script asks each provider's {baseURL}/models and resolves aliases.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import urllib.request
from pathlib import Path

from version import check, ensure_unique_build, record_artifact, stamp_asset

ROOT = Path(__file__).resolve().parent.parent
APP = ROOT / "app"
DEFAULT_CONFIG = ROOT / ".secrets" / "special-edition.json"
DEFAULT_KEY = ROOT / ".secrets" / "special-key.txt"
SPECIAL_ASSET = APP / "android" / "app" / "src" / "special" / "assets" / "special-edition.json"


def norm(value: str) -> str:
    return re.sub(r"[^a-z0-9]+", " ", value.lower()).strip()


def compact(value: str) -> str:
    return re.sub(r"[^a-z0-9]+", "", value.lower())


def fetch_models(base_url: str, key: str) -> list[str]:
    url = base_url.rstrip("/") + "/models"
    request = urllib.request.Request(
        url,
        headers={
            "Authorization": f"Bearer {key}",
            "Accept": "application/json",
            "User-Agent": "DSH-Mobile-Special-Builder/1.0",
        },
    )
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            payload = json.loads(response.read().decode("utf-8"))
    except Exception as error:
        raise SystemExit(f"无法读取模型列表 {url}: {error}") from error

    candidates: list[str] = []
    if isinstance(payload, dict):
        for item in payload.get("data") or payload.get("models") or []:
            if isinstance(item, dict):
                value = item.get("id") or item.get("name")
            else:
                value = item
            if isinstance(value, str) and value.strip():
                candidates.append(value.strip())
    if not candidates:
        raise SystemExit("供应商 /models 没有返回模型 ID")
    return list(dict.fromkeys(candidates))


def resolve(requested: str, candidates: list[str]) -> str | None:
    if requested in candidates:
        return requested
    wanted = norm(requested)
    wanted_compact = compact(requested)
    for candidate in candidates:
        if norm(candidate) == wanted or compact(candidate) == wanted_compact:
            return candidate
    wanted_tokens = set(wanted.split())
    matches = [
        candidate
        for candidate in candidates
        if wanted_tokens and wanted_tokens.issubset(set(norm(candidate).split()))
    ]
    if len(matches) == 1:
        return matches[0]
    return None


def key_path(value: str | None, fallback: Path) -> Path:
    if not value:
        return fallback
    path = Path(value)
    return path if path.is_absolute() else ROOT / path


def read_key(path: Path) -> str:
    if not path.is_file():
        raise SystemExit(
            f"缺少 Key 文件：{path}\n"
            "请把 API Key 单独写入该文件（不要提交，不要发在聊天里）。"
        )
    key = path.read_text(encoding="utf-8").strip()
    if not key:
        raise SystemExit(f"Key 文件为空：{path}")
    if any(character.isspace() for character in key):
        raise SystemExit(f"Key 文件应只有一行，且不能包含空白字符：{path}")
    return key


def read_config(path: Path) -> dict:
    if not path.is_file():
        raise SystemExit(
            f"缺少特别版配置：{path}\n"
            "可从 tools/special-edition-config.example.json 复制后修改。"
        )
    try:
        config = json.loads(path.read_text(encoding="utf-8"))
    except Exception as error:
        raise SystemExit(f"特别版配置不是合法 JSON：{error}") from error
    if not isinstance(config, dict):
        raise SystemExit("特别版配置必须是 JSON 对象")

    raw_providers = config.get("providers")
    if raw_providers is None:
        # Legacy single-provider config.
        raw_providers = [
            {
                "id": config.get("provider") or "open-design",
                "name": config.get("name") or "Open Design",
                "baseURL": config.get("baseURL"),
                "api": config.get("api") or "openai-completions",
                "models": config.get("models"),
            }
        ]
    if not isinstance(raw_providers, list) or not raw_providers:
        raise SystemExit("providers 必须是非空数组")

    providers = []
    for position, item in enumerate(raw_providers):
        if not isinstance(item, dict):
            raise SystemExit(f"providers[{position}] 必须是对象")
        provider_id = str(item.get("id") or f"provider-{position}").strip()
        name = str(item.get("name") or provider_id).strip()
        base_url = str(item.get("baseURL") or "").strip().rstrip("/")
        api = str(item.get("api") or "openai-completions").strip()
        models = item.get("models")
        if not base_url:
            raise SystemExit(f"providers[{provider_id}] 缺少 baseURL")
        if not isinstance(models, list) or not models:
            raise SystemExit(f"providers[{provider_id}] 缺少 models")
        providers.append(
            {
                "id": provider_id,
                "name": name or provider_id,
                "baseURL": base_url,
                "api": api or "openai-completions",
                "keyFile": item.get("keyFile"),
                "maxTokens": int(item.get("maxTokens") or 0),
                "models": models,
            }
        )
    return {
        "appLabel": str(config.get("appLabel") or "DSH Mobile 特别版"),
        "defaultModel": str(config.get("defaultModel") or "").strip(),
        "providers": providers,
    }


def resolve_provider(
    provider: dict,
    key: str,
    skip_discovery: bool,
) -> list[dict]:
    requested = [str(item).strip() for item in provider["models"] if str(item).strip()]
    if not requested:
        raise SystemExit(f"供应商 {provider['id']} 的 models 不能为空")
    if skip_discovery:
        resolved = requested
    else:
        candidates = fetch_models(provider["baseURL"], key)
        resolved = []
        missing = []
        for alias in requested:
            found = resolve(alias, candidates)
            if found is None:
                missing.append(alias)
            else:
                resolved.append(found)
        if missing:
            print(
                f"供应商 {provider['id']} 以下模型无法唯一匹配：",
                file=sys.stderr,
            )
            for alias in missing:
                print(f"  - {alias}", file=sys.stderr)
            print(f"\n{provider['id']} 返回的模型：", file=sys.stderr)
            for candidate in candidates:
                print(f"  {candidate}", file=sys.stderr)
            raise SystemExit(2)
    models = []
    for alias, model_id in zip(requested, resolved):
        models.append(
            {"id": model_id, "label": alias if alias != model_id else model_id}
        )
    return models


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", type=Path, default=DEFAULT_CONFIG)
    parser.add_argument("--key-file", type=Path, default=DEFAULT_KEY)
    parser.add_argument("--list-models", action="store_true")
    parser.add_argument("--skip-discovery", action="store_true")
    parser.add_argument("--no-build", action="store_true")
    parser.add_argument("--output", type=Path, default=None)
    parser.add_argument("--target-platform", default="android-arm64")
    args = parser.parse_args()

    config = read_config(args.config)

    if args.list_models:
        for provider in config["providers"]:
            path = key_path(provider.get("keyFile"), args.key_file)
            if not path.is_file() or not path.read_text(encoding="utf-8").strip():
                print(f"{provider['id']}: 缺少 Key 文件 {path}")
                continue
            key = read_key(path)
            print(f"[{provider['id']}] {provider['name']} {provider['baseURL']}")
            for model in fetch_models(provider["baseURL"], key):
                print(f"  {model}")
        return 0

    if check() != 0:
        return 1

    asset_providers = []
    for provider in config["providers"]:
        path = key_path(provider.get("keyFile"), args.key_file)
        key = read_key(path)
        models = resolve_provider(provider, key, args.skip_discovery)
        asset_providers.append(
            {
                "id": provider["id"],
                "name": provider["name"],
                "baseURL": provider["baseURL"],
                "api": provider["api"],
                "apiKey": key,
                "maxTokens": provider["maxTokens"],
                "models": models,
            }
        )
        print(f"[{provider['name']}]")
        for model in models:
            print(f"  {model['label']}  ->  {model['id']}")

    all_models = [
        model for provider in asset_providers for model in provider["models"]
    ]
    default_raw = config.get("defaultModel") or ""
    default_id = ""
    for model in all_models:
        if default_raw in (model["id"], model["label"]):
            default_id = model["id"]
            break
    if not default_id:
        default_id = all_models[0]["id"]
    print(f"默认模型：{default_id}")

    asset = {
        "version": 2,
        "appLabel": config["appLabel"],
        "providers": asset_providers,
        "defaultModel": default_id,
        "vision": bool(config.get("vision", True)),
    }

    if args.no_build:
        print("--no-build：未写入 APK 资源，也未构建。")
        return 0

    abi = "x64" if args.target_platform.endswith("x64") else "arm64"
    version_data = ensure_unique_build("special", abi)
    stamp_asset("special", abi, version_data)
    print(
        f"构建特别版：app={version_data['app']} "
        f"build={version_data['build']} abi={abi}"
    )

    SPECIAL_ASSET.parent.mkdir(parents=True, exist_ok=True)
    SPECIAL_ASSET.write_text(
        json.dumps(asset, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )

    gradle_properties = APP / "android" / "gradle.properties"
    original_properties = (
        gradle_properties.read_text(encoding="utf-8")
        if gradle_properties.is_file()
        else None
    )
    try:
        env = os.environ.copy()

        def valid_dir(name: str, fallback: str) -> str:
            value = os.environ.get(name, "").strip().strip('"')
            return value if value and Path(value).is_dir() else fallback

        env["JAVA_HOME"] = valid_dir(
            "JAVA_HOME", r"C:\DevTools\jdk\jdk-17.0.20.1+1"
        )
        env["ANDROID_HOME"] = valid_dir(
            "ANDROID_HOME", r"C:\Users\29316\AppData\Local\Android\Sdk"
        )
        env["ANDROID_SDK_ROOT"] = env["ANDROID_HOME"]
        flutter = os.environ.get("FLUTTER_BIN", "").strip().strip('"') or (
            r"C:\DevTools\flutter\bin\flutter.bat"
        )
        # Flutter's Gradle invocation does not consistently inherit
        # ORG_GRADLE_PROJECT_* from the parent shell here, so set the property
        # in the project file for exactly one build and restore it afterwards.
        gradle_properties.write_text(
            (original_properties or "").rstrip()
            + "\n# temporary special-edition build flag\nspecialEdition=true\n",
            encoding="utf-8",
        )
        print("开始构建特别版 APK…")
        completed = subprocess.run(
            [
                flutter,
                "build",
                "apk",
                "--release",
                "--target-platform",
                args.target_platform,
                "--build-name",
                version_data["app"],
                "--build-number",
                str(version_data["build"]),
            ],
            cwd=APP,
            env=env,
            check=False,
        )
        if completed.returncode != 0:
            return completed.returncode
        built = APP / "build" / "app" / "outputs" / "flutter-apk" / "app-release.apk"
        if not built.is_file():
            raise SystemExit(f"构建完成但找不到 APK：{built}")
        output = args.output or (
            ROOT
            / "dist"
            / (
                f"makery-special-v{version_data['app']}"
                f"-build{version_data['build']}-{abi}.apk"
            )
        )
        output.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(built, output)
        digest = hashlib.sha256(output.read_bytes()).hexdigest()
        output.with_suffix(output.suffix + ".sha256").write_text(
            f"{digest}  {output.name}\n", encoding="utf-8"
        )
        record_artifact("special", abi, output, digest, version_data)
        print(f"完成：{output}")
        print(f"SHA-256：{digest}")
        return 0
    finally:
        try:
            if original_properties is None:
                gradle_properties.unlink(missing_ok=True)
            else:
                gradle_properties.write_text(original_properties, encoding="utf-8")
        except OSError as error:
            print(f"警告：无法恢复 gradle.properties：{error}", file=sys.stderr)
        try:
            SPECIAL_ASSET.unlink()
        except FileNotFoundError:
            pass
        try:
            SPECIAL_ASSET.parent.rmdir()
        except OSError:
            pass


if __name__ == "__main__":
    raise SystemExit(main())
