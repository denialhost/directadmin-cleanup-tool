# DCT · DirectAdmin Cleanup Tool

**DCT** is a DirectAdmin plugin (v0.3.1) for the **Evolution** skin. End users review cleanup candidates inside their own home directory. Admin (root) can work account by account, check for GitHub releases, and apply updates with SHA-256 verification. DCT does **not** clean system paths outside customer homes.

It shows quota, used/free space, and candidates (name, path, on-disk size, last modified). Selecting items shows an **estimated** reclaim amount. After deletion, DCT refreshes quota; it does not treat that estimate as a verified reclaim.

This is a DirectAdmin port of [CCT · cPanel Cleanup Tool](https://github.com/denialhost/cpanel-cleanup-tool) by the same author.

## Language (English / Spanish)

The in-panel UI is **bilingual**: English and Chilean Spanish (`es-CL` copy). It follows the DirectAdmin panel language of the logged-in account (admin and user). Any other language falls back to **English**.

Detection lives in one helper (`lib/DCT/I18N.pm`):

1. **`$ENV{LANGUAGE}`** (primary) — DirectAdmin 1.716+ Evolution sets this for plugin scripts (admin as root and user as the account Unix user), following the account’s `user.conf` `language=` live, per request (for example `LANGUAGE=en` or `LANGUAGE=es`).
2. Normalize: lowercase; take the part before `_`, `-`, or `.`. If that code is `es` → Spanish; anything else → English.
3. If `LANGUAGE` is unset/empty only: optional **`HTTP_ACCEPT_LANGUAGE`** first tag (same normalize).
4. Default: English.

Menu hooks use DirectAdmin’s `|*if LANGUAGE="es"|…|*endif|` so **Limpieza de espacio** / **Space cleanup** match the panel language. Confirmation words follow the UI language (`DELETE` / `DELETE MAIL` in English, `ELIMINAR` / `ELIMINAR CORREOS` in Spanish); the server accepts both.

Footer: `DCT v0.3.1 · DenialHost` (link to [denialhost.com](https://denialhost.com)).

## Features

| Area | What it does |
| --- | --- |
| Quota & breakdown | Reads DirectAdmin `user.conf` / `user.usage`, with a `quota -u` fallback at user level when needed. Usage bar categories: mail, web, databases, backups, logs, other when available. |
| Scan | Trash (`.trash`), rotated logs, backups, Maildir spam/trash. |
| Delete | Preview + type the confirm word (`DELETE` / `ELIMINAR`). Deletes in batches of **100** (DirectAdmin POST body limit ≈ 128 KiB). |
| Mail by date | Mailboxes under `~/imap/<domain>/<box>/Maildir`; confirm with `DELETE MAIL` / `ELIMINAR CORREOS`. |
| Admin | Account list, per-account cleanup (privilege drop before disk work), audit viewer, built-in updater (**Updates** / **Actualizaciones**). |
| Reseller | Lists own accounts; full cleanup of another user’s home needs login-as or admin. |
| Audit | JSONL logs at `~/.dct/audit/YYYY-MM.log` in each account home. |

## Screenshots

Demo screenshots with **fictional** data (domains like `ejemplo.cl`). They are not from a live customer server. Labels in the images may show the Spanish UI; the live panel switches with `LANGUAGE`.

| Admin account list | Account overview |
| --- | --- |
| [![Admin account list](docs/screenshots/admin-accounts.jpg)](docs/screenshots/admin-accounts.jpg) | [![Quota and usage breakdown](docs/screenshots/account-overview.jpg)](docs/screenshots/account-overview.jpg) |

| Scan results | Delete confirmation |
| --- | --- |
| [![Analysis results](docs/screenshots/analysis-results.jpg)](docs/screenshots/analysis-results.jpg) | [![Delete confirmation dialog](docs/screenshots/delete-confirm.jpg)](docs/screenshots/delete-confirm.jpg) |

[Admin Updates panel](docs/screenshots/updates.jpg).

## Requirements

- DirectAdmin 1.7x with **Evolution**
- AlmaLinux 8 (or compatible) with **Perl 5.26+** (CGI, JSON::PP; no `DBD::mysql`)
- `curl`, `sha256sum`, `tar`, `du` (recommended: `nice`, `ionice`, `timeout`)
- `plugins_allowed_run_as=1` when using `admin_run_as=root` (default on recent DirectAdmin)
- Install and update as **root** on the DirectAdmin server

## Installation

Repository: [denialhost/directadmin-cleanup-tool](https://github.com/denialhost/directadmin-cleanup-tool). Packages: [Releases](https://github.com/denialhost/directadmin-cleanup-tool/releases).

As **root** (after `v0.3.1` is published):

```bash
curl --proto '=https' --tlsv1.2 -fsSL https://github.com/denialhost/directadmin-cleanup-tool/releases/download/v0.3.1/install-dct.sh -o /root/install-dct.sh && bash /root/install-dct.sh 0.3.1
```

The installer downloads `dct-0.3.1.tar.gz` and `SHA256SUMS`, verifies SHA-256, installs into `/usr/local/directadmin/plugins/dct`, and sets ownership to `diradmin:diradmin`. If a previous version exists, it keeps a temporary backup and restores it if install fails. Re-run with a newer version number to upgrade. There is no background auto-update.

After install, users see **Space cleanup** / **Limpieza de espacio** in the menu. Admins use the admin plugin entry to list accounts and open **Updates** / **Actualizaciones**.

### Manual / Plugin Manager

```bash
tar -xzf dct-0.3.1.tar.gz
cd dct
bash scripts/install.sh
```

You can also package the tree and install it with DirectAdmin’s Plugin Manager. Plugin id: `dct`.

## Updating

### From the admin panel

1. Sign in as admin (root) and open the DCT plugin.
2. Under **Updates** / **Actualizaciones**, click **Check for update** / **Buscar actualización**.
3. If a usable release is found, click **Update to vX.Y.Z** / **Actualizar a vX.Y.Z** and confirm.

The panel downloads `install-dct.sh` and `SHA256SUMS`, verifies the hash, runs the installer, and checks `VERSION`. It uses the same session CSRF token as other actions.

### From the command line

```bash
bash /root/install-dct.sh 0.3.1
```

Use the published version you want.

## Uninstall

```bash
bash /usr/local/directadmin/plugins/dct/scripts/uninstall.sh
```

This sets `active=no` in `plugin.conf`. It does **not** remove `~/.dct/audit` logs. You may delete `/usr/local/directadmin/plugins/dct` afterward if you no longer need the plugin.

## Security notes

- Path work stays under the account home via `openat` / `O_NOFOLLOW` / `unlinkat` (no following symlinks out of the home).
- User actions run as that UID; admin starts as root and drops privileges before disk work.
- DirectAdmin does not forward custom HTTP headers for plugins. CSRF uses a session token from `SESSION_ID` / `SESSION_KEY` / `USERNAME`, embedded as `window.DCT_CFG`, sent as `?csrf=`, plus a same-host `Referer` check.
- Identity comes from `USERNAME` (also accepts `REMOTE_USER` / `HTTP_REMOTE_USER` when present).
- POST bodies are form-urlencoded `payload=<json>` (DirectAdmin `POST` env, max ~128 KiB).
- Commands run as argument lists (`open3` / `curl`); DOM uses `textContent` / `createElement` (no `innerHTML` of server data).
- Deletes require preview and explicit confirmation; deletions are audited; measurements use `nice` / `ionice` / `timeout` where available.
- Release builds ship without debug endpoints.

## Troubleshooting

**Menu entry missing**  
Confirm the plugin is active (`active=yes` in `plugin.conf`) and reload DirectAdmin. Users need Evolution; the plugin id is `dct`.

**UI language wrong**  
DCT follows `$ENV{LANGUAGE}` from DirectAdmin (see [Language](#language-english--spanish)). Set the account language in the DirectAdmin panel; other codes fall back to English.

**Quota looks empty or wrong as a user**  
DCT prefers DirectAdmin usage files, then falls back to `quota -u`. Database sizes need readable MySQL defaults (typically admin/root); at user level that category may be omitted.

**Delete or large selection fails**  
Keep batches small (UI uses 100). DirectAdmin caps the POST environment at about 128 KiB.

**In-panel update fails**  
Only admin/root can update. Confirm GitHub releases are reachable from the server, the release has the four assets (`dct-X.Y.Z.tar.gz`, `SHA256SUMS`, `install-dct.sh`, `VERSION`), and no other update holds the lockfile.

**API smoke check (on the server)**  

```bash
cd /usr/local/directadmin/plugins/dct
env -i PATH="$PATH" PERL5LIB="$PWD/lib" \
  USERNAME=USER SESSION_ID=demo SESSION_KEY=demo LANGUAGE=en \
  REQUEST_METHOD=GET QUERY_STRING='action=quota' \
  HTTP_HOST=127.0.0.1 \
  ./user/api.raw | head
```

Each `.raw` response should start with `HTTP/1.1 …` and a blank line before the JSON body.

## Compared with CCT (cPanel)

| CCT | DCT |
| --- | --- |
| Python + LiveAPI/UAPI | Perl + filesystem / `user.conf` / `mysql` CLI / `quota -u` |
| Mail under `~/mail` + UAPI expunge | `~/imap/.../Maildir` + unlink after UID/fingerprint checks |
| Delete batches of 250 | Batches of **100** (DirectAdmin POST limit) |
| SQLite batch store | JSONL inventory under `/tmp/dct-batch-UID` |
| WHM in-app update | Admin Updates panel → `install-dct.sh` |

## Publishing a release (maintainers)

1. Bump `VERSION`, `plugin.conf`, `lib/DCT.pm`, footers, and this README.
2. Create a GitHub release tagged `v` + version (for example `v0.3.1`) on the reviewed commit.
3. The release workflow validates the tree and attaches `dct-VERSION.tar.gz`, `install-dct.sh`, `VERSION`, and `SHA256SUMS` (LF line endings).

## License

No `LICENSE` file is published in this repository yet. Check the [GitHub project](https://github.com/denialhost/directadmin-cleanup-tool) for the licensing terms the owner applies.

## Credits

Built by **[DenialHost](https://denialhost.com)**.  
Based on [CCT · cPanel Cleanup Tool](https://github.com/denialhost/cpanel-cleanup-tool).  
DirectAdmin plugin layout: [plugin structure docs](https://docs.directadmin.com/developer/plugins/structure.html).
