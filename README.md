# DCT · DirectAdmin Cleanup Tool

Plugin **v0.1.0** para **DirectAdmin 1.7x** (skin Evolution), portado desde [CCT / cPanel Cleanup Tool](https://github.com/denialhost/cpanel-cleanup-tool). Ayuda a recuperar espacio, revisar archivos candidatos y limpiar correo por fecha.

Cada usuario revisa solo su propia cuenta. El panel **admin** (root) lista cuentas y puede analizar/borrar dentro del home del cliente, con la misma confirmación y auditoría. El nivel **reseller** lista las cuentas que crea; el análisis/borrado completo sobre homes ajenos requiere entrar como el usuario o usar admin root.

## Por qué Perl (y no PHP)

DirectAdmin ejecuta los entry points del plugin como CGI y documenta el flujo clásico en Perl. Este entorno objetivo (AlmaLinux 8, Perl 5.26) garantiza **CGI** y **JSON::PP** sin dependencias extra (`DBD::mysql` no se usa). PHP empaquetado de DirectAdmin funcionaría, pero no aporta ventajas frente a:

- control fino de `openat` / `O_NOFOLLOW` / `unlinkat` para no seguir symlinks,
- bajada de privilegios (`admin_run_as=root` → drop al UID de la cuenta),
- y el formato `.raw` (status line HTTP + CRLF) que ya validamos en servidores reales.

## Instalación

### Plugin Manager

1. Empaqueta el directorio del plugin (debe contener `plugin.conf` en la raíz del tar):

```bash
cd /ruta/al/directadmin-cleanup-tool
tar -czf /root/dct-0.1.0.tar.gz \
  plugin.conf VERSION README.md \
  admin reseller user hooks scripts images assets lib
```

2. En **DirectAdmin → Admin → Plugin Manager**, instala el `.tar.gz`.
3. Verifica que el menú muestre **Limpieza de espacio** en usuario/reseller/admin.

### Copia manual

```bash
cp -a directadmin-cleanup-tool /usr/local/directadmin/plugins/dct
cd /usr/local/directadmin/plugins/dct
bash scripts/install.sh
```

Desinstalación (desactiva el plugin; no borra `~/.dct/audit` de los clientes):

```bash
bash /usr/local/directadmin/plugins/dct/scripts/uninstall.sh
```

Requisitos: DirectAdmin 1.7x, Evolution, AlmaLinux 8, Perl 5.26+, utilidades `du`/`nice`/`ionice`/`timeout` recomendadas. `admin_run_as=root` requiere `plugins_allowed_run_as=1` en `directadmin.conf`.

## Funciones

| Área | Qué hace |
| --- | --- |
| Cuota y desglose | Lee `user.conf` / `user.usage`; estima correo/web/logs/respaldos con `du` y MySQL vía `mysql --defaults-extra-file=/usr/local/directadmin/conf/my.cnf` |
| Análisis | Candidatos: papelera (`.trash`), logs rotados, respaldos, spam/papelera Maildir |
| Borrado | Vista previa + confirmación `ELIMINAR`; lotes de 250; revalidación de huella |
| Correo por fecha | Cuentas bajo `imap/<domain>/<box>`; alcance spam/papelera o todas; confirmación `ELIMINAR CORREOS` |
| Admin | Listado de cuentas, análisis/borrado impersonando al usuario, auditoría mensual |
| Auditoría | `~/.dct/audit/YYYY-MM.log` (JSONL) |

## Seguridad

- Contención con `openat`/`O_NOFOLLOW`/`unlinkat` bajo el home (o rutas de correo del home).
- Acciones de usuario como ese UID; admin root hace drop de privilegios antes del FS.
- CSRF/origen: POST JSON + cabecera `X-DCT-Request: 1` + comprobación de `Origin` / `Sec-Fetch-Site`.
- Entradas allowlist; `exec` solo en forma de lista (`open3`).
- DOM con `textContent` / `createElement` (sin `innerHTML` de datos del servidor).
- Dry-run/vista previa y confirmación explícita antes de borrar.
- Auditoría de borrados; `nice`/`ionice`/`timeout` en mediciones `du`.
- Sin endpoints de debug/test en el release.

## Layout del plugin

```
plugin.conf          # id=dct, author=DenialHost, admin_run_as=root
VERSION
admin/index.html     # UI admin (sin Content-Type; body del skin)
admin/api.raw        # API JSON con HTTP/1.1 status line
reseller/...
user/...
hooks/*_txt.html
images/
assets/              # CSS/JS embebidos en la página por DCT::UI
lib/DCT*.pm
scripts/{install,update,uninstall}.sh
```

Peculiaridades DirectAdmin respetadas:

1. `.html` **no** imprime `Content-Type`.
2. `.raw` empieza con `HTTP/1.1 200 OK` + CRLF (si no → 502).
3. CSS/JS van **inline**; cierres `</style>` / `</script>` reales en la plantilla.
4. Usuario en `REMOTE_USER` / `HTTP_REMOTE_USER`; datos en `/usr/local/directadmin/data/users/<user>/`.

## Diferencias respecto a CCT (cPanel)

| CCT (cPanel) | DCT (DirectAdmin) |
| --- | --- |
| Python 3.9 + LiveAPI/UAPI | Perl 5.26 + FS / `user.conf` / mysql CLI |
| Correo en `~/mail/...` | Correo en `~/imap/<domain>/<box>/Maildir` |
| Borrado de correo vía UAPI expunge GUID | `unlink` seguro tras revalidar UID + huella |
| DiskUsage clearcache/buildcache | Relectura de cuota/desglose (sin caché cPanel) |
| Feature Manager `cct` | Menú hooks DirectAdmin |
| Actualización in-app desde GitHub (WHM) | No portado (instala/actualiza con tar + scripts) |
| Batch SQLite en `/tmp/cct-batch-UID` | Inventario JSONL en `/tmp/dct-batch-UID` |
| Reseller N/A (solo WHM root) | Reseller: listado; borrado completo vía login-as o admin |

## Checklist de prueba (shell)

Sintaxis:

```bash
export PERL5LIB=/usr/local/directadmin/plugins/dct/lib
find admin user reseller lib -type f \( -name '*.html' -o -name '*.raw' -o -name '*.pm' \) -print0 \
  | xargs -0 -n1 perl -wc
node --check assets/app.bundle.js
node --check assets/admin.bundle.js
bash -n scripts/*.sh
```

API (en el servidor, con un usuario real; el proceso debe coincidir con `REMOTE_USER` en nivel user):

```bash
cd /usr/local/directadmin/plugins/dct

# Cuota
env -i PATH="$PATH" PERL5LIB="$PWD/lib" \
  REMOTE_USER=USUARIO REQUEST_METHOD=GET QUERY_STRING='action=quota' \
  ./user/api.raw | head

# Desglose
env -i PATH="$PATH" PERL5LIB="$PWD/lib" \
  REMOTE_USER=USUARIO REQUEST_METHOD=GET QUERY_STRING='action=storage' \
  ./user/api.raw | head

# Cuentas de correo
env -i PATH="$PATH" PERL5LIB="$PWD/lib" \
  REMOTE_USER=USUARIO REQUEST_METHOD=GET QUERY_STRING='action=mail_accounts' \
  ./user/api.raw | head

# Análisis corto (compat)
env -i PATH="$PATH" PERL5LIB="$PWD/lib" \
  REMOTE_USER=USUARIO REQUEST_METHOD=GET QUERY_STRING='action=scan' \
  ./user/api.raw | head

# Admin: listado (como root)
env -i PATH="$PATH" PERL5LIB="$PWD/lib" \
  REMOTE_USER=admin REQUEST_METHOD=GET QUERY_STRING='action=accounts' \
  ./admin/api.raw | head
```

Comprueba que la primera línea de cada `.raw` sea `HTTP/1.1 …` y que haya una línea en blanco antes del JSON. En la UI Evolution: abrir el plugin, analizar, seleccionar un candidato de prueba, confirmar con `ELIMINAR`, y revisar `~/.dct/audit/`.

## Créditos

DCT v0.1.0 — [DenialHost](https://denialhost.com). Basado en CCT para cPanel/WHM.
