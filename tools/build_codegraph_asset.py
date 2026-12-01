#!/usr/bin/env python3
"""Build the Android CodeGraph asset from an official npm platform bundle.

CodeGraph's JS/WASM payload is platform independent; only the bundled Node
runtime and the optional native kernel are platform specific.  The Android app
reuses DSH Mobile's own Node 24 (`libnode.so`) and never loads the kernel, so
this script copies just `lib/dist`, `lib/node_modules` and `lib/package.json`.

Examples:
  python tools/build_codegraph_asset.py --lib G:/tmp/codegraph/package/lib
  python tools/build_codegraph_asset.py --tarball G:/tmp/codegraph-linux-x64-1.6.3.tgz
"""

from __future__ import annotations

import argparse
import json
import shutil
import tarfile
import tempfile
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_OUTPUT = ROOT / "app/android/app/src/main/assets/codegraph.zip"
DEFAULT_LICENSE = ROOT / "tools/codegraph-LICENSE.txt"
REQUIRED = (
    "dist/bin/codegraph.js",
    "dist/extraction/wasm",
    "node_modules/tree-sitter-wasms",
    "package.json",
)


def read_version(lib: Path) -> str:
    package = json.loads((lib / "package.json").read_text(encoding="utf-8"))
    version = str(package.get("version", "")).strip()
    if not version:
        raise SystemExit(f"missing version in {lib / 'package.json'}")
    return version


def validate(lib: Path) -> None:
    for rel in REQUIRED:
        if not (lib / rel).exists():
            raise SystemExit(f"missing {rel} under {lib}")
    if (lib / "kernel").exists():
        raise SystemExit(f"refusing to package the native kernel: {lib / 'kernel'}")


def extract_tarball(tarball: Path, destination: Path) -> Path:
    with tarfile.open(tarball, "r:gz") as archive:
        members = [
            member
            for member in archive.getmembers()
            if member.name == "package/lib"
            or member.name.startswith("package/lib/")
        ]
        if not members:
            raise SystemExit(f"no package/lib in {tarball}")
        archive.extractall(destination, members=members)
    lib = destination / "package" / "lib"
    if not lib.is_dir():
        raise SystemExit(f"extracted bundle has no package/lib: {lib}")
    return lib


def build(lib: Path, output: Path, license_file: Path | None) -> None:
    validate(lib)
    version = read_version(lib)
    output.parent.mkdir(parents=True, exist_ok=True)
    temp = output.with_suffix(output.suffix + ".tmp")
    if temp.exists():
        temp.unlink()

    files: list[tuple[Path, str]] = []
    for path in sorted(lib.rglob("*")):
        if not path.is_file():
            continue
        files.append((path, f"lib/{path.relative_to(lib).as_posix()}"))

    with zipfile.ZipFile(temp, "w", zipfile.ZIP_DEFLATED, compresslevel=9, allowZip64=True) as archive:
        for path, arcname in files:
            archive.write(path, arcname)
        archive.writestr("VERSION", version + "\n")
        if license_file and license_file.is_file():
            archive.writestr("LICENSE", license_file.read_text(encoding="utf-8"))
        else:
            archive.writestr(
                "LICENSE",
                "CodeGraph is licensed under the MIT License.\n"
                "https://github.com/colbymchenry/codegraph\n",
            )

    temp.replace(output)
    print(
        f"wrote {output} ({output.stat().st_size} bytes, {len(files)} files, "
        f"codegraph {version})"
    )


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--lib", type=Path, help="extracted official bundle's package/lib directory")
    source.add_argument("--tarball", type=Path, help="official @colbymchenry/codegraph-<platform> tarball")
    parser.add_argument("--output", type=Path, default=DEFAULT_OUTPUT)
    parser.add_argument("--license", type=Path, default=DEFAULT_LICENSE)
    args = parser.parse_args()

    if args.lib:
        build(args.lib, args.output, args.license)
        return 0

    with tempfile.TemporaryDirectory(prefix="codegraph-asset-") as temp_dir:
        lib = extract_tarball(args.tarball, Path(temp_dir))
        build(lib, args.output, args.license)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
