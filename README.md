# DCT · DirectAdmin Cleanup Tool

Plugin **v0.2.0** para **DirectAdmin con skin Evolution**. Cada cliente revisa únicamente su propia cuenta. El panel **admin** (root) permite ayudar cuenta por cuenta, comprobar actualizaciones desde GitHub y aplicarlas con verificación SHA-256. No limpia carpetas del sistema.

Muestra cuota asignada, espacio ocupado/libre y candidatos con nombre, ubicación, bloques ocupados y fecha de modificación. Al seleccionar elementos calcula el ahorro estimado. Después del borrado vuelve a consultar la cuota; no presenta el ahorro estimado como recuperación real verificada.

Puerto de [CCT · cPanel Cleanup Tool](https://github.com/denialhost/cpanel-cleanup-tool) (mismo autor).

## Integración y lectura

La barra de uso separa **Correo, Web, Bases de datos, Respaldos, Registros y Otros** cuando el desglose está disponible. El correo se mide con `du` bajo `~/imap` (y `~/mail` si existe). Las bases de datos se consultan con el CLI `mysql` y `--defaults-extra-file=/usr/local/directadmin/conf/my.cnf` cuando el proceso puede leerlo (admin root); en nivel usuario esa categoría puede omitirse.

La entrada de menú es **Limpieza de espacio**. La interfaz va embebida en el skin Evolution (CSS/JS inline). El pie muestra `DCT v0.2.0 · DenialHost` con enlace a [denialhost.com](https://denialhost.com).

## Capturas de pantalla

Capturas de **demostración con datos ficticios** (dominios tipo `ejemplo.cl`). No corresponden a un servidor real ni a cuentas de clientes.

| Listado admin | Cuenta con desglose |
| --- | --- |
| [![Listado demo de cuentas](docs/screenshots/admin-accounts.jpg)](docs/screenshots/admin-accounts.jpg) | [![Vista de cuenta con cuota y desglose](docs/screenshots/account-overview.jpg)](docs/screenshots/account-overview.jpg) |

| Análisis y candidatos | Confirmación de borrado |
| --- | --- |
| [![Resultados de análisis](docs/screenshots/analysis-results.jpg)](docs/screenshots/analysis-results.jpg) | [![Diálogo ELIMINAR](docs/screenshots/delete-confirm.jpg)](docs/screenshots/delete-confirm.jpg) |

[Ver la sección Actualizaciones del panel admin](docs/screenshots/updates.jpg).

## Instalación desde GitHub

Repositorio: [denialhost/directadmin-cleanup-tool](https://github.com/denialhost/directadmin-cleanup-tool). Descargas: [releases](https://github.com/denialhost/directadmin-cleanup-tool/releases).

Como **root** en cada servidor DirectAdmin (Evolution, Perl 5.26+):

```bash
curl --proto '=https' --tlsv1.2 -fsSL \
  https://github.com/denialhost/directadmin-cleanup-tool/releases/download/v0.2.0/install-dct.sh \
  -o /root/install-dct.sh
bash /root/install-dct.sh 0.2.0
```

El instalador descarga `dct-0.2.0.tar.gz` y `SHA256SUMS`, verifica SHA-256, instala en `/usr/local/directadmin/plugins/dct` y deja la propiedad `diradmin:diradmin`. Si ya había una versión, la respalda temporalmente y la restaura si falla el proceso. Para actualizar a una versión nueva, vuelve a ejecutar el instalador con ese número. No hay actualizaciones automáticas en segundo plano.

Tras instalar, cada usuario verá **Limpieza de espacio** en el menú. En **Admin → Limpieza de espacio** puedes listar cuentas, analizar/borrar y usar **Actualizaciones**.

## Actualización

### Desde el panel admin

1. Entra como admin root a **Limpieza de espacio**.
2. En **Actualizaciones**, pulsa **Buscar actualización**.
3. Si hay una release usable, pulsa **Actualizar a vX.Y.Z** y confirma.

El panel descarga `install-dct.sh` + `SHA256SUMS`, verifica el hash, ejecuta el instalador y comprueba `VERSION`. Usa el mismo token CSRF de sesión que el resto de acciones.

### Por comando

```bash
bash /root/install-dct.sh 0.2.0
```

(o la versión concreta publicada).

## Instalación manual / Plugin Manager

```bash
tar -xzf dct-0.2.0.tar.gz
cd dct
bash scripts/install.sh
```

También puedes empaquetar el directorio e instalarlo con el **Plugin Manager** de DirectAdmin. El `id` del plugin es `dct`.

## Desinstalación

```bash
bash /usr/local/directadmin/plugins/dct/scripts/uninstall.sh
```

Desactiva el plugin (`active=no`). No borra los registros `~/.dct/audit` de las cuentas. Puedes eliminar después `/usr/local/directadmin/plugins/dct` si ya no lo necesitas.

## Requisitos

- DirectAdmin 1.7x con skin **Evolution**
- AlmaLinux 8 (u compatible) con **Perl 5.26+** (CGI, JSON::PP; sin DBD::mysql)
- `curl`, `sha256sum`, `tar`, `du`; recomendados `nice`, `ionice`, `timeout`
- `plugins_allowed_run_as=1` si usas `admin_run_as=root` (por defecto en DA recientes)
- Utiliza **Perl**, no el PHP empaquetado: mejor control de `openat`/`O_NOFOLLOW`, drop de privilegios y respuestas `.raw`

## Funciones

| Área | Descripción |
| --- | --- |
| Cuota y desglose | `user.conf` / `user.usage`, con fallback a `quota -u` en nivel usuario |
| Análisis | Papelera (`.trash`), logs rotados, respaldos, spam/papelera Maildir |
| Borrado | Vista previa + confirmación `ELIMINAR`; lotes de **100** (límite POST de DA ≈ 128 KiB) |
| Correo por fecha | Cuentas bajo `~/imap/<domain>/<box>/Maildir`; `ELIMINAR CORREOS` |
| Admin | Listado, impersonación con drop de privilegios, auditoría, actualizaciones |
| Reseller | Listado de cuentas propias; el borrado completo sobre homes ajenos requiere login-as o admin |
| Auditoría | `~/.dct/audit/YYYY-MM.log` (JSONL) |

## Seguridad

- Contención con `openat` / `O_NOFOLLOW` / `unlinkat` bajo el home (sin seguir symlinks hacia fuera).
- Acciones de usuario como ese UID; admin root hace drop antes del trabajo en disco.
- DirectAdmin **no** reenvía `Content-Type` ni cabeceras custom: el anti-CSRF usa un token de sesión (`SESSION_ID`/`SESSION_KEY`/`USERNAME`) incrustado como `window.DCT_CFG` y enviado en `?csrf=`, más comprobación de `Referer` del mismo host.
- Identidad desde `USERNAME` (también se acepta `REMOTE_USER` / `HTTP_REMOTE_USER` si existen).
- POST form-urlencoded `payload=<json>` (cuerpo en la variable de entorno `POST`, máx. ~128 KiB).
- Entradas allowlist; ejecución solo en forma de lista (`open3` / `curl`).
- DOM con `textContent` / `createElement` (sin `innerHTML` de datos del servidor).
- Vista previa y confirmación explícita; auditoría de borrados; `nice`/`ionice`/`timeout` en mediciones.
- Sin endpoints de debug en el release.

## Diferencias respecto a CCT (cPanel)

| CCT | DCT |
| --- | --- |
| Python + LiveAPI/UAPI | Perl + FS / `user.conf` / mysql CLI / `quota -u` |
| Correo `~/mail` + expunge UAPI | `~/imap/.../Maildir` + unlink tras revalidar UID/huella |
| Lotes de borrado 250 | Lotes de **100** (límite POST de DirectAdmin) |
| Batch SQLite | Inventario JSONL en `/tmp/dct-batch-UID` |
| WHM update in-app | Panel admin `update_check` / `update_apply` + `install-dct.sh` |

## Comprobaciones

```bash
export PERL5LIB=$PWD/lib
find lib -name '*.pm' -print0 | xargs -0 -n1 perl -c
perl -c admin/index.html admin/api.raw user/index.html user/api.raw
node --check assets/app.bundle.js assets/admin.bundle.js
bash -n install-dct.sh scripts/*.sh
python3 tools/package.py
```

Smoke API (en el servidor, con sesión simulada):

```bash
cd /usr/local/directadmin/plugins/dct
env -i PATH="$PATH" PERL5LIB="$PWD/lib" \
  USERNAME=USUARIO SESSION_ID=demo SESSION_KEY=demo \
  REQUEST_METHOD=GET QUERY_STRING='action=quota' \
  HTTP_HOST=127.0.0.1 \
  ./user/api.raw | head
```

La primera línea de cada `.raw` debe ser `HTTP/1.1 …` y debe haber una línea en blanco antes del JSON.

## Publicar una release

1. Actualiza `VERSION`, `plugin.conf`, constantes en `lib/DCT.pm`, pies de página y este README.
2. Publica en GitHub un release con etiqueta `v` + versión (p. ej. `v0.2.0`) apuntando al commit revisado.
3. El workflow valida y adjunta `dct-VERSION.tar.gz`, `install-dct.sh`, `VERSION` y `SHA256SUMS` (LF) a esa release.

## Referencias

- [Estructura de plugins DirectAdmin](https://docs.directadmin.com/developer/plugins/structure.html)
- [CCT (origen cPanel)](https://github.com/denialhost/cpanel-cleanup-tool)
- [DenialHost](https://denialhost.com)
