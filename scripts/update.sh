#!/bin/sh
# Actualiza DCT (reaplica permisos y marca installed/active).
set -eu
PLUGIN_DIR="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
echo "DCT: actualizando $PLUGIN_DIR"
sh "$PLUGIN_DIR/scripts/install.sh"
echo "DCT: actualización completada."
exit 0
