# Technical details

[← Back to the README](../README.md)

## Vaults are rclone crypt folders

A vault is an [rclone crypt](https://rclone.org/crypt/) folder. CryptBridge uses the free tool rclone, so
you can always open your vaults with plain rclone too, even without CryptBridge: the emergency sheet
lists the commands. Existing rclone crypt vaults work as well.

CryptBridge does **not** build rclone or WinFsp into the program. [rclone](https://rclone.org)
(MIT License) runs as a separate program. The Windows program and the Linux setup use exactly the tested
rclone 1.76.0 and check every download against a checksum built into CryptBridge: from rclone.org first,
then from rclone's release on GitHub, then from the copy kept with the CryptBridge release. After a
CryptBridge update, the matching rclone is downloaded automatically. [WinFsp](https://winfsp.dev)
(GPLv3 with FLOSS exception) is installed by you from its official site. WinFsp - Windows File System
Proxy, Copyright (C) Bill Zissimopoulos, [github.com/winfsp/winfsp](https://github.com/winfsp/winfsp).

Each [release](https://github.com/burnersen/CryptBridge/releases) also keeps unchanged copies of rclone's
original ZIP files and of the WinFsp installer as a backup, together with both license texts. The
official download pages come first; install the WinFsp copy only if WinFsp is not installed yet.

## Streaming settings (rclone options)

Used by the server mount (the server's WebDAV reads from that mount) and by a Windows drive with the use
*Films and large files*, the default:

| rclone option | Value | Why |
|---|---|---|
| `--buffer-size` | 128M (Windows: Settings > Memory) | absorbs network hiccups in memory |
| `--vfs-read-chunk-size` / `-limit` | 64M / 1G | fast start of a film, then large reads |
| `--vfs-cache-mode` | full | reads and writes go through a disk cache |
| `--vfs-cache-max-size` | 20G (server: half the free space at most) | keeps the disk from filling up |
| `--vfs-cache-min-free-space` | 10G Windows / 5G server | emergency brake for the disk |
| `--vfs-read-ahead` | 128M | reads ahead of the player |
| `--dir-cache-time` / `--poll-interval` | 24h / 1m | fast browsing; the cloud reports changes every minute |

In the Windows program, every cloud vault has a use that sets `--vfs-read-chunk-size`, `-limit`,
`--vfs-read-ahead`, `--vfs-read-chunk-streams`, `--vfs-write-back` and `--vfs-cache-max-age`:
[What a vault is used for](windows-app.md#what-a-vault-is-used-for). The values live in
`windows/internal/tuning`. The server always uses the film values.

rclone's control API listens on `127.0.0.1` only, with a random password per start. The password reaches
rclone through the environment, not the command line.

On the server, every vault's mount has the control API too (`--rc`), for the traffic view
(`cryptbridge traffic`): on a Unix socket, `/run/cryptbridge/NUMBER/rc.sock`, in a folder that systemd
creates with mode 0700 for the desktop user (`RuntimeDirectory=`) and removes when the vault stops. Only
that user, who runs the mount and holds its keys anyway, and root may reach it, so it has no password
(`--rc-no-auth`) and no network port. The view only reads `core/stats`, `core/transferred` and
`vfs/stats`; a transfer to `cbvault:` is an upload, one from it a download, as in the Windows program.

The server's tray icon (`/usr/local/lib/cryptbridge/tray.py`, Python with GTK 3, written by the setup)
runs `cryptbridge traffic --json` every two seconds, in a thread of its own so the panel never waits,
and draws its icon with cairo. It uses `Gtk.StatusIcon`, which the XFCE panel shows with a tooltip and
a click of its own. A lock in `/run/user/UID` per display keeps it to one icon per desktop session.

`--no-modtime` is used for the server's WebDAV only. The drives keep real file dates: the clouds deliver
them with every folder listing, so they cost nothing, and you can sort by date.

Dropbox accounts get `batch_mode off`. With rclone's default batch uploads, a key check that rclone drops
from its cache ends the upload batcher of the same Dropbox folder, and every later upload fails with
*batcher is shutting down*.

Vaults on the PC do not need any of the streaming values: they use `--vfs-cache-mode writes`,
`--vfs-cache-max-age 1m` and `--dir-cache-time 10s`.

## The rescue file

`CryptBridge-Rescue.html` opens a vault in a web browser, without CryptBridge and without rclone. It is a
second, independent reading of the [rclone crypt format](https://rclone.org/crypt/#file-formats), in
JavaScript:

- **Keys:** scrypt (N=16384, r=8, p=1) of password and salt gives the key of the contents, the key of the
  names and the names' tweak.
- **Contents:** blocks of 64 KiB sealed with NaCl secretbox (XSalsa20, Poly1305). A wrong key or a changed
  byte is noticed in every block.
- **Names:** AES-256 in EME mode, written as base32, base64 or base32768; also rclone's *obfuscate* and
  *off*.

The sources are in [`rescue/`](../rescue): `src/crypt.js` (the format), `src/app.js` (the page), and
three unchanged library files in `vendor/` (tweetnacl, scrypt-js, aes-js; the build checks their SHA-256).
`node rescue/build.mjs` puts everything into the one file `windows/internal/rescue/CryptBridge-Rescue.html`,
which the Windows program carries inside and every release has as a file of its own. It needs nothing but
Node; no packages are installed.

The page allows itself nothing but its own script and style, by their checksums (Content Security
Policy): it cannot load anything and cannot connect to anything. To save a whole vault it uses the
browser's folder access (Edge, Chrome); other browsers save file by file.

Tests: `node --test rescue/test/crypt.test.mjs` lets real rclone write vaults in every kind of name
encryption and checks that the page's code gets every name and every byte back, that wrong keys are
noticed and that damaged files are told apart (set `CRYPTBRIDGE_TEST_RCLONE` to an rclone).
`rescue/test/page.browser.mjs` drives the finished page in Chromium (needs Playwright).

## Building from source

Windows program (Go 1.27 as set in `windows/go.mod`, PowerShell 7):

```powershell
pwsh -File windows\build.ps1
```

The version lives in one place, the file `VERSION`; the build script writes it into the program, its file
properties and `linux/setup.sh`. Tests: `go test ./...` in `windows/`, `bash linux/tests/functions_test.sh`.

Every pull request and every push to `main` is tested by `.github/workflows/ci.yml`: the Go tests on
Windows with exactly the pinned rclone, the tests of the Linux setup, and the rescue file against real
rclone. The actions of all workflows are pinned to a commit.

Releases are built by GitHub with `.github/workflows/release.yml`: push a tag such as `v0.12.0` (equal
to `VERSION`), or start it on `main` under *Actions > Release > Run workflow*, which makes the tag from
`VERSION`. On a fresh Windows machine it collects the backup copies
(`windows/release-assets.ps1`), runs the tests with exactly the pinned rclone, builds `CryptBridge.exe`
(`windows/build.ps1`) and publishes the release. Its text is the backup part followed by
`.github/release-notes/<version>.md`, which has to be in the tagged commit. If any step fails, nothing
is published. Every release carries `SHA256SUMS` and GitHub's attestation of where its files were built. Ticking *dry run* (any branch) runs all of it without signing, tagging or publishing.

Code signing through the SignPath Foundation is prepared in the same workflow and stays off until it is
set up: [`.signpath/README.md`](../.signpath/README.md). Only `CryptBridge.exe` is ever signed; the
policy is [CODE_SIGNING.md](../CODE_SIGNING.md).

What the Linux setup installs and changes is listed in [Linux server](linux-server.md#what-the-setup-does).
