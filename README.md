<div align="center">

# 🔐 CryptBridge

### Your cloud, locked with your own key. As easy to use as any other drive.

CryptBridge encrypts your files on your own PC before they go to **pCloud, Google Drive, OneDrive,
Dropbox or MEGA**, and shows them in Windows as a normal drive. Free, open source, and nobody holds the key but
you.

[![Latest release](https://img.shields.io/github/v/release/burnersen/CryptBridge?label=release&color=2ea043)](https://github.com/burnersen/CryptBridge/releases/latest)
[![License: GPLv3](https://img.shields.io/badge/License-GPLv3-blue.svg)](LICENSE)
![Windows 11](https://img.shields.io/badge/Windows-11-0078D4)
![Ubuntu / Debian](https://img.shields.io/badge/Linux-Ubuntu%20%7C%20Debian-E95420)
[![Ko-fi](https://img.shields.io/badge/Ko--fi-Support%20me-FF5E5B?logo=kofi&logoColor=white)](https://ko-fi.com/burnersen)

**[⬇️ Download for Windows](https://github.com/burnersen/CryptBridge/releases/latest)** · **[🚀 Quick start](#-quick-start)** · **[🌐 Website](https://tech.burnersen.de/en/tools/cryptbridge-en/)** · **[🔏 Code signing policy](CODE_SIGNING.md)** · **[☕ Buy me a coffee](https://ko-fi.com/burnersen)**

<sub>🇩🇪 Auf Deutsch: [tech.burnersen.de/tools/cryptbridge](https://tech.burnersen.de/tools/cryptbridge/)</sub>

</div>

> 💜 Happy with CryptBridge? A ⭐ on GitHub helps it qualify for free code signing, which makes the Windows warning go away for everyone.

> ⚠️ Free hobby software without warranty, use at your own risk. Keep backups and print every vault's emergency sheet: lost keys cannot be recovered.

## What it does

Your locked folder, a **vault**, shows up in Windows as a normal drive such as `Z:`. Everything is encrypted on your PC
before it reaches the cloud, so your provider only sees scrambled names and contents. Technically it is an
[rclone crypt](https://rclone.org/crypt/) folder, so existing rclone crypt vaults work too.

- 🔒 **Lock your cloud:** pCloud, Google Drive, OneDrive, Dropbox and MEGA, also several accounts at once.
- 💽 **Use it like any other drive:** one drive letter per vault, several vaults open side by side.
- 🔌 **Disks and USB sticks, too:** vaults without any cloud or account.
- 📺 **Films on the TV:** share your drives in the home network with Infuse, Kodi and other players.
- 🌍 **Stream from anywhere** *(optional)*: one script turns a Linux server into an HTTPS streaming server.
- 🆓 **Free, no lock-in:** no ads, no tracking, no account. The [rescue file](#-your-way-back-without-cryptbridge) opens any vault in a browser without CryptBridge.

<p align="center">
  <img src="docs/images/windows-status.png" alt="CryptBridge's Status tab (version 0.13.0): five vaults, four in the clouds pCloud, OneDrive, Google Drive and Dropbox and one on a USB drive, each as its own drive letter from Z: to V:, with the used and free space, the vault size and the files still being uploaded" width="420">
</p>

## 🚀 Quick start

**You need** Windows 11 (64-bit). CryptBridge installs [WinFsp](https://winfsp.dev/rel/) with one click and downloads
the tested rclone 1.76.0 itself, checked against a built-in checksum.

1. Download and start **`CryptBridge.exe`** from the [latest release](https://github.com/burnersen/CryptBridge/releases/latest). No installer, it lives in the system tray.
2. **Add your cloud account** (*Vaults tab > Add cloud account*). Google Drive needs [your own free Google app](docs/google-drive-app.md) first.
3. **Add a vault** (*Vaults tab > Add vault*): create a new one or open an existing one with its password and salt.
4. **Done.** The vault appears as a drive right away.

> [!WARNING]
> **Print the emergency sheet, or write down the password and the salt.** Without them nobody can open your vault, not even me.

## 🛟 Your way back, without CryptBridge

Every release carries **`CryptBridge-Rescue.html`**, one web page that opens a vault in your browser: choose the vault
folder, type password and salt, save your files. No CryptBridge, rclone or internet needed, on Windows, macOS and Linux.
Get it now, not on the day you need it, and keep a copy with your backups.

## 📖 More

- **[Full guide](MANUAL.md):** all features, security, troubleshooting, updating and uninstalling in detail.
- **Guides:** [Windows program](docs/windows-app.md) · [Cloud accounts](docs/cloud-accounts.md) · [LAN access](docs/lan-access.md) · [Linux server](docs/linux-server.md) · [Security](docs/security.md) · [Troubleshooting](docs/troubleshooting.md) · [Technical details](docs/technical.md)

## 🛡️ Windows SmartScreen

`CryptBridge.exe` is not code signed yet, so SmartScreen may warn: choose *More info* > *Run anyway*. Every release is
built by GitHub Actions from this repository, and free signing through the [SignPath Foundation](https://signpath.org)
is planned: see the [code signing policy](CODE_SIGNING.md).

## 📜 License

Free software under the [GPLv3](LICENSE) (`GPL-3.0-only`): free for everyone, at home or at work. Whoever passes it on must include the source under the same license. The official source is [github.com/burnersen/CryptBridge](https://github.com/burnersen/CryptBridge).

### Code signing and privacy

What is signed and what CryptBridge sends over the network (only to the cloud services you add, and the rclone download): [code signing policy](CODE_SIGNING.md#privacy-policy).

### rclone and WinFsp

CryptBridge does **not** build in rclone or WinFsp. [rclone](https://rclone.org) (MIT License) runs as a separate program. [WinFsp](https://winfsp.dev) (GPLv3 with FLOSS exception) is installed from its official site. WinFsp - Windows File System Proxy, Copyright (C) Bill Zissimopoulos, [github.com/winfsp/winfsp](https://github.com/winfsp/winfsp). Each release also keeps unchanged copies of both, with their license texts.

### Third-party components

The rescue file `CryptBridge-Rescue.html` contains [tweetnacl](https://github.com/dchest/tweetnacl-js)
(public domain), [scrypt-js](https://github.com/ricmoo/scrypt-js) and [aes-js](https://github.com/ricmoo/aes-js)
(both MIT License) and the alphabet of [base32768](https://github.com/Max-Sum/base32768) (MIT License).


The Windows program is built with these Go libraries. Each keeps its own license, and all of them are
compatible with the GPLv3:

<details>
<summary>Show the list</summary>

- **MIT License:** [Wails](https://github.com/wailsapp/wails) with [go-webview2](https://github.com/wailsapp/go-webview2) and [mimetype](https://github.com/wailsapp/mimetype), [go-toast](https://git.sr.ht/~jackmordaunt/go-toast), [bep/debounce](https://github.com/bep/debounce), [go-ole](https://github.com/go-ole/go-ole), [leaanthony/go-ansi-parser](https://github.com/leaanthony/go-ansi-parser), [leaanthony/slicer](https://github.com/leaanthony/slicer), [leaanthony/u](https://github.com/leaanthony/u), [rivo/uniseg](https://github.com/rivo/uniseg), [samber/lo](https://github.com/samber/lo)
- **Apache License 2.0:** [fyne.io/systray](https://github.com/fyne-io/systray), [tkrajina/go-reflector](https://github.com/tkrajina/go-reflector)
- **BSD 2-Clause License:** [godbus/dbus](https://github.com/godbus/dbus), [pkg/browser](https://github.com/pkg/browser), [pkg/errors](https://github.com/pkg/errors)
- **BSD 3-Clause License:** the [Go standard library](https://go.dev/LICENSE), [golang.org/x/crypto](https://github.com/golang/crypto), [x/net](https://github.com/golang/net), [x/sys](https://github.com/golang/sys), [x/text](https://github.com/golang/text), [google/uuid](https://github.com/google/uuid)

Their copyright notices and full license texts are in the repositories linked above.

</details>

---

## 💬 Feedback, support and disclaimer

[Open an issue](https://github.com/burnersen/CryptBridge/issues) for bugs, questions or just a "works, thanks". If it keeps your files safe, you can [buy me a coffee on Ko-fi](https://ko-fi.com/burnersen). ☕

Provided "as is", without any warranty, at your own risk. As far as the law allows, the author is not liable for damages or data loss. See sections 15 and 16 of the [license](LICENSE).
