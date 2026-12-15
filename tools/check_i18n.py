#!/usr/bin/env python3
"""Fail CI when EN/ES catalogs diverge or shipped UI still hard-codes Spanish.

Checks:
  1. %EN and %ES in lib/DCT/I18N.pm have identical key sets.
  2. Shipped JS/HTML (assets/, admin|user|reseller index.html) must not contain
     Spanish-only user-facing literals (accented Spanish, or known leftover
     phrases) outside DCT::I18N / t() / hooks LANGUAGE conditionals.

Hooks under hooks/ are DirectAdmin templates with |*if LANGUAGE=...| and are
allowed to carry bilingual literals.
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

KEY_RE = re.compile(r"^\s*'([A-Za-z0-9_]+)'\s*=>\s*", re.M)
HASH_RE = re.compile(
    r"our\s+%(EN|ES)\s*=\s*\((.*?)\n\);",
    re.S,
)

# Spanish cues that should not appear as hard-coded UI in shipped JS/HTML.
SPANISH_CUE = re.compile(
    r"[áéíóúñÁÉÍÓÚ¿¡]"
    r"|Descargar informe"
    r"|Uso actual"
    r"|Mostrando "
    r"|Sin resultados"
    r"| procesados"
    r"|Simulando "
    r"|No se pudo completar la solicitud"
    r"|Desglose estimado"
    r"|cct-resultados"
    r"|a las \d"
    r"|Motivo:"
    r"|Resultado parcial"
    r"|Pausando"
    r"|fuera del filtro"
    r"|Cuenta principal"
    r"|Cuenta analizada"
    r"|Revisando archivos"
    r"|Revisando correo"
    r"|Volver a analizar"
    r"|Preparando tus"
)

STRING_RE = re.compile(
    r"'([^'\\]*(?:\\.[^'\\]*)*)'"
    r'|"([^"\\]*(?:\\.[^"\\]*)*)"'
    r"|`([^`\\]*(?:\\.[^`\\]*)*)`"
)

SCAN_PATHS = [
    ROOT / "assets" / "app.bundle.js",
    ROOT / "assets" / "admin.bundle.js",
    ROOT / "admin" / "index.html",
    ROOT / "user" / "index.html",
    ROOT / "reseller" / "index.html",
]


def extract_keys(blob: str) -> set[str]:
    return set(KEY_RE.findall(blob))


def catalog_keys() -> tuple[set[str], set[str]]:
    text = (ROOT / "lib" / "DCT" / "I18N.pm").read_text(encoding="utf-8")
    found = {name: body for name, body in HASH_RE.findall(text)}
    if set(found) != {"EN", "ES"}:
        raise SystemExit(f"Could not parse %EN/%ES hashes (found {sorted(found)})")
    return extract_keys(found["EN"]), extract_keys(found["ES"])


def scan_file(path: Path) -> list[str]:
    text = path.read_text(encoding="utf-8")
    problems: list[str] = []
    for lineno, line in enumerate(text.splitlines(), 1):
        stripped = line.strip()
        if stripped.startswith("//") or stripped.startswith("#"):
            continue
        # Bilingual error-fragment matchers are intentional.
        if "venció|ya no está disponible" in line and "expired|no longer available" in line:
            continue
        for match in STRING_RE.finditer(line):
            literal = match.group(1) or match.group(2) or match.group(3) or ""
            if not literal:
                continue
            before = line[: match.start()]
            # Skip t('key') / t("key") catalog lookups.
            if re.search(r"t\(\s*$", before):
                continue
            if SPANISH_CUE.search(literal):
                problems.append(f"{path.relative_to(ROOT)}:{lineno}: {literal[:120]!r}")
    return problems


def main() -> int:
    en, es = catalog_keys()
    only_en = sorted(en - es)
    only_es = sorted(es - en)
    errors: list[str] = []
    if only_en:
        errors.append("Keys only in %EN: " + ", ".join(only_en))
    if only_es:
        errors.append("Keys only in %ES: " + ", ".join(only_es))
    if not only_en and not only_es:
        print(f"OK catalog parity: {len(en)} keys")

    for path in SCAN_PATHS:
        if not path.is_file():
            errors.append(f"Missing scan target: {path.relative_to(ROOT)}")
            continue
        problems = scan_file(path)
        errors.extend(problems)

    if errors:
        print("i18n check failed:", file=sys.stderr)
        for item in errors:
            print(f"  - {item}", file=sys.stderr)
        return 1
    print("OK no hard-coded Spanish cues in shipped JS/HTML")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
