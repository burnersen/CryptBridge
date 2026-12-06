# Linux server: your own streaming server

[← Back to the README](../README.md)

*Optional, for advanced users.* Want to watch your films anywhere, without your PC at home running? Rent
a small Linux server (a VPS) and let one setup script turn it into a streaming server for your vaults in
pCloud, Google Drive, OneDrive, Dropbox or MEGA, as many as you like and in different clouds. Your
video player, for example **Infuse** on Apple TV, iPhone or iPad, then plays straight from it over a
secure connection (HTTPS). On the server itself, every vault is a folder in `~/CryptBridge`.

<p align="center">
  <img src="images/linux-menu.png" alt="The menu of the CryptBridge Linux server in a terminal: vault, WebDAV, Caddy and fail2ban running, and choices for streaming, vaults, restart, log and uninstall" width="620"><br>
  <sub>The menu of the server, opened with <code>cryptbridge</code> (check code hidden here).</sub>
</p>

Tested on **Ubuntu 26.04 with an XFCE desktop**, on a server that already had its own firewall rules,
fail2ban jails and third-party package sources, with vaults in all five clouds. Made for Ubuntu 24.04 and
Debian 12 and 13 as well (not tested there yet), with or without a desktop.

- [Before you start](#before-you-start)
- [Setup](#setup)
- [Getting the block to the server](#getting-the-block-to-the-server)
- [More vaults](#more-vaults)
- [The `cryptbridge` command](#the-cryptbridge-command)
- [What goes up and down: the traffic view](#what-goes-up-and-down-the-traffic-view)
- [The tray icon](#the-tray-icon)
- [Ports 80 and 443 for a website](#ports-80-and-443-for-a-website)
- [Updating the server](#updating-the-server)
- [Video players](#video-players)
- [Moving to a new server](#moving-to-a-new-server)
- [What the setup does](#what-the-setup-does)

---

## Before you start

- A **host name** for your server, an internet address like `myvault.duckdns.org`: your own domain, or a
  free name from [DuckDNS](https://www.duckdns.org) (sign in, create a name, set its IP to your server's
  IP). The certificate for the secure connection is fetched automatically for it.

  > ⚠️ Host names of your provider (netcup's `…supersrv.de`, Contabo's `…contaboserver.net`) often do
  > **not** work: all customers share one limit of 50 certificates per week at Let's Encrypt, and it is
  > usually used up. DuckDNS names have a limit of their own.

  An IP address alone gets no trusted certificate, so video players refuse it. The setup explains this
  and asks for a name again.
- **Ports 80 and 443** must be reachable, also in your provider's firewall if it has one, and free: no
  other web server (such as nginx or Apache for a website) may use them. The setup checks this at the
  start, names the program and offers to pause it while streaming is on (see
  [Ports 80 and 443 for a website](#ports-80-and-443-for-a-website)). If you keep it running, everything
  else is set up without HTTPS.
- A **transfer block** of each vault you want on the server, from the Windows program (*Vaults tab > the
  page of the vault > Linux server*), or its keys at hand.

## Setup

```bash
curl -fsSLO https://github.com/burnersen/CryptBridge/releases/latest/download/setup.sh
sudo bash setup.sh
```

The same command is on the vault's page in the Windows program (*Linux server*), with a **Copy** button.

The setup asks a few questions and does everything else. When it asks for the keys, paste the
**transfer block** and type its code (or use **Copy code** and paste it); how the block gets from your PC
to the server is explained [below](#getting-the-block-to-the-server). A mistyped code can be typed
again; the block stays. Block and code belong together: each new block gets a new code.

## Getting the block to the server

The block is created on your Windows PC (*Vaults tab > the page of the vault > Linux server > Create
transfer block*) and has to get into the setup on the server. Three ways, pick the one that suits you:

**1. SSH from Windows (recommended, the server needs no desktop).** Windows 11 has SSH built in. Open
*Terminal* (or PowerShell) and connect to your server:

```powershell
ssh yourname@your-server
```

Run the setup (or `sudo cryptbridge vault add` for another vault) and choose *1) Paste the transfer
block*. In the Windows program click **Copy block**, then paste it into the terminal with `Ctrl+V` or a
right-click; if the terminal warns that the text has several lines, paste anyway. Then click **Copy
code** and paste the code the same way (it stays invisible while you paste, that is on purpose).

**2. Remote desktop.** If your server has a desktop (for example XFCE over RDP), copy and paste work
through the remote desktop's clipboard: open a terminal on the server's desktop and paste block and code
just as above. After the setup, the server needs no desktop any more; the vaults run without it.

**3. As a file.** In the Windows program click **Save as file…** (it suggests
`CryptBridge-transfer.cbtransfer`), copy the file to the server, for example with:

```powershell
scp CryptBridge-transfer.cbtransfer yourname@your-server:
```

(or with a program like WinSCP), then choose *2) Read the transfer block from a file* in the setup and
type its **full path**, for example `/home/yourname/CryptBridge-transfer.cbtransfer` (a path with `~`
is not understood there). Type or paste the code when asked. Delete the file afterwards
(`rm ~/CryptBridge-transfer.cbtransfer`) and on your PC as well.

Whichever way: never send block and code together, for example not both in one e-mail or one chat
message. The block alone is useless without its code.

At the end the setup shows a **check code** (for example `7F3A-91C2`): it must be the same as on the
vault's page in the Windows program. If the codes match, the keys match. The setup then asks for the
vault's name: that is the name of its folder, and it suggests the name from the Windows program.

## More vaults

Every vault is a folder in `~/CryptBridge`, and your video player sees each one as a folder of the same
share. To add one, create its transfer block in the Windows program and run `sudo cryptbridge vault add`
on the server (or choose *Vaults > Add a vault* in the `cryptbridge` menu). A block of a vault that is on
the server already renews it, for example after you signed in again; it is not added twice.

- **Switched off,** a vault is unmounted and its folder disappears, for the video players too. It stays
  off, also after a restart of the server, until you switch it on again.
- **Deleting** a vault removes it from the server only: its keys, its cache and its folder. Your files
  in the cloud are not touched. If files of the vault still wait for their upload, CryptBridge says how
  many and asks before they would be lost.

## The `cryptbridge` command

The command `cryptbridge` (or the *CryptBridge* desktop icon) opens a menu. It shows the status of every
vault and the settings for your player, shows what goes up to and down from your clouds, switches vaults
or streaming on or off, adds or deletes vaults, restarts the services or runs the setup again. While
something is on its way, the status names it in one line, such as
`Traffic now: ↑ 4.2 MB/s, 2 files on the way, 3 waiting   ↓ 0 B/s`.

| Command | What it does |
|---|---|
| `cryptbridge` | open the menu |
| `cryptbridge traffic` | what goes up to and down from the clouds, live ([below](#what-goes-up-and-down-the-traffic-view)) |
| `cryptbridge tray` | start the [tray icon](#the-tray-icon) in this desktop session (it also starts with the desktop) |
| `cryptbridge vault` | list the vaults with their check codes |
| `sudo cryptbridge vault add` | add a vault, or renew one, with a transfer block |
| `sudo cryptbridge vault on NAME` / `off NAME` | switch a vault on or off (put a name with spaces in quotes) |
| `sudo cryptbridge vault delete NAME` | delete a vault from the server |
| `cryptbridge streaming` | show the settings for your video player |
| `sudo cryptbridge streaming off` / `on` | switch streaming off or on |
| `cryptbridge player` | list the [web players](#web-player-in-the-browser) |
| `sudo cryptbridge player add` | pair a web player on web space of yours, shows its pairing code |
| `sudo cryptbridge player web` | install or update the web player on this server itself (`web off` hides it) |
| `sudo cryptbridge player code ADDRESS` / `remove ADDRESS` | show a pairing code again, or end a pairing |
| `sudo cryptbridge player admin ADDRESS on` / `off` | may the admins of that web player change files? |
| `sudo cryptbridge player off` / `on` | switch all web players off or on (the pairings stay) |
| `sudo cryptbridge setup` | run the setup again |
| `sudo cryptbridge uninstall` | remove everything except your files in the cloud |

## What goes up and down: the traffic view

Did your new files really get to the cloud, and is the film you watch coming down right now? Choose
*5) Traffic* in the `cryptbridge` menu, or run `cryptbridge traffic`. The view updates itself every
two seconds, in place and without blinking; any key takes you back. On a server with a desktop, the
[tray icon](#the-tray-icon) shows the same at a glance.

```text
CryptBridge: traffic with the clouds   14:02:11

In total now:  ↑ up 4.2 MB/s   ↓ down 18.0 MB/s

Films (pCloud)
  ↑ Uploading       4.2 MB/s   2 files, 3 more waiting
      ↑ Holiday 2026.mkv                41 %    1.0 GB of   2.4 GB    3.1 MB/s
      ↑ Notes.pdf                       68 %    2.2 MB of   3.1 MB    1.1 MB/s
  ↓ Downloading    18.0 MB/s   1 file
      ↓ The big film.mkv                12 %    2.9 GB of  24.1 GB   18.0 MB/s
  Done lately (newest first):
      ↑ 13:58  Photos.zip                                 812.4 MB
      ↓ 13:41  Series S01E01.mkv                            1.9 GB
  Since the vault started: 7.4 GB moved in 12 files
```

For every vault it shows:

- **↑ Uploading:** the files on their way to the cloud, with progress and speed, and how many more wait
  in the cache for their turn.
- **↓ Downloading:** what comes from the cloud right now, for a video player or the desktop.
- **Done lately:** the last five finished transfers with their time. One that failed is marked with
  ✗ and the cloud's reason.
- **Since the vault started:** everything moved since the vault's last start (a restart of the server or
  of CryptBridge starts it from zero).
- For a vault that is switched off or not running: how many files still wait for their upload.

The names are the real names of your files: the view only runs on the server, for your desktop user and
root, and nothing of it leaves the server. It works over SSH as well as in the desktop, also with
Sunshine/Moonlight or remote desktop: just open a terminal or the *CryptBridge* icon.

> [!NOTE]
> **After the update to 0.15.0, run the setup once** (see [Updating the server](#updating-the-server)).
> Until then the view says *running, but without the traffic view yet*: the vaults need the new
> settings of their services.

How it works: every vault's rclone listens for questions on a socket in `/run/cryptbridge/NUMBER/`, a
folder that only your desktop user (who runs the vault and holds its keys anyway) and root may enter. So
it needs no password and no network port. The view only asks; it changes nothing.

## The tray icon

On a server with a desktop (XFCE, say), the setup puts a small icon into the panel, next to the clock.
It shows the traffic at a glance, always in view:

<p align="center">
  <img src="images/linux-tray.png" alt="The CryptBridge tray icon in the XFCE panel with its window open: up 4.2 MB/s and down 18.0 MB/s; in the vault Films (pCloud) two files go up with progress bars and three more wait, a film comes down, below the files done lately; the vault Backup is quiet, the vault Archive is switched off" width="462"><br>
  <sub>The tray icon with its window open (made-up sample files).</sub>
</p>

- **The icon:** the arrow up turns **green** while files go up to the cloud and **amber** while files
  wait for their upload; the arrow down turns **blue** while files come down. Both grey: nothing moves.
  A **red dot**: a vault does not run.
- **Hover** over it for the speeds and the number of files.
- **Click** it for the details: every file on its way with a progress bar, the files done lately and
  every vault's state. Click again, press Esc or click elsewhere to close it.
- **Right-click** for the menu: the full view in a terminal, the folder of the vaults, or hiding the icon
  until the next sign-in.

It starts with your desktop, in every session of your desktop user: on the screen itself, over
Sunshine/Moonlight and over remote desktop alike. If two sessions run at the same time, each has its
icon. After the setup it appears at once in the sessions that run already. To start it by hand, run
`cryptbridge tray` in a terminal of the desktop.

To switch it off for good, untick *CryptBridge tray icon* in the desktop's autostart settings (XFCE:
*Settings > Session and Startup > Application Autostart*). A new setup run keeps it off.

On a server without a desktop, the setup skips the icon and installs nothing for it. The icon is a small
Python program (`/usr/local/lib/cryptbridge/tray.py`) that only shows what `cryptbridge traffic`
reports; it changes nothing and sends nothing anywhere.

## Web player in the browser

Infuse and other players need an app. With [vault-player](https://github.com/burnersen/vault-player) your
films also play **in any browser**, on the PC, the iPhone or the iPad: sign in on a web page, open a
vault, click a film. Two kinds of accounts: **users** only watch, **administrators** also rename, move,
upload, cut and delete files, and tick for every user which folders and films it may see (a folder made
later stays hidden until it is ticked). No film goes through the web player's own web space: the browser
fetches it straight from your server.

There are two ways, choose one:

| | Web space of yours (shared hosting) | On this server |
|---|---|---|
| Address | for example `https://player.example.org` | `https://your-server` |
| What you need | web space with PHP 7.4 or newer and pdo_sqlite | nothing more |
| On the server | `sudo cryptbridge player add` | `sudo cryptbridge player web` |
| Pairing | copy the pairing code into the web player | none, it pairs itself |

**On web space of yours.** Install vault-player there (one file to upload, see its README), then run
`sudo cryptbridge player add` on the server and type the web player's address. The server shows a
**pairing code**, one long line that starts with `cbplayer1.`. In the web player, sign in as
administrator, open *Menu > Servers > Add a server* and paste it. Several servers can be paired to one
web player, and several web players to one server.

**On this server.** Run `sudo cryptbridge player web`. It installs PHP (php-fpm, php-sqlite3), downloads
the latest vault-player release (checked against its checksums) to `/var/www/vault-player` and pairs it
with this server. Then open `https://your-server` in a browser: a browser lands on the web player, video
players keep using WebDAV at the same address. **Create the first account right away**: the first account
is the administrator. Run the same command again to update vault-player; accounts stay.

What a web player can do on the server:

- **Watch.** It plays what the browser can play: MP4, MOV and WebM with H.264, H.265 (HEVC) or AV1 in
  most browsers. MKV plays in Chrome, Edge and Firefox, but not on the iPhone or iPad (Safari, and every
  browser there, cannot open MKV): convert it to MP4 with one click. Subtitles next to the film
  (`.srt`, `.vtt` with the same name) are shown.
- **Change files** (administrators, if you allowed it when pairing): new folder, rename, move within a
  vault, upload, delete. From 0.19.0 on, deleting removes files and folders at once; clouds like pCloud
  keep them in their own trash for a while. What older versions moved into the **trash** of a vault
  (`.trash`) can still be restored there and is removed after 30 days. *Read afresh* in a folder makes
  the mount forget what it keeps of it, so a file restored in the cloud shows up at once.
  While the mount still uploads a file to the cloud, the list says so and renaming, moving or deleting
  it waits until the upload is done (otherwise rclone can leave a half upload `NAME.XXXXXXXX.partial`).
- **Cut and convert** with ffmpeg on the server, one job at a time: keep or remove parts of a film
  without re-encoding (the result is saved as `NAME-cut.mp4` or `.mkv`, the original can be deleted
  afterwards), or turn an MKV into an MP4 (video copied, audio converted only if the browser needs it).
- **Load a video from the internet** (administrators): *Load from the internet* in a folder, paste the
  address of a video file or of a page of a video portal. The server loads it into its work folder, as a
  job like cutting, so the browser can be closed meanwhile. Only a file of at least 5 MB that ffprobe
  reads as video or sound reaches the vault; anything else is deleted at once, nothing half is left. Pages
  of portals are loaded with [yt-dlp](https://github.com/yt-dlp/yt-dlp) (best as MP4 with H.264, which
  plays on the iPhone and the Apple TV). Videos with copy protection (DRM) cannot be loaded.
- **Portal logins** (administrators): for videos you only see when logged in, save the portal's cookies
  as `cookies.txt` in the web player (*Menu > Portal logins*); vault-player's browser extension makes the
  file with one click. They stay on this server in `/etc/cryptbridge/player-logins`, readable only by the
  player service, and go to the downloads only.
- **Jobs** stay in the list until you remove them (one, or all finished ones), at most 7 days.

yt-dlp and Deno (which yt-dlp needs for YouTube) are installed with the player service into
`/usr/local/lib/cryptbridge/tools`, for the player only. yt-dlp is the newest release, used only if its
checksum list is **signed by the yt-dlp release key**; a timer looks for a new one once a day
(sites change often). Deno is pinned by version and checksum. By hand: `sudo cryptbridge player tools`.

How it stays safe:

- The web player never gets a password of your server. It holds a key of its own and gives the browser
  **signed passes** that expire: 6 hours for watching, 15 minutes for changing files. The server checks
  every request; changing files needs a pass of an administrator **and** a pairing that allows it
  (`sudo cryptbridge player admin ADDRESS off` makes a web player read-only at once).
- A user's passes carry the folders it was given; the server refuses everything else, also when asked
  directly instead of through the page.
- Only paired web pages may ask the server from a browser (CORS). Forged passes are counted by fail2ban
  like wrong passwords. The passes are removed from Caddy's log.
- The player service (`cryptbridge-player.service`) listens on this server only, runs as your desktop
  user and sees only `~/CryptBridge`, never anything outside a vault (not even through links).
- Deleting is for administrators only and never reaches a vault folder itself; the cloud's own trash
  keeps what was deleted. A move between two vaults is refused.
- Loading from the internet refuses addresses in the own network (localhost, 10.x, 192.168.x and so
  on), also after a redirect, so a link cannot reach services of this server or of your home network.
- `sudo cryptbridge player remove ADDRESS` ends a pairing: its passes stop working at once.

## Ports 80 and 443 for a website

Need ports 80 and 443 for something else for a while, for example a website with nginx or Apache? Choose
*Switch streaming off* in the `cryptbridge` menu (or run `sudo cryptbridge streaming off`). The vault
folders keep working, only video players cannot connect. Streaming stays off, also after a restart of the
server, until you choose *Switch streaming on* (or run `sudo cryptbridge streaming on`).

If another web server uses the ports then, CryptBridge names it and offers to pause it while streaming is
on. When you switch streaming off again (or uninstall CryptBridge), it offers to start that web server
again, just as it was before, including whether it starts with the server. A web server that you switched
off yourself is never started. If streaming cannot start, a paused web server is started again at once.

## Updating the server

Download `setup.sh` again and run it (the two lines under [Setup](#setup)). To keep everything as it is,
press Enter at *Add a vault, or renew one with a new transfer block?* and at *Keep the streaming account?*.

- **Server set up with CryptBridge 0.8?** Your vault moves into a folder of its own in `~/CryptBridge`
  (you choose its name), and files still waiting for their upload move along. In your video player the
  films are then one folder deeper: open the share again (Infuse may need to update its library).
- **Server set up with CryptBridge 0.7 or older?** Download `setup.sh` again before you paste a transfer
  block of CryptBridge 0.8 or newer: the old setup only knows the old blocks and would report a wrong
  code. The new setup takes over everything of the old one.

## Video players

Any video player that can open a WebDAV share over HTTPS can play from the server. It needs these
values:

| Field | Value |
|---|---|
| Protocol | WebDAV, HTTPS on |
| Address | your server's host name |
| Port | 443 |
| Path | `/` (every vault is a folder there) |
| User / password | the user name and password you chose in the setup |

Tested with **Infuse** on Apple TV, iPhone and iPad: *Settings > Shares > Add share > WebDAV*.

> [!TIP]
> **For smooth 4K playback in Infuse:** go to *Settings > Playback (Streaming) > Buffer* and set it to
> **Generous**.

## Moving to a new server

1. Run the setup on the new server and add your vaults (paste fresh transfer blocks, or copy
   `/etc/cryptbridge/` over before the setup).
2. Check that the check codes are the same.
3. Point your host name to the new server. With your own domain your player needs no change at all; with
   a provider host name, enter the new name in the player once.
4. Uninstall on the old server: `sudo cryptbridge uninstall`.

Your files stay in the cloud the whole time; the servers only pass them through.

## What the setup does

| Step | What happens |
|---|---|
| Packages | exactly the tested rclone 1.76.0 (checked against a checksum built into the setup; another version is replaced), Caddy from Ubuntu/Debian, fuse3, ufw, fail2ban, apache2-utils; with a desktop also python3-gi, gir1.2-gtk-3.0 and python3-gi-cairo for the tray icon |
| Keys | paste the transfer block and type its code, or enter everything by hand (pCloud only); the sign-in is kept in `/etc/cryptbridge/rclone/`, one file per vault, where rclone may renew it (Google Drive, OneDrive and Dropbox do so about every hour; MEGA's sign-in is a session that needs no renewal) |
| Check | keys tested against your vault; the check code must equal the one in the Windows program |
| Vaults | each mounted at `~/CryptBridge/NAME` for your desktop user, with a service (`rclone-mount-1.service`, `-2` ...) and a cache of its own, so one vault can be off or fail while the others keep running |
| Traffic view | every vault's rclone answers questions about what it moves on a socket in `/run/cryptbridge/NUMBER/`, which only your desktop user and root may enter (for `cryptbridge traffic`) |
| Streaming | WebDAV for your video player serves `~/CryptBridge`, read-only (`rclone-webdav.service`), behind Caddy with HTTPS; if rclone crashes, the service comes back by itself |
| Firewall | allows 80/443 in ufw (also when ufw stays off, so they are open once it is switched on later), and keeps your SSH and remote-desktop ports open before switching ufw on |
| Protection | the streaming access is read-only, so a guessed password cannot delete anything; repeated wrong passwords are blocked by fail2ban |
| Web player | only after `sudo cryptbridge player add` or `player web`: python3 and ffmpeg, the service `cryptbridge-player.service` on `127.0.0.1:8091` behind Caddy at `https://ADDRESS/.player/`, the pairings in `/etc/cryptbridge/player.json` (root and your user's group only); with `player web` also php-fpm, php-sqlite3 and unzip and vault-player in `/var/www/vault-player` |
| Desktop | icons *CryptBridge Vault* and *CryptBridge*, a file-manager bookmark, no film thumbnails, and the tray icon (started with the desktop through `~/.config/autostart/cryptbridge-tray.desktop`) |

Problems with the server? See [Troubleshooting](troubleshooting.md#linux-server).
