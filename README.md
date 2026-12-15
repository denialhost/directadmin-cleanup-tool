# DCT · DirectAdmin Cleanup Tool

**DCT** is a DirectAdmin plugin (v0.2.0) for the **Evolution** skin. End users review cleanup candidates inside their own home directory. Admin (root) can work account by account, check for GitHub releases, and apply updates with SHA-256 verification. DCT does **not** clean system paths outside customer homes.

It shows quota, used/free space, and candidates (name, path, on-disk size, last modified). Selecting items shows an **estimated** reclaim amount. After deletion, DCT refreshes quota; it does not treat that estimate as a verified reclaim.

This is a DirectAdmin port of [CCT · cPanel Cleanup Tool](https://github.com/denialhost/cpanel-cleanup-tool) by the same author. The in-panel UI is in **Spanish**; menu labels below keep the Spanish wording with an English gloss.

## Features

| Area | What it does |
| --- | --- |
| Quota & breakdown | Reads DirectAdmin `user.conf` / `user.usage`, with a `quota -u` fallback at user level when needed. Usage bar categories: **Correo** (mail), **Web**, **Bases de datos** (databases), **Respaldos** (backups), **Registros** (logs), **Otros** (other) when available. |
| Scan | Trash (`.trash`), rotated logs, backups, Maildir spam/trash. |
| Delete | Preview + type **`ELIMINAR`** to confirm. Deletes in batches of **100** (DirectAdmin POST body limit ≈ 128 KiB). |
| Mail by date | Mailboxes under `~/imap/<domain>/<box>/Maildir`; confirm with **`ELIMINAR CORREOS`**. |
| Admin | Account list, per-account cleanup (privilege drop before disk work), audit viewer, built-in updater. |
| Reseller | Lists own accounts; full cleanup of another user’s home needs login-as or admin. |
| Audit | JSONL logs at `~/.dct/audit/YYYY-MM.log` in each account home. |

Menu entry: **Limpieza de espacio** (“Space cleanup”). Footer: `DCT v0.2.0 · DenialHost` (link to [denialhost.com](https://denialhost.com)).

## Screenshots

Demo screenshots with **fictional** data (domains like `ejemplo.cl`). They are not from a live customer server.

| Admin account list | Account overview |
| --- | --- |
| [![Admin account list](docs/screenshots/admin-accounts.jpg)](docs/screenshots/admin-accounts.jpg) | [![Quota and usage breakdown](docs/screenshots/account-overview.jpg)](docs/screenshots/account-overview.jpg) |

| Scan results | Delete confirmation |
| --- | --- |
| [![Analysis results](docs/screenshots/analysis-results.jpg)](docs/screenshots/analysis-results.jpg) | [![ELIMINAR confirmation dialog](docs/screenshots/delete-confirm.jpg)](docs/screenshots/delete-confirm.jpg) |

[Admin **Actualizaciones** (Updates) panel](docs/screenshots/updates.jpg).

## Requirements

- DirectAdmin 1.7x with **Evolution**
- AlmaLinux 8 (or compatible) with **Perl 5.26+** (CGI, JSON::PP; no `DBD::mysql`)
- `curl`, `sha256sum`, `tar`, `du` (recommended: `nice`, `ionice`, `timeout`)
- `plugins_allowed_run_as=1` when using `admin_run_as=root` (default on recent DirectAdmin)
- Install and update as **root** on the DirectAdmin server

## Installation

Repository: [denialhost/directadmin-cleanup-tool](https://github.com/denialhost/directadmin-cleanup-tool). Packages: [Releases](https://github.com/denialhost/directadmin-cleanup-tool/releases).

As **root**:

```bash
curl --proto '=https' --tlsv1.2 -fsSL https://github.com/denialhost/directadmin-cleanup-tool/releases/download/v0.2.0/install-dct.sh -o /root/install-dct.sh && bash /root/install-dct.sh 0.2.0
```

The installer downloads `dct-0.2.0.tar.gz` and `SHA256SUMS`, verifies SHA-256, installs into `/usr/local/directadmin/plugins/dct`, and sets ownership to `diradmin:diradmin`. If a previous version exists, it keeps a temporary backup and restores it if install fails. Re-run with a newer version number to upgrade. There is no background auto-update.

After install, users see **Limpieza de espacio** in the menu. Admins use **Admin → Limpieza de espacio** to list accounts and open **Actualizaciones** (Updates).

### Manual / Plugin Manager

```bash
tar -xzf dct-0.2.0.tar.gz
cd dct
bash scripts/install.sh
```

You can also package the tree and install it with DirectAdmin’s Plugin Manager. Plugin id: `dct`.

## Updating

### From the admin panel

1. Sign in as admin (root) and open **Limpieza de espacio**.
2. Under **Actualizaciones**, click **Buscar actualización** (“Check for update”).
3. If a usable release is found, click **Actualizar a vX.Y.Z** (“Update to …”) and confirm.

The panel downloads `install-dct.sh` and `SHA256SUMS`, verifies the hash, runs the installer, and checks `VERSION`. It uses the same session CSRF token as other actions.

### From the command line

```bash
bash /root/install-dct.sh 0.2.0
```

Use the published version you want (for example `0.2.1` when available).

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
  USERNAME=USER SESSION_ID=demo SESSION_KEY=demo \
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
| WHM in-app update | Admin **Actualizaciones** → `install-dct.sh` |

## Publishing a release (maintainers)

1. Bump `VERSION`, `plugin.conf`, `lib/DCT.pm`, footers, and this README.
2. Create a GitHub release tagged `v` + version (for example `v0.2.0`) on the reviewed commit.
3. The release workflow validates the tree and attaches `dct-VERSION.tar.gz`, `install-dct.sh`, `VERSION`, and `SHA256SUMS` (LF line endings).

## License

No `LICENSE` file is published in this repository yet. Check the [GitHub project](https://github.com/denialhost/directadmin-cleanup-tool) for the licensing terms the owner applies.

## Credits

Built by **[DenialHost](https://denialhost.com)**.  
Based on [CCT · cPanel Cleanup Tool](https://github.com/denialhost/cpanel-cleanup-tool).  
DirectAdmin plugin layout: [plugin structure docs](https://docs.directadmin.com/developer/plugins/structure.html).
