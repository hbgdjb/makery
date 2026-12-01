#!/usr/bin/env python3
"""Report 16 KB page alignment of ELF shared libraries in an APK or directory.

Usage:
    python tools/check_elf_alignment.py app-release.apk
    python tools/check_elf_alignment.py app/build/intermediates/merged_native_libs
"""
from __future__ import annotations

import struct
import sys
import zipfile
from pathlib import Path

PAGE_16K = 16 * 1024


def elf_load_alignments(data: bytes) -> list[int]:
    if len(data) < 64 or data[:4] != b"\x7fELF":
        return []
    elf_class = data[4]
    endian = "<" if data[5] == 1 else ">"
    alignments: list[int] = []
    if elf_class == 2:
        e_phoff = struct.unpack_from(endian + "Q", data, 0x20)[0]
        e_phentsize = struct.unpack_from(endian + "H", data, 0x36)[0]
        e_phnum = struct.unpack_from(endian + "H", data, 0x38)[0]
        for index in range(e_phnum):
            offset = e_phoff + index * e_phentsize
            if offset + 0x38 > len(data):
                break
            p_type = struct.unpack_from(endian + "I", data, offset)[0]
            if p_type == 1:  # PT_LOAD
                alignments.append(struct.unpack_from(endian + "Q", data, offset + 0x30)[0])
    elif elf_class == 1:
        e_phoff = struct.unpack_from(endian + "I", data, 0x1C)[0]
        e_phentsize = struct.unpack_from(endian + "H", data, 0x2A)[0]
        e_phnum = struct.unpack_from(endian + "H", data, 0x2C)[0]
        for index in range(e_phnum):
            offset = e_phoff + index * e_phentsize
            if offset + 0x20 > len(data):
                break
            p_type = struct.unpack_from(endian + "I", data, offset)[0]
            if p_type == 1:
                alignments.append(struct.unpack_from(endian + "I", data, offset + 0x1C)[0])
    return alignments


def check(name: str, data: bytes) -> tuple[bool, str]:
    alignments = elf_load_alignments(data)
    if not alignments:
        return False, f"{name}: not an ELF with PT_LOAD"
    worst = min(alignments)
    ok = worst >= PAGE_16K
    return ok, f"{name}: min PT_LOAD p_align={worst} ({'16KB OK' if ok else '4KB/legacy'})"


def main() -> int:
    if len(sys.argv) != 2:
        print("usage: check_elf_alignment.py <apk-or-directory>", file=sys.stderr)
        return 2
    target = Path(sys.argv[1])
    if not target.exists():
        print(f"not found: {target}", file=sys.stderr)
        return 2
    checked = 0
    failures = 0
    if target.is_dir():
        for file in sorted(target.rglob("*.so")):
            ok, message = check(str(file), file.read_bytes())
            checked += 1
            failures += 0 if ok else 1
            print(message)
    else:
        with zipfile.ZipFile(target) as archive:
            for info in sorted(archive.infolist(), key=lambda item: item.filename):
                if info.filename.endswith(".so") and info.filename.startswith("lib/"):
                    ok, message = check(info.filename, archive.read(info))
                    checked += 1
                    failures += 0 if ok else 1
                    print(message)
    print(f"{checked} libraries checked, {failures} below 16KB")
    return 0 if failures == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
