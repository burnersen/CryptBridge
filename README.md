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

> 💜 **Using CryptBridge and happy with it?** A ⭐ on GitHub is the easiest way to let me know,
> and it does more than you'd think: stars are how small projects like this one qualify for
> free code signing, which makes the Windows warning go away for everyone. Or
> [tell me what you use it for](https://github.com/burnersen/CryptBridge/issues/new), I read every message.
> Thanks for being here!

---

> ⚠️ **Before you start:** CryptBridge is free hobby software without any warranty, and you use it at your own risk. Keep backups of your important files and print every vault's emergency sheet: lost keys cannot be recovered. Details in the disclaimer at the end.

## Why CryptBridge?

Whatever you upload to a cloud is only as private as your provider and your account allow. CryptBridge
locks (encrypts) your files **on your own PC first**. The cloud provider, and anyone who might ever get
into your account, only sees scrambled names and contents. Only you hold the key.

On your PC you hardly notice any of this. Your locked folder, called a **vault**, simply shows up as a
drive such as `Z:`. Copy files in, open them, play films, delete them, just as on any other drive.

> **What is a vault?** A normal folder, in your cloud or on a disk or USB stick, whose files are locked
> with two secrets of your choice: a **password** and a **salt** (a second password). Together they are
> the vault's **keys**: without them, the files are useless to anyone, to your cloud provider, to a thief,
> and to me. Technically it is an [rclone crypt](https://rclone.org/crypt/) folder, so you can always open
> it with plain rclone too, even without CryptBridge. Existing rclone crypt vaults work as well.

## What you can do with it

- 🔒 **Lock your cloud.** pCloud, Google Drive, OneDrive, Dropbox and MEGA, also several accounts at
  once. Tested with all five at the same time.
- 💽 **Use it like any other drive.** Every vault gets its own drive letter in Explorer, and several
  vaults can be open side by side.
- 🔌 **Lock disks and USB sticks, too.** A vault can live on your PC, an external disk or a USB stick,
  with no cloud and no account at all.
- 📺 **Watch your films on the TV.** Share your drives in your home network with Infuse, Kodi and other
  video players: read-only for the TV, full access for devices you trust.
- 🌍 **Stream from anywhere** *(optional, for advanced users)*. One script turns a rented Linux server
  into an HTTPS streaming server for all your vaults, from all five clouds.
- 🆓 **Free, open and without lock-in.** No ads, no tracking, no CryptBridge account. The
  [rescue file](#-your-way-back-without-cryptbridge), a single web page, opens any vault in a browser
  without CryptBridge and without rclone, so your files never depend on this program.

## See it in action

<p align="center">
  <img src="docs/images/windows-status.png" alt="CryptBridge's Status tab (version 0.13.0): five vaults, four in the clouds pCloud, OneDrive, Google Drive and Dropbox and one on a USB drive, each as its own drive letter from Z: to V:, with the used and free space, the vault size and the files still being uploaded" width="420"><br>
  <sub><b>The Windows program:</b> several vaults open at the same time, each one a drive of its own, in the cloud or on a USB drive,
  with the free space of every cloud, the upload status and the share for your home network. The window itself (its real page) with made-up sample vaults.</sub>
</p>

<p align="center">
  <img src="docs/images/linux-menu.png" alt="The menu of the CryptBridge Linux server in a terminal: vault, WebDAV, Caddy and fail2ban running, and choices for streaming, vaults, restart, log and uninstall" width="620"><br>
  <sub><b>The optional Linux server:</b> one menu for streaming, your vaults, the live traffic to and from your clouds and the log (check code hidden here).</sub>
</p>

## 🚀 Quick start

**You need** Windows 11 (64-bit) and [WinFsp](https://winfsp.dev/rel/), a free helper that lets Windows
show a vault as a drive; CryptBridge installs it for you with one click, or you install it yourself.
rclone does the locking: CryptBridge uses exactly the tested rclone 1.76.0. If it
is missing, CryptBridge downloads it for you and checks it against a checksum built into CryptBridge.
After a CryptBridge update, the matching rclone is downloaded by itself.

1. Download and start **`CryptBridge.exe`** from the
   [latest release](https://github.com/burnersen/CryptBridge/releases/latest). There is no installer:
   CryptBridge lives in the system tray, next to the clock. If WinFsp is missing, click **Install WinFsp**
   on the Status tab.
2. **Add your cloud account** (skip this for vaults on your PC): *Vaults tab > Add cloud account*, choose
   the service and sign in in your browser (MEGA: with your e-mail address and password right in
   CryptBridge). Google Drive needs [your own free Google app](docs/google-drive-app.md)
   first; the guide is in the program, too.
3. **Add a vault:** *Vaults tab > Add vault*. Create a new one (CryptBridge makes up a strong password and
   salt) or open an existing one with its password and salt. Give it a name and a drive letter.
4. **Done.** The vault appears as a drive right away.

> [!WARNING]
> **Print the emergency sheet, or write down the password and the salt.** Without them nobody can open
> your vault: not your cloud provider, not CryptBridge, not me. There is no "forgot password" for a vault.
> CryptBridge reminds you until you confirm it, and *Test my emergency sheet* tells you whether what you
> printed really opens the vault.

Next: turn on the [app lock](docs/windows-app.md#app-lock-recommended), and read
[how to move files you already have](docs/windows-app.md#moving-your-existing-files-into-a-vault)
before you start. Everything else about the program: [Windows program](docs/windows-app.md).

---

## 🛟 Your way back, without CryptBridge

Your files must never depend on this program, or on me. So every release carries
**`CryptBridge-Rescue.html`**: one file, a web page that opens a vault in your browser.

1. Open `CryptBridge-Rescue.html` with a double click (Edge or Chrome for whole vaults and large files).
2. Choose the vault folder. For a vault in a cloud, download its folder first with the cloud's own program
   or website; the files stay locked on the way.
3. Type the password and the salt from the emergency sheet, and save your files.

It needs no CryptBridge, no rclone, no WinFsp, no installation and no internet, and it works on Windows,
macOS and Linux. It holds no keys and cannot send anything anywhere: the page forbids itself every
connection. It only reads the vault and never changes it. English and German.

**Get it now, not on the day you need it:** in CryptBridge on the page of a vault (*Save the rescue
file*), or from the [latest release](https://github.com/burnersen/CryptBridge/releases/latest). Keep a copy
with your backups, and next to the folder of a vault on a USB drive. The plain
[rclone](https://rclone.org) commands on the emergency sheet stay as a second way.

What it is made of, and how it is tested against real rclone: [Technical details](docs/technical.md#the-rescue-file).

---

## Features at a glance

```mermaid
flowchart TB
    PC["Your Windows PC<br/>vault as drive Z:"] <-->|locked| Cloud[("Your cloud<br/>pCloud, Google Drive,<br/>OneDrive, Dropbox, MEGA")]
    Cloud <-->|locked| Server["Your Linux server<br/>(optional)"]
    Server -->|secure connection| Player["Video player<br/>anywhere"]
    PC -->|"home network (optional)"| TV["TV, phone, tablet<br/>at home"]
```

**🖥️ Windows program** · [guide](docs/windows-app.md)
- One drive letter per vault, several vaults open at once, each with *connect on start*.
- Fast copying through a local cache; uploads continue in the background, and CryptBridge warns you
  before you quit while they run.
- Status tab with free space, vault size and uploads; a tray icon that shows the state in colour.
- Upload speed limit and number of uploads at once, so games and video calls keep their line; downloads
  always run at full speed.
- App lock with a password of your own, light or dark look, start with Windows, automatic reconnect.
- Tells you about new versions if you say yes to it: one question to GitHub a day, nothing downloaded by
  itself.

**☁️ Clouds** · [guide](docs/cloud-accounts.md)

| Service | Your own app |
|---|---|
| **pCloud** | optional, recommended: [own pCloud app](docs/pcloud-app.md) |
| **Google Drive** | **required**: [your own Google app](docs/google-drive-app.md) (free, about 15 minutes, once) |
| **OneDrive** | not needed (not possible with a personal Microsoft account) |
| **Dropbox** | optional: [own Dropbox app](docs/dropbox-app.md) |
| **MEGA** | not needed: you sign in with your e-mail address and password |

**🔌 Vaults on your PC or a USB drive** · [guide](docs/windows-app.md#vaults-on-this-pc-or-a-usb-drive)
- No cloud, no sign-in: the folder only ever holds locked files, so a copy of it is a locked backup.
- A USB vault connects when its stick is plugged in, and its drive closes within about two seconds when
  the stick is pulled out.
- CryptBridge tells copies of a vault (a backup on a second stick) apart from the original.

**📺 Home network (LAN access)** · [guide](docs/lan-access.md)
- A **streaming access** (read-only) for TVs and players, and a separate **full access** for file apps.
- Passwords that are easy to type with a TV remote; the share follows your drives and ends when you lock.
- One firewall rule for your private network only. CryptBridge also finds older rules that let rclone in
  everywhere and offers to remove them. In a network Windows counts as public (hotel, café), the access
  pauses by itself.
- On the road: through the VPN of your router.

**🌍 Linux server** *(optional)* · [guide](docs/linux-server.md)
- One setup script for Ubuntu and Debian: rclone, Caddy with automatic HTTPS, firewall and fail2ban.
- As many vaults as you like, from all five clouds, each one a folder of the same share and switched on or
  off on its own.
- Keys arrive in an encrypted **transfer block**; the same **check code** on PC and server proves they match.
- Shares ports 80 and 443 with your website: CryptBridge pauses nginx or Apache while streaming is on and
  starts it again afterwards.
- **See what goes up and down**, live: `cryptbridge traffic` (or *Traffic* in the menu) shows for every
  vault which files go to the cloud and come from it, with speed and progress, how many still wait for
  their upload, and the latest finished ones. Over SSH, remote desktop or Sunshine/Moonlight alike.
- **A tray icon in the server's desktop** shows the same at a glance, always in view: green arrow up
  while files go to the cloud, blue arrow down while files come from it, a click for the details.
- **Watch in the browser**, on the PC and the iPhone: [vault-player](https://github.com/burnersen/vault-player)
  on web space of yours or right on the server (`sudo cryptbridge player web`), with accounts for
  watching and for managing files, cutting films, turning MKV into MP4 and loading videos from the
  internet (also from portals you are logged in to, with yt-dlp).

How a vault gets onto the server, in four steps:

1. In the Windows program: *Vaults tab > the page of the vault > Linux server > **Create transfer block***.
2. Open a terminal on the server, the easiest way being `ssh yourname@your-server` from the Windows
   Terminal (remote desktop works too).
3. Run the setup (or `sudo cryptbridge vault add` for another vault), paste the block with **Copy block**
   and `Ctrl+V`, then the code with **Copy code**.
4. Compare the **check code** the server shows with the one in the Windows program: same code, same keys.

No copy and paste at hand? Save the block as a file and read it from there; the
[guide](docs/linux-server.md#getting-the-block-to-the-server) shows all three ways.

---

## 🛡️ Security at a glance

> [!IMPORTANT]
> **Four things only you can do:**
> 1. **Keep the password and the salt safe.** Print each vault's **emergency sheet** and keep it like a
>    house key. Lost keys cannot be recovered by anyone.
> 2. **Turn on the app lock** (*Settings > App lock*). Without it, anyone who uses your Windows account
>    can open your drives and print your emergency sheets.
> 3. **Turn on BitLocker** for the disk with the cache folder. The cache holds readable copies of your
>    files, and Windows remembers file names and preview pictures. Lock Windows when you leave the PC.
> 4. **Use the LAN access only in your home network.** There the files travel unlocked, protected by a
>    password only. Never open it to the internet; use a VPN instead.

**What CryptBridge is built to take care of:**

- **Wrong keys are checked for before they can do harm.** rclone never says "wrong password": with wrong keys
  a vault just looks empty, and new files would be locked with the wrong keys, splitting your vault in
  two. CryptBridge tests the keys when you add a vault and every time before its drive appears.
- **Protection against overwriting a vault.** A new vault is only created in an empty folder, not inside
  another vault, and two vaults do not share a folder.
- **Your keys stay yours.** Settings are encrypted with your Windows account (DPAPI), and with the app
  lock also with Argon2id and AES-256. rclone keeps its configuration in memory only. Locking closes all
  drives and deletes the cache.
- **Only the real rclone gets your keys.** CryptBridge starts `rclone.exe` only if it is exactly the
  official file, recognised by its checksum, every time. A file that is merely called `rclone.exe` is never run.
- **No typing errors between PC and server.** Sign-in and keys travel in an encrypted transfer block with
  a one-time code.
- **Uploads are not cut off silently,** and drives try to come back by themselves after a crash or a cloud
  hiccup.

All details, including the small check file `.cryptbridge-vault` in every vault: [Security](docs/security.md).
What CryptBridge sends where (only to the cloud services you add, and the rclone download), and what it
changes on your system: the privacy policy in the [code signing policy](CODE_SIGNING.md#privacy-policy).

---

## 📚 Guides

| I want to … | Guide |
|---|---|
| learn the Windows program: tray, vault pages, settings, cache, app lock, USB vaults | [Windows program](docs/windows-app.md) |
| add cloud accounts and know what each service needs | [Cloud accounts](docs/cloud-accounts.md) |
| <a name="google-drive-your-own-google-app-required"></a>set up my own Google app (required for Google Drive) | [Google Drive](docs/google-drive-app.md) |
| set up my own pCloud app (recommended) | [pCloud](docs/pcloud-app.md) |
| set up my own Dropbox app (optional) | [Dropbox](docs/dropbox-app.md) |
| watch films on the TV and other devices at home, or through a VPN | [LAN access](docs/lan-access.md) |
| run my own streaming server | [Linux server](docs/linux-server.md) |
| understand how my files are protected | [Security](docs/security.md) |
| fix a problem | [Troubleshooting](docs/troubleshooting.md) |
| report a security problem in confidence | [Security policy](SECURITY.md) |
| see the rclone settings or build from source | [Technical details](docs/technical.md) |

## Troubleshooting

The most common messages. All of them, sorted by topic: [Troubleshooting](docs/troubleshooting.md).

| Problem | What to do |
|---|---|
| "These keys do NOT open the vault" | Password, salt, folder or an advanced setting does not match. Nothing was changed. Check them against your emergency sheet. |
| A cloud drive does not appear, "could not be checked in …" | The cloud cannot be reached right now (no internet?). The drive appears by itself once the cloud answers. |
| "… no longer accepts the sign-in" | Click **Sign in to … again** on the Status tab. Google Drive: publish your Google app, or Google ends every sign-in after 7 days, then sign in again once. |
| pCloud: "Invalid 'client_id'" or error 2095 | Often a passing problem at pCloud; CryptBridge reconnects by itself. For good: your [own pCloud app](docs/pcloud-app.md). |
| Drive letter in use | Choose another letter on the page of the vault (while it is disconnected). |
| A device at home cannot reach the LAN access, or it says "Paused" | *Settings > LAN access* shows the firewall state. Windows must count your network as *private*; in a public one the access pauses. |

Log files: Windows `%LOCALAPPDATA%\CryptBridge\logs\rclone.log` · server
`journalctl -u 'rclone-mount-*' -u rclone-webdav -u caddy`

## Updating

- **Windows:** replace `CryptBridge.exe` with the one from the
  [latest release](https://github.com/burnersen/CryptBridge/releases/latest). Your settings and vaults stay.
  If the new version needs another rclone, it downloads it by itself.
- **Linux server:** download `setup.sh` again and run it:

  ```bash
  curl -fsSLO https://github.com/burnersen/CryptBridge/releases/latest/download/setup.sh
  sudo bash setup.sh
  ```

The [release notes](https://github.com/burnersen/CryptBridge/releases) say what changed in each version.

CryptBridge tells you about a new version on the Status tab if you allowed it to look (*Settings >
Behaviour*). Every release lists the checksums of its files in `SHA256SUMS`.

> **Windows SmartScreen** may warn because `CryptBridge.exe` is not code signed yet. Choose *More info* >
> *Run anyway*. Every release is built by GitHub Actions from this repository, and free code signing
> through the [SignPath Foundation](https://signpath.org) is planned as soon as CryptBridge is known well
> enough to qualify: see the [code signing policy](CODE_SIGNING.md).

## Uninstalling

- **Windows:** let all uploads finish, turn off *start with Windows* and the LAN access on the Settings
  tab, *Quit* CryptBridge in the tray menu and delete `CryptBridge.exe`. Then delete the folders
  `%APPDATA%\CryptBridge` and `%LOCALAPPDATA%\CryptBridge`, and uninstall WinFsp in *Settings > Apps* if
  nothing else needs it. Your encrypted files stay in your cloud; keep the emergency sheet.
- **Linux server:** `sudo cryptbridge uninstall` (keeps your files in the cloud).

---

## License

CryptBridge is free software under the [GNU General Public License, version 3](LICENSE), that version only (`GPL-3.0-only`).

- **Use it:** Anyone may use CryptBridge free of charge, at home or at work, and read, change and share its source code.
- **The one condition:** Whoever passes on CryptBridge or parts of it (unchanged, changed or built into a program of their own) must include the complete source code and pass everything on under the same license. A closed, paid product with CryptBridge inside is therefore not possible.
- **Free of charge:** CryptBridge is and stays free. The official source is [github.com/burnersen/CryptBridge](https://github.com/burnersen/CryptBridge). Anyone asking money for CryptBridge is selling you what you can get here for free.
- **Contributions:** Everything contributed to CryptBridge is under the same license, so improvements stay free for everyone. Want to help? See [Contributing](CONTRIBUTING.md).

There is **no warranty**. Keep your emergency sheet: without the password and the salt, nobody can
open the vault.

### rclone and WinFsp

CryptBridge does **not** build rclone or WinFsp into the program. [rclone](https://rclone.org)
(MIT License) runs as a separate program. CryptBridge uses exactly the tested rclone 1.76.0 and checks it
against a checksum built into CryptBridge. After a CryptBridge update, the matching rclone is downloaded
automatically. [WinFsp](https://winfsp.dev) (GPLv3 with FLOSS exception) is installed by you from its
official site. WinFsp - Windows File System Proxy, Copyright (C) Bill Zissimopoulos,
[github.com/winfsp/winfsp](https://github.com/winfsp/winfsp).

Each [release](https://github.com/burnersen/CryptBridge/releases) also keeps unchanged copies of rclone's
original ZIP files and of the WinFsp installer as a backup, together with both license texts. The
official download pages come first; install the WinFsp copy only if WinFsp is not installed yet.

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

## ☕ Support

CryptBridge is free and made in my spare time, on my own hardware and electricity bill. If it keeps your files safe and your films playing and you'd like to say thanks, you can [drop a little something in the tip jar on Ko-fi](https://ko-fi.com/burnersen), it keeps motivation and coffee flowing. ☕ Completely optional, and either way: thank you for using it!

## ⚠️ Disclaimer

CryptBridge is free hobby software, provided **"as is", without any warranty or condition of any kind**. It was built and tested with care, but you use it **at your own risk**. Keep your own backups of anything important, outside the vault, and keep every vault's emergency sheet: lost keys cannot be recovered by anyone, the author included.

Where this README describes what CryptBridge does, checks or never does, that is how it is designed to work, not a promise or guarantee: software can have bugs, and systems, services and other programs do not always behave as expected. As far as the applicable law allows, the author is not liable for any damages or data loss arising from the use of this software. See sections 15 and 16 of the [license](LICENSE).
