#!/bin/sh
# Instala DCT en DirectAdmin Plugin Manager / copia manual.
set -eu

PLUGIN_DIR="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
DA_PLUGINS="/usr/local/directadmin/plugins"
NAME="dct"

echo "DCT: instalando desde $PLUGIN_DIR"

if [ "$(id -u)" -ne 0 ]; then
  echo "Ejecuta install.sh como root." >&2
  exit 1
fi

if [ ! -d /usr/local/directadmin ]; then
  echo "No se encontró DirectAdmin en /usr/local/directadmin." >&2
  exit 1
fi

chmod 755 "$PLUGIN_DIR/admin" "$PLUGIN_DIR/user" "$PLUGIN_DIR/reseller" \
  "$PLUGIN_DIR/hooks" "$PLUGIN_DIR/scripts" "$PLUGIN_DIR/images" "$PLUGIN_DIR/assets" \
  "$PLUGIN_DIR/lib" 2>/dev/null || true

find "$PLUGIN_DIR/admin" "$PLUGIN_DIR/user" "$PLUGIN_DIR/reseller" -type f \( -name '*.html' -o -name '*.raw' \) -exec chmod 755 {} \;
find "$PLUGIN_DIR/scripts" -type f -name '*.sh' -exec chmod 755 {} \;
find "$PLUGIN_DIR/lib" -type f -name '*.pm' -exec chmod 644 {} \;
find "$PLUGIN_DIR/assets" "$PLUGIN_DIR/images" -type f -exec chmod 644 {} \;
chmod 644 "$PLUGIN_DIR/plugin.conf" "$PLUGIN_DIR/VERSION" 2>/dev/null || true

# Marcar instalado/activo
CONF="$PLUGIN_DIR/plugin.conf"
tmp="$CONF.tmp.$$"
sed 's/^installed=.*/installed=yes/; s/^active=.*/active=yes/' "$CONF" > "$tmp"
mv "$tmp" "$CONF"
chown diradmin:diradmin "$CONF" 2>/dev/null || true

# Si no estamos ya bajo plugins/, el administrador suele copiar antes.
if [ "$PLUGIN_DIR" != "$DA_PLUGINS/$NAME" ] && [ -d "$DA_PLUGINS" ]; then
  echo "Nota: el directorio actual no es $DA_PLUGINS/$NAME."
  echo "Copia el plugin ahí o instálalo con el Plugin Manager de DirectAdmin."
fi

echo "DCT: instalación completada. Abre el Plugin Manager si hace falta y verifica el menú «Limpieza de espacio»."
exit 0
