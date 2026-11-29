# The Windows program

[← Back to the README](../README.md)

Everything about CryptBridge on Windows: getting started, the tray icon, your vaults and settings, the
cache, the upload speed, vaults on your own disks, the app lock and moving files you already have into a
vault.

- [What you need](#what-you-need)
- [Getting started](#getting-started)
- [The tray icon](#the-tray-icon)
- [Your vaults and settings](#your-vaults-and-settings)
- [The cache](#the-cache)
- [Upload speed](#upload-speed)
- [What a vault is used for](#what-a-vault-is-used-for)
- [Vaults on this PC or a USB drive](#vaults-on-this-pc-or-a-usb-drive)
- [App lock (recommended)](#app-lock-recommended)
- [Moving your existing files into a vault](#moving-your-existing-files-into-a-vault)
- [Updating](#updating)

---

## What you need

- Windows 11 (64-bit).
- [WinFsp](https://winfsp.dev/rel/), a free helper that lets Windows show a vault as a drive.
  CryptBridge tells you if it is missing and installs it for you with one click (*Install WinFsp* on the
  Status tab): it downloads the installer of the tested version from WinFsp's own release on GitHub, checks
  it against a checksum built into CryptBridge and starts it; Windows asks for your permission. You can
  just as well install it yourself. WinFsp - Windows File System Proxy, Copyright (C) Bill
  Zissimopoulos, [github.com/winfsp/winfsp](https://github.com/winfsp/winfsp). Each
  [CryptBridge release](https://github.com/burnersen/CryptBridge/releases) also keeps an unchanged copy of
  the WinFsp installer as a backup. The official page comes first; install the copy only if WinFsp is not
  installed yet.
- rclone 1.76.0, the tool that does the locking. CryptBridge uses exactly this tested version. If it is
  missing, CryptBridge downloads it for you from rclone.org (or from a copy of the same file on GitHub)
  and checks it against a checksum built into CryptBridge. After a CryptBridge update, the matching rclone
  is downloaded automatically.
- For vaults in the cloud: an account at pCloud, Google Drive, OneDrive, Dropbox or MEGA. Google Drive also
  needs [your own free Google app](google-drive-app.md).

## Getting started

1. Download and start **`CryptBridge.exe`** from the
   [latest release](https://github.com/burnersen/CryptBridge/releases/latest). There is no installer.
   If WinFsp is missing, click **Install WinFsp** on the Status tab.
   CryptBridge lives in the system tray, the small icons at the bottom right next to the clock.
2. **Add your cloud account** (only for vaults in the cloud): *Vaults tab > Add cloud account*, choose
   the service and click *Sign in*. Your browser opens the sign-in page of the service; sign in there and
   allow the access. For MEGA, type your e-mail address and password right in CryptBridge instead. For
   Google Drive, set up your own Google app first: the guide is right there on the page. See [Cloud accounts](cloud-accounts.md) for what each service needs.
3. **Add a vault:** *Vaults tab > Add vault*. Choose where it is (**in one of your cloud accounts** or
   **on this PC or a USB drive**), then:
   - **Create a new vault:** CryptBridge makes up a strong password and salt for you.
   - **Open an existing vault:** enter its password and salt. *Browse* shows your folders (vaults are
     marked with a lock); *Search* finds vaults anywhere in that cloud.

   Give the vault a name and a drive letter.
4. **Done.** The vault appears as a drive right away. The **Status tab** shows all drives, how much
   space is left where they live, their size and running uploads.

> [!WARNING]
> **Write down the password and the salt, or print the emergency sheet.** Without them nobody can
> open your vault: not your cloud provider, not CryptBridge, not me. There is no "forgot password" for a
> vault.

## The tray icon

| Colour | Meaning |
|---|---|
| **Green** | connected |
| **Amber** | working or uploading: please do not switch the PC off now |
| **Red** | a drive has a problem |
| **Grey** | disconnected, or CryptBridge is locked |

Its menu connects or disconnects all drives, or each one on its own. Closing the window keeps
CryptBridge running; **Quit** is in the tray menu.

## Your vaults and settings

Every vault has its own page on the **Vaults tab**. There you find its details and its check code, can
change its name, drive letter, *connect on start* and [what it is used for](#what-a-vault-is-used-for), print its **emergency sheet**, bring it to a
[Linux server](linux-server.md) (vaults in the cloud), or *Remove from CryptBridge*. Removing asks for the
vault's name to be sure, and never touches the files in the vault.

**The emergency sheet** is one page with everything needed to open the vault again: the place of the
vault, the password, the salt, the advanced settings and the check code. It also lists the plain
[rclone](https://rclone.org) commands that open the vault **without CryptBridge**. Keep it like a house
key: anyone who has it, and access to the vault's folder, can read your vault.

CryptBridge reminds you, on the Status tab and on the page of the vault, until you confirm on the sheet
that it is printed or its keys are written down. **Test my emergency sheet** lets you type the password
and the salt from your printout: CryptBridge tells you whether they are the keys of the vault, so a
mistake shows now and not on the day you need the sheet.

**The rescue file** `CryptBridge-Rescue.html` (*Save the rescue file* on the same page) is one web page
that opens a vault in a browser without CryptBridge and without rclone: choose the vault folder, type
password and salt from the emergency sheet, save the files. It holds no keys. Keep a copy with your
backups; for a vault on a USB drive, best right next to the vault's folder (not inside it: a vault folder
holds locked files only). More: [Your way back](../README.md#-your-way-back-without-cryptbridge).

On the **Settings tab**: light or dark look (or *automatic*, like Windows), *start with Windows*,
*reconnect automatically*, *look for new versions* (off until you say yes: one question to GitHub a day for
the number of the latest version; a newer one is shown on the Status tab, nothing is downloaded by itself), the [app lock](#app-lock-recommended), the [LAN access](lan-access.md),
the **cache** and the [upload speed](#upload-speed).

## The cache

The cache is a folder on your PC where files wait for a short time. Copying to a drive is fast
because files land there first and are then uploaded in the background. It is shared by all drives and
needs room for the largest file you copy at once.

> [!IMPORTANT]
> The cache holds **readable copies** of your files. Turn on **BitLocker** (Windows' own disk
> encryption) for the disk with the cache folder.

## Upload speed

Uploads in the background can fill your whole internet line, above all with DSL, where uploading is
much slower than downloading. Games then lag and video calls stutter. Under *Settings > Uploads* you
choose:

- **Files uploaded at the same time**, 1 to 16. The default is 4, as in rclone.
- **Upload speed limit** in MB/s; empty means no limit, which is the default. Set it a little below
  your upload speed. A speed test shows it in Mbit/s: divide by 8 for MB/s, so 40 Mbit/s is 5 MB/s
  and a limit of 4 leaves room for everything else.

Both count for all drives and clouds together. A change takes effect at once, also for uploads that
are already running. **Downloads are never limited**: opening files and streaming films, also over the
[LAN access](lan-access.md), always run at full speed. Vaults on this PC or a USB drive are not
slowed down either; the limit applies only on the way to the cloud.

---

## What a vault is used for

A drive for films should read far ahead; a drive for documents should not fetch more than a program asks
for. So every cloud vault has a **use**, set on its page under *Drive > What you use this vault for*:

| Use | Good for |
|---|---|
| **Films and large files** | Streaming, also in 4K, and large files read from start to end. The default: the values every drive has always used. |
| **Mixed** | A bit of everything: photos, music, documents and a film now and then. |
| **Documents and small files** | Texts, spreadsheets and photos you open and save often. Fetches little ahead, waits for the last save before uploading, keeps used files on the PC for a week. |
| **Own values** | You set every value yourself. |

*Show the values* lists what a use sets, and under every field what each use recommends:

| Field | Films | Mixed | Documents | What it does |
|---|---|---|---|---|
| First read size | 64M | 32M | 8M | How much the drive asks the cloud for when a file is opened. |
| Largest read size | 1G | 512M | 128M | Requests double up to this size while a file is read on. |
| Read ahead | 128M | 32M | 8M | How far the drive reads ahead into the cache. |
| Parallel downloads per file | 0 | 0 | 0 | 2 to 8 can speed up copying big files out of a vault on a fast line; needs memory. |
| Wait before uploading | 5s | 15s | 30s | A document saved several times in a row is uploaded once. |
| Keep used files in the cache | 1h | 24h | 7d | Used files open at once for this long. |

A new use counts from the next time the drive is connected. Vaults on this PC have no use: they read
straight from the disk.

One more value counts for all drives together and is on the **Settings** tab under *Memory*: the **memory
buffer per open file**. 128M is right if you stream films from any drive; 32M is enough for documents and
small files, or on a PC with 8 GB of memory or less. It can only be changed while all drives are
disconnected.

## Vaults on this PC or a USB drive

A vault does not have to be in the cloud. It can also be a folder on any disk of your PC: an internal
disk, a USB stick, an external disk, or a network folder that has a drive letter. It is locked and
unlocked only on your PC, the same way as in the cloud, and needs neither a cloud nor a sign-in. The
folder itself only ever holds locked files, so you can copy it to another disk as a backup and it stays
locked.

- **USB drives:** with *connect on start*, the vault connects as soon as its drive is plugged in (while
  CryptBridge is running). If the drive is pulled out while the vault is connected, CryptBridge closes
  the vault's drive within about two seconds. Please disconnect first anyway, as with any USB drive.
  Files that were still being written stay on the PC and are written into the vault when it is back.
- **Copies are not mixed up:** if a copy of the vault (for example a backup on a second stick) shows up
  in the same place, CryptBridge does not connect it by itself but asks first. Otherwise your changes
  would end up in the wrong copy. The same happens if you move the vault to a new disk: confirm once with
  the button *This is my vault*.
- **The check code** of a vault on your PC does not depend on the drive letter its disk gets.
- **The cache:** a local disk is fast, so only files being written pass through the cache, and they
  leave it a minute after their last use.
- Not possible on a Windows disk: vaults whose file names use the *base64* setting. Windows does not
  tell upper from lower case in file names, so two locked names could land on the same file. The same
  goes for OneDrive and Dropbox.

---

## App lock (recommended)

Without an app lock, anyone who uses your Windows account, or sits at your PC while it is unlocked, can
open your drives and print your emergency sheets. Set an **app password** at *Settings > App lock*
(CryptBridge also offers it once after setup). Then:

- CryptBridge **starts locked** and asks for the app password once after Windows starts. If a vault
  connects on start, the password window appears by itself.
- It **locks itself together with Windows** (`Win+L`, the automatic screen lock, signing out) and asks
  again when you are back. Your drives connect again after unlocking.
- **Locked means nothing readable is left behind.** All drives are closed, the cache with readable copies
  of recently used files is deleted, and sign-in, vault folders and keys are kept only sealed with your
  app password (Argon2id and AES-256, on top of the Windows encryption). Running uploads are finished
  first. When you sign out of Windows there is no time for that: waiting files stay in the cache and are
  uploaded after the next unlock.
- **Emergency sheets** and **transfer blocks** ask for the app password again.
- After a wrong password, the next try has to wait a little longer (up to 30 seconds).

**Forgot the app password?** It cannot be recovered, but your files are not lost. Click *Forgot the app
password?* on the lock screen, then *Reset CryptBridge*. Add your cloud accounts again, then your vaults
with the password and salt from their **emergency sheets**.

> [!NOTE]
> **What the app lock cannot do:** Windows itself remembers recently opened file names and preview
> pictures, and deleted files can be recovered from an unencrypted disk. Turn on **BitLocker** for the
> disk with the cache folder, and lock Windows when you leave the PC.

---

## Moving your existing files into a vault

Copy them onto the vault's drive (on the server: into the vault's folder in `~/CryptBridge`), check that
they arrived, then delete the originals.

> [!TIP]
> Plan for space: **until you delete an original, the file is in your cloud twice** (unlocked and
> locked). Move in portions that fit into your free space in the cloud, and check whether deleted files
> still count against your storage while they sit in the cloud's trash.

## Updating

Replace `CryptBridge.exe` with the one from the
[latest release](https://github.com/burnersen/CryptBridge/releases/latest) and start it. Your settings and
vaults stay as they are. If the new version needs another rclone, it downloads it by itself and shows
the progress. Did you use an rclone of your own (on the PATH or next to `CryptBridge.exe`)? Then click
*Download rclone* once; if you use the [LAN access](lan-access.md), allow it in the firewall once more.
The [release notes](https://github.com/burnersen/CryptBridge/releases) say what
changed and whether anything else is needed. Coming from CryptBridge 0.6 or older, see
[Cloud accounts](cloud-accounts.md#updating-from-cryptbridge-06-or-older).
