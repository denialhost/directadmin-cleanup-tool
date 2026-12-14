#!/usr/bin/env python3
"""Crea el tarball determinista de release DCT con LF y permisos Unix."""
from __future__ import annotations

import gzip
import hashlib
import io
import re
import tarfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "artifacts"
OUT.mkdir(exist_ok=True)

version = (ROOT / "VERSION").read_text(encoding="ascii").strip()
if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version):
    raise SystemExit("VERSION inválida")

include_dirs = ("admin", "user", "reseller", "hooks", "scripts", "images", "assets", "lib", "docs")
include_files = (
    "README.md",
    "CHANGELOG.md",
    "VERSION",
    "plugin.conf",
    "install-dct.sh",
    ".gitignore",
)

files: list[Path] = []
for name in include_files:
    path = ROOT / name
    if path.is_file():
        files.append(path)
for dirname in include_dirs:
    base = ROOT / dirname
    if not base.exists():
        continue
    for path in sorted(base.rglob("*")):
        if not path.is_file():
            continue
        if path.name == ".gitkeep":
            continue
        if path.suffix == ".pyc":
            continue
        files.append(path)

exec_names = {
    "install.sh",
    "update.sh",
    "uninstall.sh",
    "install-dct.sh",
    "index.html",
    "api.raw",
}

target = OUT / f"dct-{version}.tar.gz"
with target.open("wb") as output, gzip.GzipFile(
    filename="", fileobj=output, mode="wb", mtime=0
) as compressed, tarfile.open(fileobj=compressed, mode="w") as archive:
    for source in files:
        data = source.read_bytes()
        if source.suffix.lower() not in {".jpg", ".jpeg", ".png", ".gif", ".webp", ".svg"}:
            data = data.replace(b"\r\n", b"\n")
        rel = source.relative_to(ROOT).as_posix()
        entry = tarfile.TarInfo("dct/" + rel)
        entry.size = len(data)
        entry.mode = 0o755 if source.name in exec_names or source.suffix == ".raw" else 0o644
        if source.name.endswith(".html") and source.parent.name in {"admin", "user", "reseller"}:
            entry.mode = 0o755
        if source.name.endswith(".sh"):
            entry.mode = 0o755
        entry.mtime = 0
        archive.addfile(entry, io.BytesIO(data))

installer = OUT / "install-dct.sh"
installer.write_bytes((ROOT / "install-dct.sh").read_bytes().replace(b"\r\n", b"\n"))
installer.chmod(0o755)
(OUT / "VERSION").write_bytes((version + "\n").encode("ascii"))

assets = [target, installer, OUT / "VERSION"]
checksums = "".join(
    hashlib.sha256(asset.read_bytes()).hexdigest() + "  " + asset.name + "\n" for asset in assets
)
(OUT / "SHA256SUMS").write_bytes(checksums.encode("ascii"))
print(target)
print(checksums, end="")
