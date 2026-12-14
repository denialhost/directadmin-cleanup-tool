# Changelog

## 0.2.0 — 2026-12-14

### Añadido
- Instalador público `install-dct.sh` con descarga desde GitHub Releases, verificación SHA-256 y restauración si falla la actualización.
- Empaquetado `tools/package.py` y workflow `.github/workflows/release.yml` (validación + assets `dct-X.Y.Z.tar.gz`, `install-dct.sh`, `VERSION`, `SHA256SUMS` con LF).
- Actualizador en el panel admin (`update_check` / `update_apply`) con token CSRF de sesión, lockfile y mensajes en español.
- Capturas de demostración en `docs/screenshots/`.
- `CHANGELOG.md` y README al estilo del proyecto cPanel.

### Cambiado
- Versión del plugin a 0.2.0; pie de página `DCT v0.2.0 · DenialHost`.
- `scripts/install.sh` copia a `/usr/local/directadmin/plugins/dct` con respaldo temporal y `chown diradmin:diradmin`.

### Correcciones previas en 0.1.x (rama, servidor real)
- Auth por `USERNAME`, CSRF `?csrf=`, POST `payload=` form-urlencoded.
- Borrado en lotes de 100 (límite POST de DirectAdmin).
- Cuota con fallback a `quota -u`; BD precargadas antes de bajar privilegios.
- Constantes `openat`/`unlinkat`, clasificación de candidatos, utf8 de assets y tema oscuro.

## 0.1.0 — 2026-12-14

- Puerto inicial de CCT a DirectAdmin (Perl): análisis, borrado, correo por fecha, admin/reseller/user, auditoría `~/.dct/audit`.
