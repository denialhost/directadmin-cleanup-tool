# Changelog

## 0.3.2 — 2026-12-15

### Fixed
- Second-pass i18n: remaining hard-coded Spanish in `assets/app.bundle.js` (report download, usage legend, pagination, progress counts, demo delete title, default request error, filesystem storage note) and language-aware report filename (`dct-results.txt` / `dct-resultados.txt`).
- Perl API/scan/quota/batch/mail/path/account/audit/update user-facing errors, reasons, and notes now go through `DCT::I18N`.

### Added
- CI check `tools/check_i18n.py`: EN/ES key-set parity and no Spanish-only hard-coded UI in shipped JS/HTML.

### Changed
- Plugin version 0.3.2; footer `DCT v0.3.2 · DenialHost`.

## 0.3.1 — 2026-12-15

### Fixed
- Hard-coded Spanish left in `assets/app.bundle.js` with `LANGUAGE=en` (primary account label, “Account analyzed”, “Reviewing files/mail”, plus related mail/scan progress copy).
- `const t = totals(...)` shadowed the i18n `t()` helper in the plan and confirm flows.

### Changed
- Plugin version 0.3.1; footer `DCT v0.3.1 · DenialHost`.

## 0.3.0 — 2026-12-15

### Added
- Bilingual UI (English + Chilean Spanish) driven by DirectAdmin `$ENV{LANGUAGE}` via `lib/DCT/I18N.pm`.
- Message catalog shared by Perl HTML and JS (`window.DCT_CFG.messages`); confirm words follow the UI language.
- Menu hooks switch **Space cleanup** / **Limpieza de espacio** with DirectAdmin `LANGUAGE` conditionals.

### Changed
- Plugin version 0.3.0; footer `DCT v0.3.0 · DenialHost`.
- README documents language detection order and bilingual install/update labels.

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
