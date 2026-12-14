#!/bin/bash
# Instala o actualiza DCT en /usr/local/directadmin/plugins/dct.
# Conserva un respaldo temporal de la instalación anterior y la restaura si falla.
set -euo pipefail

SRC="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
DEST="/usr/local/directadmin/plugins/dct"

echo "DCT: instalando desde $SRC"

if [[ "$(id -u)" -ne 0 ]]; then
  echo "Ejecuta install.sh como root." >&2
  exit 1
fi
if [[ ! -d /usr/local/directadmin/plugins ]]; then
  echo "No se encontró DirectAdmin en /usr/local/directadmin." >&2
  exit 1
fi
if [[ ! -f "$SRC/plugin.conf" || ! -f "$SRC/VERSION" ]]; then
  echo "Fuente inválida: faltan plugin.conf o VERSION." >&2
  exit 1
fi

EXPECTED_VERSION="${DCT_INSTALL_VERSION:-}"
if [[ -n "$EXPECTED_VERSION" ]]; then
  GOT="$(tr -d ' \t\r\n' < "$SRC/VERSION")"
  if [[ "$GOT" != "$EXPECTED_VERSION" ]]; then
    echo "VERSION del árbol ($GOT) no coincide con $EXPECTED_VERSION." >&2
    exit 1
  fi
fi

BACKUP=""
restore() {
  if [[ -n "${BACKUP:-}" && -d "$BACKUP" ]]; then
    echo "DCT: restaurando la versión anterior desde $BACKUP…" >&2
    rm -rf -- "$DEST"
    mv -- "$BACKUP" "$DEST"
    BACKUP=""
  fi
}
cleanup_backup() {
  if [[ -n "${BACKUP:-}" && -d "$BACKUP" ]]; then
    rm -rf -- "$BACKUP"
    BACKUP=""
  fi
}
trap 'restore' ERR

if [[ "$SRC" != "$DEST" ]]; then
  if [[ -d "$DEST" ]]; then
    BACKUP="$(mktemp -d /tmp/dct-backup.XXXXXXXX)"
    rmdir -- "$BACKUP"
    cp -a -- "$DEST" "$BACKUP"
  fi
  mkdir -p -- "$DEST"
  (
    CDPATH= cd -- "$SRC"
    tar -cf - \
      --exclude='.git' \
      --exclude='artifacts' \
      .
  ) | ( CDPATH= cd -- "$DEST" && tar -xf - )
fi

PLUGIN_DIR="$DEST"

chmod 755 "$PLUGIN_DIR" \
  "$PLUGIN_DIR/admin" "$PLUGIN_DIR/user" "$PLUGIN_DIR/reseller" \
  "$PLUGIN_DIR/hooks" "$PLUGIN_DIR/scripts" "$PLUGIN_DIR/images" "$PLUGIN_DIR/assets" \
  "$PLUGIN_DIR/lib" 2>/dev/null || true
find "$PLUGIN_DIR/admin" "$PLUGIN_DIR/user" "$PLUGIN_DIR/reseller" -type f \( -name '*.html' -o -name '*.raw' \) -exec chmod 755 {} \;
find "$PLUGIN_DIR/scripts" -type f -name '*.sh' -exec chmod 755 {} \;
find "$PLUGIN_DIR/lib" -type f -name '*.pm' -exec chmod 644 {} \;
find "$PLUGIN_DIR/assets" "$PLUGIN_DIR/images" -type f -exec chmod 644 {} \; 2>/dev/null || true
find "$PLUGIN_DIR/hooks" -type f -exec chmod 644 {} \; 2>/dev/null || true
chmod 644 "$PLUGIN_DIR/plugin.conf" "$PLUGIN_DIR/VERSION" 2>/dev/null || true
[[ -f "$PLUGIN_DIR/README.md" ]] && chmod 644 "$PLUGIN_DIR/README.md" || true
[[ -f "$PLUGIN_DIR/CHANGELOG.md" ]] && chmod 644 "$PLUGIN_DIR/CHANGELOG.md" || true
[[ -f "$PLUGIN_DIR/install-dct.sh" ]] && chmod 755 "$PLUGIN_DIR/install-dct.sh" || true

CONF="$PLUGIN_DIR/plugin.conf"
tmp="$CONF.tmp.$$"
sed 's/^installed=.*/installed=yes/; s/^active=.*/active=yes/' "$CONF" > "$tmp"
VER="$(tr -d ' \t\r\n' < "$PLUGIN_DIR/VERSION")"
if grep -q '^version=' "$tmp"; then
  sed -i "s/^version=.*/version=$VER/" "$tmp"
else
  printf 'version=%s\n' "$VER" >> "$tmp"
fi
mv "$tmp" "$CONF"

if getent passwd diradmin >/dev/null 2>&1; then
  chown -R diradmin:diradmin "$PLUGIN_DIR"
fi

if [[ -n "$EXPECTED_VERSION" ]]; then
  GOT="$(tr -d ' \t\r\n' < "$PLUGIN_DIR/VERSION")"
  if [[ "$GOT" != "$EXPECTED_VERSION" ]]; then
    echo "La instalación terminó pero VERSION ($GOT) no es $EXPECTED_VERSION." >&2
    exit 1
  fi
fi

cleanup_backup
trap - ERR

echo "DCT: instalación completada en $PLUGIN_DIR (v$(tr -d ' \t\r\n' < "$PLUGIN_DIR/VERSION"))."
echo "Verifica el menú «Limpieza de espacio» en DirectAdmin (Plugin Manager si hace falta)."
exit 0
