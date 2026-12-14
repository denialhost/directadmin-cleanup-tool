#!/bin/sh
# Desactiva DCT. No borra homes de clientes ni logs ~/.dct.
set -eu
PLUGIN_DIR="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"

if [ "$(id -u)" -ne 0 ]; then
  echo "Ejecuta uninstall.sh como root." >&2
  exit 1
fi

CONF="$PLUGIN_DIR/plugin.conf"
if [ -f "$CONF" ]; then
  tmp="$CONF.tmp.$$"
  sed 's/^active=.*/active=no/; s/^installed=.*/installed=no/' "$CONF" > "$tmp"
  mv "$tmp" "$CONF"
fi

echo "DCT: plugin desactivado. Puedes eliminar $PLUGIN_DIR si ya no lo necesitas."
echo "Los registros ~/.dct/audit de cada cuenta se conservan."
exit 0
