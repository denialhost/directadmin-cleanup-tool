# Changelog

## 0.2.0 — 2026-12-14

### Added
- Public `install-dct.sh` installer: downloads from GitHub Releases, verifies SHA-256, restores the previous install if update fails.
- Packaging via `tools/package.py` and `.github/workflows/release.yml` (validation plus `dct-X.Y.Z.tar.gz`, `install-dct.sh`, `VERSION`, `SHA256SUMS` with LF endings).
- Admin-panel updater (`update_check` / `update_apply`) with session CSRF, lockfile, and Spanish UI messages.
- Demo screenshots under `docs/screenshots/`.
- `CHANGELOG.md` and public README.

### Changed
- Plugin version 0.2.0; footer `DCT v0.2.0 · DenialHost`.
- `scripts/install.sh` installs into `/usr/local/directadmin/plugins/dct` with a temporary backup and `chown diradmin:diradmin`.

### Fixes carried from 0.1.x (live DirectAdmin testing)
- Auth via `USERNAME`, CSRF `?csrf=`, form-urlencoded POST `payload=`.
- Delete batches of 100 (DirectAdmin POST size limit).
- Quota fallback to `quota -u`; database sizes preloaded before privilege drop.
- `openat` / `unlinkat` constants, candidate classification, UTF-8 assets, dark theme contrast.

## 0.1.0 — 2026-12-14

- Initial DirectAdmin port of CCT (Perl): scan, delete, mail-by-date, admin/reseller/user views, audit logs under `~/.dct/audit`.
