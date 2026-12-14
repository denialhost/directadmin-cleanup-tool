#!/bin/bash
# Actualiza DCT reutilizando install.sh del árbol actual (copia local).
# Para actualizar desde GitHub usa: bash install-dct.sh X.Y.Z
set -euo pipefail
PLUGIN_DIR="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
echo "DCT: actualizando desde $PLUGIN_DIR"
bash "$PLUGIN_DIR/scripts/install.sh"
echo "DCT: actualización local completada."
exit 0
