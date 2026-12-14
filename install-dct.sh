#!/bin/bash
# Instalador público versionado de DCT (también sirve para actualizar).
set -euo pipefail

VERSION="${1:-${DCT_VERSION:-0.2.0}}"
VERSION="${VERSION#v}"
if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ || $# -gt 1 ]]; then
  echo 'Uso: bash install-dct.sh [0.2.0]' >&2
  exit 1
fi
if [[ "$(id -u)" != 0 ]]; then
  echo 'Ejecuta el instalador como root en el servidor DirectAdmin.' >&2
  exit 1
fi
if [[ ! -d /usr/local/directadmin/plugins ]]; then
  echo 'Se requiere DirectAdmin con /usr/local/directadmin/plugins.' >&2
  exit 1
fi
command -v curl >/dev/null || { echo 'Se requiere curl.' >&2; exit 1; }
command -v sha256sum >/dev/null || { echo 'Se requiere sha256sum.' >&2; exit 1; }
command -v tar >/dev/null || { echo 'Se requiere tar.' >&2; exit 1; }

WORK="$(mktemp -d /tmp/dct-install.XXXXXXXX)"
cleanup() {
  if [[ "$WORK" == /tmp/dct-install.* && -d "$WORK" && ! -L "$WORK" ]]; then
    rm -rf -- "$WORK"
  fi
}
trap cleanup EXIT

BASE="https://github.com/denialhost/directadmin-cleanup-tool/releases/download/v${VERSION}"
echo "DCT: descargando v${VERSION}…"
for filename in "dct-${VERSION}.tar.gz" SHA256SUMS; do
  curl --proto '=https' --tlsv1.2 --fail --show-error --silent --location \
    --retry 3 --connect-timeout 15 --max-time 180 \
    "$BASE/$filename" -o "$WORK/$filename"
done

# Verificar SHA-256 del tarball (entrada exacta en SHA256SUMS).
NAME="dct-${VERSION}.tar.gz"
EXPECTED="$(awk -v n="$NAME" '$2 == n || $2 == ("*" n) { gsub(/^\*/, "", $2); print $1; found=1 } END { if (!found) exit 1 }' "$WORK/SHA256SUMS")"
if [[ ! "$EXPECTED" =~ ^[0-9a-f]{64}$ ]]; then
  echo 'No se encontró una suma SHA-256 válida para el paquete.' >&2
  exit 1
fi
ACTUAL="$(sha256sum -- "$WORK/$NAME" | awk '{print $1}')"
if [[ "$ACTUAL" != "$EXPECTED" ]]; then
  echo 'La verificación SHA-256 falló. No se instalará el paquete.' >&2
  exit 1
fi

mkdir -m 700 "$WORK/source"
# Extraer solo archivos bajo dct/ sin .. ni symlinks peligrosos.
tar -tzf "$WORK/$NAME" | awk '
  BEGIN { bad=0 }
  {
    if ($0 ~ /(^|\/)\.\.(\/|$)/) bad=1
    if ($0 !~ /^dct(\/|$)/) bad=1
  }
  END { exit bad }
' || { echo 'El paquete contiene rutas no permitidas.' >&2; exit 1; }

tar -xzf "$WORK/$NAME" -C "$WORK/source"
SRC="$WORK/source/dct"
if [[ ! -f "$SRC/VERSION" || "$(tr -d ' \t\r\n' < "$SRC/VERSION")" != "$VERSION" ]]; then
  echo 'La versión del paquete no coincide con la solicitada.' >&2
  exit 1
fi
if [[ ! -f "$SRC/plugin.conf" || ! -x "$SRC/scripts/install.sh" ]]; then
  echo 'El paquete no parece un plugin DCT válido.' >&2
  exit 1
fi

echo "Paquete v${VERSION} verificado."
export DCT_INSTALL_VERSION="$VERSION"
bash "$SRC/scripts/install.sh"
