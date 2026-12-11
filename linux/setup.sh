#!/usr/bin/env bash
# CryptBridge (https://github.com/burnersen/CryptBridge)
# Copyright (C) 2026 burnersen
# SPDX-License-Identifier: GPL-3.0-only
#
# CryptBridge Linux setup.
#
# Turns a fresh Ubuntu/Debian server into a streaming server for rclone-crypt
# encrypted vaults in pCloud, Google Drive, OneDrive, Dropbox or MEGA, one
# folder per vault:
#
#   cloud <-> rclone mount, one per vault (rclone-mount-N.service) -> ~/CryptBridge/NAME (read/write in the desktop)
#   ~/CryptBridge -> rclone serve webdav (rclone-webdav.service, read-only) <- Caddy (HTTPS) <- video player
#   ~/CryptBridge -> player.py (cryptbridge-player.service, signed requests) <- Caddy (HTTPS, /.player/) <- web player
#
# Run it again at any time to repair or change the setup. After the first run
# it is also installed as the command "cryptbridge" (status, vaults, ...).
#
#   sudo bash setup.sh            set up or change CryptBridge
#   cryptbridge                   menu: status, vaults, streaming settings, restart, ...
#   cryptbridge traffic           live: what goes up to and down from the clouds
#   cryptbridge tray              the same as a tray icon in the desktop (starts with it)
#   sudo cryptbridge vault add    add a vault (transfer block from the Windows program)
#   sudo cryptbridge player add   pair a web player (vault-player: the vaults in a browser)
#   sudo cryptbridge uninstall    remove CryptBridge (keeps your files in the cloud)

set -Eeuo pipefail
# Tool output is parsed below; it must not depend on the system language.
export LC_ALL=C

readonly CRYPTBRIDGE_VERSION="0.19.2"
# The one rclone CryptBridge uses: everything is tested with exactly this
# version, and the Windows program pins the same one. The checksums are those
# of rclone's official ZIP files, from rclone's PGP-signed SHA256SUMS list.
readonly RCLONE_VERSION="1.76.0"
readonly RCLONE_SHA256_LINUX_AMD64="b00f00b3266c3764413afe599d3ec316f6f43b3e0ea8a0bc1d186d2133e46df7"
readonly RCLONE_SHA256_LINUX_ARM64="ee169016675e23a69d77240565133ff7dbc9b33d16fa8f7053d4af39f1eaeb78"

# --- Files and folders ---------------------------------------------------
# CB_TEST_ROOT moves every system path below a test folder; only the tests
# set it. In real use it is empty.
readonly ROOT="${CB_TEST_ROOT:-}"
readonly CONF_DIR="$ROOT/etc/cryptbridge"
# Google Drive, OneDrive and Dropbox renew the sign-in about every hour, and
# rclone writes the new token back into its configuration through a new
# file next to it. So the configuration has a folder of its own that the
# desktop user (who runs rclone) may write to. CONF_DIR itself stays root's:
# root reads the settings file in there as commands.
readonly RCLONE_DIR="$CONF_DIR/rclone"
# Every vault has a configuration of its own, NUMBER.conf: rclone writes the
# whole file anew when it renews a sign-in, so two vaults sharing one file
# would overwrite each other's new sign-in. RCLONE_CONF is the file of the
# vault being worked on (see select_vault).
RCLONE_CONF=""
# The keys of a transfer block wait here until they are checked; only then
# do they become a vault's configuration.
readonly NEW_RCLONE_CONF="$RCLONE_DIR/new.conf"
readonly SINGLE_RCLONE_CONF="$RCLONE_DIR/rclone.conf" # CryptBridge 0.8: one vault only
readonly OLD_RCLONE_CONF="$CONF_DIR/rclone.conf"      # up to CryptBridge 0.7
readonly HTPASSWD="$CONF_DIR/htpasswd"
readonly SETTINGS_FILE="$CONF_DIR/settings"
# The web servers (nginx for a website, say) paused for streaming, one per
# line: "UNIT enabled|disabled", i.e. whether it started with the server.
# Not in the settings: the setup writes those at its very end, and a setup
# that stops halfway must not forget a paused website.
readonly PAUSED_WEB_SERVERS="$CONF_DIR/paused-web-servers"
# One settings file per vault, named by its number (name, cloud, folder,
# check code, on or off). No secrets in there either.
readonly VAULTS_DIR="$CONF_DIR/vaults"
# One cache folder per vault, named by its number as well.
readonly CACHE_DIR="$ROOT/var/cache/cryptbridge"
readonly UNIT_DIR="$ROOT/etc/systemd/system"
# One mount service per vault (rclone-mount-NUMBER.service), so that a vault
# can be off, or fail, while the others keep working.
readonly VAULT_UNIT_PREFIX="rclone-mount-"
readonly OLD_MOUNT_UNIT="$UNIT_DIR/rclone-mount.service" # CryptBridge 0.8: one vault only
readonly WEBDAV_UNIT="$UNIT_DIR/rclone-webdav.service"
readonly CADDYFILE="$ROOT/etc/caddy/Caddyfile"
readonly F2B_FILTER="$ROOT/etc/fail2ban/filter.d/cryptbridge-webdav.conf"
readonly F2B_JAIL="$ROOT/etc/fail2ban/jail.d/cryptbridge-webdav.conf"
readonly SELF_INSTALLED="$ROOT/usr/local/sbin/cryptbridge"
readonly RCLONE_BIN="$ROOT/usr/local/bin/rclone"
readonly MARKER="# Managed by CryptBridge"

# --- rclone --------------------------------------------------------------
readonly CLOUD_REMOTE="cbcloud"
readonly OLD_CLOUD_REMOTE="cbpcloud" # up to CryptBridge 0.7
readonly VAULT_REMOTE="cbvault"
# The cloud services the setup can sign in to, by rclone's backend names, and
# their titles; the same as in the Windows program.
readonly -A SERVICE_TITLES=([pcloud]="pCloud" [drive]="Google Drive" [onedrive]="OneDrive" [dropbox]="Dropbox" [mega]="MEGA")
readonly WEBDAV_ADDR="127.0.0.1:8080"
# The live view of the traffic ("cryptbridge traffic") asks every vault's
# mount over rclone's control connection what it moves. That connection is a
# socket in a folder of the mount's own, which systemd creates at the start
# and removes at the stop: only the desktop user (who runs the mount and
# holds its keys anyway) and root may enter it, so it needs no password.
readonly RC_RUN_DIR="$ROOT/run/cryptbridge"
readonly TRAFFIC_REFRESH=2
# How many finished transfers the live view lists per vault.
readonly TRAFFIC_DONE_SHOWN=5
# The tray icon of the desktop (see setup_tray): a Python program, started
# with the desktop of the desktop user.
readonly TRAY_FILE="$ROOT/usr/local/lib/cryptbridge/tray.py"
readonly TRAY_AUTOSTART_NAME="cryptbridge-tray.desktop"
readonly TRAY_PACKAGES="python3-gi gir1.2-gtk-3.0 python3-gi-cairo"
# The web player service (see "Web player" below): the vaults for web
# players in a browser, at https://ADDRESS/.player/ (a dot, so that no
# vault folder can ever have the same name).
readonly PLAYER_FILE="$ROOT/usr/local/lib/cryptbridge/player.py"
readonly PLAYER_UNIT="$UNIT_DIR/cryptbridge-player.service"
readonly PLAYER_CONF="$CONF_DIR/player.json"
readonly PLAYER_WORK_DIR="$CACHE_DIR/player-work"
# Logins (cookies) for video portals, saved by an administrator of a web
# player: only the service user (and root) can read them.
readonly PLAYER_LOGINS_DIR="$CONF_DIR/player-logins"
# yt-dlp (loads videos from portals) and Deno (which yt-dlp needs for
# YouTube), only for the player service. yt-dlp must be new, sites change
# often: the newest release, used only if its checksum list is signed by
# the yt-dlp release key below (a timer looks once a day). Deno is pinned
# by version and SHA-256.
readonly PLAYER_TOOLS_DIR="$ROOT/usr/local/lib/cryptbridge/tools"
readonly PLAYER_DENO_DIR="$CACHE_DIR/player-deno"
readonly PLAYER_TOOLS_UNIT="$UNIT_DIR/cryptbridge-player-tools.service"
readonly PLAYER_TOOLS_TIMER="$UNIT_DIR/cryptbridge-player-tools.timer"
readonly YTDLP_RELEASE="https://github.com/yt-dlp/yt-dlp/releases/latest/download"
readonly YTDLP_KEY_FINGERPRINT="AC0CBBE6848D6A873464AF4E57CF65933B5A7581"
readonly DENO_VERSION="2.9.8"
readonly DENO_SHA256_X86_64="e890975bc2549807bbcc0b584ffafda72cc7c93349dd99c80483dd784f6c4609"
readonly DENO_SHA256_AARCH64="d49596c20b9788cf8f5d8ddf644103d4bde56ed239753f0bdb92ba9361d51905"
readonly PLAYER_ADDR="127.0.0.1:8091"
readonly PLAYER_PATH="/.player"
readonly PLAYER_PACKAGES="python3 ffmpeg gnupg"
readonly PLAYER_CODE_PREFIX="cbplayer1."
readonly PLAYER_TRASH_DAYS=30 # the same as TRASH_DAYS in player.py
# The web player itself on this server ("sudo cryptbridge player web"):
# vault-player from its latest release, run by PHP-FPM, at
# https://ADDRESS/.web/. A browser opening https://ADDRESS/ lands there.
readonly WEB_DIR="$ROOT/var/www/vault-player"
readonly WEB_PATH="/.web"
readonly WEB_PACKAGES="php-fpm php-sqlite3 unzip"
readonly WEB_PHP_SOCKET="/run/php/php-fpm.sock"
readonly WEB_RELEASE="${CB_VAULT_PLAYER_RELEASE:-https://github.com/burnersen/vault-player/releases/latest/download}"
readonly CHECK_FILE=".cryptbridge-vault"
# A vault's name is the name of its folder; see valid_vault_name.
readonly VAULT_NAME_MAX=60
readonly VAULT_NAME_FORBIDDEN='/\"$%`'
readonly DEFAULT_VAULT_NAME="Vault"
# Key check, the same rules as the Windows program: a wrong key passes one
# encrypted name by chance in about 256 cases, eight names make that
# negligible. An encrypted file starts with a 32-byte header, and its content
# carries a 16-byte authenticator: only a larger file holds content, which
# opens with the right keys alone. Such a file is read completely.
readonly MAX_NAMES_TO_CHECK=8
readonly CRYPT_OVERHEAD_SIZE=48
readonly MAX_CONTENT_CHECK_SIZE=1048576
readonly FINGERPRINT_PROBE="cryptbridge/fingerprint"
readonly HOST_EU="eapi.pcloud.com"
readonly HOST_US="api.pcloud.com"

# Streaming defaults for stutter-free 4K playback; the same values as in the
# Windows program. The mount carries them because it is the part that talks
# to the cloud; the WebDAV server only reads from the mount.
readonly BUFFER_SIZE="128M"
readonly CHUNK_SIZE="64M"
readonly CHUNK_SIZE_LIMIT="1G"
readonly CACHE_MODE="full"
readonly READ_AHEAD="128M"
readonly DIR_CACHE_TIME="24h"
readonly POLL_INTERVAL="1m"
# MEGA tells rclone about no changes made elsewhere, so its mount looks at
# the folders again after a minute instead of a day. rclone keeps MEGA's
# folder tree in memory and up to date, so that costs no network.
readonly QUIET_DIR_CACHE_TIME="1m"
readonly DEFAULT_CACHE_MAX_GB=20

# bcrypt cost of the streaming password; see choose_webdav_account.
readonly BCRYPT_COST=10

# --- Transfer block from the Windows program -----------------------------
readonly TRANSFER_BEGIN="-----BEGIN CRYPTBRIDGE TRANSFER-----"
readonly TRANSFER_END="-----END CRYPTBRIDGE TRANSFER-----"
# Format 1 (up to CryptBridge 0.7) carries a pCloud sign-in, format 2 the
# settings of any cloud account.
readonly TRANSFER_FORMAT_PREFIX="cryptbridge-transfer-"
readonly TRANSFER_FORMAT_PCLOUD="${TRANSFER_FORMAT_PREFIX}1"
readonly TRANSFER_FORMAT_CLOUD="${TRANSFER_FORMAT_PREFIX}2"
readonly TRANSFER_ITERATIONS=600000
# The characters of a transfer code (as in the Windows program: no 0/O, 1/I).
readonly TRANSFER_CODE_ALPHABET="ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
# A mistyped code should not mean pasting the block again.
readonly TRANSFER_CODE_TRIES=3

readonly SUPPORTED_SYSTEMS="ubuntu 24.04, ubuntu 26.04, debian 12, debian 13"

# ==========================================================================
# Output and input helpers
# ==========================================================================

if [[ -t 1 ]]; then
	BOLD=$'\e[1m' GREEN=$'\e[32m' YELLOW=$'\e[33m' RED=$'\e[31m' CYAN=$'\e[36m' RESET=$'\e[0m'
else
	BOLD="" GREEN="" YELLOW="" RED="" CYAN="" RESET=""
fi

step() { printf '\n%s==> %s%s\n' "$BOLD$CYAN" "$*" "$RESET"; }
ok() { printf '%s  ✓ %s%s\n' "$GREEN" "$*" "$RESET"; }
info() { printf '    %s\n' "$*"; }
warn() { printf '%s  ! %s%s\n' "$YELLOW" "$*" "$RESET" >&2; }
die() {
	printf '\n%s  ✗ %s%s\n' "$RED" "$*" "$RESET" >&2
	exit 1
}

trap 'die "Unexpected error in line $LINENO (command: $BASH_COMMAND). Run the setup again — every step can be repeated safely."' ERR

# All questions read from the terminal, so that "curl ... | sudo bash" works.
TTY="/dev/tty"

# ask VAR "Question" "default"
ask() {
	local __var="$1" prompt="$2" default="${3:-}" answer
	if [[ -n "$default" ]]; then
		read -r -p "    $prompt [$default]: " answer <"$TTY"
		answer="${answer:-$default}"
	else
		read -r -p "    $prompt: " answer <"$TTY"
	fi
	printf -v "$__var" '%s' "$answer"
}

# ask_secret VAR "Question" — input is not shown
ask_secret() {
	local __var="$1" prompt="$2" answer
	read -r -s -p "    $prompt: " answer <"$TTY"
	printf '\n' >&2
	printf -v "$__var" '%s' "$answer"
}

# confirm "Question" [default y|n] — returns 0 for yes
confirm() {
	local prompt="$1" default="${2:-y}" answer hint="[Y/n]"
	[[ "$default" == "n" ]] && hint="[y/N]"
	read -r -p "    $prompt $hint: " answer <"$TTY"
	answer="${answer:-$default}"
	[[ "$answer" =~ ^[YyJj] ]]
}

# run_logged "description" command... — keeps long tool output out of sight
LOG_FILE="$ROOT/var/log/cryptbridge-setup.log"
run_logged() {
	local description="$1"
	shift
	info "$description …"
	if ! "$@" >>"$LOG_FILE" 2>&1; then
		die "$description failed. Details: $LOG_FILE"
	fi
}

# ==========================================================================
# Basics: root, system, user
# ==========================================================================

require_root() {
	[[ $EUID -eq 0 ]] && return
	local self
	self="$(readlink -f "$0" 2>/dev/null || true)"
	[[ -f "$self" ]] || die "Please download the script and run it with:  sudo bash setup.sh"
	# Remember the SSH port before sudo drops the environment.
	local ssh_port=""
	[[ -n "${SSH_CONNECTION:-}" ]] && ssh_port="$(awk '{print $4}' <<<"$SSH_CONNECTION")"
	exec sudo CB_SSH_PORT="$ssh_port" bash "$self" "$@"
}

check_system() {
	[[ -r /etc/os-release ]] || die "Cannot identify this system (/etc/os-release missing)."
	# shellcheck disable=SC1091
	. /etc/os-release
	local system="${ID:-?} ${VERSION_ID:-?}"
	if [[ ", $SUPPORTED_SYSTEMS," != *", $system,"* ]]; then
		warn "This system ($system) has not been tested. Tested: $SUPPORTED_SYSTEMS."
		confirm "Continue anyway?" n || exit 1
	fi
	command -v systemctl >/dev/null || die "systemd is required."
	case "$(uname -m)" in
	x86_64) ARCH="amd64" ;;
	aarch64) ARCH="arm64" ;;
	*) die "Unsupported processor: $(uname -m)" ;;
	esac
	ok "System: $system ($ARCH)"
}

# Streaming (Caddy on ports 80 and 443) is on unless it was switched off in
# the menu; settings files up to CryptBridge 0.8.2 do not mention it.
CB_STREAMING="on"
# Web players are off until the first one is paired (sudo cryptbridge player add).
CB_PLAYER="off"
# The web player on this server itself (sudo cryptbridge player web).
CB_WEB="off"

load_settings() {
	# Non-secret settings of an earlier run (user, address, sizes ...).
	if [[ -r "$SETTINGS_FILE" ]]; then
		# shellcheck disable=SC1090
		. "$SETTINGS_FILE"
	fi
}

save_settings() {
	# This file is read back with "." — every value is quoted with %q so that
	# a folder name with special characters can never run as a command.
	# No secrets in here, so the desktop user may read it (for "cryptbridge").
	# What belongs to one vault is in the vault's own file (save_vault); up to
	# CryptBridge 0.8 the folder and check code of the one vault were in here.
	{
		echo "$MARKER — settings of the last setup run and of the menu (no secrets here)"
		local name
		for name in CB_USER CB_MOUNT_DIR CB_ADDRESS CB_WEBDAV_USER CB_CACHE_MAX CB_CACHE_MIN_FREE CB_STREAMING CB_PLAYER CB_WEB; do
			printf '%s=%q\n' "$name" "${!name}"
		done
	} >"$SETTINGS_FILE"
	chmod 0644 "$SETTINGS_FILE"
}

choose_user() {
	step "Desktop user"
	local default="${CB_USER:-${SUDO_USER:-}}"
	while true; do
		ask CB_USER "Linux user who works with the vault in the desktop" "$default"
		if [[ "$CB_USER" == "root" ]]; then
			warn "Using root for the desktop is not recommended. Please name your normal user."
			continue
		fi
		# "id" takes a number as a user ID (2 is "bin"), but the services
		# need the name.
		if [[ "$CB_USER" =~ ^[0-9]+$ ]]; then
			warn "Please type the user's name, not a number."
			continue
		fi
		id "$CB_USER" >/dev/null 2>&1 && break
		warn "User '$CB_USER' does not exist."
	done
	load_user
	CB_MOUNT_DIR="${CB_MOUNT_DIR:-$CB_HOME/CryptBridge}"
	ok "Folder of the vaults for $CB_USER: $CB_MOUNT_DIR"
}

# load_user — the group and home folder of the desktop user CB_USER.
load_user() {
	CB_GROUP="$(id -gn "$CB_USER")"
	CB_HOME="$(getent passwd "$CB_USER" | cut -d: -f6)"
}

# ==========================================================================
# Packages, rclone, Caddy
# ==========================================================================

# apt_update refreshes the package lists. A broken source that has nothing to
# do with CryptBridge (for example a third-party repository without packages
# for this Ubuntu release) makes "apt-get update" fail as a whole; that must
# not stop the setup. Only a package that really cannot be installed does.
apt_update() {
	info "Updating package lists …"
	local out
	out="$(mktemp)"
	if apt-get update >"$out" 2>&1; then
		cat "$out" >>"$LOG_FILE"
		rm -f "$out"
		return 0
	fi
	cat "$out" >>"$LOG_FILE"
	warn "Some package sources could not be updated. CryptBridge does not need them; continuing."
	local line
	while IFS= read -r line; do
		warn "  $line"
	done < <(grep -E '^(E|Err):' "$out" || true)
	rm -f "$out"
}

install_packages() {
	step "Installing packages"
	export DEBIAN_FRONTEND=noninteractive
	apt_update
	# Installed one by one: a single unknown package must not stop the others.
	local package status packages="ca-certificates curl unzip jq openssl fuse3 ufw fail2ban apache2-utils"
	# The tray icon needs GTK for Python, but only where there is a desktop:
	# a server without one gets no graphics libraries for it.
	if has_desktop; then
		packages+=" $TRAY_PACKAGES"
	fi
	# python3 and ffmpeg for the web players, only once one is paired.
	if [[ "$CB_PLAYER" == "on" ]]; then
		packages+=" $PLAYER_PACKAGES"
	fi
	for package in $packages; do
		# Read into a variable: "| grep -q" can fail falsely under pipefail.
		status="$(dpkg-query -W -f='${Status}' "$package" 2>/dev/null || true)"
		if [[ "$status" != "install ok installed" ]]; then
			run_logged "Installing $package" apt-get install -y "$package"
		fi
	done
	install_caddy
	ok "Packages ready"
}

install_caddy() {
	if ! command -v caddy >/dev/null; then
		# The distribution's package, on purpose: Caddy's own repository (on
		# Cloudsmith) answered "402 Payment Required" on 2026-10-10, and a
		# third-party source is one more thing that can break. Everything
		# CryptBridge uses (automatic HTTPS, reverse_proxy, JSON logs,
		# hash-password) works with the packaged version (2.6.2 on Ubuntu 26.04).
		run_logged "Installing caddy" apt-get install -y caddy
	fi
	ok "Caddy $(caddy version | awk '{print $1}')"
}

rclone_version() {
	local out
	out="$("$1" version 2>/dev/null)" || return 1
	[[ "$out" =~ rclone\ v([0-9]+\.[0-9]+\.[0-9]+) ]] || return 1
	printf '%s' "${BASH_REMATCH[1]}"
}

# rclone_sha256 ARCH — the built-in checksum of rclone's ZIP file for ARCH.
rclone_sha256() {
	case "$1" in
	amd64) printf '%s' "$RCLONE_SHA256_LINUX_AMD64" ;;
	arm64) printf '%s' "$RCLONE_SHA256_LINUX_ARM64" ;;
	*) return 1 ;;
	esac
}

# rclone_sources ZIP — where rclone's ZIP file is downloaded from, in this
# order: rclone's download server, rclone's release on GitHub and the
# unchanged copy kept with the CryptBridge release of this setup.sh.
rclone_sources() {
	printf '%s\n' \
		"https://downloads.rclone.org/v$RCLONE_VERSION/$1" \
		"https://github.com/rclone/rclone/releases/download/v$RCLONE_VERSION/$1" \
		"https://github.com/burnersen/CryptBridge/releases/download/v$CRYPTBRIDGE_VERSION/$1"
}

# download_verified FILE SHA256 URL... — downloads URL after URL into FILE
# until one file has the checksum SHA256. A file that does not match is
# deleted before the next try. Fails if no URL delivers the right file.
download_verified() {
	local file="$1" want="$2" url actual
	shift 2
	for url in "$@"; do
		if curl -fsSL --connect-timeout 30 --max-time 600 "$url" -o "$file"; then
			actual="$(sha256sum "$file" | awk '{print $1}')"
			if [[ "$actual" == "$want" ]]; then
				return 0
			fi
			warn "$url: the file does not match the checksum built into CryptBridge"
		else
			warn "$url: download failed"
		fi
		rm -f "$file"
	done
	return 1
}

# install_rclone puts exactly RCLONE_VERSION into RCLONE_BIN, in place of any
# other version. The services pick it up when start_services restarts them.
install_rclone() {
	step "rclone"
	local current=""
	if [[ -x "$RCLONE_BIN" ]]; then
		current="$(rclone_version "$RCLONE_BIN" || true)"
	fi
	if [[ "$current" == "$RCLONE_VERSION" ]]; then
		ok "rclone $current is installed"
		return
	fi

	local tmp zip want urls
	zip="rclone-v$RCLONE_VERSION-linux-$ARCH.zip"
	want="$(rclone_sha256 "$ARCH")" || die "CryptBridge has no rclone for this processor ($ARCH)."
	if [[ -n "$current" ]]; then
		info "Replacing rclone $current with $RCLONE_VERSION, the version CryptBridge is tested with …"
	else
		info "Downloading rclone $RCLONE_VERSION …"
	fi
	tmp="$(mktemp -d)"
	mapfile -t urls < <(rclone_sources "$zip")
	if ! download_verified "$tmp/$zip" "$want" "${urls[@]}"; then
		rm -rf "$tmp"
		die "rclone $RCLONE_VERSION could not be downloaded with the right checksum — nothing was installed."
	fi
	unzip -q -o "$tmp/$zip" -d "$tmp"
	install -m 0755 "$tmp/rclone-v$RCLONE_VERSION-linux-$ARCH/rclone" "$RCLONE_BIN"
	rm -rf "$tmp"
	ok "rclone $RCLONE_VERSION installed (checked against the checksum built into CryptBridge)"
}

# as_user runs a command as the desktop user, who runs rclone.
as_user() {
	if [[ "$(id -un)" == "$CB_USER" ]]; then
		"$@"
	else
		runuser -u "$CB_USER" -- "$@"
	fi
}

# rc runs rclone as the desktop user with CryptBridge's configuration.
rc() {
	as_user "$RCLONE_BIN" --config "$RCLONE_CONF" "$@"
}

# obscure turns a password into rclone's obscured form, reading it from
# stdin so that it never appears in the process list.
obscure() {
	printf '%s' "$1" | "$RCLONE_BIN" obscure -
}

# ==========================================================================
# Cloud sign-in and vault keys
# ==========================================================================

# reset_keys — the values that one of the ways in get_keys fills, empty or at
# rclone's defaults, so that nothing of an earlier vault is taken by mistake.
# CLOUD_SETTINGS are rclone's settings of the cloud account, one
# "key = value" per line, without the type (that is CB_SERVICE). CB_VAULT_NAME
# is the vault's name in the Windows program, if the block brings one.
reset_keys() {
	CB_SERVICE=""
	CLOUD_SETTINGS=""
	PCLOUD_TOKEN=""
	CB_VAULT_NAME=""
	CB_VAULT_PATH=""
	VAULT_ENCRYPTION="standard"
	VAULT_DIRNAMES="true"
	VAULT_ENCODING="base32"
	VAULT_SUFFIX=".bin"
	VAULT_PASSWORD=""
	VAULT_SALT=""
	EXPECTED_FINGERPRINT=""
}
reset_keys

# A valid cloud sign-in in a transfer block: a service name, the settings
# that hold the sign-in (MEGA: a session, the others: a token), and settings
# that can only become "key = value" lines of the rclone configuration —
# a line break in a value could add settings or remotes of its own.
# shellcheck disable=SC2016 # jq's code, not the shell's
readonly VALID_CLOUD_SIGN_IN='
	(.service | type == "string" and test("^[a-z0-9]+$"))
	and (.settings | type == "object")
	and ((if .service == "mega" then ["session_id", "master_key"] else ["token"] end) as $signIn
		| .settings as $s | $signIn | all($s[.] | type == "string" and length > 0))
	and (.settings | to_entries | all(
		(.key | test("^[a-z0-9_]+$")) and .key != "type"
		and (.value | type == "string" and (test("[\r\n]") | not))))'

# service_title — the title of CB_SERVICE, e.g. "Google Drive"
service_title() {
	local service="${CB_SERVICE:-}"
	if [[ -n "$service" && -n "${SERVICE_TITLES[$service]:-}" ]]; then
		printf '%s' "${SERVICE_TITLES[$service]}"
	else
		printf 'the cloud'
	fi
}

# get_keys reads the cloud sign-in and the keys of one vault.
get_keys() {
	step "Cloud sign-in and vault keys"
	reset_keys
	info "How do you want to bring the keys of the vault to this server?"
	info "  1) Paste the transfer block from the CryptBridge Windows program (recommended)"
	info "  2) Read the transfer block from a file"
	info "  3) Type everything by hand (pCloud only)"
	local choice
	ask choice "Your choice" "1"
	case "$choice" in
	1) read_transfer_block "" ;;
	2)
		local file
		ask file "Path of the transfer file"
		[[ -r "$file" ]] || die "Cannot read $file"
		read_transfer_block "$file"
		;;
	3) read_keys_by_hand ;;
	*) die "Please choose 1, 2 or 3." ;;
	esac
}

read_transfer_block() {
	local file="$1" text line code json
	if [[ -z "$file" ]]; then
		info "Paste the block now (it starts with $TRANSFER_BEGIN):"
		text=""
		while IFS= read -r line <"$TTY"; do
			text+="$line"$'\n'
			[[ "$line" == *"$TRANSFER_END"* ]] && break
		done
	else
		text="$(<"$file")"
	fi
	local body
	body="$(transfer_body "$text")"
	[[ -n "$body" ]] || die "No transfer block found."

	local try left tries_word
	for ((try = 1; try <= TRANSFER_CODE_TRIES; try++)); do
		ask_secret code "Transfer code (shown in the Windows program)"
		if json="$(open_transfer_block "$body" "$code")"; then
			take_transfer "$json"
			ok "Transfer block opened: vault '$CB_VAULT_PATH' in $(service_title), check code $EXPECTED_FINGERPRINT"
			return
		fi
		left=$((TRANSFER_CODE_TRIES - try))
		if ((left > 0)); then
			tries_word="tries"
			if ((left == 1)); then tries_word="try"; fi
			warn "Wrong transfer code (or the block is incomplete). Please type it again ($left $tries_word left)."
		fi
	done
	die "Wrong transfer code (or the block is incomplete). Block and code belong together: use the code shown next to the block you pasted."
}

# transfer_body TEXT — prints the lines between the markers of the block in
# TEXT (copied text may carry Windows line ends).
transfer_body() {
	sed -n "/$TRANSFER_BEGIN/,/$TRANSFER_END/p" <<<"$1" | sed '1d;$d' | tr -d '\r'
}

# open_transfer_block BODY CODE — prints the content of the block, whose
# lines between the markers are BODY; fails if CODE does not open it.
open_transfer_block() {
	local json
	json="$(printf '%s\n' "$1" | CB_CODE="$(normalise_code "$2")" openssl enc -d -aes-256-cbc -pbkdf2 \
		-iter "$TRANSFER_ITERATIONS" -md sha256 -a -pass env:CB_CODE 2>/dev/null | tr -d '\0')" || return 1
	# openssl takes a wrong code in about 1 of 256 cases and returns garbage.
	jq -e --arg prefix "$TRANSFER_FORMAT_PREFIX" '.format | strings | startswith($prefix)' \
		<<<"$json" >/dev/null 2>&1 || return 1
	printf '%s\n' "$json"
}

# normalise_code CODE — keeps only the characters a transfer code is made of,
# upper case. So lower case, spaces, dashes and the invisible characters that
# copying can bring along (a carriage return, a non-breaking space) do not
# matter. The Windows program does the same.
normalise_code() {
	printf '%s' "$1" | LC_ALL=C tr 'a-z' 'A-Z' | LC_ALL=C tr -cd "$TRANSFER_CODE_ALPHABET"
}

# take_transfer JSON — takes the cloud sign-in and the vault keys from an
# opened transfer block.
take_transfer() {
	local json="$1" format cloud
	format="$(jq -r '.format' <<<"$json" 2>/dev/null)" || format=""
	case "$format" in
	"$TRANSFER_FORMAT_CLOUD") cloud="$(jq -c '.cloud' <<<"$json")" ;;
	"$TRANSFER_FORMAT_PCLOUD") cloud="$(jq -c '{service: "pcloud", settings: {hostname: .pcloud.hostname, token: .pcloud.token}}' <<<"$json")" ;;
	"$TRANSFER_FORMAT_PREFIX"*) die "This transfer block comes from a newer CryptBridge. Download the current setup.sh (see the README) and run it." ;;
	*) die "Wrong transfer code (or the block is incomplete)." ;;
	esac
	take_cloud_sign_in "$cloud"

	# Blocks of CryptBridge up to 0.8 carry no name.
	CB_VAULT_NAME="$(jq -r '.name // ""' <<<"$json")"
	CB_VAULT_PATH="$(jq -r '.vault.path' <<<"$json")"
	VAULT_ENCRYPTION="$(jq -r '.vault.filenameEncryption' <<<"$json")"
	VAULT_DIRNAMES="$(jq -r '.vault.directoryNameEncryption' <<<"$json")"
	VAULT_ENCODING="$(jq -r '.vault.filenameEncoding' <<<"$json")"
	VAULT_SUFFIX="$(jq -r '.vault.suffix' <<<"$json")"
	VAULT_PASSWORD="$(jq -r '.vault.password' <<<"$json")"
	VAULT_SALT="$(jq -r '.vault.password2' <<<"$json")"
	EXPECTED_FINGERPRINT="$(jq -r '.fingerprint' <<<"$json")"
}

# take_cloud_sign_in JSON — {"service": ..., "settings": {...}} into
# CB_SERVICE and CLOUD_SETTINGS.
take_cloud_sign_in() {
	local cloud="$1"
	jq -e "$VALID_CLOUD_SIGN_IN" <<<"$cloud" >/dev/null 2>&1 ||
		die "The transfer block holds no valid cloud sign-in. Create a new block in the Windows program."
	CB_SERVICE="$(jq -r '.service' <<<"$cloud")"
	[[ -n "${SERVICE_TITLES[$CB_SERVICE]:-}" ]] ||
		die "This setup cannot sign in to '$CB_SERVICE'. Download the current setup.sh (see the README) and run it."
	CLOUD_SETTINGS="$(jq -r '.settings | to_entries[] | "\(.key) = \(.value)"' <<<"$cloud")"
}

read_keys_by_hand() {
	info "pCloud sign-in: on a PC with a browser run   rclone authorize \"pcloud\"   ,"
	info "sign in, and paste the line that starts with {\"access_token\" here."
	info "(Google Drive, OneDrive, Dropbox and MEGA: please use the transfer block.)"
	ask_secret PCLOUD_TOKEN "pCloud token"
	[[ "$PCLOUD_TOKEN" == '{"access_token"'* ]] || die "That does not look like an rclone pCloud token."
	CB_SERVICE="pcloud"
	CLOUD_SETTINGS="" # configure_remotes finds the pCloud server
	ask CB_VAULT_PATH "Folder of the vault in pCloud" "CryptBridge"
	ask_secret VAULT_PASSWORD "Encryption password"
	local again
	ask_secret again "Encryption password again"
	[[ "$VAULT_PASSWORD" == "$again" ]] || die "The passwords differ."
	ask_secret VAULT_SALT "Salt (second password; leave empty if your vault has none)"
	if confirm "Was the vault created with other than the standard rclone settings?" n; then
		ask VAULT_ENCRYPTION "File name encryption (standard/obfuscate/off)" "$VAULT_ENCRYPTION"
		ask VAULT_DIRNAMES "Encrypt folder names (true/false)" "$VAULT_DIRNAMES"
		ask VAULT_ENCODING "File name encoding (base32/base64/base32768)" "$VAULT_ENCODING"
		ask VAULT_SUFFIX "File ending (only with 'off')" "$VAULT_SUFFIX"
	fi
}

# write_rclone_conf — writes the cloud remote (CB_SERVICE with
# CLOUD_SETTINGS) and the vault remote on top of it.
write_rclone_conf() {
	local pw1 pw2=""
	pw1="$(obscure "$VAULT_PASSWORD")"
	[[ -n "$VAULT_SALT" ]] && pw2="$(obscure "$VAULT_SALT")"
	prepare_rclone_dir
	{
		echo "$MARKER — contains your cloud sign-in and vault keys. Keep it secret."
		echo "[$CLOUD_REMOTE]"
		echo "type = $CB_SERVICE"
		printf '%s\n' "$CLOUD_SETTINGS"
		echo
		echo "[$VAULT_REMOTE]"
		echo "type = crypt"
		echo "remote = $CLOUD_REMOTE:$(normalise_path "$CB_VAULT_PATH")"
		echo "filename_encryption = $VAULT_ENCRYPTION"
		echo "directory_name_encryption = $VAULT_DIRNAMES"
		echo "filename_encoding = $VAULT_ENCODING"
		echo "suffix = $VAULT_SUFFIX"
		echo "password = $pw1"
		if [[ -n "$pw2" ]]; then echo "password2 = $pw2"; fi
	} | write_private "$RCLONE_CONF"
}

# prepare_rclone_dir — the folder of the rclone configuration, which only
# the desktop user can enter (see RCLONE_DIR). Files of an earlier desktop
# user change hands too; -h keeps chown on links themselves.
prepare_rclone_dir() {
	install -d -m 0750 -o root -g "$CB_GROUP" "$CONF_DIR"
	install -d -m 0700 -o "$CB_USER" -g "$CB_GROUP" "$RCLONE_DIR"
	chown -hR "$CB_USER:$CB_GROUP" "$RCLONE_DIR"
}

# write_private FILE — writes stdin into FILE as the desktop user, readable
# by nobody else. Root never writes into the user's folder itself, so a link
# placed there cannot turn root's writing to another file.
write_private() {
	as_user sh -c 'umask 077 && rm -f "$1" && cat >"$1"' sh "$1"
}

# copy_old_rclone_conf — up to CryptBridge 0.7 the configuration lay in
# CONF_DIR, and the cloud remote had pCloud's name. It is copied to its own
# folder under the new name, where CryptBridge 0.8 kept it, and from there
# update_single_vault takes it on. The old file stays until the services use
# the new one (remove_old_rclone_conf): a setup ended before that leaves them
# working as they were.
copy_old_rclone_conf() {
	[[ -f "$OLD_RCLONE_CONF" ]] || return 0
	prepare_rclone_dir
	[[ -s "$SINGLE_RCLONE_CONF" ]] && return 0
	sed -e "s/^\[$OLD_CLOUD_REMOTE\]\$/[$CLOUD_REMOTE]/" \
		-e "s/^remote = $OLD_CLOUD_REMOTE:/remote = $CLOUD_REMOTE:/" "$OLD_RCLONE_CONF" | write_private "$SINGLE_RCLONE_CONF"
	ok "rclone configuration copied to $RCLONE_DIR"
}

remove_old_rclone_conf() {
	rm -f "$OLD_RCLONE_CONF"
}

normalise_path() {
	local p="${1//\\//}"
	p="${p#"${p%%[!/ ]*}"}"
	p="${p%"${p##*[!/ ]}"}"
	printf '%s' "$p"
}

configure_remotes() {
	if [[ -n "$CLOUD_SETTINGS" ]]; then
		write_rclone_conf
		check_cloud_access
		return
	fi
	# pCloud typed by hand: the region is not known, try EU first.
	local host
	for host in "$HOST_EU" "$HOST_US"; do
		CLOUD_SETTINGS="hostname = $host"$'\n'"token = $PCLOUD_TOKEN"
		write_rclone_conf
		if rc about "$CLOUD_REMOTE:" >/dev/null 2>&1; then
			break
		fi
	done
	check_cloud_access
}

# read_kept_keys — what the later steps need from the kept configuration.
read_kept_keys() {
	CB_SERVICE="$(conf_value "$CLOUD_REMOTE" type)"
	CB_VAULT_PATH="$(conf_value "$VAULT_REMOTE" remote)"
	CB_VAULT_PATH="${CB_VAULT_PATH#*:}"
	VAULT_ENCRYPTION="$(conf_value "$VAULT_REMOTE" filename_encryption)"
	VAULT_DIRNAMES="$(conf_value "$VAULT_REMOTE" directory_name_encryption)"
}

# conf_value REMOTE KEY — prints the setting KEY of REMOTE in the rclone
# configuration.
conf_value() {
	awk -v section="[$1]" -v key="$2" '
		$0 == section { inside = 1; next }
		/^\[/ { inside = 0 }
		inside && index($0, key " = ") == 1 { print substr($0, length(key) + 4); exit }' "$RCLONE_CONF"
}

# check_cloud_access — the cloud must accept the sign-in; stops otherwise.
check_cloud_access() {
	local free
	free="$(reach_cloud)" || die "$free"
	ok "$(service_title) reached${free:+: free $free}"
}

# reach_cloud — asks the cloud of RCLONE_CONF for its free space and prints
# it; if the cloud does not answer, prints why in words and fails. The parts
# of rclone's messages are the ones the Windows program uses (see
# windows/internal/cloud/problem.go and pcloud.go); a missing network comes
# first, as a token renewal can fail for want of it too.
reach_cloud() {
	local out title
	title="$(service_title)"
	if out="$(rc about "$CLOUD_REMOTE:" 2>&1)"; then
		awk '/^Free:/{print $2 " " $3}' <<<"$out"
		return 0
	fi
	case "$out" in
	*"dial tcp"* | *"i/o timeout"* | *"TLS handshake timeout"*)
		printf '%s cannot be reached. Please check the internet connection of this server: %s' "$title" "$out" ;;
	*"(2094)"* | *"(2095)"* | *invalid_grant* | *"Error 401"* | *InvalidAuthenticationToken* | *invalid_access_token* | *expired_access_token* | \
		*"Invalid or expired user session"* | *"couldn't decode master key"*)
		printf '%s no longer accepts this sign-in. Sign in again (in the Windows program) and bring the keys again.' "$title" ;;
	*invalid_client* | *unauthorized_client*)
		printf '%s does not accept your own app. Check its client ID and secret in the Windows program and bring the keys again.' "$title" ;;
	*) printf '%s cannot be reached: %s' "$title" "$out" ;;
	esac
	return 1
}

# ==========================================================================
# Key check and check code — the same rules as in the Windows program
# ==========================================================================

verify_keys() {
	step "Checking the keys"
	local path raw check_name opened checked
	path="$(normalise_path "$CB_VAULT_PATH")"
	if list_folder "$path"; then
		raw="$LISTING"
	else
		# Only a missing folder is an empty one; anything else (network,
		# sign-in) must not lead to a new vault beside the old one.
		[[ "$LISTING_ERROR" == *"directory not found"* ]] || die "The folder '$path' could not be read: $LISTING_ERROR"
		raw=""
	fi
	if [[ -z "$raw" ]]; then
		warn "The folder '$path' is empty or does not exist yet."
		confirm "Create a NEW vault there with these keys?" n || die "Nothing changed. Check the folder name."
		rc mkdir "$VAULT_REMOTE:"
		printf 'This file lets CryptBridge verify the keys of this vault.\r\nDeleting it does no harm to your files, but please keep it.\r\n' |
			rc rcat "$VAULT_REMOTE:$CHECK_FILE"
		ok "New vault created"
		return
	fi

	if [[ "$VAULT_ENCRYPTION" != "standard" ]]; then
		# Obfuscated and plain names come out of any keys, the name of the
		# check file too. Only the content proves the keys.
		verify_by_content "$path" "$raw"
		return
	fi
	check_name="$(rc backend encode "$VAULT_REMOTE:" "$CHECK_FILE")"
	if [[ $'\n'"$raw"$'\n' == *$'\n'"$check_name"$'\n'* ]]; then
		ok "The keys open this vault (check file found)"
		return
	fi
	read -r opened checked < <(decrypt_names "$raw")
	if ((checked > 0 && opened == checked)); then
		ok "The keys open this vault ($opened of $checked names decrypted)"
		return
	fi
	die "These keys do NOT open the vault in '$path' ($opened of $checked names). Check password, salt and settings — nothing was changed."
}

# list_folder PATH — lists the folder PATH of the cloud into LISTING. If that
# fails, rclone's message is in LISTING_ERROR (kept apart from the listing,
# where rclone's notices would look like names).
list_folder() {
	local errfile
	errfile="$(mktemp)"
	if LISTING="$(rc lsf "$CLOUD_REMOTE:$1" 2>"$errfile")"; then
		rm -f "$errfile"
		return 0
	fi
	LISTING_ERROR="$(<"$errfile")"
	rm -f "$errfile"
	return 1
}

# verify_by_content PATH RAW — for vaults whose names prove nothing: the
# names must still follow the vault's name settings (the content proves only
# password and salt), and one file must open with the keys.
verify_by_content() {
	local path="$1" raw="$2" opened checked sample
	read -r opened checked < <(decrypt_names "$raw")
	if ((opened < checked)); then
		die "These keys do NOT open the vault in '$path' ($opened of $checked names fit its name settings). Check the settings — nothing was changed."
	fi
	sample="$(content_sample "$path")"
	if [[ -z "$sample" ]]; then
		warn "The keys cannot be checked: the file names of this vault prove nothing, and it holds no small file to test the keys with."
		confirm "Continue anyway?" n || die "Nothing changed."
		return
	fi
	if opens_content "$sample"; then
		ok "The keys open this vault (a file was decrypted)"
		return
	fi
	die "These keys do NOT open the vault in '$path' (a file did not decrypt). Check password, salt and settings — nothing was changed."
}

# decrypt_names RAW — tries to decrypt up to MAX_NAMES_TO_CHECK of the listed
# names and prints "opened checked". Plain folder names prove nothing.
decrypt_names() {
	local name names opened=0 checked=0
	mapfile -t names <<<"$1"
	for name in "${names[@]}"; do
		[[ -z "$name" ]] && continue
		((checked < MAX_NAMES_TO_CHECK)) || break
		[[ "$name" == */ ]] && ! folder_names_encrypted && continue
		checked=$((checked + 1))
		if rc backend decode "$VAULT_REMOTE:" "${name%/}" >/dev/null 2>&1; then
			opened=$((opened + 1))
		fi
	done
	printf '%s %s\n' "$opened" "$checked"
}

# folder_names_encrypted — with file name encryption off, rclone leaves
# folder names plain whatever the folder setting says.
folder_names_encrypted() {
	[[ "$VAULT_DIRNAMES" == "true" && "$VAULT_ENCRYPTION" != "off" ]]
}

# content_sample PATH — prints the stored name of the smallest file that can
# prove the keys: larger than an empty encrypted file, and small enough to
# be read completely. Prints nothing if there is none.
content_sample() {
	rc lsf --files-only --format sp --separator $'\t' "$CLOUD_REMOTE:$1" |
		awk -v overhead="$CRYPT_OVERHEAD_SIZE" -v max="$MAX_CONTENT_CHECK_SIZE" '
			{ size = substr($0, 1, index($0, "\t") - 1) + 0; name = substr($0, index($0, "\t") + 1) }
			size > overhead && size <= max && (best == "" || size < best_size) { best = name; best_size = size }
			END { if (best != "") print best }'
}

# opens_content NAME — succeeds if the keys decrypt the file stored as NAME
# in the vault folder, fails for wrong keys, and stops the setup on any
# other problem. The variant of the vault remote reads the stored name as it
# is and decrypts only the content. (The Windows program needs a remote of
# its own for this because its rclone keeps remotes in a cache; here every
# rclone call is a new process.)
opens_content() {
	local out
	if out="$(rc md5sum --download "$VAULT_REMOTE,filename_encryption=off,suffix=none:$1" 2>&1)"; then
		return 0
	fi
	[[ "$out" == *"failed to authenticate decrypted block"* ]] && return 1
	die "A file of the vault could not be read to check the keys: $out"
}

# Same as the Windows program: sha256(path + "\n" + encrypted probe), first
# 8 hex digits, upper case, as XXXX-XXXX.
compute_fingerprint() {
	local path encoded hash
	path="$(normalise_path "$CB_VAULT_PATH")"
	if [[ "$VAULT_ENCRYPTION" == "off" ]]; then
		CB_FINGERPRINT="(not available)"
		return
	fi
	encoded="$(rc backend encode "$VAULT_REMOTE:" "$FINGERPRINT_PROBE")"
	hash="$(printf '%s\n%s' "$path" "$encoded" | sha256sum | cut -c1-8 | tr 'a-f' 'A-F')"
	CB_FINGERPRINT="${hash:0:4}-${hash:4:4}"
	if [[ -n "$EXPECTED_FINGERPRINT" && "$EXPECTED_FINGERPRINT" != "$CB_FINGERPRINT" ]]; then
		die "Check code $CB_FINGERPRINT differs from the Windows program ($EXPECTED_FINGERPRINT). The keys differ — nothing was started."
	fi
	ok "Check code: $BOLD$CB_FINGERPRINT$RESET (must be the same in the Windows program)"
}

# ==========================================================================
# Vaults: several on one server, each in a folder of its own
# ==========================================================================

# The vault being worked on. Its file in VAULTS_DIR holds VAULT_SETTINGS;
# select_vault reads them and points RCLONE_CONF to its configuration.
CB_VAULT_ID=""
CB_VAULT_STATE="on"
readonly VAULT_SETTINGS=(CB_VAULT_NAME CB_SERVICE CB_VAULT_PATH CB_FINGERPRINT CB_VAULT_STATE)

# vault_ids — the numbers of the vaults on this server, in order.
vault_ids() {
	local file
	for file in "$VAULTS_DIR"/*; do
		if [[ -f "$file" && "${file##*/}" =~ ^[0-9]+$ ]]; then
			printf '%s\n' "${file##*/}"
		fi
	done | sort -n
}

# next_vault_id — the number of a new vault: one more than the highest.
next_vault_id() {
	local last
	last="$(vault_ids | tail -n1)"
	echo $((${last:-0} + 1))
}

# select_vault ID — makes vault ID the one being worked on.
select_vault() {
	CB_VAULT_ID="$1"
	RCLONE_CONF="$RCLONE_DIR/$1.conf"
	# shellcheck disable=SC1090
	. "$VAULTS_DIR/$1"
}

# save_vault — writes the file of the selected vault. Like the settings, it
# is read back with ".", so every value is quoted with %q.
save_vault() {
	install -d -m 0755 "$VAULTS_DIR"
	{
		echo "$MARKER — vault $CB_VAULT_ID (no secrets here)"
		local name
		for name in "${VAULT_SETTINGS[@]}"; do
			printf '%s=%q\n' "$name" "${!name}"
		done
	} >"$VAULTS_DIR/$CB_VAULT_ID"
	chmod 0644 "$VAULTS_DIR/$CB_VAULT_ID"
}

# vault_name ID — the name of vault ID; the selected vault stays selected.
vault_name() {
	(
		# shellcheck disable=SC1090
		. "$VAULTS_DIR/$1"
		printf '%s' "$CB_VAULT_NAME"
	)
}

# vault_names — the names of all vaults, for messages.
vault_names() {
	local id text=""
	for id in $(vault_ids); do
		text+="${text:+, }'$(vault_name "$id")'"
	done
	printf '%s' "${text:-none}"
}

# vault_identity ID — what makes vault ID the same vault as the keys of a
# transfer block: cloud service, folder in the cloud and check code.
vault_identity() {
	(
		# shellcheck disable=SC1090
		. "$VAULTS_DIR/$1"
		printf '%s|%s|%s' "$CB_SERVICE" "$(normalise_path "$CB_VAULT_PATH")" "$CB_FINGERPRINT"
	)
}

# The folder and the service of the selected vault.
vault_dir() { printf '%s/%s' "$CB_MOUNT_DIR" "$CB_VAULT_NAME"; }
vault_unit() { printf '%s%s.service' "$VAULT_UNIT_PREFIX" "$CB_VAULT_ID"; }

# valid_vault_name NAME — the name becomes a folder in CB_MOUNT_DIR, a folder
# of the video players' share and part of the vault's service file. So: not
# empty, not too long, not hidden (a leading dot), no spaces around it, no
# control characters, no "/" (a folder in a folder), and none of the
# characters that systemd reads differently in quotes (VAULT_NAME_FORBIDDEN).
valid_vault_name() {
	local name="$1" i
	[[ -n "$name" && ${#name} -le $VAULT_NAME_MAX ]] || return 1
	[[ "$name" != [.\ ]* && "$name" != *" " ]] || return 1
	[[ ! "$name" =~ [[:cntrl:]] ]] || return 1
	for ((i = 0; i < ${#VAULT_NAME_FORBIDDEN}; i++)); do
		[[ "$name" != *"${VAULT_NAME_FORBIDDEN:i:1}"* ]] || return 1
	done
}

# vault_name_taken NAME [ID] — true if a vault other than ID is called NAME.
# Upper and lower case count as the same, as they do on a Mac or Apple TV.
vault_name_taken() {
	local wanted="${1,,}" id other
	for id in $(vault_ids); do
		[[ "$id" == "${2:-}" ]] && continue
		other="$(vault_name "$id")"
		[[ "${other,,}" == "$wanted" ]] && return 0
	done
	return 1
}

# suggested_vault_name — the vault's name in the Windows program; for a block
# of an older version, or keys typed by hand, the last part of its folder in
# the cloud.
suggested_vault_name() {
	local folder
	folder="$(normalise_path "$CB_VAULT_PATH")"
	folder="${folder##*/}"
	printf '%s' "${CB_VAULT_NAME:-${folder:-$DEFAULT_VAULT_NAME}}"
}

# choose_vault_name SUGGESTION — asks for the name of the selected vault,
# which is the name of its folder.
choose_vault_name() {
	local suggestion="$1" own=""
	# A vault being named again (see update_single_vault) has its folder already.
	if [[ -f "$VAULTS_DIR/$CB_VAULT_ID" ]]; then
		own="$(vault_name "$CB_VAULT_ID")"
	fi
	if ! valid_vault_name "$suggestion" || vault_name_taken "$suggestion" "$CB_VAULT_ID"; then
		suggestion=""
	fi
	while true; do
		ask CB_VAULT_NAME "Name of the vault (its folder in $CB_MOUNT_DIR)" "$suggestion"
		if ! valid_vault_name "$CB_VAULT_NAME"; then
			warn "Please choose another name: at most $VAULT_NAME_MAX characters, no dot or space at the start, none of these: $VAULT_NAME_FORBIDDEN"
		elif vault_name_taken "$CB_VAULT_NAME" "$CB_VAULT_ID"; then
			warn "There is a vault called '$CB_VAULT_NAME' already."
		# Up to CryptBridge 0.8 the folder itself was the vault (mounted):
		# what is in there then belongs to the vault and is no obstacle.
		elif [[ "$CB_VAULT_NAME" != "$own" ]] && is_not_mounted "$CB_MOUNT_DIR" && [[ -e "$CB_MOUNT_DIR/$CB_VAULT_NAME" ]]; then
			warn "$CB_MOUNT_DIR/$CB_VAULT_NAME exists already. Please choose another name."
		else
			return 0
		fi
		suggestion=""
	done
}

# find_vault — prints the number of the vault on this server that the keys
# just read belong to, if there is one.
find_vault() {
	local wanted id
	wanted="$CB_SERVICE|$(normalise_path "$CB_VAULT_PATH")|$CB_FINGERPRINT"
	for id in $(vault_ids); do
		if [[ "$(vault_identity "$id")" == "$wanted" ]]; then
			echo "$id"
			return 0
		fi
	done
}

# choose_vaults — the first setup adds a vault. A later one keeps the vaults,
# checks that their clouds still accept the sign-in, and offers to add a
# vault or to renew one (with a new transfer block).
choose_vaults() {
	step "Vaults"
	local ids id free
	ids="$(vault_ids)"
	if [[ -z "$ids" ]]; then
		add_vault
		return
	fi
	for id in $ids; do
		select_vault "$id"
		if [[ "$CB_VAULT_STATE" == "off" ]]; then
			info "$CB_VAULT_NAME ($(service_title)): switched off"
		elif free="$(reach_cloud)"; then
			ok "$CB_VAULT_NAME: $(service_title) reached${free:+: free $free}"
		else
			warn "$CB_VAULT_NAME: $free"
		fi
	done
	if confirm "Add a vault, or renew one with a new transfer block?" n; then
		add_vault
	fi
}

# add_vault — reads the keys of one vault, checks them and adds the vault. If
# the vault is on this server already, it is renewed instead: it takes the
# new sign-in (after signing in again in the Windows program, say). The
# keys wait in NEW_RCLONE_CONF until they are checked, so a wrong block
# changes no vault. The caller writes the service and starts it.
add_vault() {
	get_keys
	RCLONE_CONF="$NEW_RCLONE_CONF"
	configure_remotes
	verify_keys
	compute_fingerprint
	local id
	id="$(find_vault)"
	if [[ -n "$id" ]]; then
		renew_vault "$id"
		return
	fi
	CB_VAULT_ID="$(next_vault_id)"
	choose_vault_name "$(suggested_vault_name)"
	CB_VAULT_STATE="on"
	RCLONE_CONF="$RCLONE_DIR/$CB_VAULT_ID.conf"
	as_user mv -f "$NEW_RCLONE_CONF" "$RCLONE_CONF"
	save_vault
	ok "Vault '$CB_VAULT_NAME' added: $(vault_dir)"
}

# renew_vault ID — vault ID takes the keys just read. Its mount stops first:
# still running, it would write its old sign-in back over the new one.
renew_vault() {
	select_vault "$1"
	systemctl stop "$(vault_unit)" >>"$LOG_FILE" 2>&1 || true
	as_user mv -f "$NEW_RCLONE_CONF" "$RCLONE_CONF"
	ok "Vault '$CB_VAULT_NAME' is on this server already: it takes the new sign-in and keys"
}

# pending_uploads ID — how many files of vault ID wait in its cache for their
# upload. rclone marks them "Dirty" in its notes on the cache, and the notes
# stay while the vault is off (measured with rclone 1.75).
pending_uploads() {
	local notes="$CACHE_DIR/$1/vfsMeta"
	if [[ ! -d "$notes" ]]; then
		echo 0
		return
	fi
	# Counted as waiting: every note that does not say "uploaded", also one
	# that cannot be read (as in the Windows program).
	local total clean
	total="$(find "$notes" -type f 2>/dev/null | wc -l)"
	clean="$({ grep -rlE '"Dirty": *false' "$notes" 2>/dev/null || true; } | wc -l)"
	echo $((total - clean))
}

# preflight ID — run by the mount service of vault ID before it mounts, as
# the desktop user: succeeds only if the vault's cloud folder is there and
# the keys open it. Checks quickly: the check file, or a few names.
preflight() {
	[[ "$1" =~ ^[0-9]+$ ]] || die "Usage: cryptbridge preflight NUMBER"
	load_settings
	select_vault "$1"
	VAULT_ENCRYPTION="$(conf_value "$VAULT_REMOTE" filename_encryption)"
	VAULT_DIRNAMES="$(conf_value "$VAULT_REMOTE" directory_name_encryption)"
	local path raw check_name opened checked
	path="$(normalise_path "$CB_VAULT_PATH")"
	list_folder "$path" || die "Vault '$CB_VAULT_NAME' not mounted: its folder '$path' could not be read: $LISTING_ERROR"
	raw="$LISTING"
	[[ -n "$raw" ]] || die "Vault '$CB_VAULT_NAME' not mounted: its folder '$path' is empty. Was it renamed or moved in the cloud?"
	[[ "${VAULT_ENCRYPTION:-standard}" == "standard" ]] || return 0 # names prove nothing; the folder is there
	check_name="$(rc backend encode "$VAULT_REMOTE:" "$CHECK_FILE")"
	[[ $'\n'"$raw"$'\n' == *$'\n'"$check_name"$'\n'* ]] && return 0
	read -r opened checked < <(decrypt_names "$raw")
	((checked == 0 || opened == checked)) ||
		die "Vault '$CB_VAULT_NAME' not mounted: the keys do not open the folder '$path' ($opened of $checked names)."
}

# remove_vault_dir — removes the folder of the selected vault, which is empty
# once the vault is unmounted. What was put in there by hand stays.
remove_vault_dir() {
	local dir
	dir="$(vault_dir)"
	[[ -d "$dir" ]] || return 0
	as_user rmdir "$dir" 2>/dev/null || warn "$dir is not empty, so it stays. The files in there are NOT in the vault."
}

# select_vault_named NAME — selects the vault called NAME (upper and lower
# case do not matter), or stops and names the vaults there are.
select_vault_named() {
	local wanted="${1,,}" id name
	[[ -n "$wanted" ]] || die "Which vault? Vaults: $(vault_names). For example:  sudo cryptbridge vault off NAME"
	for id in $(vault_ids); do
		name="$(vault_name "$id")"
		if [[ "${name,,}" == "$wanted" ]]; then
			select_vault "$id"
			return 0
		fi
	done
	die "There is no vault called '$1' on this server. Vaults: $(vault_names)"
}

# require_vaults — the vault commands need a server that the setup has set
# up, and has updated from the one vault of CryptBridge 0.8.
require_vaults() {
	[[ -r "$SETTINGS_FILE" ]] || die "CryptBridge is not set up yet. Run:  sudo bash setup.sh"
	if [[ -s "$SINGLE_RCLONE_CONF" || -f "$OLD_RCLONE_CONF" ]]; then
		die "Please run the current setup once first; it updates this server to several vaults:  sudo bash setup.sh"
	fi
	load_settings
	load_user
}

# list_vaults — "cryptbridge vault": the vaults and their state.
list_vaults() {
	load_settings
	show_vaults
}

# vault_add — "cryptbridge vault add": adds a vault, or renews one, without
# running the whole setup and without touching the other vaults.
vault_add() {
	require_root vault add
	require_vaults
	add_vault
	write_vault_unit
	systemctl daemon-reload
	if [[ "$CB_VAULT_STATE" == "on" ]]; then
		start_vault || exit 1
		ok "Video players find it as the folder '$CB_VAULT_NAME' in the share."
	else
		info "The vault is switched off. Switch it on with:  sudo cryptbridge vault on \"$CB_VAULT_NAME\""
	fi
}

# switch_vault on|off NAME — a switched-off vault is unmounted, and its folder
# removed, so that video players and the file manager no longer show it.
# Files waiting for their upload stay in its cache and go up once it is on
# again. The choice lasts through a reboot and a new setup run.
switch_vault() {
	local wanted="$1" name="$2" pending
	require_root vault "$wanted" "$name"
	require_vaults
	select_vault_named "$name"
	if [[ "$wanted" == "off" ]]; then
		# What counts is that the vault is unmounted afterwards; a missing
		# service file (a setup ended early) is no reason to stop.
		systemctl disable --now "$(vault_unit)" >>"$LOG_FILE" 2>&1 || true
		is_not_mounted "$(vault_dir)" || die "Could not stop the vault. See: journalctl -u $(vault_unit)"
		remove_vault_dir
		CB_VAULT_STATE="off"
		save_vault
		ok "Vault '$CB_VAULT_NAME' switched off"
		pending="$(pending_uploads "$CB_VAULT_ID")"
		if ((pending > 0)); then
			info "$pending file(s) still wait for their upload. They go up once the vault is on again."
		fi
		return 0
	fi
	if [[ "$(vault_state)" == "running" ]]; then
		ok "Vault '$CB_VAULT_NAME' is on already"
		return 0
	fi
	CB_VAULT_STATE="on"
	save_vault
	start_vault || exit 1
	ok "Vault '$CB_VAULT_NAME' switched on: $(vault_dir)"
}

# delete_vault NAME — removes a vault from this server only: its service,
# folder, cache and keys. The files in the cloud are not touched. Files that
# still wait for their upload would be lost: they are counted, and the vault
# goes only after an explicit yes.
delete_vault() {
	local name="$1" pending
	require_root vault delete "$name"
	require_vaults
	select_vault_named "$name"
	step "Delete the vault '$CB_VAULT_NAME' from this server"
	info "Your files in $(service_title) are NOT touched. Deleted here: the keys, the cache and the folder."
	pending="$(pending_uploads "$CB_VAULT_ID")"
	if ((pending > 0)); then
		warn "$pending file(s) of this vault are not uploaded yet. Deleting the vault now loses them."
		info "Better: switch the vault on (if it is off), wait until they are uploaded, then delete it."
	fi
	if ! confirm "Delete the vault '$CB_VAULT_NAME' from this server?" n; then
		info "Nothing deleted."
		return 0
	fi
	# Guards the "rm -rf" below.
	[[ "$CB_VAULT_ID" =~ ^[0-9]+$ ]] || die "Unexpected vault number '$CB_VAULT_ID'."
	systemctl disable --now "$(vault_unit)" >>"$LOG_FILE" 2>&1 || true
	rm -f "$UNIT_DIR/$(vault_unit)"
	systemctl daemon-reload
	remove_vault_dir
	rm -rf "${CACHE_DIR:?}/$CB_VAULT_ID"
	rm -f "$RCLONE_DIR/$CB_VAULT_ID.conf" "$VAULTS_DIR/$CB_VAULT_ID"
	ok "Vault '$CB_VAULT_NAME' deleted from this server"
}

# ==========================================================================
# Update from CryptBridge 0.8: one vault, mounted at CB_MOUNT_DIR itself
# ==========================================================================

# update_single_vault — up to CryptBridge 0.8 the server held one vault: one
# rclone configuration, the cache directly in CACHE_DIR, and the vault
# mounted at CB_MOUNT_DIR itself. It becomes vault 1, in a folder of its own
# in CB_MOUNT_DIR; files waiting for their upload move along with the cache.
# The vault runs again at the end of this step, whatever the rest of the
# setup does. The 0.8 configuration goes last: a setup run again after an
# interruption takes the update up again.
update_single_vault() {
	copy_old_rclone_conf # CryptBridge 0.7 kept it elsewhere
	[[ -s "$SINGLE_RCLONE_CONF" ]] || return 0
	step "Update: several vaults on this server"
	RCLONE_CONF="$SINGLE_RCLONE_CONF"
	read_kept_keys
	if [[ -z "${CB_FINGERPRINT:-}" ]]; then
		EXPECTED_FINGERPRINT=""
		compute_fingerprint
	fi
	# Normally vault 1. A setup run again after an interruption finds the
	# vault it began to update, and keeps its name as the suggestion.
	CB_VAULT_ID="$(find_vault)"
	CB_VAULT_NAME=""
	if [[ -n "$CB_VAULT_ID" ]]; then
		CB_VAULT_NAME="$(vault_name "$CB_VAULT_ID")"
	else
		CB_VAULT_ID="$(next_vault_id)"
	fi
	CB_VAULT_STATE="on"
	info "From now on, every vault has a folder of its own in $CB_MOUNT_DIR, and video players"
	info "see each vault as a folder of the same share. Your vault in $(service_title) moves into one."
	choose_vault_name "$(suggested_vault_name)"

	# The cache may only move while rclone is off.
	systemctl disable --now rclone-webdav.service rclone-mount.service >>"$LOG_FILE" 2>&1 || true
	wait_for "the vault to be unmounted" 30 is_not_mounted "$CB_MOUNT_DIR"
	move_single_cache
	write_private "$RCLONE_DIR/$CB_VAULT_ID.conf" <"$SINGLE_RCLONE_CONF"
	RCLONE_CONF="$RCLONE_DIR/$CB_VAULT_ID.conf"
	save_vault
	rm -f "$OLD_MOUNT_UNIT"
	install -d -m 0755 -o "$CB_USER" -g "$CB_GROUP" "$CB_MOUNT_DIR"
	write_webdav_unit
	write_vault_unit
	systemctl daemon-reload
	start_vault || true # explained already; the setup goes on
	systemctl enable --now rclone-webdav.service >>"$LOG_FILE" 2>&1 || warn "WebDAV did not start. See: journalctl -u rclone-webdav"
	rm -f "$SINGLE_RCLONE_CONF"
	remove_old_rclone_conf
	save_settings
	ok "Your vault is now '$CB_VAULT_NAME': $(vault_dir)"
}

# move_single_cache — the cache of the one vault into the folder of vault 1.
# The vault's remote keeps its name (cbvault), so rclone finds its files
# waiting for upload there. Moved as the desktop user, who owns the cache.
move_single_cache() {
	local part target="$CACHE_DIR/$CB_VAULT_ID"
	as_user mkdir -p "$target"
	for part in vfs vfsMeta; do
		[[ -d "$CACHE_DIR/$part" ]] || continue
		if [[ -e "$target/$part" ]]; then
			warn "$CACHE_DIR/$part was not moved: $target/$part exists already."
			continue
		fi
		as_user mv "$CACHE_DIR/$part" "$target/$part"
	done
}

# ==========================================================================
# Cache, WebDAV account, address
# ==========================================================================

choose_cache() {
	step "Cache on this server"
	install -d -m 0750 -o "$CB_USER" -g "$CB_GROUP" "$CACHE_DIR"
	local free_gb vaults default_max
	free_gb="$(df -BG --output=avail "$CACHE_DIR" | tail -n1 | tr -dc '0-9')"
	((free_gb / 2 >= 2)) || die "Only ${free_gb} GB free on the disk — not enough for the cache."
	# Each vault caches up to the limit; half of the free space is shared out.
	# Adding a vault later leaves the limit alone (it would restart all vaults):
	# the space kept free below protects the disk in any case.
	vaults="$(vault_ids | wc -l)"
	((vaults > 0)) || vaults=1
	default_max=$((free_gb / 2 / vaults))
	((default_max > DEFAULT_CACHE_MAX_GB)) && default_max=$DEFAULT_CACHE_MAX_GB
	((default_max < 1)) && default_max=1
	info "Free disk space: ${free_gb} GB. Films are cached while they play; the cache is cleaned automatically."
	info "Every vault has a cache of its own. Files you copy into a vault folder are kept here until they are uploaded."
	ask CB_CACHE_MAX "Cache size per vault (soft limit)" "${CB_CACHE_MAX:-${default_max}G}"
	ask CB_CACHE_MIN_FREE "Always keep this much disk space free (all vaults together)" "${CB_CACHE_MIN_FREE:-5G}"
	[[ "$CB_CACHE_MAX" =~ ^[1-9][0-9]*[MGT]$ && "$CB_CACHE_MIN_FREE" =~ ^[1-9][0-9]*[MGT]$ ]] ||
		die "Sizes must look like 20G or 500M."
}

choose_webdav_account() {
	step "Account for streaming"
	if [[ -s "$HTPASSWD" ]] && [[ -n "${CB_WEBDAV_USER:-}" ]] && confirm "Keep the streaming account '$CB_WEBDAV_USER'?" y; then
		return
	fi
	ask CB_WEBDAV_USER "User name for streaming" "${CB_WEBDAV_USER:-stream}"
	[[ "$CB_WEBDAV_USER" =~ ^[A-Za-z0-9._-]+$ ]] || die "Use letters, digits, dot, dash or underscore only."
	local pw again
	while true; do
		ask_secret pw "Password for streaming (at least 12 characters)"
		((${#pw} >= 12)) || {
			warn "Too short."
			continue
		}
		ask_secret again "Password again"
		[[ "$pw" == "$again" ]] && break
		warn "The passwords differ."
	done
	# bcrypt with cost 10, password passed on stdin (not in the process list).
	# rclone checks the password on EVERY request; with cost 14 (Caddy's
	# fixed default) each request took 1.1-1.7 s (measured), which makes
	# seeking and browsing in the player sluggish. Cost 10 is ~16 times faster
	# and, with a long password and fail2ban, still far out of reach.
	local line
	line="$(printf '%s\n' "$pw" | htpasswd -niBC "$BCRYPT_COST" "$CB_WEBDAV_USER" 2>/dev/null)" || die "Could not hash the password."
	[[ "$line" == "$CB_WEBDAV_USER:\$2"* ]] || die "Unexpected password hash."
	install -m 0640 -o root -g "$CB_GROUP" /dev/null "$HTPASSWD"
	printf '%s\n' "$line" >"$HTPASSWD"
	WEBDAV_PASSWORD_FOR_TEST="$pw"
	ok "Streaming account '$CB_WEBDAV_USER' saved"
}

# Filled by check_web_ports and choose_address, read by the later steps.
HTTPS_POSSIBLE=1 # 0: another program uses port 80 or 443, so no Caddy
ADDRESS_IS_IP=0  # 1: the user kept an IP address, which gets no trusted certificate

# How long check_https waits for the certificate; the step title says so.
readonly HTTPS_WAIT_SECONDS=180
readonly HTTPS_WAIT_TEXT="up to 3 minutes"
# With an IP address Caddy serves its own certificate at once; no waiting.
readonly HTTPS_WAIT_SECONDS_IP=20

# web_port_users — the programs besides Caddy that listen on port 80 or 443,
# one line each: "PROGRAM UNIT PORTS", e.g. "nginx nginx.service 80 and 443".
# Caddy is left out: on a repeated setup it holds the ports itself.
web_port_users() {
	command -v ss >/dev/null || return 0
	ss -Htlnp '( sport = :80 or sport = :443 )' 2>/dev/null |
		while read -r _ _ _ local_address _ process; do
			local port="${local_address##*:}" pid program unit
			for pid in $(grep -o 'pid=[0-9]*' <<<"$process" | cut -d= -f2 || true); do
				program="$(ps -o comm= -p "$pid" 2>/dev/null || true)"
				unit="$(ps -o unit= -p "$pid" 2>/dev/null || true)"
				# "-" keeps the three fields apart when ps knows no name or unit.
				printf '%s %s %s\n' "$port" "${program:--}" "${unit:--}"
			done
		done |
		awk '$2 != "caddy"' | sort -u | sort -n |
		# "if", not "?:": mawk (Debian, Ubuntu) creates ports[key] before it
		# looks at the right side, and the list would start with " and ".
		awk '{ key = $2 " " $3; if (key in ports) ports[key] = ports[key] " and " $1; else ports[key] = $1 }
			END { for (key in ports) print key, ports[key] }'
}

# warn_port_user PROGRAM PORTS — one line of web_port_users in words, e.g.
# "Ports 80 and 443 are used by nginx."
warn_port_user() {
	if [[ "$2" == *" and "* ]]; then
		warn "Ports $2 are used by $1."
	else
		warn "Port $2 is used by $1."
	fi
}

# Paused web servers: another web server on ports 80 and 443 (a website, say)
# can be paused for as long as Caddy holds the ports for streaming. Whenever
# Caddy lets go of them again (streaming switched off, CryptBridge removed,
# Caddy not starting), the paused web servers get back the state they had.
# Only web servers that CryptBridge paused itself are ever started.

# is_paused_web_server UNIT — whether UNIT is noted as paused
is_paused_web_server() {
	[[ -r "$PAUSED_WEB_SERVERS" ]] &&
		awk -v unit="$1" '$1 == unit { found = 1 } END { exit !found }' "$PAUSED_WEB_SERVERS"
}

# pause_web_server UNIT — stops UNIT and notes it, with whether it starts
# with the server. Paused, it must not start at boot either: it would take
# the ports from Caddy. It is noted before it is stopped, so that a setup
# that ends right afterwards cannot forget it; a web server paused already
# keeps its first note, which has the state from before CryptBridge.
pause_web_server() {
	local unit="$1" start_at_boot=disabled
	if [[ "$(systemctl is-enabled "$unit" 2>/dev/null || true)" == enabled ]]; then
		start_at_boot=enabled
	fi
	if ! is_paused_web_server "$unit"; then
		[[ -d "$CONF_DIR" ]] || install -d -m 0750 "$CONF_DIR" # first setup run
		printf '%s %s\n' "$unit" "$start_at_boot" >>"$PAUSED_WEB_SERVERS"
	fi
	if [[ "$start_at_boot" == enabled ]]; then
		systemctl disable --now "$unit" >>"$LOG_FILE" 2>&1 || die "Could not stop $unit. See: journalctl -u $unit"
	else
		systemctl stop "$unit" >>"$LOG_FILE" 2>&1 || die "Could not stop $unit. See: journalctl -u $unit"
	fi
}

# offer_to_pause_web_servers — names every other program on port 80 or 443
# and offers to pause the web servers among them. Returns 0 when the ports
# are free afterwards.
offer_to_pause_web_servers() {
	local users program unit ports
	users="$(web_port_users)"
	[[ -n "$users" ]] || return 0
	while read -r program unit ports; do
		warn_port_user "$program" "$ports"
		if [[ "$unit" == *.service ]] &&
			confirm "Pause $program while streaming is on? Switching streaming off offers to start it again." y; then
			pause_web_server "$unit"
			ok "$program paused while streaming is on"
		fi
	done <<<"$users"
	[[ -z "$(web_port_users)" ]]
}

# resume_web_servers ask|now — gives every paused web server back the state
# it had, once Caddy has let go of ports 80 and 443: "ask" first when the
# user switches streaming off or removes CryptBridge, "now" when Caddy cannot
# have the ports after all. Afterwards they are forgotten; after a "no" the
# user gets the command to start one later.
resume_web_servers() {
	local mode="$1" lines line unit start_at_boot program
	local -a start_command
	[[ -s "$PAUSED_WEB_SERVERS" ]] || return 0
	mapfile -t lines <"$PAUSED_WEB_SERVERS"
	for line in "${lines[@]}"; do
		read -r unit start_at_boot <<<"$line"
		# A unit name starting with "-" would reach systemctl as an option.
		if [[ ! "$unit" =~ ^[[:alnum:]][[:alnum:]@._:-]*\.service$ || ! "$start_at_boot" =~ ^(enabled|disabled)$ ]]; then
			warn "Skipped an unreadable line in $PAUSED_WEB_SERVERS: $line"
			continue
		fi
		program="${unit%.service}"
		start_command=(start)
		[[ "$start_at_boot" == enabled ]] && start_command=(enable --now)
		if [[ "$(systemctl show "$unit" -p LoadState --value 2>/dev/null || true)" == not-found ]]; then
			info "$program was paused for streaming, but it is not installed any more."
			continue
		fi
		if [[ "$mode" == ask ]] && ! confirm "Start $program again (paused for streaming)?" y; then
			info "$program stays off. Start it later with:  sudo systemctl ${start_command[*]} $unit"
			continue
		fi
		if systemctl "${start_command[@]}" "$unit" >>"$LOG_FILE" 2>&1; then
			ok "$program started again"
		else
			warn "$program did not start. See: journalctl -u $unit"
		fi
	done
	rm -f "$PAUSED_WEB_SERVERS"
}

# give_ports_back — Caddy did not start after all: the paused web servers get
# ports 80 and 443 back at once, and Caddy must not take them at the next boot.
give_ports_back() {
	[[ -s "$PAUSED_WEB_SERVERS" ]] || return 0
	systemctl disable --now caddy >>"$LOG_FILE" 2>&1 || true
	resume_web_servers now
}

# check_web_ports — HTTPS needs ports 80 and 443 for Caddy. Another web
# server there (a website, say) used to stop the setup halfway, before the
# command and the desktop icons; now it is named at the start and the user
# decides. Without the ports, everything else is still set up.
check_web_ports() {
	step "Ports for HTTPS"
	if [[ "$CB_STREAMING" == "off" ]]; then
		info "Streaming is switched off, so ports 80 and 443 stay with other programs (a website, say)."
		return
	fi
	if offer_to_pause_web_servers; then
		ok "Ports 80 and 443 are free for HTTPS"
		return
	fi
	# Pausing a web server is no use while another program keeps the ports.
	resume_web_servers now
	HTTPS_POSSIBLE=0
	warn "The setup goes on without HTTPS: the vault folder, the 'cryptbridge' command and the desktop work,"
	warn "video players cannot connect yet. Free the ports later, then run:  sudo cryptbridge setup"
}

public_ipv4() {
	ip -4 route get 1.1.1.1 2>/dev/null | awk '{for (i = 1; i < NF; i++) if ($i == "src") print $(i + 1)}'
}

# public_dns_ipv4 HOST — the IPv4 addresses of HOST in the PUBLIC DNS, which
# is what Let's Encrypt sees. Asking the server itself is no good: Debian
# and Ubuntu map the server's own name to 127.0.1.1 in /etc/hosts, and the
# provider's resolver may fail (measured on a Contabo VPS: SERVFAIL).
public_dns_ipv4() {
	local json
	json="$(curl -fsS --max-time 10 -H 'accept: application/dns-json' \
		"https://1.1.1.1/dns-query?name=$1&type=A" 2>/dev/null)" || return 1
	jq -r '.Answer[]? | select(.type == 1) | .data' <<<"$json"
}

# is_ipv4_address TEXT — true for an address such as 157.173.96.238.
is_ipv4_address() {
	[[ "$1" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]]
}

choose_address() {
	step "Address of this server"
	info "Video players reach this server over HTTPS. A free certificate is fetched automatically;"
	info "that needs a name that points to this server: your own domain, or a free name"
	info "from duckdns.org (e.g. myvault.duckdns.org — set its IP to this server's IP)."
	info "Host names of your provider (…supersrv.de, …contaboserver.net) often do NOT work:"
	info "all customers share one Let's Encrypt limit of 50 certificates per week."
	local resolved mine
	mine="$(public_ipv4 || true)"
	while true; do
		ask CB_ADDRESS "Domain or host name of this server" "${CB_ADDRESS:-}"
		CB_ADDRESS="${CB_ADDRESS,,}"
		is_ipv4_address "$CB_ADDRESS" || break
		warn "An IP address gets no trusted certificate, so video players refuse the connection."
		info "Please enter a name instead, e.g. a free one from duckdns.org pointing to ${mine:-this server}."
		if confirm "Continue with the IP address anyway?" n; then
			ADDRESS_IS_IP=1
			info "Caddy serves HTTPS with a certificate of its own, which only players that ignore certificates accept."
			return
		fi
		CB_ADDRESS="" # no IP as the suggestion of the next question
	done
	[[ "$CB_ADDRESS" =~ ^[a-z0-9.-]+$ && "$CB_ADDRESS" == *.* ]] || die "Please enter a host name such as myvault.duckdns.org."
	# "|| true": an unanswered query is handled below, not by set -e.
	resolved="$(public_dns_ipv4 "$CB_ADDRESS" || true)"
	if [[ -z "$resolved" ]]; then
		info "Could not look up '$CB_ADDRESS' in the public DNS; the HTTPS check at the end shows whether it works."
	elif [[ -n "$mine" && $'\n'"$resolved"$'\n' != *$'\n'"$mine"$'\n'* ]]; then
		warn "'$CB_ADDRESS' points to $(tr '\n' ' ' <<<"$resolved")— but this server is $mine."
		warn "The certificate will fail until the name points to this server."
		confirm "Continue anyway?" n || exit 1
	else
		ok "$CB_ADDRESS points to this server ($mine)"
	fi
}

# ==========================================================================
# Services
# ==========================================================================

# write_units — the WebDAV service and the service of every vault. The
# folder of the vaults itself is never mounted, so root may create it even
# while the vaults in it are mounted.
write_units() {
	step "Services"
	install -d -m 0755 -o "$CB_USER" -g "$CB_GROUP" "$CB_MOUNT_DIR"
	write_webdav_unit
	if [[ "$CB_PLAYER" == "on" ]]; then
		write_player_files
	elif [[ -f "$PLAYER_UNIT" ]]; then
		systemctl disable --now cryptbridge-player.service >>"$LOG_FILE" 2>&1 || true
		rm -f "$PLAYER_UNIT"
		remove_player_tools
	fi
	local id
	for id in $(vault_ids); do
		select_vault "$id"
		write_vault_unit
	done
	systemctl daemon-reload
	ok "Services written: rclone-webdav.service and one ${VAULT_UNIT_PREFIX}NUMBER.service per vault"
}

# dir_cache_time — how long the mount of the selected vault keeps folder
# listings; see QUIET_DIR_CACHE_TIME.
dir_cache_time() {
	if [[ "$CB_SERVICE" == "mega" ]]; then
		printf '%s' "$QUIET_DIR_CACHE_TIME"
	else
		printf '%s' "$DIR_CACHE_TIME"
	fi
}

# write_vault_unit — the mount service of the selected vault. Its folder is
# written in quotes, as the name may hold spaces; valid_vault_name keeps out
# the characters that systemd reads differently in quotes.
write_vault_unit() {
	local dir
	dir="$(vault_dir)"
	cat >"$UNIT_DIR/$(vault_unit)" <<EOF
$MARKER
[Unit]
Description=CryptBridge: vault "$CB_VAULT_NAME" in $(service_title)
Documentation=https://github.com/burnersen/CryptBridge
Wants=network-online.target
After=network-online.target
StartLimitIntervalSec=0

[Service]
Type=notify
User=$CB_USER
Group=$CB_GROUP
# A crash leaves a dead mount behind ("Transport endpoint is not connected");
# clear it first. "-": usually there is nothing to clear.
ExecStartPre=-/usr/bin/fusermount3 -uz "$dir"
# A switched-off vault has no folder, so that players do not show it.
ExecStartPre=/usr/bin/mkdir -p "$dir"
# The folder of the control connection (see RC_RUN_DIR); systemd removes it,
# socket and all, when the mount stops.
RuntimeDirectory=cryptbridge/$CB_VAULT_ID
RuntimeDirectoryMode=0700
# Mount only if the vault is still in its cloud folder and the keys open it:
# a renamed or emptied folder would otherwise show as an empty vault, and
# files put in would start a second vault. Fails (and retries) while offline.
ExecStartPre=$SELF_INSTALLED preflight $CB_VAULT_ID
# The check file stays in the vault for the key check, but neither the folder
# nor WebDAV (which serves the folder) shows it: people took it for clutter.
# --rc: the control connection for the traffic view, on the socket in the
# folder above, without a password (see RC_RUN_DIR in cryptbridge).
ExecStart=$RCLONE_BIN mount $VAULT_REMOTE: "$dir" \\
  --exclude /$CHECK_FILE \\
  --config $RCLONE_CONF \\
  --cache-dir $CACHE_DIR/$CB_VAULT_ID \\
  --vfs-cache-mode $CACHE_MODE \\
  --vfs-cache-max-size $CB_CACHE_MAX \\
  --vfs-cache-min-free-space $CB_CACHE_MIN_FREE \\
  --buffer-size $BUFFER_SIZE \\
  --vfs-read-chunk-size $CHUNK_SIZE \\
  --vfs-read-chunk-size-limit $CHUNK_SIZE_LIMIT \\
  --vfs-read-ahead $READ_AHEAD \\
  --dir-cache-time $(dir_cache_time) \\
  --poll-interval $POLL_INTERVAL \\
  --umask 022 \\
  --rc \\
  --rc-addr unix://$(rc_socket) \\
  --rc-no-auth \\
  --log-level INFO
ExecStop=/usr/bin/fusermount3 -uz "$dir"
Restart=on-failure
RestartSec=10
TimeoutStopSec=60
# No PrivateTmp/ProtectSystem/ProtectHome here: they give the service its own
# mount namespace, and the vault would be invisible in the desktop.
# No NoNewPrivileges either: it would block the setuid helper fusermount3.

[Install]
WantedBy=multi-user.target
EOF
	chmod 0644 "$UNIT_DIR/$(vault_unit)"
}

# write_webdav_unit — the WebDAV server for the video players. It serves the
# folder of the vaults, so every vault is a folder of the one share. A
# switched-off vault has no folder there, and a vault whose mount failed is
# left out of the list (measured): the other vaults stay available.
write_webdav_unit() {
	cat >"$WEBDAV_UNIT" <<EOF
$MARKER
[Unit]
Description=CryptBridge: WebDAV for video players (read-only), one folder per vault
Documentation=https://github.com/burnersen/CryptBridge
StartLimitIntervalSec=0

[Service]
Type=simple
User=$CB_USER
Group=$CB_GROUP
# Serves the mounted folders: one cache, and new files are visible at once.
# The mounts already cache, so no second cache here. A plain folder needs no
# rclone configuration ("": none, not even one of the user's own).
ExecStart=$RCLONE_BIN serve webdav "$CB_MOUNT_DIR" \\
  --config "" \\
  --addr $WEBDAV_ADDR \\
  --htpasswd $HTPASSWD \\
  --read-only \\
  --vfs-cache-mode off \\
  --dir-cache-time 10s \\
  --no-modtime \\
  --log-level INFO
Restart=always
RestartSec=5
NoNewPrivileges=yes
CapabilityBoundingSet=
RestrictSUIDSGID=yes
LockPersonality=yes

[Install]
WantedBy=multi-user.target
EOF
	chmod 0644 "$WEBDAV_UNIT"
}

write_caddyfile() {
	if [[ -f "$CADDYFILE" ]] && ! grep -q "^$MARKER" "$CADDYFILE"; then
		cp -a "$CADDYFILE" "$CADDYFILE.before-cryptbridge"
		info "The previous Caddyfile was saved as $CADDYFILE.before-cryptbridge"
	fi
	local player=""
	if [[ "$CB_PLAYER" == "on" ]]; then
		# handle_path takes the prefix off; the more specific handle wins,
		# everything else stays WebDAV.
		player="	# Web players (vault-player): only signed requests, see player.py.
	handle_path $PLAYER_PATH/* {
		reverse_proxy $PLAYER_ADDR {
			flush_interval -1
		}
	}
"
	fi
	local web=""
	if [[ "$CB_PLAYER" == "on" && "$CB_WEB" == "on" ]]; then
		# Only index.php runs; app/ and data/ are never served (Caddy reads
		# no .htaccess). A browser at the address itself lands on the player,
		# WebDAV clients (no "text/html") are not redirected.
		web="	# The web player on this server (vault-player), see: cryptbridge player web
	@browser {
		path /
		method GET
		header Accept *text/html*
	}
	redir @browser $WEB_PATH/ 302
	redir $WEB_PATH $WEB_PATH/ 308
	handle_path $WEB_PATH/* {
		root * $WEB_DIR
		@other not path / /index.php
		respond @other 404
		php_fastcgi unix/$WEB_PHP_SOCKET
	}
"
	fi
	cat >"$CADDYFILE" <<EOF
$MARKER — rewritten by the CryptBridge setup.
$CB_ADDRESS {
${player}${web}	handle {
		reverse_proxy $WEBDAV_ADDR {
			# Send video data on immediately instead of buffering it.
			flush_interval -1
		}
	}
	# Access log into the systemd journal, where fail2ban reads it. A file
	# under /var/log does not work: Ubuntu's /var/log is root:syslog 0750,
	# so the caddy user cannot even reach it (measured on Ubuntu 26.04).
	# The tokens of web players ("?t=") are blanked out: the log must not
	# hand out access, even for the minutes a token lasts.
	log {
		output stderr
		format filter {
			wrap json
			fields {
				request>uri query {
					replace t REDACTED
				}
			}
		}
	}
}
EOF
	chmod 0644 "$CADDYFILE" # Caddy runs as its own user and must read it
	caddy validate --config "$CADDYFILE" --adapter caddyfile >>"$LOG_FILE" 2>&1 || die "Caddy rejected its configuration. Details: $LOG_FILE"
}

start_services() {
	step "Starting"
	# restart, not "enable --now": on a repeated setup the services already
	# run and must pick up the new settings. Unfinished uploads stay in the
	# cache and continue after the restart.
	local id
	for id in $(vault_ids); do
		select_vault "$id"
		if [[ "$CB_VAULT_STATE" == "on" ]]; then
			start_vault || true # explained already; the other vaults still start
		fi
	done
	systemctl enable rclone-webdav.service >>"$LOG_FILE" 2>&1
	systemctl restart rclone-webdav.service >>"$LOG_FILE" 2>&1 || die "WebDAV did not start. See: journalctl -u rclone-webdav"
	wait_for "WebDAV answering" 30 webdav_answers
	if [[ "$CB_PLAYER" == "on" ]]; then
		systemctl enable cryptbridge-player.service >>"$LOG_FILE" 2>&1
		if systemctl restart cryptbridge-player.service >>"$LOG_FILE" 2>&1; then
			wait_for "Player service answering" 30 player_answers
		else
			warn "The player service for web players did not start. See: journalctl -u cryptbridge-player"
		fi
	fi
	if [[ "$CB_STREAMING" == "off" ]]; then
		# Ready for "streaming on" with the new settings, but not started:
		# the ports may belong to another web server now.
		write_caddyfile
		systemctl disable --now caddy >>"$LOG_FILE" 2>&1 || warn "Could not stop Caddy. See: journalctl -u caddy"
		info "HTTPS (Caddy) prepared but not started: streaming is switched off."
		return
	fi
	if ((HTTPS_POSSIBLE == 0)); then
		info "HTTPS (Caddy) skipped: port 80 or 443 is in use by another program (see the start of the setup)."
		return
	fi
	write_caddyfile
	systemctl enable caddy >>"$LOG_FILE" 2>&1
	if ! systemctl reload-or-restart caddy >>"$LOG_FILE" 2>&1; then
		# Not fatal: the vault works without HTTPS, and the steps after this
		# one (command, desktop) must still run.
		HTTPS_POSSIBLE=0
		warn "Caddy did not start, so there is no HTTPS for now. See: journalctl -u caddy"
		give_ports_back
		return
	fi
	ok "Caddy configured for https://$CB_ADDRESS"
}

# start_vault — (re)starts the selected vault and waits for its folder. If it
# does not come up, says so and fails, but does not stop the setup: one vault
# must not keep the others from starting.
start_vault() {
	local unit dir
	unit="$(vault_unit)"
	dir="$(vault_dir)"
	systemctl enable "$unit" >>"$LOG_FILE" 2>&1
	if systemctl restart "$unit" >>"$LOG_FILE" 2>&1 &&
		wait_until "vault '$CB_VAULT_NAME' mounted at $dir" 60 is_mounted "$dir"; then
		return 0
	fi
	warn "Vault '$CB_VAULT_NAME' did not start. See: journalctl -u ${unit%.service}"
	return 1
}

# is_mounted DIR asks the kernel's mount table instead of looking into the
# folder: a FUSE mount of the desktop user refuses everybody else — even
# root — so "mountpoint" run as root would wrongly say "not mounted".
is_mounted() {
	findmnt -rn --mountpoint "$1" >/dev/null 2>&1
}

is_not_mounted() {
	! is_mounted "$1"
}

webdav_answers() {
	local code
	code="$(curl -s -o /dev/null -w '%{http_code}' "http://$WEBDAV_ADDR/")" || return 1
	[[ "$code" == "401" ]] # answering, and refusing without password
}

# wait_until "what" SECONDS command... — waits until command succeeds and
# shows progress instead of hanging silently; fails after SECONDS.
wait_until() {
	local what="$1" seconds="$2" i
	shift 2
	printf '    waiting for %s ' "$what"
	for ((i = 0; i < seconds; i++)); do
		if "$@" >/dev/null 2>&1; then
			printf '\n'
			ok "$what"
			return 0
		fi
		printf '.'
		sleep 1
	done
	printf '\n'
	return 1
}

# wait_for "what" SECONDS command... — wait_until, but a timeout stops the setup.
wait_for() {
	wait_until "$@" || die "Timed out waiting for: $1"
}

# explain_certificate_problem reads Caddy's log and says in plain words why
# no certificate came, instead of leaving the user with "see the log".
explain_certificate_problem() {
	local log
	log="$(journalctl -u caddy --since "-15min" --no-pager -o cat 2>/dev/null || true)"
	if [[ "$log" == *"rateLimited"* ]]; then
		local domain
		domain="$(grep -o 'already issued for \\"[^\\]*' <<<"$log" | tail -n1 | sed 's/.*\\"//' || true)"
		warn "Let's Encrypt refuses: its limit of 50 certificates per week for '${domain:-this domain}' is used up."
		warn "That happens with provider host names — all their customers share the limit."
		warn "Fix: get a free name at duckdns.org pointing to this server, then run:  sudo cryptbridge setup"
	elif [[ "$log" == *"Timeout during connect"* || "$log" == *"connection refused"* || "$log" == *"Connection refused"* ]]; then
		warn "Let's Encrypt could not reach this server. Open ports 80 and 443 — also in your provider's firewall."
	else
		warn "Check that ports 80 and 443 are open (also in the provider's firewall). Details: journalctl -u caddy"
	fi
	info "Caddy keeps trying by itself; once it gets a certificate, your video player works without running the setup again."
}

check_https() {
	if [[ "$CB_STREAMING" == "off" ]]; then
		step "Checking HTTPS"
		info "Skipped: streaming is switched off."
		return
	fi
	if ((HTTPS_POSSIBLE == 0)); then
		step "Checking HTTPS"
		warn "Skipped: there is no HTTPS yet. Once ports 80 and 443 are free, run:  sudo cryptbridge setup"
		return
	fi
	local wait_seconds="$HTTPS_WAIT_SECONDS" curl_options=()
	if ((ADDRESS_IS_IP)); then
		step "Checking HTTPS"
		# Nobody trusts Caddy's own certificate, curl neither; it is there at
		# once, so a long wait would only look like a hang.
		wait_seconds="$HTTPS_WAIT_SECONDS_IP"
		curl_options=(--insecure)
	else
		step "Checking HTTPS ($HTTPS_WAIT_TEXT: the certificate is fetched now)"
	fi
	local deadline=$((SECONDS + wait_seconds)) code=""
	printf '    '
	while ((SECONDS < deadline)); do
		code="$(curl -s "${curl_options[@]}" -o /dev/null -w '%{http_code}' --max-time 5 "https://$CB_ADDRESS/" || true)"
		[[ "$code" == "401" ]] && break
		printf '.'
		sleep 2
	done
	printf '\n'
	if [[ "$code" != "401" ]]; then
		warn "https://$CB_ADDRESS does not answer yet (last answer: ${code:-none})."
		if ((ADDRESS_IS_IP)); then
			warn "Details: journalctl -u caddy"
		else
			explain_certificate_problem
		fi
		return
	fi
	if ((ADDRESS_IS_IP)); then
		ok "https://$CB_ADDRESS answers (with Caddy's own certificate) and asks for the password"
	else
		ok "https://$CB_ADDRESS answers and asks for the password"
	fi
	if [[ -n "${WEBDAV_PASSWORD_FOR_TEST:-}" ]]; then
		code="$(curl -s "${curl_options[@]}" -o /dev/null -w '%{http_code}' --max-time 10 -u "$CB_WEBDAV_USER:$WEBDAV_PASSWORD_FOR_TEST" -X PROPFIND -H 'Depth: 1' "https://$CB_ADDRESS/")"
		[[ "$code" == "207" ]] && ok "Login with the streaming account works" || warn "Login test answered $code"
	fi
}

# ==========================================================================
# Web player: the vaults in a browser
# ==========================================================================
#
# A web player (vault-player, on web space or on this server) shows the
# vaults in a browser: playing, and for its admins a file manager, cutting
# and MKV to MP4. The player service (player.py, below) serves the folder of
# the vaults to it, behind Caddy at https://ADDRESS/.player/. It knows no
# accounts: every paired web player has a key of its own and signs
# short-lived tokens with it. The key reaches the web player in a pairing
# code, which "sudo cryptbridge player add" shows.

# player_ids — the IDs of the paired web players, one per line.
player_ids() {
	[[ -s "$PLAYER_CONF" ]] || return 0
	jq -r '.clients[].id' "$PLAYER_CONF" 2>/dev/null || true
}

# player_field ID FIELD — one setting of a paired web player.
player_field() {
	jq -r --arg id "$1" --arg f "$2" '.clients[] | select(.id == $id) | .[$f] // ""' "$PLAYER_CONF"
}

# find_player TEXT — the ID of the web player whose ID, address or name is
# TEXT (as "cryptbridge player" lists them); fails if there is none.
find_player() {
	local id
	id="$(jq -r --arg t "$1" '.clients[] | select(.id == $t or .origin == $t or .name == $t) | .id' "$PLAYER_CONF" 2>/dev/null | head -n1)"
	[[ -n "$id" ]] || return 1
	printf '%s' "$id"
}

# write_player_conf JQ_FILTER [ARGS...] — changes the list of web players
# with jq. Only root writes it; the player service (the desktop user) reads.
write_player_conf() {
	local filter="$1" tmp
	shift
	[[ -s "$PLAYER_CONF" ]] || printf '{"clients":[]}\n' >"$PLAYER_CONF"
	tmp="$(mktemp "$CONF_DIR/.player.XXXXXX")"
	if ! jq "$@" "$filter" "$PLAYER_CONF" >"$tmp"; then
		rm -f "$tmp"
		die "Could not change the list of web players ($PLAYER_CONF)."
	fi
	chown "root:$CB_GROUP" "$tmp"
	chmod 0640 "$tmp"
	mv "$tmp" "$PLAYER_CONF"
}

# normalise_origin TEXT — the web address of a web player as the browser
# names it (its "origin"): https://host[:port], lower case, nothing after
# it. Fails for anything else.
normalise_origin() {
	local text="${1,,}"
	text="${text%%[[:space:]]}"
	text="${text##[[:space:]]}"
	[[ "$text" == *://* ]] || text="https://$text"
	text="${text%%/}"
	# Only the address: a path the user copied along is dropped.
	[[ "$text" =~ ^(https://[a-z0-9]([a-z0-9.-]*[a-z0-9])?(:[0-9]{1,5})?)(/.*)?$ ]] || return 1
	printf '%s' "${BASH_REMATCH[1]}"
}

# pairing_code ID — the code that tells a web player where this server is
# and the key it signs with. Secret like a password.
pairing_code() {
	local json
	json="$(jq -c --arg id "$1" --arg server "https://$CB_ADDRESS$PLAYER_PATH" --arg host "$CB_ADDRESS" \
		'.clients[] | select(.id == $id) | {v: 1, server: $server, name: $host, id: .id, key: .key, admin: .admin}' "$PLAYER_CONF")"
	[[ -n "$json" ]] || return 1
	printf '%s%s' "$PLAYER_CODE_PREFIX" "$(printf '%s' "$json" | base64 -w0 | tr '+/' '-_' | tr -d '=')"
}

# new_player_key — 32 random bytes, base64url without padding.
new_player_key() {
	openssl rand 32 | base64 -w0 | tr '+/' '-_' | tr -d '='
}

player_add() {
	require_root player add
	[[ -r "$SETTINGS_FILE" ]] || die "CryptBridge is not set up yet. Run:  sudo cryptbridge setup"
	load_settings
	load_user
	[[ -n "${CB_ADDRESS:-}" ]] || die "This server has no address yet. Run:  sudo cryptbridge setup"
	step "Pair a web player"
	info "The web player (vault-player) shows your vaults in the browser. It runs on web space of yours,"
	info "for example https://player.example.org, and gets a key of its own from this server."
	local address origin id admin=false
	while true; do
		ask address "Web address of the web player" ""
		origin="$(normalise_origin "$address")" && break
		warn "Please type the address as in the browser, for example https://player.example.org"
	done
	if [[ -s "$PLAYER_CONF" ]] && id="$(find_player "$origin")"; then
		warn "$origin is paired already."
		confirm "Give it a new key (the old pairing code stops working)?" y || exit 0
		write_player_conf '(.clients[] | select(.id == $id) | .key) = $key' --arg id "$id" --arg key "$(new_player_key)"
	else
		info "Admins of the web player can change files: rename, move, cut, convert, upload and delete"
		info "(into a trash in the vault, emptied after $PLAYER_TRASH_DAYS days). Plain users only watch."
		confirm "May the admins of $origin change files?" y && admin=true
		id="$(openssl rand -hex 4)"
		write_player_conf '.clients += [{id: $id, name: $origin, origin: $origin, key: $key, admin: ($admin == "true"), added: $added}]' \
			--arg id "$id" --arg origin "$origin" --arg key "$(new_player_key)" --arg admin "$admin" --arg added "$(date +%F)"
	fi
	CB_PLAYER="on"
	save_settings
	install_player
	show_pairing_code "$id"
}

# show_pairing_code ID — the pairing code and what to do with it.
show_pairing_code() {
	local code
	code="$(pairing_code "$1")" || die "No web player with the ID $1."
	printf '\n%sPairing code for %s%s\n\n' "$BOLD" "$(player_field "$1" origin)" "$RESET"
	printf '%s\n\n' "$code"
	info "Open the web player, sign in as its administrator, go to Servers -> Add a server"
	info "and paste this code (one line). Treat it like a password: whoever has it can sign"
	info "access to your vaults. A new code:  sudo cryptbridge player add  (same address)"
}

player_remove() {
	require_root player remove
	load_settings
	load_user
	local id
	[[ -n "${1:-}" ]] || die "Which web player? Use:  sudo cryptbridge player remove ADDRESS  (see: sudo cryptbridge player)"
	id="$(find_player "$1")" || die "No web player '$1'. See:  sudo cryptbridge player"
	write_player_conf 'del(.clients[] | select(.id == $id))' --arg id "$id"
	ok "Web player $1 removed: its pairing code no longer works."
	if [[ -z "$(player_ids)" ]]; then
		CB_PLAYER="off"
		save_settings
		install_player
	fi
}

# player_admin ID|ADDRESS on|off — may the admins of a web player change files?
player_admin() {
	require_root player admin
	load_settings
	load_user
	local id
	[[ "${2:-}" == "on" || "${2:-}" == "off" ]] || die "Use:  sudo cryptbridge player admin ADDRESS on|off"
	id="$(find_player "${1:-}")" || die "No web player '${1:-}'. See:  sudo cryptbridge player"
	write_player_conf '(.clients[] | select(.id == $id) | .admin) = ($on == "on")' --arg id "$id" --arg on "$2"
	if [[ "$2" == "on" ]]; then
		ok "The admins of $1 may change files now."
	else
		ok "$1 may only read now: nobody there can change, cut or delete files."
	fi
}

list_players() {
	load_settings
	printf '\n%sWeb players%s (vault-player in the browser)\n' "$BOLD" "$RESET"
	if [[ ! -r "$PLAYER_CONF" ]] && [[ -e "$PLAYER_CONF" ]]; then
		info "Only root may see them:  sudo cryptbridge player"
		return 0
	fi
	local id ids
	ids="$(player_ids)"
	if [[ -z "$ids" ]]; then
		info "None paired yet. Pair one with:  sudo cryptbridge player add"
		return 0
	fi
	for id in $ids; do
		if [[ "$(player_field "$id" admin)" == "true" ]]; then
			info "$(player_field "$id" origin): watch, admins change files (since $(player_field "$id" added))"
		else
			info "$(player_field "$id" origin): watch only (since $(player_field "$id" added))"
		fi
	done
	if [[ "${CB_PLAYER:-off}" == "on" ]]; then
		local state
		state="$(systemctl is-active cryptbridge-player 2>/dev/null || true)"
		if [[ "$state" == "active" ]]; then ok "cryptbridge-player: running"; else warn "cryptbridge-player: $state. See: journalctl -u cryptbridge-player"; fi
	else
		info "Switched off. On again:  sudo cryptbridge player on"
	fi
	command -v ffmpeg >/dev/null || info "Without ffmpeg: no cutting and no MKV to MP4 (it comes with: sudo cryptbridge player on)"
	if [[ "${CB_WEB:-off}" == "on" ]]; then
		info "On this server: https://${CB_ADDRESS:-?}$WEB_PATH/ (update:  sudo cryptbridge player web)"
	else
		info "None on web space of yours? One on this server:  sudo cryptbridge player web"
	fi
}

# switch_player on|off — the web players in general; the pairings stay.
switch_player() {
	require_root player "$1"
	[[ -r "$SETTINGS_FILE" ]] || die "CryptBridge is not set up yet. Run:  sudo cryptbridge setup"
	load_settings
	load_user
	if [[ "$1" == "on" && -z "$(player_ids)" ]]; then
		die "No web player is paired yet. Pair one with:  sudo cryptbridge player add"
	fi
	CB_PLAYER="$1"
	save_settings
	install_player
}

# install_player — brings the player service, Caddy and fail2ban in line
# with CB_PLAYER: on, everything is installed and running; off, the service
# is stopped and Caddy no longer passes anything to it.
install_player() {
	if [[ "$CB_PLAYER" == "on" ]]; then
		local package status
		export DEBIAN_FRONTEND=noninteractive
		for package in $PLAYER_PACKAGES; do
			status="$(dpkg-query -W -f='${Status}' "$package" 2>/dev/null || true)"
			if [[ "$status" != "install ok installed" ]]; then
				[[ -n "${APT_UPDATED:-}" ]] || {
					apt_update
					APT_UPDATED=1
				}
				run_logged "Installing $package" apt-get install -y "$package" || warn "$package could not be installed; the web player works without it, but cannot cut or convert."
			fi
		done
		write_player_files
		systemctl enable cryptbridge-player.service >>"$LOG_FILE" 2>&1
		systemctl restart cryptbridge-player.service >>"$LOG_FILE" 2>&1 || die "The player service did not start. See: journalctl -u cryptbridge-player"
		wait_for "Player service answering" 30 player_answers
	else
		systemctl disable --now cryptbridge-player.service >>"$LOG_FILE" 2>&1 || true
		remove_player_tools
	fi
	if grep -qs "^$MARKER" "$CADDYFILE"; then
		write_caddyfile
		if [[ "$CB_STREAMING" != "off" ]]; then
			systemctl reload-or-restart caddy >>"$LOG_FILE" 2>&1 || warn "Caddy did not take the change. See: journalctl -u caddy"
		fi
	fi
	if [[ -f "$F2B_FILTER" ]]; then
		write_fail2ban_filter
		systemctl reload-or-restart fail2ban >>"$LOG_FILE" 2>&1 || true
	fi
	if [[ "$CB_PLAYER" == "on" ]]; then
		ok "Web player service ready at https://${CB_ADDRESS:-?}$PLAYER_PATH/"
		[[ "$CB_STREAMING" != "off" ]] || warn "Streaming is switched off, so web players cannot reach this server. On:  sudo cryptbridge streaming on"
	else
		ok "Web players switched off (their pairings stay)"
	fi
}

# write_player_files — the program, its service and its work folder.
write_player_files() {
	install -d -m 0755 "$(dirname "$PLAYER_FILE")"
	write_player_program >"$PLAYER_FILE"
	chmod 0644 "$PLAYER_FILE"
	install -d -m 0700 -o "$CB_USER" -g "$CB_GROUP" "$PLAYER_WORK_DIR"
	install -d -m 0700 -o "$CB_USER" -g "$CB_GROUP" "$PLAYER_LOGINS_DIR"
	install -d -m 0700 -o "$CB_USER" -g "$CB_GROUP" "$PLAYER_DENO_DIR"
	[[ -s "$PLAYER_CONF" ]] || write_player_conf '.'
	chown "root:$CB_GROUP" "$PLAYER_CONF"
	chmod 0640 "$PLAYER_CONF"
	cat >"$PLAYER_UNIT" <<EOF
$MARKER
[Unit]
Description=CryptBridge: the vaults for web players (vault-player)
Documentation=https://github.com/burnersen/CryptBridge
StartLimitIntervalSec=0

[Service]
Type=simple
User=$CB_USER
Group=$CB_GROUP
# Serves the mounted folders like WebDAV does, only to signed requests of a
# paired web player. Listens on this server only; Caddy passes
# https://$CB_ADDRESS$PLAYER_PATH/ to it.
# yt-dlp and Deno come from the tools folder first (see install_player_tools).
Environment=PATH=$PLAYER_TOOLS_DIR:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
Environment=DENO_DIR=$PLAYER_DENO_DIR
ExecStart=/usr/bin/python3 $PLAYER_FILE serve \\
  --root "$CB_MOUNT_DIR" \\
  --addr $PLAYER_ADDR \\
  --config $PLAYER_CONF \\
  --work $PLAYER_WORK_DIR \\
  --logins $PLAYER_LOGINS_DIR \\
  --vaults $VAULTS_DIR \\
  --rc $RC_RUN_DIR
Restart=always
RestartSec=5
NoNewPrivileges=yes
CapabilityBoundingSet=
RestrictSUIDSGID=yes
LockPersonality=yes

[Install]
WantedBy=multi-user.target
EOF
	chmod 0644 "$PLAYER_UNIT"
	systemctl daemon-reload
	install_player_tools
}

# remove_player_tools — yt-dlp, Deno and their timer go with the web players.
remove_player_tools() {
	systemctl disable --now cryptbridge-player-tools.timer >>"$LOG_FILE" 2>&1 || true
	rm -f "$PLAYER_TOOLS_UNIT" "$PLAYER_TOOLS_TIMER"
	rm -rf "$PLAYER_TOOLS_DIR" "$PLAYER_DENO_DIR"
}

# install_player_tools — yt-dlp (the newest, signed) and Deno (pinned), for
# loading videos from portals, and the daily timer that keeps yt-dlp new.
# A failed download only warns: loading video files from an address works
# without them, and the yt-dlp that is there stays.
install_player_tools() {
	install -d -m 0755 "$PLAYER_TOOLS_DIR"
	update_ytdlp || true
	install_deno || true
	cat >"$PLAYER_TOOLS_UNIT" <<EOF
$MARKER
[Unit]
Description=CryptBridge: keep yt-dlp of the web players new (signed releases only)
Documentation=https://github.com/burnersen/CryptBridge
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=$SELF_INSTALLED player tools
EOF
	cat >"$PLAYER_TOOLS_TIMER" <<EOF
$MARKER
[Unit]
Description=CryptBridge: look for a new yt-dlp once a day

[Timer]
OnCalendar=daily
RandomizedDelaySec=4h
Persistent=true

[Install]
WantedBy=timers.target
EOF
	chmod 0644 "$PLAYER_TOOLS_UNIT" "$PLAYER_TOOLS_TIMER"
	systemctl daemon-reload
	systemctl enable --now cryptbridge-player-tools.timer >>"$LOG_FILE" 2>&1 || warn "The daily yt-dlp update could not be switched on."
}

# ytdlp_key — the public key yt-dlp signs its releases with (fingerprint
# YTDLP_KEY_FINGERPRINT, as published in yt-dlp's README).
ytdlp_key() {
	cat <<'KEY'
-----BEGIN PGP PUBLIC KEY BLOCK-----

mQINBGP78C4BEAD0rF9zjGPAt0thlt5C1ebzccAVX7Nb1v+eqQjk+WEZdTETVCg3
WAM5ngArlHdm/fZqzUgO+pAYrB60GKeg7ffUDf+S0XFKEZdeRLYeAaqqKhSibVal
DjvOBOztu3W607HLETQAqA7wTPuIt2WqmpL60NIcyr27LxqmgdN3mNvZ2iLO+bP0
nKR/C+PgE9H4ytywDa12zMx6PmZCnVOOOu6XZEFmdUxxdQ9fFDqd9LcBKY2LDOcS
Yo1saY0YWiZWHtzVoZu1kOzjnS5Fjq/yBHJLImDH7pNxHm7s/PnaurpmQFtDFruk
t+2lhDnpKUmGr/I/3IHqH/X+9nPoS4uiqQ5HpblB8BK+4WfpaiEg75LnvuOPfZIP
KYyXa/0A7QojMwgOrD88ozT+VCkKkkJ+ijXZ7gHNjmcBaUdKK7fDIEOYI63Lyc6Q
WkGQTigFffSUXWHDCO9aXNhP3ejqFWgGMtCUsrbkcJkWuWY7q5ARy/05HbSM3K4D
U9eqtnxmiV1WQ8nXuI9JgJQRvh5PTkny5LtxqzcmqvWO9TjHBbrs14BPEO9fcXxK
L/CFBbzXDSvvAgArdqqlMoncQ/yicTlfL6qzJ8EKFiqW14QMTdAn6SuuZTodXCTi
InwoT7WjjuFPKKdvfH1GP4bnqdzTnzLxCSDIEtfyfPsIX+9GI7Jkk/zZjQARAQAB
tDdTaW1vbiBTYXdpY2tpICh5dC1kbHAgc2lnbmluZyBrZXkpIDxjb250YWN0QGdy
dWI0ay54eXo+iQJOBBMBCgA4FiEErAy75oSNaoc0ZK9OV89lkztadYEFAmP78C4C
GwMFCwkIBwIGFQoJCAsCBBYCAwECHgECF4AACgkQV89lkztadYEVqQ//cW7TxhXg
7Xbh2EZQzXml0egn6j8QaV9KzGragMiShrlvTO2zXfLXqyizrFP4AspgjSn/4NrI
8mluom+Yi+qr7DXT4BjQqIM9y3AjwZPdywe912Lxcw52NNoPZCm24I9T7ySc8lmR
FQvZC0w4H/VTNj/2lgJ1dwMflpwvNRiWa5YzcFGlCUeDIPskLx9++AJE+xwU3LYm
jQQsPBqpHHiTBEJzMLl+rfd9Fg4N+QNzpFkTDW3EPerLuvJniSBBwZthqxeAtw4M
UiAXh6JvCc2hJkKCoygRfM281MeolvmsGNyQm+axlB0vyldiPP6BnaRgZlx+l6MU
cPqgHblb7RW5j9lfr6OYL7SceBIHNv0CFrt1OnkGo/tVMwcs8LH3Ae4a7UJlIceL
V54aRxSsZU7w4iX+PB79BWkEsQzwKrUuJVOeL4UDwWajp75OFaUqbS/slDDVXvK5
OIeuth3mA/adjdvgjPxhRQjA3l69rRWIJDrqBSHldmRsnX6cvXTDy8wSXZgy51lP
m4IVLHnCy9m4SaGGoAsfTZS0cC9FgjUIyTyrq9M67wOMpUxnuB0aRZgJE1DsI23E
qdvcSNVlO+39xM/KPWUEh6b83wMn88QeW+DCVGWACQq5N3YdPnAJa50617fGbY6I
gXIoRHXkDqe23PZ/jURYCv0sjVtjPoVC+bg=
=bJkn
-----END PGP PUBLIC KEY BLOCK-----
KEY
}

# update_ytdlp — the newest yt-dlp, if it is newer than the one there and
# its checksum list carries a valid signature of the yt-dlp release key.
update_ytdlp() {
	local tmp gpg_home want have new
	tmp="$(mktemp -d)"
	gpg_home="$tmp/gnupg"
	install -d -m 0700 "$gpg_home"
	if ! curl -fsSL --connect-timeout 30 --max-time 120 "$YTDLP_RELEASE/SHA2-256SUMS" -o "$tmp/sums" ||
		! curl -fsSL --connect-timeout 30 --max-time 120 "$YTDLP_RELEASE/SHA2-256SUMS.sig" -o "$tmp/sums.sig"; then
		rm -rf "$tmp"
		warn "yt-dlp could not be downloaded. Video files load anyway; video portals need it (again: sudo cryptbridge player tools)"
		return 1
	fi
	if ! command -v gpg >/dev/null || ! ytdlp_key | gpg --homedir "$gpg_home" --batch --quiet --import >>"$LOG_FILE" 2>&1 ||
		! gpg --homedir "$gpg_home" --batch --status-fd 1 --verify "$tmp/sums.sig" "$tmp/sums" 2>>"$LOG_FILE" |
		awk -v fpr="$YTDLP_KEY_FINGERPRINT" '$2 == "VALIDSIG" && $NF == fpr {ok = 1} END {exit !ok}'; then
		rm -rf "$tmp"
		warn "The yt-dlp release is not signed by the yt-dlp key (or gnupg is missing); it was not installed."
		return 1
	fi
	want="$(awk '$2 == "yt-dlp" {print $1}' "$tmp/sums")"
	have=""
	[[ ! -f "$PLAYER_TOOLS_DIR/yt-dlp" ]] || have="$(sha256sum "$PLAYER_TOOLS_DIR/yt-dlp" | awk '{print $1}')"
	if [[ -n "$want" && "$want" == "$have" ]]; then
		rm -rf "$tmp"
		info "yt-dlp is up to date"
		return 0
	fi
	if ! curl -fsSL --connect-timeout 30 --max-time 300 "$YTDLP_RELEASE/yt-dlp" -o "$tmp/yt-dlp" ||
		[[ ! "$want" =~ ^[0-9a-f]{64}$ || "$want" != "$(sha256sum "$tmp/yt-dlp" | awk '{print $1}')" ]]; then
		rm -rf "$tmp"
		warn "The download of yt-dlp does not match its signed checksum; the old one stays."
		return 1
	fi
	install -m 0755 "$tmp/yt-dlp" "$PLAYER_TOOLS_DIR/yt-dlp.new"
	mv -f "$PLAYER_TOOLS_DIR/yt-dlp.new" "$PLAYER_TOOLS_DIR/yt-dlp"
	rm -rf "$tmp"
	new="$("$PLAYER_TOOLS_DIR/yt-dlp" --version 2>/dev/null || echo '?')"
	ok "yt-dlp $new installed (signed by the yt-dlp release key)"
}

# install_deno — Deno DENO_VERSION, which yt-dlp needs for YouTube, checked
# against its pinned SHA-256. Only where it is missing or another version.
install_deno() {
	local tmp arch want
	case "$(uname -m)" in
	x86_64) arch="x86_64" want="$DENO_SHA256_X86_64" ;;
	aarch64) arch="aarch64" want="$DENO_SHA256_AARCH64" ;;
	*) return 0 ;;
	esac
	if [[ -x "$PLAYER_TOOLS_DIR/deno" ]] && "$PLAYER_TOOLS_DIR/deno" --version 2>/dev/null | grep -q "^deno $DENO_VERSION "; then
		return 0
	fi
	tmp="$(mktemp -d)"
	if curl -fsSL --connect-timeout 30 --max-time 600 \
		"https://github.com/denoland/deno/releases/download/v$DENO_VERSION/deno-$arch-unknown-linux-gnu.zip" -o "$tmp/deno.zip" &&
		[[ "$want" == "$(sha256sum "$tmp/deno.zip" | awk '{print $1}')" ]] && unzip -q -o "$tmp/deno.zip" deno -d "$tmp"; then
		install -m 0755 "$tmp/deno" "$PLAYER_TOOLS_DIR/deno"
		ok "Deno $DENO_VERSION installed (for YouTube in yt-dlp, checked against its checksum)"
	else
		warn "Deno could not be installed; YouTube may load fewer videos (again: sudo cryptbridge player tools)"
	fi
	rm -rf "$tmp"
}

player_answers() {
	local code
	code="$(curl -s -o /dev/null -w '%{http_code}' "http://$PLAYER_ADDR/v1/ping")" || return 1
	[[ "$code" == "401" ]]
}

# player_menu — the web players in the menu of "cryptbridge".
player_menu() {
	local choice
	list_players
	printf '\n'
	info "1) Pair a web player on web space of yours (shows its pairing code)"
	info "w) Web player on this server: install or update (nothing to copy)"
	info "2) Show the pairing code of a web player again"
	info "3) Remove a web player"
	if [[ "${CB_PLAYER:-off}" == "on" ]]; then
		info "4) Switch the web players off (the pairings stay)"
	else
		info "4) Switch the web players on"
	fi
	info "0) Back"
	ask choice "Choice" "0"
	local address
	case "$choice" in
	1) sudo "$SELF_INSTALLED" player add || true ;;
	w | W) sudo "$SELF_INSTALLED" player web || true ;;
	2)
		ask address "Web address of the web player" ""
		sudo "$SELF_INSTALLED" player code "$address" || true
		;;
	3)
		ask address "Web address of the web player to remove" ""
		sudo "$SELF_INSTALLED" player remove "$address" || true
		;;
	4)
		if [[ "${CB_PLAYER:-off}" == "on" ]]; then
			sudo "$SELF_INSTALLED" player off || true
		else
			sudo "$SELF_INSTALLED" player on || true
		fi
		;;
	esac
}

player_command() {
	case "${1:-}" in
	"" | list) list_players ;;
	add) player_add ;;
	code)
		require_root player code
		load_settings
		local id
		id="$(find_player "${2:-}")" || die "No web player '${2:-}'. See:  sudo cryptbridge player"
		show_pairing_code "$id"
		;;
	remove) player_remove "${2:-}" ;;
	admin) player_admin "${2:-}" "${3:-}" ;;
	tools)
		require_root player tools
		load_settings
		load_user
		[[ "$CB_PLAYER" == "on" ]] || die "The web players are switched off. On:  sudo cryptbridge player on"
		install -d -m 0755 "$PLAYER_TOOLS_DIR"
		update_ytdlp
		install_deno
		;;
	on | off) switch_player "$1" ;;
	web)
		case "${2:-}" in
		"" | update) player_web ;;
		off) player_web_off ;;
		*) die "Use:  sudo cryptbridge player web  (install or update), or:  sudo cryptbridge player web off" ;;
		esac
		;;
	*) die "Unknown choice '$1'. Use: cryptbridge player (lists them), or: sudo cryptbridge player add | code ADDRESS | remove ADDRESS | admin ADDRESS on|off | on | off | web [off] | tools" ;;
	esac
}

# player_web — the web player on this server itself: vault-player from its
# latest release (checked against the release's checksums), PHP-FPM for it,
# Caddy at https://ADDRESS/.web/, and paired with this server without any
# code to copy. Run again, it updates vault-player; its accounts and
# settings (data/) stay.
player_web() {
	require_root player web
	[[ -r "$SETTINGS_FILE" ]] || die "CryptBridge is not set up yet. Run:  sudo cryptbridge setup"
	load_settings
	load_user
	[[ -n "${CB_ADDRESS:-}" ]] || die "This server has no address yet. Run:  sudo cryptbridge setup"
	step "Web player on this server (vault-player)"
	local package status
	export DEBIAN_FRONTEND=noninteractive
	for package in $WEB_PACKAGES; do
		status="$(dpkg-query -W -f='${Status}' "$package" 2>/dev/null || true)"
		if [[ "$status" != "install ok installed" ]]; then
			[[ -n "${APT_UPDATED:-}" ]] || {
				apt_update
				APT_UPDATED=1
			}
			run_logged "Installing $package" apt-get install -y "$package" || die "$package could not be installed. Details: $LOG_FILE"
		fi
	done
	install_web_files
	# Caddy talks to PHP-FPM through its socket, which belongs to the group www-data.
	id -nG caddy 2>/dev/null | grep -qw www-data || usermod -aG www-data caddy
	systemctl enable --now "$(web_php_unit)" >>"$LOG_FILE" 2>&1 || warn "PHP-FPM did not start. See: journalctl -u $(web_php_unit)"

	# Paired like any web player, with this server's own address as its origin.
	local origin="https://$CB_ADDRESS" id
	if [[ -s "$PLAYER_CONF" ]] && id="$(find_player "$origin")"; then
		info "Already paired with this server: it keeps its key."
	else
		id="$(openssl rand -hex 4)"
		write_player_conf '.clients += [{id: $id, name: $origin, origin: $origin, key: $key, admin: true, added: $added}]' \
			--arg id "$id" --arg origin "$origin" --arg key "$(new_player_key)" --arg added "$(date +%F)"
	fi
	install -m 0600 -o www-data -g www-data /dev/null "$WEB_DIR/data/pair-server.txt"
	pairing_code "$id" >"$WEB_DIR/data/pair-server.txt"
	CB_PLAYER="on"
	CB_WEB="on"
	save_settings
	install_player
	# A new group for Caddy needs a restart, not a reload.
	[[ "$CB_STREAMING" == "off" ]] || systemctl restart caddy >>"$LOG_FILE" 2>&1 || warn "Caddy did not restart. See: journalctl -u caddy"
	ok "Web player ready: https://$CB_ADDRESS$WEB_PATH/"
	info "Open https://$CB_ADDRESS in a browser. The first account you create there is the administrator:"
	info "create it right away. It finds this server by itself. More accounts: in its menu, Accounts."
}

# web_php_unit — the PHP-FPM service of the installed PHP version.
web_php_unit() {
	local unit
	unit="$(systemctl list-unit-files 'php*-fpm.service' --no-legend 2>/dev/null | awk '{print $1}' | sort -V | tail -n1)"
	printf '%s' "${unit:-php-fpm.service}"
}

# install_web_files — vault-player's latest release into WEB_DIR. Program
# files are replaced, data/ (accounts, settings, the key) is kept. Nothing
# changes unless the download matches its checksum.
install_web_files() {
	local tmp sums want actual
	tmp="$(mktemp -d)"
	info "Downloading vault-player …"
	if ! curl -fsSL --connect-timeout 30 --max-time 300 "$WEB_RELEASE/SHA256SUMS.txt" -o "$tmp/SHA256SUMS.txt" ||
		! curl -fsSL --connect-timeout 30 --max-time 300 "$WEB_RELEASE/vault-player.zip" -o "$tmp/vault-player.zip"; then
		rm -rf "$tmp"
		die "vault-player could not be downloaded from $WEB_RELEASE. Nothing was changed."
	fi
	sums="$(<"$tmp/SHA256SUMS.txt")"
	want="$(awk '$2 == "vault-player.zip" {print $1}' <<<"$sums")"
	actual="$(sha256sum "$tmp/vault-player.zip" | awk '{print $1}')"
	if [[ ! "$want" =~ ^[0-9a-f]{64}$ || "$want" != "$actual" ]]; then
		rm -rf "$tmp"
		die "The download of vault-player does not match its checksum. Nothing was changed."
	fi
	unzip -q "$tmp/vault-player.zip" -d "$tmp/unpacked"
	[[ -f "$tmp/unpacked/vault-player/index.php" ]] || {
		rm -rf "$tmp"
		die "The vault-player download has an unexpected layout. Nothing was changed."
	}
	install -d -m 0755 "$WEB_DIR"
	rm -rf "$WEB_DIR/app" "$WEB_DIR/index.php"
	cp -a "$tmp/unpacked/vault-player/." "$WEB_DIR/"
	chown -R root:root "$WEB_DIR"
	find "$WEB_DIR" -type d -exec chmod 0755 {} +
	find "$WEB_DIR" -type f -exec chmod 0644 {} +
	install -d -m 0700 -o www-data -g www-data "$WEB_DIR/data"
	chown -R www-data:www-data "$WEB_DIR/data"
	rm -rf "$tmp"
	ok "vault-player $(sed -n "s/^define('APP_VERSION', '\(.*\)');.*/\1/p" "$WEB_DIR/index.php") installed in $WEB_DIR (checked against its checksum)"
}

# player_web_off — the web player on this server is no longer reachable;
# its files and accounts stay for "sudo cryptbridge player web".
player_web_off() {
	require_root player web off
	load_settings
	load_user
	CB_WEB="off"
	save_settings
	install_player
	ok "The web player on this server is off. Its accounts stay; on again:  sudo cryptbridge player web"
}

# write_player_program — the player service, a Python program without
# anything beyond Python itself (ffmpeg only for cutting and converting).
# Its tests: linux/tests/player_test.py.
write_player_program() {
	cat <<'PYTHON_PLAYER'
#!/usr/bin/env python3
# CryptBridge (https://github.com/burnersen/CryptBridge)
# Copyright (C) 2026 burnersen
# SPDX-License-Identifier: GPL-3.0-only
#
# CryptBridge player service: lets a web player (vault-player) show the
# vaults in a browser. Written by the setup (setup.sh), run by systemd as the
# desktop user (who owns the vault folders) on 127.0.0.1 only; Caddy hands it
# everything below https://ADDRESS/.player/ with that prefix taken off.
#
# It knows no accounts. A paired web player signs short-lived tokens with a
# key of its own (HMAC-SHA256); every request needs one:
#
#   token   = ID "." base64url(JSON) "." base64url(HMAC(key, ID "." base64url(JSON)))
#   JSON    = {"s": "r" (read) or "a" (admin), "e": expiry (Unix time),
#              "u": the user's name (for the log only), and one of:
#     "p": "PATH"          everything below PATH ("/" = all; admins)
#     "p": ["PATH", ...]   what an account may see: a folder in the list
#                          gives the folder and the files in it, but none
#                          of its subfolders unless they are in the list
#                          too (a new folder stays hidden until it is
#                          given); a file in the list gives that file
#     "f": "PATH"          exactly one file (for <video src>, short URLs)
#   A given file brings its subtitles along ("Film.de.srt" with "Film.mkv").
#   A folder on the way to a given path can be listed, but shows only the
#   entries on that way.
#
# GET  /v1/ping                 is the token good, what is allowed
# GET  /v1/list?path=           a folder as JSON
# GET  /v1/file/PATH            a file, with Range (seeking in videos)
# GET  /v1/probe?path=          codecs, length and details of a video (ffprobe)
# GET  /v1/trash?vault=          admin: what is in the trash of a vault
# GET  /v1/refresh?path=        the mount forgets what it keeps of a folder (read afresh)
#                               (/v1/list marks files the mount still uploads: "uploading")
# POST /v1/op                   admin: mkdir, rename, move, remove (for good), trash, restore, delete
# PUT  /v1/upload?path=&offset= admin: upload in parts, "&done=1" with the last
# POST /v1/job                  admin: remux (MKV to MP4) or cut, lossless (ffmpeg),
#                               or fetch: load a video from an address into a folder
# GET  /v1/jobs                 admin: the jobs and their progress
# POST /v1/job/cancel           admin: stop a job
# POST /v1/job/forget           admin: take finished jobs off the list
# GET  /v1/logins               admin: the sites with saved logins (cookies)
# POST /v1/logins               admin: save the cookies of a cookies.txt
# POST /v1/logins/delete        admin: forget the logins of a site
#
# The token travels in "Authorization: Bearer TOKEN" or, where a browser
# cannot set a header (<video src>), as "?t=TOKEN".
#
# A fetch loads the address into the work folder first: a video file
# directly, a page of a video portal with yt-dlp (if installed). Only a
# file of at least 5 MB that ffprobe reads as a video or sound reaches the
# vault; anything else is deleted, nothing half is left behind. Addresses
# in the own network (localhost, 10.x, 192.168.x ...) are refused, also
# after a redirect. Logins for portals are the cookies of a cookies.txt,
# kept in the logins folder (only the service user can read it) and given
# to the download only.
#
#   python3 player.py serve --root DIR --addr 127.0.0.1:8091 --config FILE --work DIR [--logins DIR]
#                           [--vaults DIR --rc DIR]  (vault files of setup, control sockets of the mounts)

import base64
import hashlib
import hmac
import http.client
import http.cookiejar
import ipaddress
import json
import os
import posixpath
import re
import shlex
import shutil
import signal
import socket
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

VERSION = "1"
TRASH = ".trash"
TRASH_DAYS = 30
MAX_READ_TOKEN = 2 * 86400  # longer tokens are refused, whatever the player signs
MAX_ADMIN_TOKEN = 3600
CHUNK = 1024 * 1024
MAX_UPLOAD_PART = 64 * 1024 * 1024
MAX_JSON = 1024 * 1024
MAX_TOKEN_PATHS = 200
SUBTITLE = re.compile(r"\.(srt|vtt|ass)$", re.IGNORECASE)
JOBS_KEPT = 30
JOBS_DAYS = 7  # finished jobs leave the list by themselves after this
FETCH_MIN = 5 * 1024 * 1024  # a smaller download did not work
FETCH_URL_MAX = 4000
FETCH_IDLE = 120  # seconds without data end a download
LOGINS_MAX = 2 * 1024 * 1024
FETCH_LOCAL = False  # tests only (--allow-local-fetch yes): load from 127.0.0.1
NAME_MAX = 200

MEDIA_TYPES = {
    ".mp4": "video/mp4", ".m4v": "video/mp4", ".mov": "video/quicktime", ".mkv": "video/x-matroska",
    ".webm": "video/webm", ".avi": "video/x-msvideo", ".ts": "video/mp2t", ".m2ts": "video/mp2t",
    ".mpg": "video/mpeg", ".mpeg": "video/mpeg", ".wmv": "video/x-ms-wmv", ".ogv": "video/ogg",
    ".mp3": "audio/mpeg", ".m4a": "audio/mp4", ".aac": "audio/aac", ".flac": "audio/flac",
    ".ogg": "audio/ogg", ".opus": "audio/ogg", ".wav": "audio/wav",
    ".jpg": "image/jpeg", ".jpeg": "image/jpeg", ".png": "image/png", ".webp": "image/webp", ".gif": "image/gif",
    ".srt": "text/plain; charset=utf-8", ".vtt": "text/vtt; charset=utf-8", ".ass": "text/plain; charset=utf-8",
    ".txt": "text/plain; charset=utf-8", ".nfo": "text/plain; charset=utf-8", ".pdf": "application/pdf",
}
# Audio a browser plays inside MP4 almost everywhere; anything else becomes AAC on remux.
BROWSER_AUDIO = {"aac", "mp3", "opus", "flac"}
TEXT_SUBTITLES = {"subrip", "ass", "ssa", "webvtt", "mov_text", "text"}


class Refused(Exception):
    """An answer to the client: HTTP status and a short English reason."""

    def __init__(self, status, reason):
        super().__init__(reason)
        self.status = status
        self.reason = reason


def log(level, message, **fields):
    extra = " ".join(f"{k}={json.dumps(v, ensure_ascii=False)}" for k, v in fields.items())
    print(f"{level} {message} {extra}".rstrip(), file=sys.stderr, flush=True)


# --- tokens -------------------------------------------------------------------


def b64e(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def b64d(text):
    return base64.urlsafe_b64decode(text + "=" * (-len(text) % 4))


def sign(client_id, key, payload):
    """Makes a token (the web player does the same in PHP; used by the tests)."""
    body = b64e(json.dumps(payload, separators=(",", ":")).encode())
    mac = hmac.new(key, f"{client_id}.{body}".encode(), hashlib.sha256).digest()
    return f"{client_id}.{body}.{b64e(mac)}"


def check_token(token, clients, now=None):
    """The client and the claims of a good token. Refused(401) for a forged
    one (fail2ban counts those), Refused(403) for an expired one."""
    now = time.time() if now is None else now
    parts = (token or "").split(".")
    if len(parts) != 3 or not all(parts):
        raise Refused(401, "no valid token")
    client = clients.get(parts[0])
    if client is None:
        raise Refused(401, "unknown player")
    want = hmac.new(client["key"], f"{parts[0]}.{parts[1]}".encode(), hashlib.sha256).digest()
    try:
        got = b64d(parts[2])
        claims = json.loads(b64d(parts[1]))
    except (ValueError, TypeError):
        raise Refused(401, "no valid token")
    if not hmac.compare_digest(want, got):
        raise Refused(401, "wrong signature")
    if not isinstance(claims, dict):
        raise Refused(401, "no valid token")
    scope, expiry = claims.get("s"), claims.get("e")
    paths, one = claims.get("p"), claims.get("f")
    if isinstance(paths, str) and one is None:
        mode, paths = "deep", [paths]
    elif isinstance(paths, list) and one is None:
        mode = "given"
    elif isinstance(one, str) and paths is None:
        mode, paths = "file", [one]
    else:
        raise Refused(401, "no valid token")
    if (scope not in ("r", "a") or not paths or len(paths) > MAX_TOKEN_PATHS
            or not all(isinstance(p, str) for p in paths) or not isinstance(expiry, int)):
        raise Refused(401, "no valid token")
    if expiry < now:
        raise Refused(403, "token expired")
    if expiry > now + (MAX_ADMIN_TOKEN if scope == "a" else MAX_READ_TOKEN) + 60:
        raise Refused(403, "token valid for too long")
    if scope == "a" and not client.get("admin"):
        raise Refused(403, "this player may only read")
    paths = sorted({clean_path(p) for p in paths})
    if scope == "a" and (mode != "deep" or paths != ["/"]):
        raise Refused(403, "an admin token is for everything")
    return client, {"scope": scope, "mode": mode, "paths": paths, "user": str(claims.get("u", ""))[:60]}


def covers(token_path, path):
    """Whether a token for token_path allows path (itself or below it)."""
    if token_path == "/":
        return True
    return path == token_path or path.startswith(token_path + "/")


def subtitle_of(given, path):
    """Whether path is a subtitle next to the file given ("Film.de.srt", "Film.vtt" with "Film.mkv")."""
    if not SUBTITLE.search(path):
        return False
    folder, name = posixpath.split(path)
    gfolder, gname = posixpath.split(given)
    stem = posixpath.splitext(gname)[0]
    return gfolder == folder and bool(stem) and name != gname and name.startswith(stem + ".")


def may_read(claims, path):
    """Whether the token allows the file at path (see the head of this file)."""
    paths, mode = claims["paths"], claims["mode"]
    if mode == "deep":
        return any(covers(p, path) for p in paths)
    if path in paths or any(subtitle_of(p, path) for p in paths):
        return True
    return mode == "given" and posixpath.dirname(path) in paths


def on_way(paths, path):
    """Whether path is a folder on the way to a given path."""
    prefix = path.rstrip("/") + "/"
    return any(p.startswith(prefix) for p in paths)


def may_list(claims, path):
    """None: the folder is not for this token; "all": all of it; "some":
    only the entries the token allows (see may_list_entry)."""
    paths, mode = claims["paths"], claims["mode"]
    if mode == "deep":
        return "all" if any(covers(p, path) for p in paths) else None
    if mode == "file":
        return None
    if path in paths or on_way(paths, path):
        return "some"
    return None


def may_list_entry(claims, path, is_dir):
    if is_dir:
        return path in claims["paths"] or on_way(claims["paths"], path)
    return may_read(claims, path)


# --- paths --------------------------------------------------------------------


def clean_path(path):
    """A path inside the vault folder, always starting with "/", without
    "..", empty or control characters. Refused(400) otherwise."""
    if not isinstance(path, str) or "\x00" in path or "\\" in path or len(path) > 4000:
        raise Refused(400, "invalid path")
    if any(ord(c) < 32 for c in path):
        raise Refused(400, "invalid path")
    parts = [p for p in path.split("/") if p not in ("", ".")]
    if any(p == ".." for p in parts):
        raise Refused(400, "invalid path")
    return "/" + "/".join(parts)


def valid_name(name):
    if not isinstance(name, str) or not name.strip() or len(name) > NAME_MAX:
        return False
    if name in (".", "..") or "/" in name or "\\" in name or name.startswith("."):
        return False
    return not any(ord(c) < 32 or c in '<>:"|?*' for c in name)


def is_hidden(path):
    return any(p.startswith(".") for p in path.split("/") if p)


def in_trash(path):
    parts = [p for p in path.split("/") if p]
    return len(parts) >= 2 and parts[1] == TRASH


def vault_of(path):
    parts = [p for p in path.split("/") if p]
    return parts[0] if parts else ""


class Store:
    """The vault folder: every path the clients name is resolved here."""

    def __init__(self, root):
        self.root = os.path.realpath(root)

    def real(self, path):
        full = os.path.realpath(os.path.join(self.root, path.lstrip("/")))
        if full != self.root and not full.startswith(self.root + os.sep):
            raise Refused(400, "invalid path")
        return full

    def list(self, path):
        folder = self.real(path)
        if not os.path.isdir(folder):
            raise Refused(404, "no such folder")
        entries = []
        with os.scandir(folder) as it:
            for entry in it:
                if entry.name.startswith("."):
                    continue
                try:
                    st = entry.stat()
                    is_dir = entry.is_dir()
                except OSError:
                    continue
                entries.append({"name": entry.name, "dir": is_dir, "size": 0 if is_dir else st.st_size, "mtime": int(st.st_mtime)})
        entries.sort(key=lambda e: (not e["dir"], e["name"].lower()))
        return entries

    def unique(self, folder, name):
        """name, or "name (2).ext" ... if it exists in folder already."""
        stem, ext = os.path.splitext(name)
        candidate, n = name, 2
        while os.path.lexists(os.path.join(folder, candidate)):
            candidate = f"{stem} ({n}){ext}"
            n += 1
        return candidate


# --- delete for good, read a folder afresh ------------------------------------


def remove(store, path):
    """Deletes a file or a folder with all it holds, for good (0.19.0). The
    cloud may keep it in its own trash (pCloud does). No rename on the way:
    a move into the trash can fail on a cloud drive (Input/output error)."""
    parts = [p for p in path.split("/") if p]
    if len(parts) < 2 or (len(parts) == 2 and parts[1] == TRASH):
        raise Refused(403, "the folder of a vault itself cannot be changed here")
    full = store.real(path)
    if os.path.isdir(full) and not os.path.islink(full):
        shutil.rmtree(full)
    else:
        os.remove(full)
    if len(parts) == 3 and parts[1] == TRASH:  # a whole trash entry: its note goes too
        try:
            os.remove(full + ".json")
        except FileNotFoundError:
            pass


class UnixHTTPConnection(http.client.HTTPConnection):
    """HTTP over the control socket of a vault's mount (rclone --rc)."""

    def __init__(self, path, timeout):
        super().__init__("cryptbridge", timeout=timeout)
        self.socket_path = path

    def connect(self):
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.sock.settimeout(self.timeout)
        self.sock.connect(self.socket_path)


def vault_socket(vaults_dir, rc_dir, name):
    """The control socket of the mount of the vault NAME, from the vault files
    of setup (CB_VAULT_NAME, written with %q), or None."""
    try:
        ids = sorted(os.listdir(vaults_dir))
    except OSError:
        return None
    for vid in ids:
        try:
            with open(os.path.join(vaults_dir, vid), encoding="utf-8") as f:
                lines = f.read().splitlines()
        except (OSError, UnicodeDecodeError):
            continue
        for line in lines:
            if line.startswith("CB_VAULT_NAME="):
                try:
                    value = shlex.split(line[len("CB_VAULT_NAME="):])
                except ValueError:
                    value = []
                if value and value[0] == name:
                    sock = os.path.join(rc_dir, vid, "rc.sock")
                    return sock if os.path.exists(sock) else None
    return None


def rc_call(service, vault, method, params, timeout):
    """Asks the mount of a vault over its control socket; its answer (a dict),
    or None when there is no socket or it does not answer as it should."""
    sock = vault_socket(service.vaults_dir, service.rc_dir, vault)
    if not sock:
        return None
    try:
        conn = UnixHTTPConnection(sock, timeout)
        conn.request("POST", "/" + method, json.dumps(params), {"Content-Type": "application/json"})
        resp = conn.getresponse()
        data = resp.read()
        conn.close()
        if resp.status != 200:
            return None
        answer = json.loads(data or b"{}")
        return answer if isinstance(answer, dict) else None
    except (OSError, ValueError) as e:
        log("warn", "the mount does not answer", vault=vault, call=method, cause=str(e))
        return None


def refresh(service, path):
    """Makes the mount forget what it keeps of a folder, so the next listing
    comes fresh from the cloud (a file restored in the cloud's own trash shows
    up at once, not after the directory cache time). True if the mount did."""
    parts = [p for p in path.split("/") if p]
    if not parts:
        return False
    params = {"dir": "/".join(parts[1:])} if len(parts) > 1 else {}
    return rc_call(service, parts[0], "vfs/forget", params, 20) is not None


# While the mount still uploads a file to the cloud, rclone keeps it there as
# NAME.HASH.partial and renames it at the end. Renaming, moving or deleting
# the file meanwhile can leave that half upload behind for good (seen with
# pCloud after cutting a 3.6 GB film): such changes wait until it is done.
PARTIAL = re.compile(r"^(.+)\.[0-9A-Za-z]{4,32}\.partial$")


def uploading(service, vault):
    """The paths inside the vault that its mount still has to upload (rclone
    vfs/queue), or an empty set when it cannot tell."""
    data = rc_call(service, vault, "vfs/queue", {}, 3)
    if not data:
        return set()
    return {str(q.get("name", "")).strip("/") for q in data.get("queue") or [] if isinstance(q, dict) and q.get("name")}


def busy(service, path):
    """True if path, or anything in it, is still being uploaded."""
    parts = [p for p in path.split("/") if p]
    if len(parts) < 2:
        return False
    rel = "/".join(parts[1:])
    return any(n == rel or n.startswith(rel + "/") for n in uploading(service, parts[0]))


def mark_uploads(service, path, entries):
    """Marks the files of a listing that are still being uploaded and leaves
    out rclone's NAME.HASH.partial of exactly those. A .partial without its
    upload stays visible, so it can be deleted."""
    parts = [p for p in path.split("/") if p]
    if not parts:
        return entries
    queue = uploading(service, parts[0])
    if not queue:
        return entries
    prefix = "/".join(parts[1:]) + "/" if len(parts) > 1 else ""
    here = {n[len(prefix):] for n in queue if n.startswith(prefix) and "/" not in n[len(prefix):]}
    out = []
    for e in entries:
        if not e["dir"]:
            m = PARTIAL.match(e["name"])
            if m and m.group(1) in here:
                continue
            if e["name"] in here:
                e = dict(e, uploading=True)
        out.append(e)
    return out


# --- trash --------------------------------------------------------------------


def trash(store, path):
    """Moves path into the trash of its vault: VAULT/.trash/STAMP-ID/NAME,
    with its old place in STAMP-ID.json. A rename, so nothing travels."""
    vault = vault_of(path)
    src = store.real(path)
    slot = time.strftime("%Y%m%d-%H%M%S") + "-" + uuid.uuid4().hex[:6]
    folder = store.real(f"/{vault}/{TRASH}/{slot}")
    os.makedirs(folder, exist_ok=True)
    os.rename(src, os.path.join(folder, os.path.basename(src)))
    with open(folder + ".json", "w", encoding="utf-8") as f:
        json.dump({"from": path, "at": int(time.time())}, f)
    return f"/{vault}/{TRASH}/{slot}"


def restore(store, path):
    parts = [p for p in path.split("/") if p]
    if len(parts) != 3 or parts[1] != TRASH:
        raise Refused(400, "only a whole trash entry can be restored")
    slot = store.real(path)
    try:
        with open(slot + ".json", encoding="utf-8") as f:
            origin = clean_path(json.load(f)["from"])
    except (OSError, ValueError, KeyError):
        raise Refused(409, "the old place of this entry is unknown")
    if vault_of(origin) != parts[0]:
        raise Refused(409, "the old place of this entry is unknown")
    names = os.listdir(slot)
    if len(names) != 1:
        raise Refused(409, "this trash entry is damaged")
    target_dir = store.real(posixpath.dirname(origin))
    os.makedirs(target_dir, exist_ok=True)
    name = store.unique(target_dir, posixpath.basename(origin))
    os.rename(os.path.join(slot, names[0]), os.path.join(target_dir, name))
    os.rmdir(slot)
    os.remove(slot + ".json")
    return posixpath.join(posixpath.dirname(origin), name)


def trash_list(store, vault):
    """The entries in the trash of a vault, newest first."""
    folder = store.real(f"{vault}/{TRASH}")
    if not os.path.isdir(folder):
        return []
    entries = []
    for name in os.listdir(folder):
        if not name.endswith(".json"):
            continue
        slot = os.path.join(folder, name[:-5])
        try:
            with open(os.path.join(folder, name), encoding="utf-8") as f:
                meta = json.load(f)
            inner = os.listdir(slot)
        except (OSError, ValueError):
            continue
        if len(inner) != 1:
            continue
        full = os.path.join(slot, inner[0])
        is_dir = os.path.isdir(full)
        entries.append({"path": f"{vault}/{TRASH}/{name[:-5]}", "name": inner[0], "from": meta.get("from", ""),
                        "at": int(meta.get("at", 0)), "dir": is_dir, "size": 0 if is_dir else os.path.getsize(full),
                        "purge": int(meta.get("at", 0)) + TRASH_DAYS * 86400})
    entries.sort(key=lambda e: -e["at"])
    return entries


def purge_trash(store, now=None):
    """Deletes trash entries older than TRASH_DAYS. Errors are only logged."""
    now = time.time() if now is None else now
    try:
        vaults = os.listdir(store.root)
    except OSError:
        return
    for vault in vaults:
        folder = os.path.join(store.root, vault, TRASH)
        if not os.path.isdir(folder):
            continue
        for name in os.listdir(folder):
            if not name.endswith(".json"):
                continue
            meta = os.path.join(folder, name)
            try:
                with open(meta, encoding="utf-8") as f:
                    at = int(json.load(f).get("at", 0))
            except (OSError, ValueError):
                continue
            if now - at < TRASH_DAYS * 86400:
                continue
            try:
                shutil.rmtree(meta[:-5], ignore_errors=False)
                os.remove(meta)
                log("info", "trash entry deleted after 30 days", entry=f"/{vault}/{TRASH}/{name[:-5]}")
            except OSError as e:
                log("warn", "could not delete an old trash entry", entry=name, cause=str(e))


# --- ffmpeg -------------------------------------------------------------------


def frame_rate(text):
    """ "24000/1001" -> 23.976, "25/1" -> 25.0, anything else -> None."""
    try:
        num, _, den = str(text or "").partition("/")
        rate = float(num) / float(den or 1)
    except (ValueError, ZeroDivisionError):
        return None
    return round(rate, 3) if 0 < rate < 1000 else None


def to_int(value):
    try:
        return int(value)
    except (TypeError, ValueError):
        return None


def probe(path):
    """Codecs and length of a media file, from ffprobe. The fields after the
    first ones (fps, color_transfer, sample_rate, layout, bit_rate) came in
    0.19.0 for the details in the web player; they may be None."""
    if not shutil.which("ffprobe"):
        raise Refused(501, "ffprobe is not installed")
    out = subprocess.run(
        ["ffprobe", "-v", "error", "-print_format", "json", "-show_format", "-show_streams", path],
        capture_output=True, timeout=120, check=False)
    if out.returncode != 0:
        raise Refused(422, "not a media file ffprobe understands")
    data = json.loads(out.stdout or b"{}")
    streams = []
    for s in data.get("streams", []):
        kind = s.get("codec_type")
        if kind not in ("video", "audio", "subtitle"):
            continue
        if kind == "video" and (s.get("disposition") or {}).get("attached_pic"):
            continue
        tags = s.get("tags") or {}
        item = {"type": kind, "codec": s.get("codec_name", "?"), "lang": tags.get("language", ""), "title": tags.get("title", "")}
        if kind == "video":
            item.update(width=s.get("width"), height=s.get("height"), profile=s.get("profile", ""),
                        pix_fmt=s.get("pix_fmt", ""), tag=s.get("codec_tag_string", ""),
                        fps=frame_rate(s.get("avg_frame_rate")) or frame_rate(s.get("r_frame_rate")),
                        color_transfer=s.get("color_transfer", ""))
        if kind == "audio":
            item.update(channels=s.get("channels"), sample_rate=to_int(s.get("sample_rate")),
                        layout=s.get("channel_layout", ""))
        streams.append(item)
    fmt = data.get("format") or {}
    try:
        duration = float(fmt.get("duration") or 0)
    except ValueError:
        duration = 0.0
    return {"format": fmt.get("format_name", ""), "duration": duration, "size": int(fmt.get("size") or 0),
            "bit_rate": to_int(fmt.get("bit_rate")), "streams": streams}


def remux_args(src, info, dst):
    """ffmpeg arguments for MKV (or anything) to MP4 without touching the
    picture: video copied, audio copied if browsers play it in MP4, else AAC,
    text subtitles as mov_text, picture subtitles dropped."""
    args = ["-i", src, "-map", "0:v:0"]
    audio = [s for s in info["streams"] if s["type"] == "audio"]
    subs = [s for s in info["streams"] if s["type"] == "subtitle"]
    for i, s in enumerate(audio):
        args += ["-map", f"0:a:{i}"]
        if s["codec"] in BROWSER_AUDIO:
            args += [f"-c:a:{i}", "copy"]
        else:
            args += [f"-c:a:{i}", "aac", f"-b:a:{i}", "192k" if (s.get("channels") or 2) <= 2 else "384k"]
    text = [i for i, s in enumerate(subs) if s["codec"] in TEXT_SUBTITLES]
    for n, i in enumerate(text):
        args += ["-map", f"0:s:{i}", f"-c:s:{n}", "mov_text"]
    args += ["-c:v", "copy"]
    video = next((s for s in info["streams"] if s["type"] == "video"), None)
    if video and video["codec"] == "hevc":
        args += ["-tag:v", "hvc1"]  # Safari plays H.265 in MP4 only with this tag
    args += ["-movflags", "+faststart", "-f", "mp4", dst]
    return args


def cut_args(src, start, end, dst, fmt, info):
    """One segment without re-encoding: starts at the key frame before start.
    MKV keeps every track; MP4 keeps picture and sound."""
    args = ["-ss", f"{start:.3f}", "-to", f"{end:.3f}", "-i", src]
    if fmt == "mkv":
        args += ["-map", "0", "-c", "copy"]
    else:
        args += ["-map", "0:v:0", "-map", "0:a?", "-c", "copy"]
        if any(s["type"] == "video" and s["codec"] == "hevc" for s in info["streams"]):
            args += ["-tag:v", "hvc1"]
    args += ["-avoid_negative_ts", "make_zero", "-f", "matroska" if fmt == "mkv" else fmt, dst]
    return args


def output_format(name):
    ext = os.path.splitext(name)[1].lower()
    return {".mkv": "mkv", ".mp4": "mp4", ".m4v": "mp4", ".mov": "mov", ".webm": "webm"}.get(ext, "mkv")


# --- loading from the internet --------------------------------------------------


def public_url(url):
    """The address if it may be loaded: http or https, and a host that is on
    the internet, not in the own network (that would reach services of this
    server or of the home network)."""
    if not isinstance(url, str) or not url or len(url) > FETCH_URL_MAX or any(c in url for c in "\r\n\t "):
        raise Refused(400, "invalid address")
    parts = urllib.parse.urlsplit(url)
    if parts.scheme not in ("http", "https") or not parts.hostname:
        raise Refused(400, "only http and https addresses can be loaded")
    try:
        port = parts.port or (443 if parts.scheme == "https" else 80)
        infos = socket.getaddrinfo(parts.hostname, port, proto=socket.IPPROTO_TCP)
    except ValueError:
        raise Refused(400, "invalid address")
    except OSError:
        raise Refused(422, "the site of this address is not known (check the address)")
    for info in infos:
        ip = ipaddress.ip_address(info[4][0].split("%")[0])
        if not FETCH_LOCAL and (not ip.is_global or ip.is_multicast):
            raise Refused(403, "addresses in the own network are not loaded")
    return url


def site_of(domain):
    """The site a cookie belongs to: "www.example.org" and ".example.org"
    are "example.org", "news.bbc.co.uk" is "bbc.co.uk"."""
    labels = [x for x in domain.lower().strip(".").split(".") if x]
    if len(labels) >= 3 and len(labels[-1]) == 2 and len(labels[-2]) <= 3:
        return ".".join(labels[-3:])
    return ".".join(labels[-2:])


COOKIE_DOMAIN = re.compile(r"^\.?[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$")
SITE_NAME = re.compile(r"^[a-z0-9]([a-z0-9.-]*[a-z0-9])?$")


class Logins:
    """Cookies of video portals, one file per site in Netscape format (the
    format of cookies.txt, which yt-dlp reads). Only the service user can
    read the folder; the files are given to a download and nowhere else."""

    HEADER = "# Netscape HTTP Cookie File\n# Saved by the CryptBridge player service. Like a password: keep it secret.\n"

    def __init__(self, folder):
        self.folder = folder

    def check(self):
        if not self.folder or not os.path.isdir(self.folder):
            raise Refused(501, "this server keeps no logins (update CryptBridge)")

    def save(self, text):
        self.check()
        if not isinstance(text, str) or len(text) > LOGINS_MAX:
            raise Refused(400, "missing or too large cookies.txt")
        sites = {}
        for line in text.replace("\r\n", "\n").split("\n"):
            raw = line
            if line.startswith("#HttpOnly_"):
                line = line[len("#HttpOnly_"):]
            elif not line.strip() or line.startswith("#"):
                continue
            f = line.split("\t")
            if len(f) != 7 or not COOKIE_DOMAIN.match(f[0].lower()) or f[1] not in ("TRUE", "FALSE") or f[3] not in ("TRUE", "FALSE"):
                continue
            if not re.fullmatch(r"-?\d+(\.\d+)?", f[4]) or not f[5] or any(c in raw for c in "\x00\r"):
                continue
            sites.setdefault(site_of(f[0]), []).append(raw)
        if not sites:
            raise Refused(422, "no cookies found: export them as cookies.txt (Netscape format)")
        for site, lines in sites.items():
            path = os.path.join(self.folder, site + ".txt")
            tmp = path + ".new"
            fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
            with os.fdopen(fd, "w", encoding="utf-8") as f:
                f.write(self.HEADER + "\n".join(lines) + "\n")
            os.replace(tmp, path)
        return sorted(sites)

    def views(self):
        self.check()
        out = []
        now = time.time()
        for name in sorted(os.listdir(self.folder)):
            if not name.endswith(".txt"):
                continue
            path = os.path.join(self.folder, name)
            count, ends = 0, []
            with open(path, encoding="utf-8", errors="replace") as f:
                for line in f:
                    if line.startswith("#") and not line.startswith("#HttpOnly_"):
                        continue
                    parts = line.rstrip("\n").split("\t")
                    if len(parts) == 7:
                        count += 1
                        try:
                            if float(parts[4]) > 0:
                                ends.append(float(parts[4]))
                        except ValueError:
                            pass
            out.append({"site": name[:-4], "cookies": count, "saved": int(os.path.getmtime(path)),
                        "expires": int(max(ends)) if ends else 0, "expired": bool(ends) and max(ends) < now})
        return out

    def delete(self, site):
        self.check()
        if not isinstance(site, str) or not SITE_NAME.match(site):
            raise Refused(400, "invalid site")
        try:
            os.remove(os.path.join(self.folder, site + ".txt"))
        except FileNotFoundError:
            raise Refused(404, "no logins for this site")

    def merged(self, target):
        """All saved cookies in one file for a download, or None if there are none."""
        if not self.folder or not os.path.isdir(self.folder):
            return None
        names = sorted(n for n in os.listdir(self.folder) if n.endswith(".txt"))
        if not names:
            return None
        fd = os.open(target, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as out:
            out.write(self.HEADER)
            for name in names:
                with open(os.path.join(self.folder, name), encoding="utf-8", errors="replace") as f:
                    out.writelines(line if line.endswith("\n") else line + "\n" for line in f if not line.startswith("# "))
        return target


# yt-dlp writes for developers; the usual troubles in sentences the web
# player can translate (the first match wins). After VideoCatcher's rules.
YTDLP_ERRORS = [
    (("sign in to confirm", "not a bot", "login required", "http error 401", "unauthorized", "requires authentication",
      "registered users", "you need to log in", "private video", "this video is private", "members-only", "join this channel",
      "premium", "subscriber", "purchase", "confirm your age", "age-restricted", "age restricted", "inappropriate for some users"),
     "the site only shows this video to logged-in users"),
    (("drm",), "the video is protected against copying (DRM)"),
    (("not available in your country", "geo restrict", "geo-restrict", "blocked it in your country"),
     "the video is not available in the country of the server"),
    (("unsupported url",), "no video found at this address"),
    (("video unavailable", "has been removed", "does not exist", "http error 404"), "the video is gone or the address is wrong"),
]


def ytdlp_error(why):
    low = why.lower()
    for words, sentence in YTDLP_ERRORS:
        if any(w in low for w in words):
            return sentence
    return "yt-dlp: " + why[:300]


class SafeRedirect(urllib.request.HTTPRedirectHandler):
    """Follows a redirect only to an address that may be loaded itself."""

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        public_url(urllib.parse.urljoin(req.full_url, newurl))
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def file_name_of(response, url):
    """The name a server gives its file: Content-Disposition, else the end of the address."""
    disp = response.headers.get("Content-Disposition", "")
    m = re.search(r"filename\*=UTF-8''([^;]+)", disp, re.IGNORECASE) or re.search(r'filename="?([^";]+)"?', disp, re.IGNORECASE)
    name = urllib.parse.unquote(m.group(1)) if m else urllib.parse.unquote(posixpath.basename(urllib.parse.urlsplit(response.geturl() or url).path))
    name = re.sub(r'[\x00-\x1f/\\:*?"<>|]', "_", name).strip(" .")[:NAME_MAX]
    return name


WEB_PAGE = re.compile(r"^(text/html|application/xhtml|application/json|text/plain)", re.IGNORECASE)


class Job:
    def __init__(self, kind, path, user, params):
        self.id = uuid.uuid4().hex[:12]
        self.kind, self.path, self.user, self.params = kind, path, user, params
        self.state = "waiting"  # waiting, running, copying, done, failed, cancelled
        self.progress = 0.0
        self.message = ""
        self.result = []
        self.created = int(time.time())
        self.process = None
        self.cancelled = False

    def view(self):
        view = {"id": self.id, "kind": self.kind, "path": self.path, "user": self.user, "state": self.state,
                "progress": round(self.progress, 3), "message": self.message, "result": self.result, "created": self.created}
        if self.kind == "fetch":
            view["source"] = urllib.parse.urlsplit(self.params["url"]).hostname or ""
        return view

    def finished(self):
        return self.state in ("done", "failed", "cancelled")


class Jobs:
    """One job at a time, in the order they came. The work happens in a
    local folder; only the finished file is copied into the vault."""

    def __init__(self, store, work, logins=None):
        self.store, self.work, self.logins = store, work, logins or Logins("")
        self.items = []
        self.lock = threading.Lock()
        self.wake = threading.Condition(self.lock)
        threading.Thread(target=self.loop, daemon=True).start()

    def add(self, job):
        with self.lock:
            self.items.append(job)
            done = [j for j in self.items if j.finished()]
            for old in done[:-JOBS_KEPT]:
                self.items.remove(old)
            self.wake.notify()
        return job

    def find(self, job_id):
        with self.lock:
            return next((j for j in self.items if j.id == job_id), None)

    def views(self):
        with self.lock:
            old = time.time() - JOBS_DAYS * 86400
            self.items = [j for j in self.items if not (j.finished() and j.created < old)]
            return [j.view() for j in reversed(self.items)]

    def forget(self, job_id):
        """Takes a finished job off the list, or all finished ones (job_id None)."""
        with self.lock:
            if job_id is None:
                self.items = [j for j in self.items if not j.finished()]
                return
            job = next((j for j in self.items if j.id == job_id), None)
            if job is None:
                raise Refused(404, "no such job")
            if not job.finished():
                raise Refused(409, "the job is still running: stop it first")
            self.items.remove(job)

    def cancel(self, job_id):
        job = self.find(job_id)
        if job is None:
            raise Refused(404, "no such job")
        job.cancelled = True
        if job.state == "waiting":
            job.state = "cancelled"
        elif job.process is not None:
            job.process.terminate()

    def loop(self):
        while True:
            with self.lock:
                while not any(j.state == "waiting" for j in self.items):
                    self.wake.wait()
                job = next(j for j in self.items if j.state == "waiting")
                job.state = "running"
            try:
                self.run(job)
                job.state = "done"
                job.progress = 1.0
                log("info", "job done", job=job.kind, path=job.path, user=job.user, result=job.result)
            except Refused as e:
                job.state, job.message = ("cancelled" if job.cancelled else "failed"), e.reason
                log("warn", "job failed", job=job.kind, path=job.path, cause=e.reason)
            except Exception as e:  # a job must never stop the loop
                job.state, job.message = ("cancelled" if job.cancelled else "failed"), str(e)[:300]
                log("error", "job failed", job=job.kind, path=job.path, cause=str(e))
            finally:
                job.process = None

    def ffmpeg(self, job, args, duration, share, base):
        """Runs ffmpeg; progress from base to base+share of the job."""
        # Low priority: streaming to the players comes first.
        nice = ["nice", "-n", "10"] if shutil.which("nice") else []
        cmd = nice + ["ffmpeg", "-hide_banner", "-nostdin", "-y", "-loglevel", "error", "-progress", "pipe:1"] + args
        job.process = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        errors = []
        threading.Thread(target=lambda: errors.extend(job.process.stderr.read().splitlines()[-5:]), daemon=True).start()
        for line in job.process.stdout:
            if line.startswith("out_time_us=") and duration > 0:
                try:
                    job.progress = base + share * min(1.0, int(line.split("=", 1)[1]) / 1e6 / duration)
                except ValueError:
                    pass
        code = job.process.wait()
        if job.cancelled:
            raise Refused(499, "cancelled")
        if code != 0:
            raise Refused(500, "ffmpeg: " + (" ".join(errors) or f"exit code {code}"))

    def check_space(self, need):
        os.makedirs(self.work, exist_ok=True)
        free = shutil.disk_usage(self.work).free
        if free < need + 512 * 1024 * 1024:
            raise Refused(507, f"not enough free disk space on the server for this job (needs about {need // 2**30 + 1} GB)")

    def deliver(self, job, tmp, folder, name, base):
        """Copies the finished file into the vault, under a free name."""
        job.state = "copying"
        target = os.path.join(folder, self.store.unique(folder, name))
        size, done = os.path.getsize(tmp), 0
        partial = os.path.join(folder, "." + os.path.basename(target) + ".part")
        with open(tmp, "rb") as src, open(partial, "wb") as dst:
            while True:
                if job.cancelled:
                    dst.close()
                    os.remove(partial)
                    raise Refused(499, "cancelled")
                block = src.read(CHUNK * 8)
                if not block:
                    break
                dst.write(block)
                done += len(block)
                job.progress = base + (1 - base) * done / max(size, 1)
        os.rename(partial, target)
        os.remove(tmp)
        rel = "/" + os.path.relpath(target, self.store.root).replace(os.sep, "/")
        job.result.append(rel)
        return rel

    def run(self, job):
        if job.kind == "fetch":
            self.fetch(job)
            return
        if not shutil.which("ffmpeg"):
            raise Refused(501, "ffmpeg is not installed")
        src = self.store.real(job.path)
        if not os.path.isfile(src):
            raise Refused(404, "no such file")
        info = probe(src)
        folder = os.path.dirname(src)
        stem, ext = os.path.splitext(os.path.basename(src))
        workdir = os.path.join(self.work, job.id)
        os.makedirs(workdir, exist_ok=True)
        try:
            if job.kind == "remux":
                self.check_space(info["size"] or os.path.getsize(src))
                tmp = os.path.join(workdir, "out.mp4")
                self.ffmpeg(job, remux_args(src, info, tmp), info["duration"], 0.7, 0.0)
                self.deliver(job, tmp, folder, stem + ".mp4", 0.7)
            else:
                self.cut(job, src, info, workdir, folder, stem, ext)
            if job.params.get("delete_original"):
                remove(self.store, job.path)
                job.message = "original deleted"
            elif job.params.get("trash_original"):
                trash(self.store, job.path)
                job.message = "original moved to the trash"
        finally:
            shutil.rmtree(workdir, ignore_errors=True)

    def fetch(self, job):
        """Loads an address into the work folder, checks the file and copies it
        into the vault. Whatever goes wrong, the work folder goes."""
        folder = self.store.real(job.path)
        if not os.path.isdir(folder):
            raise Refused(404, "no such folder")
        workdir = os.path.join(self.work, job.id)
        os.makedirs(os.path.join(workdir, "dl"), mode=0o700, exist_ok=True)
        try:
            self.check_space(FETCH_MIN)
            cookies = self.logins.merged(os.path.join(workdir, "cookies.txt"))
            got = self.download(job, workdir, cookies)
            if got is None:
                got = self.portal(job, workdir, cookies)
            if job.cancelled:
                raise Refused(499, "cancelled")
            if not os.path.isfile(got) or os.path.getsize(got) < FETCH_MIN:
                raise Refused(422, "the download is smaller than 5 MB, so it did not work (deleted)")
            if shutil.which("ffprobe"):
                try:
                    info = probe(got)
                except Refused:
                    info = {"streams": [], "duration": 0}
                if not any(st["type"] in ("video", "audio") for st in info["streams"]):
                    raise Refused(422, "the download is no video (deleted)")
                if os.path.splitext(got)[1].lower() not in MEDIA_TYPES:
                    kind = info.get("format", "").split(",")
                    ext = next((e for f, e in (("mp4", ".mp4"), ("webm", ".webm"), ("matroska", ".mkv"), ("mpegts", ".ts"),
                                               ("avi", ".avi"), ("mp3", ".mp3"), ("ogg", ".ogg")) if f in kind), "")
                    if ext:
                        os.rename(got, got + ext)
                        got += ext
            ext = os.path.splitext(got)[1].lower()
            name = job.params.get("name") or os.path.basename(got)
            if os.path.splitext(name)[1].lower() not in MEDIA_TYPES and ext:
                name += ext
            if not valid_name(name):
                name = "video" + (ext or ".mp4")
            self.deliver(job, got, folder, name, 0.9)
        finally:
            shutil.rmtree(workdir, ignore_errors=True)

    def download(self, job, workdir, cookies):
        """A video file at the address: loaded straight away. None if the
        address is a web page (then it is one for yt-dlp)."""
        url = public_url(job.params["url"])
        jar = http.cookiejar.MozillaCookieJar()
        if cookies:
            try:
                jar.load(cookies, ignore_discard=True, ignore_expires=True)
            except (OSError, http.cookiejar.LoadError):
                pass  # a broken line in the logins: load without them
            for c in jar:
                if c.expires == 0:  # 0 is "for the session" in cookies.txt; Python before 3.13 reads it as long expired
                    c.expires, c.discard = None, True
        opener = urllib.request.build_opener(SafeRedirect(), urllib.request.HTTPCookieProcessor(jar))
        req = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0 (CryptBridge player)", "Accept": "*/*"})
        try:
            response = opener.open(req, timeout=FETCH_IDLE)
        except urllib.error.HTTPError as e:
            if shutil.which("yt-dlp") and e.code in (401, 403, 405, 406):
                return None  # some portals refuse plain requests; yt-dlp knows them
            raise Refused(422, f"the site answered {e.code} {e.reason}")
        except urllib.error.URLError as e:
            if isinstance(e.reason, Refused):
                raise e.reason
            raise Refused(422, "the site did not answer: " + str(e.reason)[:200])
        except Refused:
            raise
        with response:
            if WEB_PAGE.match(response.headers.get("Content-Type", "")):
                return None
            total = int(response.headers.get("Content-Length") or 0)
            if total:
                self.check_space(total)
            name = file_name_of(response, url) or "video"
            target = os.path.join(workdir, "dl", name)
            done, last_check = 0, 0
            with open(target, "wb") as out:
                while True:
                    if job.cancelled:
                        raise Refused(499, "cancelled")
                    try:
                        block = response.read(CHUNK)
                    except (OSError, socket.timeout) as e:
                        raise Refused(422, "the download broke off: " + str(e)[:200])
                    if not block:
                        break
                    out.write(block)
                    done += len(block)
                    if done - last_check > 256 * CHUNK:
                        last_check = done
                        self.check_space(0)
                    job.progress = 0.9 * done / total if total else min(0.85, done / (done + 512 * CHUNK))
            if total and done < total:
                raise Refused(422, "the download broke off")
        return target

    def portal(self, job, workdir, cookies):
        """A page of a video portal: yt-dlp finds the video, best as MP4 with
        H.264 (plays on the iPhone and the Apple TV)."""
        ytdlp = shutil.which("yt-dlp")
        if not ytdlp:
            raise Refused(422, "the address is a web page, not a video file; for video portals yt-dlp is needed (sudo cryptbridge player on)")
        out = os.path.join(workdir, "dl")
        cmd = [ytdlp, "--ignore-config", "--no-playlist", "--no-cache-dir", "--newline", "--no-mtime",
               "--progress-template", "download:CBP %(progress.downloaded_bytes)s %(progress.total_bytes)s %(progress.total_bytes_estimate)s",
               "-S", "vcodec:h264,res,acodec:m4a", "--merge-output-format", "mp4",
               "--windows-filenames", "--trim-filenames", "150", "-o", os.path.join(out, "%(title)s.%(ext)s")]
        if cookies:
            cmd += ["--cookies", cookies]
        cmd += ["--", job.params["url"]]
        nice = ["nice", "-n", "10"] if shutil.which("nice") else []
        job.process = subprocess.Popen(nice + cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, cwd=workdir)
        errors = []
        threading.Thread(target=lambda: errors.extend(job.process.stderr.read().splitlines()[-4:]), daemon=True).start()
        part, last, checked = 0, 0, 0
        for line in job.process.stdout:
            if not line.startswith("CBP "):
                continue
            nums = line.split()[1:]
            try:
                got = float(nums[0])
                total = next((float(x) for x in nums[1:] if x not in ("NA", "None") and float(x) > 0), 0.0)
            except (ValueError, IndexError):
                continue
            if got < last:
                part += 1  # the sound after the picture
            last = got
            if total:
                job.progress = min(0.88, (part + got / total) / (part + 1) * 0.88)
            checked += 1
            if checked % 50 == 0:
                self.check_space(0)
        code = job.process.wait()
        if job.cancelled:
            raise Refused(499, "cancelled")
        if code != 0:
            why = " ".join(e.replace("ERROR: ", "") for e in errors if "ERROR" in e) or " ".join(errors) or f"exit code {code}"
            why = re.sub(r"\s*\(caused by .*\)$", "", re.sub(r"^\[[^\]]+\] [^:]*: ", "", why))
            raise Refused(422, ytdlp_error(why))
        files = [os.path.join(out, n) for n in os.listdir(out) if not n.endswith((".part", ".ytdl", ".temp"))]
        files = [f for f in files if os.path.isfile(f)]
        if not files:
            raise Refused(422, "yt-dlp found no video at this address")
        return max(files, key=os.path.getsize)

    def cut(self, job, src, info, workdir, folder, stem, ext):
        segments = job.params["segments"]
        fmt = job.params.get("format") or output_format(src)
        out_ext = {"mkv": ".mkv", "mp4": ".mp4", "mov": ".mov", "webm": ".webm"}[fmt]
        total = sum(b - a for a, b in segments)
        self.check_space(int((info["size"] or os.path.getsize(src)) * min(1.0, total / max(info["duration"], 1)) * 1.1))
        parts, done = [], 0.0
        for i, (a, b) in enumerate(segments):
            part = os.path.join(workdir, f"part{i}{out_ext}")
            self.ffmpeg(job, cut_args(src, a, b, part, fmt, info), b - a, 0.6 * (b - a) / total, 0.6 * done / total)
            done += b - a
            parts.append(part)
        if job.params.get("join", True) and len(parts) > 1:
            listing = os.path.join(workdir, "list.txt")
            with open(listing, "w", encoding="utf-8") as f:
                for p in parts:
                    f.write("file '" + p.replace("'", "'\\''") + "'\n")
            joined = os.path.join(workdir, "joined" + out_ext)
            self.ffmpeg(job, ["-f", "concat", "-safe", "0", "-i", listing, "-map", "0", "-c", "copy",
                              "-f", "matroska" if fmt == "mkv" else fmt, joined], total, 0.1, 0.6)
            parts = [joined]
        base = 0.7
        for i, part in enumerate(parts):
            name = f"{stem}-cut{out_ext}" if len(parts) == 1 else f"{stem}-cut{i + 1}{out_ext}"
            self.deliver(job, part, folder, name, base + 0.3 * i / len(parts))


# --- HTTP ---------------------------------------------------------------------


class Service:
    def __init__(self, root, config, work, logins="", vaults_dir="", rc_dir=""):
        self.store = Store(root)
        self.vaults_dir, self.rc_dir = vaults_dir, rc_dir
        self.config_file = config
        self.work = work
        self.logins = Logins(logins)
        self.jobs = Jobs(self.store, work, self.logins)
        self._clients, self._mtime = {}, None
        self.lock = threading.Lock()

    def clients(self):
        """The paired players, read again whenever the file changes."""
        try:
            mtime = os.stat(self.config_file).st_mtime
        except OSError:
            return {}
        with self.lock:
            if mtime != self._mtime:
                try:
                    with open(self.config_file, encoding="utf-8") as f:
                        data = json.load(f)
                    clients = {}
                    for c in data.get("clients", []):
                        clients[c["id"]] = {"id": c["id"], "key": b64d(c["key"]), "origin": c.get("origin", ""),
                                            "admin": bool(c.get("admin")), "name": c.get("name", "")}
                    self._clients, self._mtime = clients, mtime
                except (OSError, ValueError, KeyError) as e:
                    log("error", "player settings unreadable, no player is let in", cause=str(e))
                    self._clients, self._mtime = {}, mtime
            return self._clients

    def origins(self):
        return {c["origin"] for c in self.clients().values() if c["origin"]}


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    server_version = "CryptBridge-player"
    sys_version = ""
    service = None  # set by serve()

    def log_message(self, fmt, *args):
        pass  # Caddy logs every request already

    # -- answers --

    def cors(self):
        origin = self.headers.get("Origin", "")
        if origin and origin in self.service.origins():
            self.send_header("Access-Control-Allow-Origin", origin)
            self.send_header("Vary", "Origin")
            self.send_header("Access-Control-Expose-Headers", "Content-Range, Content-Length, Accept-Ranges")

    def common(self):
        self.cors()
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Referrer-Policy", "no-referrer")

    def send_json(self, data, status=200):
        body = json.dumps(data, ensure_ascii=False).encode()
        self.send_response(status)
        self.common()
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def refuse(self, e):
        if e.status in (401, 403):
            log("warn", "refused", status=e.status, reason=e.reason, path=self.path.split("?")[0][:200])
        self.send_json({"error": e.reason}, e.status)

    # -- request parts --

    def query(self):
        return urllib.parse.parse_qs(urllib.parse.urlsplit(self.path).query)

    def param(self, name, default=None):
        values = self.query().get(name)
        return values[0] if values else default

    def auth(self, need_admin=False):
        header = self.headers.get("Authorization", "")
        token = header[7:] if header.startswith("Bearer ") else self.param("t", "")
        client, claims = check_token(token, self.service.clients())
        if need_admin and claims["scope"] != "a":
            raise Refused(403, "needs an admin token")
        claims["client"] = client
        return claims

    def admin_client(self):
        """Logins are for a paired player that may change files, with an admin token."""
        claims = self.auth(need_admin=True)
        if not claims["client"]["admin"]:
            raise Refused(403, "this web player may not change anything on this server")
        return claims

    def allowed(self, claims, path, admin=False):
        path = clean_path(path)
        if not may_read(claims, path):
            raise Refused(403, "the token is not for this path")
        if is_hidden(path) and not (admin and in_trash(path)):
            raise Refused(404, "no such file")
        return path

    def body_json(self):
        length = int(self.headers.get("Content-Length") or 0)
        if length <= 0 or length > MAX_JSON:
            raise Refused(400, "missing or too large request")
        try:
            data = json.loads(self.rfile.read(length))
        except ValueError:
            raise Refused(400, "invalid JSON")
        if not isinstance(data, dict):
            raise Refused(400, "invalid JSON")
        return data

    def route(self):
        return urllib.parse.unquote(urllib.parse.urlsplit(self.path).path)

    # -- methods --

    def do_OPTIONS(self):
        self.send_response(204)
        origin = self.headers.get("Origin", "")
        if origin and origin in self.service.origins():
            self.cors()
            self.send_header("Access-Control-Allow-Methods", "GET, HEAD, POST, PUT, OPTIONS")
            self.send_header("Access-Control-Allow-Headers", "Authorization, Content-Type, Range")
            self.send_header("Access-Control-Max-Age", "600")
        self.send_header("Content-Length", "0")
        self.end_headers()

    def do_HEAD(self):
        self.do_GET()

    def do_GET(self):
        try:
            route = self.route()
            if route == "/v1/ping":
                claims = self.auth()
                self.send_json({"ok": True, "version": VERSION, "admin": claims["client"]["admin"], "scope": claims["scope"],
                                "ffmpeg": bool(shutil.which("ffmpeg")), "user": claims["user"], "fetch": True,
                                "ytdlp": bool(shutil.which("yt-dlp")), "logins": bool(self.service.logins.folder),
                                "remove": True, "refresh": True})
            elif route == "/v1/list":
                claims = self.auth()
                path = clean_path(self.param("path", "/"))
                if is_hidden(path):
                    raise Refused(404, "no such folder")
                reach = may_list(claims, path)
                if reach is None:
                    raise Refused(403, "the token is not for this path")
                entries = self.service.store.list(path)
                if reach == "some":
                    entries = [e for e in entries if may_list_entry(claims, posixpath.join(path, e["name"]), e["dir"])]
                self.send_json({"path": path, "entries": mark_uploads(self.service, path, entries)})
            elif route.startswith("/v1/file/"):
                claims = self.auth()
                path = self.allowed(claims, route[len("/v1/file"):], claims["scope"] == "a")
                self.send_file(path)
            elif route == "/v1/refresh":
                claims = self.auth()
                path = clean_path(self.param("path", "/"))
                if is_hidden(path) or may_list(claims, path) is None:
                    raise Refused(403, "the token is not for this path")
                self.send_json({"ok": refresh(self.service, path)})
            elif route == "/v1/probe":
                claims = self.auth()
                path = self.allowed(claims, self.param("path", ""))
                full = self.service.store.real(path)
                if not os.path.isfile(full):
                    raise Refused(404, "no such file")
                self.send_json(probe(full))
            elif route == "/v1/trash":
                claims = self.auth(need_admin=True)
                vault = self.allowed(claims, "/" + self.param("vault", ""))
                if vault.count("/") != 1 or vault == "/":
                    raise Refused(400, "name a vault")
                self.send_json({"entries": trash_list(self.service.store, vault)})
            elif route == "/v1/jobs":
                self.auth(need_admin=True)
                self.send_json({"jobs": self.service.jobs.views()})
            elif route == "/v1/logins":
                self.admin_client()
                self.send_json({"logins": self.service.logins.views(), "ytdlp": bool(shutil.which("yt-dlp"))})
            else:
                raise Refused(404, "unknown address")
        except Refused as e:
            self.refuse(e)
        except (BrokenPipeError, ConnectionResetError):
            pass
        except OSError as e:
            log("error", "file system", cause=str(e))
            self.refuse(Refused(500, "the vault folder did not answer: " + (e.strerror or "error")))

    def send_file(self, path):
        full = self.service.store.real(path)
        if not os.path.isfile(full):
            raise Refused(404, "no such file")
        size = os.path.getsize(full)
        start, end, status = 0, size - 1, 200
        wanted = self.headers.get("Range", "")
        m = re.fullmatch(r"bytes=(\d*)-(\d*)", wanted.strip())
        if wanted and m and (m.group(1) or m.group(2)):
            if m.group(1):
                start = int(m.group(1))
                end = min(int(m.group(2)), size - 1) if m.group(2) else size - 1
            else:
                start = max(0, size - int(m.group(2)))
            if start > end or start >= size:
                self.send_response(416)
                self.common()
                self.send_header("Content-Range", f"bytes */{size}")
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            status = 206
        ext = os.path.splitext(full)[1].lower()
        ctype = MEDIA_TYPES.get(ext, "application/octet-stream")
        self.send_response(status)
        self.common()
        self.send_header("Content-Type", ctype)
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Content-Length", str(end - start + 1))
        if status == 206:
            self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
        name = urllib.parse.quote(os.path.basename(full))
        disposition = "attachment" if self.param("dl") == "1" else "inline"
        self.send_header("Content-Disposition", f"{disposition}; filename*=UTF-8''{name}")
        # Nothing served here may run as a page of this address.
        self.send_header("Content-Security-Policy", "default-src 'none'; sandbox")
        self.send_header("Cache-Control", "private, max-age=3600")
        self.end_headers()
        if self.command == "HEAD":
            return
        with open(full, "rb") as f:
            f.seek(start)
            left = end - start + 1
            while left > 0:
                block = f.read(min(CHUNK, left))
                if not block:
                    break
                self.wfile.write(block)
                left -= len(block)

    def do_POST(self):
        try:
            route = self.route()
            claims = self.auth(need_admin=True)
            data = self.body_json()
            if route == "/v1/op":
                self.send_json(self.operation(claims, data))
            elif route == "/v1/job":
                self.send_json(self.new_job(claims, data))
            elif route == "/v1/job/cancel":
                self.service.jobs.cancel(str(data.get("id", "")))
                self.send_json({"ok": True})
            elif route == "/v1/job/forget":
                self.service.jobs.forget(None if data.get("all") is True else str(data.get("id", "")))
                self.send_json({"ok": True})
            elif route == "/v1/logins":
                self.admin_client()
                sites = self.service.logins.save(data.get("text"))
                log("info", "logins saved", sites=",".join(sites), user=claims["user"])
                self.send_json({"ok": True, "sites": sites})
            elif route == "/v1/logins/delete":
                self.admin_client()
                self.service.logins.delete(data.get("site"))
                log("info", "logins deleted", site=data.get("site"), user=claims["user"])
                self.send_json({"ok": True})
            else:
                raise Refused(404, "unknown address")
        except Refused as e:
            self.refuse(e)
        except FileNotFoundError:
            self.refuse(Refused(404, "no such file or folder"))
        except FileExistsError:
            self.refuse(Refused(409, "a file or folder of that name exists already"))
        except OSError as e:
            log("error", "file system", cause=str(e))
            if e.errno == 18:  # EXDEV
                self.refuse(Refused(409, "files can only be moved inside one vault"))
            else:
                self.refuse(Refused(500, "the vault folder refused: " + (e.strerror or "error")))

    def operation(self, claims, data):
        op = data.get("op")
        store = self.service.store
        path = self.allowed(claims, str(data.get("path", "")), admin=True)
        if path.count("/") < 2 and op != "mkdir":
            raise Refused(403, "the folder of a vault itself cannot be changed here")
        if op in ("rename", "move", "remove", "trash") and busy(self.service, path):
            raise Refused(409, "still uploading to the cloud")
        user = claims["user"]
        if op == "mkdir":
            name = data.get("name")
            if not valid_name(name) or path == "/":
                raise Refused(400, "invalid name")
            target = store.real(path)
            os.mkdir(os.path.join(target, name))
            result = posixpath.join(path, name)
        elif op == "rename":
            name = data.get("name")
            if not valid_name(name) or in_trash(path):
                raise Refused(400, "invalid name")
            src = store.real(path)
            dst = os.path.join(os.path.dirname(src), name)
            if os.path.lexists(dst) and os.path.normcase(dst) != os.path.normcase(src):
                raise FileExistsError
            os.rename(src, dst)
            result = posixpath.join(posixpath.dirname(path), name)
        elif op == "move":
            to = self.allowed(claims, str(data.get("to", "")), admin=True)
            if vault_of(to) != vault_of(path):
                raise Refused(409, "files can only be moved inside one vault")
            if in_trash(to) or in_trash(path) or covers(path, to):
                raise Refused(400, "cannot move there")
            src, folder = store.real(path), store.real(to)
            if not os.path.isdir(folder):
                raise Refused(404, "no such folder")
            dst = os.path.join(folder, os.path.basename(src))
            if os.path.lexists(dst):
                raise FileExistsError
            os.rename(src, dst)
            result = posixpath.join(to, posixpath.basename(path))
        elif op == "trash":
            if in_trash(path):
                raise Refused(400, "already in the trash")
            result = trash(store, path)
        elif op == "remove":
            remove(store, path)
            result = ""
        elif op == "restore":
            result = restore(store, path)
        elif op == "delete":
            parts = [p for p in path.split("/") if p]
            if len(parts) != 3 or parts[1] != TRASH:
                raise Refused(400, "only entries in the trash can be deleted for good")
            shutil.rmtree(store.real(path))
            try:
                os.remove(store.real(path) + ".json")
            except FileNotFoundError:
                pass
            result = ""
        else:
            raise Refused(400, "unknown operation")
        log("info", "changed", op=op, path=path, result=result, user=user)
        return {"ok": True, "path": result}

    def new_job(self, claims, data):
        kind = data.get("kind")
        path = self.allowed(claims, str(data.get("path", "")), admin=True)
        if in_trash(path):
            raise Refused(400, "restore the file first")
        params = {"trash_original": bool(data.get("trash_original")), "delete_original": bool(data.get("delete_original"))}
        if kind == "fetch":
            # path is the folder the video goes to, inside a vault.
            if path == "/" or not os.path.isdir(self.service.store.real(path)):
                raise Refused(400, "choose a folder in a vault")
            name = data.get("name") or ""
            if name and not valid_name(name):
                raise Refused(400, "invalid name")
            params = {"url": public_url(data.get("url")), "name": name}
        elif kind == "cut":
            segments = data.get("segments")
            if not isinstance(segments, list) or not 1 <= len(segments) <= 100:
                raise Refused(400, "invalid segments")
            clean = []
            for seg in segments:
                if not (isinstance(seg, list) and len(seg) == 2 and all(isinstance(x, (int, float)) for x in seg)):
                    raise Refused(400, "invalid segments")
                a, b = float(seg[0]), float(seg[1])
                if a < 0 or b - a < 0.1:
                    raise Refused(400, "invalid segments")
                clean.append([a, b])
            params["segments"] = clean
            params["join"] = bool(data.get("join", True))
            fmt = data.get("format")
            if fmt not in (None, "", "mkv", "mp4"):
                raise Refused(400, "invalid format")
            params["format"] = fmt or None
        elif kind != "remux":
            raise Refused(400, "unknown job")
        job = self.service.jobs.add(Job(kind, path, claims["user"], params))
        log("info", "job queued", job=kind, path=path, user=claims["user"])
        return {"ok": True, "job": job.view()}

    def do_PUT(self):
        try:
            if self.route() != "/v1/upload":
                raise Refused(404, "unknown address")
            claims = self.auth(need_admin=True)
            path = self.allowed(claims, self.param("path", ""), admin=True)
            name = posixpath.basename(path)
            if path.count("/") < 2 or not valid_name(name) or in_trash(path):
                raise Refused(400, "invalid name")
            try:
                offset = int(self.param("offset", "0"))
            except ValueError:
                raise Refused(400, "invalid offset")
            length = int(self.headers.get("Content-Length") or 0)
            if length < 0 or length > MAX_UPLOAD_PART:
                raise Refused(413, "part too large")
            store = self.service.store
            folder = store.real(posixpath.dirname(path))
            if not os.path.isdir(folder):
                raise Refused(404, "no such folder")
            partial = os.path.join(folder, f".{name}.upload")
            if offset == 0:
                if os.path.lexists(os.path.join(folder, name)):
                    raise FileExistsError
                mode = "wb"
            else:
                if not os.path.isfile(partial) or os.path.getsize(partial) != offset:
                    have = os.path.getsize(partial) if os.path.isfile(partial) else 0
                    self.send_json({"error": "offset does not match", "have": have}, 409)
                    return
                mode = "ab"
            with open(partial, mode) as f:
                left = length
                while left > 0:
                    block = self.rfile.read(min(CHUNK, left))
                    if not block:
                        raise Refused(400, "upload cut off")
                    f.write(block)
                    left -= len(block)
            result = ""
            if self.param("done") == "1":
                target = os.path.join(folder, name)
                if os.path.lexists(target):
                    raise FileExistsError
                os.rename(partial, target)
                result = path
                log("info", "uploaded", path=path, size=offset + length, user=claims["user"])
            self.send_json({"ok": True, "have": offset + length, "path": result})
        except Refused as e:
            self.refuse(e)
        except FileExistsError:
            self.refuse(Refused(409, "a file of that name exists already"))
        except OSError as e:
            log("error", "file system", cause=str(e))
            self.refuse(Refused(500, "the vault folder refused: " + (e.strerror or "error")))


def serve(args):
    opts = dict(zip(args[::2], args[1::2]))
    root, addr, config, work = opts["--root"], opts["--addr"], opts["--config"], opts["--work"]
    host, port = addr.rsplit(":", 1)
    global FETCH_LOCAL
    FETCH_LOCAL = opts.get("--allow-local-fetch") == "yes"
    Handler.service = Service(root, config, work, opts.get("--logins", ""),
                              opts.get("--vaults", "/etc/cryptbridge/vaults"), opts.get("--rc", "/run/cryptbridge"))
    os.makedirs(work, mode=0o700, exist_ok=True)
    for name in os.listdir(work):  # leftovers of jobs cut off by a restart
        shutil.rmtree(os.path.join(work, name), ignore_errors=True)

    def janitor():
        while True:
            purge_trash(Handler.service.store)
            time.sleep(6 * 3600)

    threading.Thread(target=janitor, daemon=True).start()
    server = ThreadingHTTPServer((host, int(port)), Handler)
    server.daemon_threads = True
    # Stop at once: a running ffmpeg job ends with the service anyway.
    signal.signal(signal.SIGTERM, lambda *_: os._exit(0))
    log("info", "listening", addr=addr, root=root, players=len(Handler.service.clients()))
    server.serve_forever()


def main(argv):
    if len(argv) >= 2 and argv[1] == "serve":
        serve(argv[2:])
    else:
        print("usage: player.py serve --root DIR --addr HOST:PORT --config FILE --work DIR [--logins DIR]", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
PYTHON_PLAYER
}

# ==========================================================================
# Firewall and fail2ban
# ==========================================================================

# Ports through which the admin reaches the server: they must stay open, or
# switching the firewall on locks the admin out.
admin_ports() {
	local ports=() port line
	[[ -n "${CB_SSH_PORT:-}" ]] && ports+=("$CB_SSH_PORT")
	# SSH by socket activation (Ubuntu 22.10 and later): the socket belongs to
	# systemd, not to sshd. One line per address, e.g. "[::]:19079 (Stream)".
	while read -r line; do
		[[ "$line" =~ :([0-9]+)\ \(Stream\) ]] && ports+=("${BASH_REMATCH[1]}")
	done < <(systemctl show ssh.socket -p Listen --value 2>/dev/null || true)
	# Classic sshd, xrdp (remote desktop) and VNC servers, by process name.
	while read -r line; do
		[[ "$line" =~ :([0-9]+)[[:space:]].*\"(sshd|xrdp|Xvnc|x11vnc)\" ]] && ports+=("${BASH_REMATCH[1]}")
	done < <(ss -Htlnp 2>/dev/null || true)
	printf '%s\n' "${ports[@]}" | sort -un
}

setup_firewall() {
	step "Firewall (ufw)"
	local ports port status
	mapfile -t ports < <(admin_ports)
	status="$(ufw status 2>/dev/null | head -n1 || true)"
	info "Ports that will be opened: 80 and 443 (HTTPS for your video player)."
	# Allowed first, whatever happens below: ufw keeps rules while it is off
	# and applies them once it is switched on, also later by hand. Allowing
	# them only after switching it on left them closed when the firewall was
	# left off here and switched on afterwards.
	ufw allow 80/tcp comment "CryptBridge HTTPS certificate" >>"$LOG_FILE"
	ufw allow 443/tcp comment "CryptBridge WebDAV for video players" >>"$LOG_FILE"
	if [[ "$status" == *"active"* && "$status" != *"inactive"* ]]; then
		ok "Firewall active"
		return
	fi
	info "ufw is not active yet. Before switching it on, these ports for your own access stay open:"
	if ((${#ports[@]} == 0)); then
		warn "No SSH or remote desktop port found. Switching on the firewall could lock you out."
		if confirm "Skip the firewall (recommended in this case)?" y; then
			info "Firewall left off. Ports 80 and 443 are allowed already for when it is switched on."
			return
		fi
	fi
	for port in "${ports[@]}"; do info "  $port/tcp"; done
	confirm "Switch on the firewall with these rules?" y || {
		warn "Firewall left off. Ports 80 and 443 are allowed already for when it is switched on."
		return
	}
	for port in "${ports[@]}"; do ufw allow "$port/tcp" comment "admin access (CryptBridge setup)" >>"$LOG_FILE"; done
	ufw --force enable >>"$LOG_FILE"
	ok "Firewall active"
}

setup_fail2ban() {
	step "Protection against password guessing (fail2ban)"
	write_fail2ban_filter
	cat >"$F2B_JAIL" <<EOF
$MARKER
[cryptbridge-webdav]
enabled  = true
port     = http,https
filter   = cryptbridge-webdav
backend  = systemd
maxretry = 8
findtime = 10m
bantime  = 1h
EOF
	systemctl enable fail2ban >>"$LOG_FILE" 2>&1
	systemctl reload-or-restart fail2ban >>"$LOG_FILE" 2>&1 || die "fail2ban did not accept the new rules. Details: journalctl -u fail2ban"
	ok "8 wrong passwords within 10 minutes block an address for 1 hour"
}

# write_fail2ban_filter — what fail2ban counts in Caddy's access log.
write_fail2ban_filter() {
	cat >"$F2B_FILTER" <<'EOF'
# Managed by CryptBridge
# Counts failed logins in Caddy's access log (systemd journal):
# - WebDAV: answer 401 although the client DID send a password. Requests
#   without a password (the usual first request of a WebDAV client) do not
#   count, so a video player never bans itself.
# - Web players (/.player/): answer 401, a forged or unknown token. An
#   expired token is answered with 403 and does not count.
[Definition]
failregex = ^.*"remote_ip":"<HOST>".*"Authorization":\[.*"status":401\b
            ^.*"remote_ip":"<HOST>".*"uri":"/\.player/.*"status":401\b
journalmatch = _SYSTEMD_UNIT=caddy.service
EOF
}

# ==========================================================================
# Desktop
# ==========================================================================

setup_desktop() {
	step "Desktop"
	local desktop uid
	desktop="$(runuser -u "$CB_USER" -- xdg-user-dir DESKTOP 2>/dev/null || true)"
	uid="$(id -u "$CB_USER")"
	if [[ -z "$desktop" || "$desktop" == "$CB_HOME" ]]; then
		desktop="$CB_HOME/Desktop"
	fi
	install -d -m 0755 -o "$CB_USER" -g "$CB_GROUP" "$desktop"

	write_launcher "$desktop/cryptbridge-vault.desktop" "CryptBridge Vault" \
		"Your encrypted vaults, one folder each" "xdg-open $CB_MOUNT_DIR" "drive-harddisk-encrypted" false
	write_launcher "$desktop/cryptbridge.desktop" "CryptBridge" \
		"Status, vaults, streaming settings and restart of CryptBridge" "$SELF_INSTALLED menu" "security-high" true

	# XFCE runs a desktop launcher without asking only if it is marked as
	# trusted with the SHA-256 of its content (XFCE 4.18 and later).
	local bus="/run/user/$uid/bus" file
	if [[ -S "$bus" ]] && command -v gio >/dev/null; then
		for file in "$desktop/cryptbridge-vault.desktop" "$desktop/cryptbridge.desktop"; do
			runuser -u "$CB_USER" -- env DBUS_SESSION_BUS_ADDRESS="unix:path=$bus" \
				gio set -t string "$file" metadata::xfce-exe-checksum "$(sha256sum "$file" | cut -c1-64)" >>"$LOG_FILE" 2>&1 || true
		done
	else
		info "Not signed in to the desktop right now: XFCE will ask once whether to trust the new icons."
	fi

	# Bookmark in the file manager's side bar.
	local bookmarks="$CB_HOME/.config/gtk-3.0/bookmarks"
	install -d -m 0755 -o "$CB_USER" -g "$CB_GROUP" "$(dirname "$bookmarks")"
	if ! grep -qs "file://$CB_MOUNT_DIR " "$bookmarks"; then
		echo "file://$CB_MOUNT_DIR CryptBridge" >>"$bookmarks"
		chown "$CB_USER:$CB_GROUP" "$bookmarks"
	fi

	# Thumbnails of films would download part of every film whenever a folder
	# is opened: exclude the vault from the video thumbnailers.
	exclude_from_thumbnails
	ok "Icons on the desktop, bookmark in the file manager"
	setup_tray
}

# has_desktop — whether this server has a graphical desktop (XFCE over
# remote desktop, say): it lists the sessions one can sign in to.
has_desktop() {
	compgen -G "$ROOT/usr/share/xsessions/*.desktop" >/dev/null ||
		compgen -G "$ROOT/usr/share/wayland-sessions/*.desktop" >/dev/null
}

# tray_autostart — the autostart file of the tray icon in the desktop user's
# home: the desktop starts the icon in every session of the user, on the
# screen, over Sunshine/Moonlight and over remote desktop.
tray_autostart() { printf '%s/.config/autostart/%s' "$CB_HOME" "$TRAY_AUTOSTART_NAME"; }

# setup_tray — writes the tray icon and starts it with the desktop. Someone
# who switched it off in the desktop's own autostart settings (they write
# "Hidden=true" into the file) keeps it switched off. The icon starts at once
# in every desktop session of the user that runs now.
setup_tray() {
	if ! has_desktop; then
		info "No desktop on this server: no tray icon (the traffic view is in the menu: cryptbridge traffic)."
		return 0
	fi
	install -d -m 0755 "$(dirname "$TRAY_FILE")"
	write_tray_program >"$TRAY_FILE.new"
	chmod 0755 "$TRAY_FILE.new"
	mv -f "$TRAY_FILE.new" "$TRAY_FILE"
	local autostart
	autostart="$(tray_autostart)"
	if grep -qsx 'Hidden=true' "$autostart"; then
		info "Tray icon: switched off in the desktop's autostart settings, it stays off."
		return 0
	fi
	install -d -m 0755 -o "$CB_USER" -g "$CB_GROUP" "$CB_HOME/.config" "$(dirname "$autostart")"
	cat >"$autostart" <<EOF
[Desktop Entry]
Type=Application
Name=CryptBridge tray icon
Comment=What goes up to and down from the clouds
Exec=/usr/bin/python3 $TRAY_FILE
Icon=network-transmit-receive
Terminal=false
X-GNOME-Autostart-enabled=true
EOF
	chown "$CB_USER:$CB_GROUP" "$autostart"
	chmod 0644 "$autostart"
	start_tray_in_sessions
	ok "Tray icon: starts with the desktop, shows what goes up and down"
}

# stop_tray — ends the tray icons of the desktop user, in all sessions.
stop_tray() {
	pkill -u "$CB_USER" -f "$TRAY_FILE" >/dev/null 2>&1 || return 0
	sleep 1 # the old icon lets go of its session
}

# start_tray_in_sessions — (re)starts the tray icon in every desktop session
# of the desktop user that runs now, so that an update shows at once: one
# panel per session, whose environment says where its screen is.
start_tray_in_sessions() {
	stop_tray
	local pid environ name value display xauthority bus runtime
	for pid in $(pgrep -u "$CB_USER" -x xfce4-panel 2>/dev/null || true); do
		environ="/proc/$pid/environ"
		[[ -r "$environ" ]] || continue
		display="" xauthority="" bus="" runtime=""
		while IFS='=' read -r -d '' name value; do
			case "$name" in
			DISPLAY) display="$value" ;;
			XAUTHORITY) xauthority="$value" ;;
			DBUS_SESSION_BUS_ADDRESS) bus="$value" ;;
			XDG_RUNTIME_DIR) runtime="$value" ;;
			esac
		done <"$environ"
		[[ -n "$display" ]] || continue
		runuser -u "$CB_USER" -- env HOME="$CB_HOME" DISPLAY="$display" XAUTHORITY="$xauthority" \
			DBUS_SESSION_BUS_ADDRESS="$bus" XDG_RUNTIME_DIR="$runtime" \
			setsid -f /usr/bin/python3 "$TRAY_FILE" >/dev/null 2>&1 </dev/null || true
	done
}

# start_tray — "cryptbridge tray": starts the icon in this desktop session.
start_tray() {
	[[ -f "$TRAY_FILE" ]] || die "The tray icon is not installed yet. Run the setup once:  sudo cryptbridge setup"
	[[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]] || die "No desktop here: start it in a terminal of the desktop, or use:  cryptbridge traffic"
	setsid -f /usr/bin/python3 "$TRAY_FILE" >/dev/null 2>&1 </dev/null
	ok "Tray icon started (once per desktop session; it also starts with the desktop)."
}

# write_tray_program — the tray icon, a Python program for GTK 3. It only
# shows what "cryptbridge traffic --json" reports.
write_tray_program() {
	cat <<'PYTHON_TRAY'
#!/usr/bin/env python3
# CryptBridge (https://github.com/burnersen/CryptBridge)
# Copyright (C) 2026 burnersen
# SPDX-License-Identifier: GPL-3.0-only
#
# CryptBridge tray icon for the Linux desktop: what goes up to the clouds and
# what comes down, at a glance. Written by the setup (setup.sh) and started
# with the desktop (autostart), in every session of the desktop user: on the
# screen itself, over Sunshine/Moonlight and over remote desktop alike.
#
# It only shows what "cryptbridge traffic --json" reports, every two
# seconds, and changes nothing. The icon: an arrow up (green while files go
# up, amber while files wait for it) and an arrow down (blue while files come
# down); a red dot when a vault does not run. Hovering shows the speeds, a
# click opens the details, the right mouse button a menu.
#
#   python3 tray.py               the tray icon
#   python3 tray.py --summary     reads traffic JSON on stdin, prints the tooltip (tests)

import json
import os
import shutil
import subprocess
import sys
import time

# The tests point it elsewhere; it runs as the user anyway.
COMMAND = os.environ.get("CRYPTBRIDGE_COMMAND", "/usr/local/sbin/cryptbridge")
SETTINGS = "/etc/cryptbridge/settings"
REFRESH_SECONDS = 2
REMOTE = "cbvault:"
DONE_SHOWN = 3

UP_COLOUR = (0.18, 0.63, 0.29)  # green: files go up
WAIT_COLOUR = (0.90, 0.60, 0.10)  # amber: files wait for their upload
DOWN_COLOUR = (0.20, 0.47, 0.85)  # blue: files come down
IDLE_COLOUR = (0.55, 0.55, 0.55)  # grey: nothing moves
ALERT_COLOUR = (0.85, 0.20, 0.18)  # red: a vault does not run


# --- what the numbers say (no GTK needed, so the tests can run anywhere) ----


def size(n):
    n = float(n or 0)
    for limit, unit in ((1e12, "TB"), (1e9, "GB"), (1e6, "MB")):
        if n >= limit:
            return "%.1f %s" % (n / limit, unit)
    if n >= 1e3:
        return "%d kB" % (n // 1e3)
    return "%d B" % n


def rate(n):
    return size(n) + "/s"


def files(n):
    return "1 file" if n == 1 else "%d files" % n


def uploads(vault):
    return [t for t in vault.get("stats", {}).get("transferring") or [] if t.get("dstFs") == REMOTE]


def downloads(vault):
    return [
        t
        for t in vault.get("stats", {}).get("transferring") or []
        if t.get("srcFs") == REMOTE and t.get("dstFs") != REMOTE
    ]


def speed(transfers):
    return sum(t.get("speed") or 0 for t in transfers)


def waiting(vault):
    """Files waiting for their upload, besides those on their way."""
    if vault.get("state") != "running":
        return int(vault.get("waiting") or 0)
    cache = vault.get("vfs", {}).get("diskCache") or {}
    more = (cache.get("uploadsQueued") or 0) + (cache.get("uploadsInProgress") or 0) - len(uploads(vault))
    return max(more, 0)


def finished(vault):
    done = [t for t in vault.get("finished", {}).get("transferred") or [] if t.get("what") != "checking"]
    return list(reversed(done))[:DONE_SHOWN]


def totals(vaults):
    running = [v for v in vaults if v.get("state") == "running"]
    return {
        "up": speed([t for v in running for t in uploads(v)]),
        "down": speed([t for v in running for t in downloads(v)]),
        "uploads": sum(len(uploads(v)) for v in running),
        "downloads": sum(len(downloads(v)) for v in running),
        "waiting": sum(waiting(v) for v in vaults),
        "problems": [v["name"] for v in vaults if v.get("state") in ("failed", "silent", "denied")],
    }


def state_text(vault):
    return {
        "off": "switched off",
        "failed": "not running",
        "noview": "running, without the traffic view yet: run sudo cryptbridge setup once",
        "silent": "running, but it did not answer just now",
        "denied": "only the desktop user and root may see this",
    }.get(vault.get("state"), "")


def summary(vaults):
    """The tooltip of the icon."""
    if vaults is None:
        return "CryptBridge\nThe traffic cannot be read right now."
    if not vaults:
        return "CryptBridge\nNo vault on this server yet."
    t = totals(vaults)
    up = "↑ %s" % rate(t["up"])
    if t["uploads"]:
        up += ", %s on the way" % files(t["uploads"])
    if t["waiting"]:
        up += ", %d waiting" % t["waiting"]
    down = "↓ %s" % rate(t["down"])
    if t["downloads"]:
        down += ", %s on the way" % files(t["downloads"])
    lines = ["CryptBridge", up, down]
    for name in t["problems"]:
        lines.append("! %s: not running" % name)
    return "\n".join(lines)


def icon_state(vaults):
    """(up colour, down colour, alert) for the icon."""
    if vaults is None:
        return IDLE_COLOUR, IDLE_COLOUR, True
    t = totals(vaults)
    if t["uploads"]:
        up = UP_COLOUR
    elif t["waiting"]:
        up = WAIT_COLOUR
    else:
        up = IDLE_COLOUR
    down = DOWN_COLOUR if t["downloads"] else IDLE_COLOUR
    return up, down, bool(t["problems"])


def clock(stamp):
    """"2026-12-04T11:37:48.72Z" in local time, "11:37"."""
    import datetime

    try:
        when = datetime.datetime.fromisoformat((stamp or "").split(".")[0].replace("Z", "") + "+00:00")
        return when.astimezone().strftime("%H:%M")
    except ValueError:
        return ""


def read_traffic():
    """What "cryptbridge traffic --json" reports, or None."""
    try:
        out = subprocess.run(
            [COMMAND, "traffic", "--json"], capture_output=True, text=True, timeout=20, stdin=subprocess.DEVNULL
        )
        if out.returncode != 0:
            return None
        return json.loads(out.stdout or "[]")
    except (OSError, ValueError, subprocess.SubprocessError):
        return None


# --- the tray icon -----------------------------------------------------------


def only_one():
    """One icon per desktop session: the screen and a remote desktop have a
    display each, and each gets its icon once, however often it is started."""
    import fcntl

    # Not from the environment: a start by hand and one by the desktop may
    # see different ones. ":10" and ":10.0" are the same screen.
    folder = "/run/user/%d" % os.getuid()
    if not os.path.isdir(folder):
        folder = "/tmp"
    display = os.environ.get("DISPLAY") or os.environ.get("WAYLAND_DISPLAY") or ""
    display = display.rsplit(".", 1)[0] if display.rsplit(".", 1)[-1].isdigit() and "." in display else display
    display = display.replace("/", "_")
    lock = open(os.path.join(folder, "cryptbridge-tray-%d%s.lock" % (os.getuid(), display)), "w")
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        sys.exit(0)  # already there
    return lock  # held as long as the icon runs


def run_tray():
    import threading
    import warnings

    import gi

    gi.require_version("Gtk", "3.0")
    gi.require_version("Gdk", "3.0")
    import cairo
    from gi.repository import Gdk, GLib, Gtk

    # Gtk.StatusIcon is deprecated in GTK 3 but the one tray icon that the
    # XFCE panel shows with a tooltip and a left click of its own.
    warnings.filterwarnings("ignore", category=DeprecationWarning)

    css = Gtk.CssProvider()
    css.load_from_data(
        b"""
        .cb-card { padding: 14px 16px; }
        .cb-title { font-weight: bold; font-size: 115%; }
        .cb-vault { font-weight: bold; margin-top: 8px; }
        .cb-muted { opacity: 0.7; }
        .cb-up { color: #2ea14a; font-weight: bold; }
        .cb-down { color: #3378d9; font-weight: bold; }
        .cb-alert { color: #d9332e; }
        progressbar.cb-up progress { background-color: #2ea14a; border-color: #2ea14a; }
        progressbar.cb-down progress { background-color: #3378d9; border-color: #3378d9; }
        progressbar trough, progressbar progress { min-height: 4px; }
        """
    )
    Gtk.StyleContext.add_provider_for_screen(
        Gdk.Screen.get_default(), css, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
    )

    def draw_icon(px, up_colour, down_colour, alert):
        surface = cairo.ImageSurface(cairo.FORMAT_ARGB32, px, px)
        cr = cairo.Context(surface)
        cr.scale(px / 24.0, px / 24.0)
        # Arrow up on the left, arrow down on the right.
        for x, colour, pointing_up in ((7, up_colour, True), (17, down_colour, False)):
            cr.set_source_rgb(*colour)
            tip, base = (2.5, 21.5) if pointing_up else (21.5, 2.5)
            head = 9.5 if pointing_up else 14.5
            cr.move_to(x, tip)
            cr.line_to(x + 5.5, head)
            cr.line_to(x + 2.2, head)
            cr.line_to(x + 2.2, base)
            cr.line_to(x - 2.2, base)
            cr.line_to(x - 2.2, head)
            cr.line_to(x - 5.5, head)
            cr.close_path()
            cr.fill()
        if alert:
            cr.set_source_rgb(1, 1, 1)
            cr.arc(19, 19, 5, 0, 6.2832)
            cr.fill()
            cr.set_source_rgb(*ALERT_COLOUR)
            cr.arc(19, 19, 4, 0, 6.2832)
            cr.fill()
        return Gdk.pixbuf_get_from_surface(surface, 0, 0, px, px)

    def label(text, *classes, xalign=0.0, ellipsize=False, width=None):
        widget = Gtk.Label(label=text, xalign=xalign)
        for name in classes:
            widget.get_style_context().add_class(name)
        if ellipsize:
            from gi.repository import Pango

            widget.set_ellipsize(Pango.EllipsizeMode.MIDDLE)
            widget.set_hexpand(True)
        if width:
            widget.set_width_chars(width)
        return widget

    class Tray:
        def __init__(self):
            self.vaults = []
            self.busy = False
            self.size = 22
            self.icon = Gtk.StatusIcon()
            self.icon.set_title("CryptBridge")
            self.icon.set_name("cryptbridge-tray")
            self.icon.connect("activate", lambda _: self.toggle())
            self.icon.connect("popup-menu", self.menu)
            self.icon.connect("size-changed", self.resized)
            self.window = None
            self.closed_at = 0.0
            self.show()
            self.refresh()
            GLib.timeout_add_seconds(REFRESH_SECONDS, self.refresh)

        # Reading runs in a thread of its own: the panel must never wait.
        def refresh(self):
            if not self.busy:
                self.busy = True
                threading.Thread(target=self.read, daemon=True).start()
            return True

        def read(self):
            vaults = read_traffic()
            GLib.idle_add(self.update, vaults)

        def update(self, vaults):
            self.busy = False
            self.vaults = vaults
            self.show()
            if self.window is not None:
                self.fill_window()
            return False

        def resized(self, _icon, px):
            self.size = max(int(px), 16)
            self.show()
            return True

        def show(self):
            self.icon.set_from_pixbuf(draw_icon(self.size, *icon_state(self.vaults)))
            self.icon.set_tooltip_text(summary(self.vaults))

        # --- the details window, opened with a click on the icon ---------
        def toggle(self):
            if self.window is not None:
                self.close()
                return
            # A click on the icon first takes the focus from the open window,
            # which closes it: that click must not open it again at once.
            if time.monotonic() - self.closed_at < 0.4:
                return
            self.window = Gtk.Window(title="CryptBridge: traffic")
            self.window.set_decorated(False)
            self.window.set_resizable(False)
            self.window.set_skip_taskbar_hint(True)
            self.window.set_skip_pager_hint(True)
            self.window.set_keep_above(True)
            self.window.set_type_hint(Gdk.WindowTypeHint.DIALOG)
            self.window.connect("focus-out-event", lambda *_: self.close())
            self.window.connect("key-press-event", self.key)
            frame = Gtk.Frame()
            self.window.add(frame)
            self.box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=4)
            self.box.get_style_context().add_class("cb-card")
            self.box.set_size_request(440, -1)
            frame.add(self.box)
            self.fill_window()
            self.window.show_all()
            self.place()
            self.window.present()

        def key(self, _window, event):
            if event.keyval == Gdk.KEY_Escape:
                self.close()

        def close(self):
            if self.window is not None:
                window, self.window = self.window, None
                window.destroy()
                self.closed_at = time.monotonic()
            return False

        def place(self):
            """Next to the icon, inside the screen."""
            ok, screen, area, _orientation = self.icon.get_geometry()
            width, height = self.window.get_size()
            display = Gdk.Display.get_default()
            if ok:
                monitor = display.get_monitor_at_point(area.x, area.y)
            else:
                monitor = display.get_primary_monitor() or display.get_monitor(0)
            work = monitor.get_workarea()
            if not ok:
                area = Gdk.Rectangle()
                area.x, area.y = work.x + work.width, work.y
                area.width = area.height = 0
            x = min(max(area.x + area.width - width, work.x), work.x + work.width - width)
            if area.y + area.height + height <= work.y + work.height:
                y = area.y + area.height + 4  # panel at the top
            else:
                y = area.y - height - 4  # panel at the bottom
            self.window.move(x, max(y, work.y))

        def fill_window(self):
            for child in self.box.get_children():
                child.destroy()
            add = self.box.pack_start
            head = Gtk.Box(spacing=8)
            head.pack_start(label("CryptBridge: traffic with the clouds", "cb-title"), True, True, 0)
            close = Gtk.Button(label="×")
            close.set_relief(Gtk.ReliefStyle.NONE)
            close.set_tooltip_text("Close (Esc)")
            close.connect("clicked", lambda _: self.close())
            head.pack_end(close, False, False, 0)
            add(head, False, False, 0)
            if self.vaults is None:
                add(label("The traffic cannot be read right now.", "cb-alert"), False, False, 0)
            elif not self.vaults:
                add(label("No vault on this server yet.", "cb-muted"), False, False, 0)
            else:
                t = totals(self.vaults)
                line = Gtk.Box(spacing=16)
                line.pack_start(label("↑ up  %s" % rate(t["up"]), "cb-up"), False, False, 0)
                line.pack_start(label("↓ down  %s" % rate(t["down"]), "cb-down"), False, False, 0)
                add(line, False, False, 0)
                for vault in self.vaults:
                    self.fill_vault(vault)
            add(Gtk.Separator(), False, False, 6)
            foot = Gtk.Box(spacing=8)
            terminal = Gtk.Button(label="Full view in a terminal")
            terminal.connect("clicked", lambda _: (self.close(), open_terminal()))
            folder = Gtk.Button(label="Open the vaults")
            folder.connect("clicked", lambda _: (self.close(), open_folder()))
            foot.pack_end(terminal, False, False, 0)
            foot.pack_end(folder, False, False, 0)
            add(foot, False, False, 0)
            self.box.show_all()
            if self.window is not None:
                self.window.resize(1, 1)  # shrink to what it shows now

        def fill_vault(self, vault):
            add = self.box.pack_start
            add(label("%s (%s)" % (vault.get("name", "?"), vault.get("cloud", "?")), "cb-vault"), False, False, 0)
            text = state_text(vault)
            if text:
                alert = vault.get("state") in ("failed", "silent", "denied")
                add(label(text, "cb-alert" if alert else "cb-muted"), False, False, 0)
            if vault.get("state") != "running":
                if waiting(vault):
                    add(label("↑ %s waiting for the upload" % files(waiting(vault)), "cb-muted"), False, False, 0)
                return
            up, down, more = uploads(vault), downloads(vault), waiting(vault)
            if not up and not down and not more:
                add(label("Nothing goes up or down right now.", "cb-muted"), False, False, 0)
            if up or more:
                text = "↑ Uploading  %s   %s" % (rate(speed(up)), files(len(up)))
                if more:
                    text += ", %d more waiting" % more
                add(label(text, "cb-up"), False, False, 0)
                for t in up:
                    self.fill_transfer(t, "cb-up")
            if down:
                add(label("↓ Downloading  %s   %s" % (rate(speed(down)), files(len(down))), "cb-down"), False, False, 0)
                for t in down:
                    self.fill_transfer(t, "cb-down")
            cache = vault.get("vfs", {}).get("diskCache") or {}
            if cache.get("outOfSpace"):
                add(label("The cache is full: uploads wait until there is room.", "cb-alert"), False, False, 0)
            done = finished(vault)
            if done:
                add(label("Done lately", "cb-muted"), False, False, 2)
                for t in done:
                    row = Gtk.Box(spacing=8)
                    failed = bool(t.get("error"))
                    arrow = "✗" if failed else ("↑" if t.get("dstFs") == REMOTE else "↓")
                    style = "cb-alert" if failed else ("cb-up" if arrow == "↑" else "cb-down")
                    row.pack_start(label(arrow, style), False, False, 0)
                    row.pack_start(label(clock(t.get("completed_at")), "cb-muted"), False, False, 0)
                    row.pack_start(label(t.get("name", ""), ellipsize=True), True, True, 0)
                    info = "failed" if failed else size(t.get("size") or t.get("bytes"))
                    row.pack_start(label(info, "cb-muted", xalign=1.0), False, False, 0)
                    if failed:
                        row.set_tooltip_text(t.get("error"))
                    add(row, False, False, 0)
            if not vault.get("stats", {}).get("bytes"):
                return
            add(
                label(
                    "Since the vault started: %s moved in %s"
                    % (size(vault.get("stats", {}).get("bytes")), files(vault.get("stats", {}).get("transfers") or 0)),
                    "cb-muted",
                ),
                False,
                False,
                2,
            )

        def fill_transfer(self, t, style):
            row = Gtk.Box(spacing=8)
            row.pack_start(label(t.get("name", ""), ellipsize=True), True, True, 0)
            row.pack_start(
                label("%s of %s   %s" % (size(t.get("bytes")), size(t.get("size")), rate(t.get("speed"))), "cb-muted"),
                False,
                False,
                0,
            )
            bar = Gtk.ProgressBar()
            bar.set_fraction(min(max((t.get("percentage") or 0) / 100.0, 0.0), 1.0))
            bar.get_style_context().add_class(style)
            column = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=2)
            column.set_margin_start(18)
            column.pack_start(row, False, False, 0)
            column.pack_start(bar, False, False, 0)
            self.box.pack_start(column, False, False, 1)

        # --- the menu of the right mouse button ----------------------------
        def menu(self, icon, button, when):
            menu = Gtk.Menu()
            for text, action in (
                ("Show the traffic", self.toggle),
                ("Full view in a terminal", open_terminal),
                ("Open the vaults", open_folder),
                (None, None),
                ("Hide this icon until the next sign-in", Gtk.main_quit),
            ):
                if text is None:
                    menu.append(Gtk.SeparatorMenuItem())
                    continue
                item = Gtk.MenuItem(label=text)
                item.connect("activate", lambda _item, action=action: action())
                menu.append(item)
            menu.show_all()
            menu.popup(None, None, Gtk.StatusIcon.position_menu, icon, button, when)
            self.popup = menu  # kept, or it would be gone at once

    def open_terminal():
        for terminal in ("exo-open", "x-terminal-emulator", "xfce4-terminal", "gnome-terminal", "xterm"):
            path = shutil.which(terminal)
            if not path:
                continue
            if terminal == "exo-open":
                args = [path, "--launch", "TerminalEmulator", COMMAND, "traffic"]
            elif terminal == "gnome-terminal":
                args = [path, "--", COMMAND, "traffic"]
            else:
                args = [path, "-e", "%s traffic" % COMMAND]
            subprocess.Popen(args, start_new_session=True, stdin=subprocess.DEVNULL)
            return

    def open_folder():
        # The settings file is written for bash (values quoted with %q), so
        # bash reads it back.
        folder = subprocess.run(
            ["bash", "-c", '. "$1" 2>/dev/null; printf %s "${CB_MOUNT_DIR:-}"', "bash", SETTINGS],
            capture_output=True,
            text=True,
        ).stdout or os.path.expanduser("~/CryptBridge")
        subprocess.Popen(["xdg-open", folder], start_new_session=True, stdin=subprocess.DEVNULL)

    Tray()
    Gtk.main()


def main():
    if "--summary" in sys.argv[1:]:
        print(summary(json.load(sys.stdin)))
        return
    if not os.environ.get("DISPLAY") and not os.environ.get("WAYLAND_DISPLAY"):
        sys.exit("cryptbridge tray: no desktop here (DISPLAY is not set)")
    global LOCK
    LOCK = only_one()  # held open as long as the icon runs
    run_tray()


if __name__ == "__main__":
    main()
PYTHON_TRAY
}

# write_launcher FILE NAME COMMENT EXEC ICON TERMINAL
write_launcher() {
	cat >"$1" <<EOF
[Desktop Entry]
Version=1.0
Type=Application
Name=$2
Comment=$3
Exec=$4
Icon=$5
Terminal=$6
Categories=Utility;
EOF
	chown "$CB_USER:$CB_GROUP" "$1"
	chmod 0755 "$1"
}

exclude_from_thumbnails() {
	local system_rc="/etc/xdg/tumbler/tumbler.rc" user_rc="$CB_HOME/.config/tumbler/tumbler.rc"
	[[ -r "$system_rc" ]] || return 0
	install -d -m 0755 -o "$CB_USER" -g "$CB_GROUP" "$(dirname "$user_rc")"
	[[ -f "$user_rc" ]] || install -m 0644 -o "$CB_USER" -g "$CB_GROUP" "$system_rc" "$user_rc"
	# In the video sections, add the vault folder to "Excludes=" once.
	awk -v dir="$CB_MOUNT_DIR" '
		/^\[/ { video = ($0 == "[FfmpegThumbnailer]" || $0 == "[GstThumbnailer]") }
		video && /^Excludes=/ && index($0, dir) == 0 {
			sub(/^Excludes=/, "Excludes=" dir ";")
		}
		{ print }
	' "$user_rc" >"$user_rc.new"
	mv "$user_rc.new" "$user_rc"
	chown "$CB_USER:$CB_GROUP" "$user_rc"
}

install_self() {
	local self
	self="$(readlink -f "$0")"
	# Running as "cryptbridge setup" already: nothing to copy.
	[[ "$self" == "$SELF_INSTALLED" ]] && return 0
	install -m 0755 "$self" "$SELF_INSTALLED"
}

# ==========================================================================
# Traffic: what goes up to and down from the clouds
# ==========================================================================

# rc_socket — the control connection of the selected vault's mount.
rc_socket() { printf '%s/%s/rc.sock' "$RC_RUN_DIR" "$CB_VAULT_ID"; }

# ask_mount METHOD — asks the mount of the selected vault over its control
# connection; prints rclone's answer (JSON). Fails if the mount has none (it
# was started by CryptBridge 0.14 or older) or does not answer in time.
ask_mount() {
	local socket
	socket="$(rc_socket)"
	[[ -S "$socket" ]] || return 1
	curl -fsS --max-time 3 --unix-socket "$socket" -X POST \
		-H 'Content-Type: application/json' -d '{}' "http://cryptbridge/$1" 2>/dev/null
}

# vault_traffic — one line of JSON about the selected vault: its name, cloud
# and state, and for a running one what rclone says it moves. The state
# "noview" is a mount without a control connection, "silent" one that does
# not answer right now, "denied" one whose connection the user running this
# may not use (only the desktop user and root may).
vault_traffic() {
	local state stats='{}' vfs='{}' finished='{}' waiting=0
	state="$(vault_state)"
	if [[ "$state" == "running" ]]; then
		if [[ -e "$RC_RUN_DIR/$CB_VAULT_ID" && ! -x "$RC_RUN_DIR/$CB_VAULT_ID" ]]; then
			state="denied"
		elif [[ ! -S "$(rc_socket)" ]]; then
			state="noview"
		elif ! stats="$(ask_mount core/stats)" || ! vfs="$(ask_mount vfs/stats)" ||
			! finished="$(ask_mount core/transferred)"; then
			state="silent" stats='{}' vfs='{}' finished='{}'
		fi
	fi
	if [[ "$state" != "running" ]]; then
		waiting="$(pending_uploads "$CB_VAULT_ID" 2>/dev/null || echo 0)"
	fi
	jq -cn --arg name "$CB_VAULT_NAME" --arg cloud "$(service_title)" --arg state "$state" \
		--argjson waiting "${waiting:-0}" --argjson stats "$stats" --argjson vfs "$vfs" \
		--argjson finished "$finished" '$ARGS.named'
}

# traffic_data — vault_traffic of every vault, as one JSON list.
traffic_data() {
	local id
	for id in $(vault_ids); do
		select_vault "$id"
		vault_traffic
	done | jq -cs .
}

# format_traffic summary|full [WIDTH] — turns traffic_data (stdin) into
# text: "summary" is one line for the status (nothing while nothing moves),
# "full" the whole live view. A transfer is an upload if it goes to the
# vault (dstFs "cbvault:"), a download if it comes from it (srcFs
# "cbvault:"); rclone names the files with their real names.
format_traffic() {
	jq -r --arg mode "$1" --argjson width "${2:-80}" --arg remote "$VAULT_REMOTE:" \
		--argjson shown "$TRAFFIC_DONE_SHOWN" --arg user "${CB_USER:-}" '
	def one: (. * 10 | round) as $t | "\($t / 10 | floor).\($t % 10)";
	def size:
		if . >= 1e12 then "\(. / 1e12 | one) TB"
		elif . >= 1e9 then "\(. / 1e9 | one) GB"
		elif . >= 1e6 then "\(. / 1e6 | one) MB"
		elif . >= 1e3 then "\(. / 1e3 | floor) kB"
		else "\(. | floor) B" end;
	def rate: "\(size)/s";
	def spaces($n): if $n > 0 then [range($n)] | map(" ") | add else "" end;
	def rpad($n): tostring | if length > $n then .[0:$n - 1] + "…" else . + spaces($n - length) end;
	def lpad($n): tostring | spaces($n - length) + .;
	def files($n): if $n == 1 then "1 file" else "\($n) files" end;
	def up: [(.stats.transferring // [])[] | select(.dstFs == $remote)];
	def down: [(.stats.transferring // [])[] | select(.srcFs == $remote and .dstFs != $remote)];
	def speed: map(.speed // 0) | add // 0;
	def waiting: if .state == "running"
		then ((.vfs.diskCache.uploadsQueued // 0) + (.vfs.diskCache.uploadsInProgress // 0) - (up | length)) | if . < 0 then 0 else . end
		else .waiting end;
	def clock: (.completed_at // "") | sub("\\.[0-9]+"; "") | (try (fromdateiso8601 | strflocaltime("%H:%M")) catch "     ");
	($width - 50 | if . < 16 then 16 else . end) as $namew
	| def transfer($arrow):
		"      \($arrow) \(.name | rpad($namew)) \(.percentage // 0 | lpad(3)) %  \(.bytes // 0 | size | lpad(8)) of \(.size // 0 | size | lpad(8))  \(.speed // 0 | rate | lpad(10))";
	def direction($arrow; $word; $list; $more):
		if ($list | length) > 0 or $more > 0 then
			"  \($arrow) \($word | rpad(13)) \($list | speed | rate | lpad(10))   \($list | length | files(.))"
			+ (if $more > 0 then ", \($more) more waiting" else "" end),
			($list[] | transfer($arrow))
		else empty end;
	def vault:
		"\(.name) (\(.cloud))",
		(if .state == "off" then "  switched off"
		 elif .state == "failed" then "  not running"
		 elif .state == "noview" then "  running, but without the traffic view yet: run the setup once to get it (sudo cryptbridge setup)"
		 elif .state == "silent" then "  running, but it did not answer just now (busy?): the next update tries again"
		 elif .state == "denied" then "  only \(if $user == "" then "the desktop user" else $user end) and root may see this: sudo cryptbridge traffic"
		 else empty end),
		(if .state != "running" then
			(if .waiting > 0 then "  ↑ \(files(.waiting)) waiting for the upload" else empty end)
		 else
			(up as $up | down as $down | waiting as $more
			| if ($up | length) == 0 and ($down | length) == 0 and $more == 0 then "  nothing goes up or down right now"
			  else direction("↑"; "Uploading"; $up; $more), direction("↓"; "Downloading"; $down; 0) end),
			(if (.vfs.diskCache.outOfSpace // false) then "  ! the cache is full: uploads wait until there is room" else empty end),
			(if (.vfs.diskCache.erroredFiles // 0) > 0 then "  ! \(files(.vfs.diskCache.erroredFiles)) could not be saved in the cache" else empty end),
			([(.finished.transferred // [])[] | select(.what != "checking")] | reverse | .[0:$shown]) as $done
			| (if ($done | length) > 0 then
				"  Done lately (newest first):",
				($done[] | (if .error != "" then "✗" elif .dstFs == $remote then "↑" else "↓" end) as $a
					| "      \($a) \(clock)  \(.name | rpad($namew + 13)) \(.size // .bytes // 0 | size | lpad(8))"
					  + (if .error != "" then "  failed: \(.error)" else "" end))
			  else empty end),
			(if (.stats.bytes // 0) > 0 or (.stats.errors // 0) > 0 then
				"  Since the vault started: \(.stats.bytes // 0 | size) moved in \(.stats.transfers // 0 | files(.))"
				+ (if (.stats.errors // 0) > 0 then ", \(.stats.errors) errors (see the log)" else "" end)
			 else empty end)
		 end),
		"";
	(map(select(.state == "running") | up | speed) | add // 0) as $upspeed
	| (map(select(.state == "running") | down | speed) | add // 0) as $downspeed
	| (map(select(.state == "running") | up | length) | add // 0) as $uploads
	| (map(select(.state == "running") | down | length) | add // 0) as $downloads
	| (map(waiting) | add // 0) as $waiting
	| if $mode == "summary" then
		if $uploads + $downloads + $waiting == 0 then empty
		else "Traffic now: ↑ \($upspeed | rate)"
			+ (if $uploads > 0 then ", \(files($uploads)) on the way" else "" end)
			+ (if $waiting > 0 then ", \($waiting) waiting" else "" end)
			+ "   ↓ \($downspeed | rate)"
			+ (if $downloads > 0 then ", \(files($downloads)) on the way" else "" end)
			+ "   (details: menu 5)"
		end
	  else
		"In total now:  ↑ up \($upspeed | rate)   ↓ down \($downspeed | rate)",
		"",
		(.[] | vault)
	  end'
}

# show_traffic [--once|--json] — what goes up to and down from the clouds,
# live: the speed, the files on their way with their progress, the files
# waiting for the upload and the latest finished ones. Refreshed until a key
# is pressed; printed once with --once or when the output is no terminal.
# --json prints traffic_data once, for the tray icon.
show_traffic() {
	load_settings
	if [[ "${1:-}" == "--json" ]]; then
		traffic_data
		return 0
	fi
	if [[ -z "$(vault_ids)" ]]; then
		show_vaults
		return 0
	fi
	local width=80 text _
	if [[ "${1:-}" == "--once" || ! -t 1 ]]; then
		traffic_data | format_traffic full "$width" || warn "Could not read the traffic of the vaults."
		return 0
	fi
	# No blinking: the screen is cleared once, then every update writes over
	# the old one, line by line, and only clears what is left of it. The
	# cursor is hidden meanwhile, and shown again however the view ends.
	trap 'printf "\e[?25h\n"; exit 130' INT TERM
	printf '\e[?25l\e[H\e[2J'
	while true; do
		width="$(tput cols 2>/dev/null || echo 80)"
		text="$(traffic_data | format_traffic full "$width")" || text="Could not read the traffic of the vaults."
		text="$(printf '%sCryptBridge: traffic with the clouds%s   %s\n\n%s\n\n    Updates every %s seconds. Press any key to go back.' \
			"$BOLD" "$RESET" "$(date +%H:%M:%S)" "$text" "$TRAFFIC_REFRESH")"
		# "\e[K" ends every line: it clears the rest of the old, longer line.
		printf '\e[H%s\e[K\e[J' "${text//$'\n'/$'\e[K\n'}"
		if read -r -s -n 1 -t "$TRAFFIC_REFRESH" _ <"$TTY"; then
			trap - INT TERM
			printf '\e[?25h\n'
			return 0
		fi
	done
}

# ==========================================================================
# Summary, status, menu, uninstall
# ==========================================================================

show_streaming_settings() {
	load_settings
	printf '\n%sStreaming settings%s (for any video player that opens WebDAV shares)\n' "$BOLD" "$RESET"
	printf '    Protocol:  WebDAV (HTTPS)\n'
	printf '    Address:   %s\n' "${CB_ADDRESS:-?}"
	printf '    Port:      443\n'
	printf '    Path:      /   (every vault is a folder there)\n'
	printf '    User:      %s\n' "${CB_WEBDAV_USER:-?}"
	printf '    Password:  the streaming password you chose during setup\n'
	printf '    Infuse (Apple TV / iPhone): Settings -> Shares -> Add share -> WebDAV.\n'
	printf '    Tip for Infuse: Settings -> Playback/Streaming -> Buffer: "Generous".\n'
	if [[ "$CB_STREAMING" == "off" ]]; then
		warn "Streaming is switched off at the moment. Switch it on in the menu (cryptbridge) or with:  sudo cryptbridge streaming on"
	fi
}

show_status() {
	load_settings
	local unit state
	printf '\n%sCryptBridge %s%s\n' "$BOLD" "$CRYPTBRIDGE_VERSION" "$RESET"
	show_vaults
	local units=(rclone-webdav caddy fail2ban)
	[[ "$CB_PLAYER" != "on" ]] || units+=(cryptbridge-player)
	for unit in "${units[@]}"; do
		if [[ "$unit" == "caddy" && "$CB_STREAMING" == "off" ]]; then
			info "caddy: switched off (streaming is off, ports 80 and 443 are free)"
			continue
		fi
		state="$(systemctl is-active "$unit" 2>/dev/null || true)"
		if [[ "$state" == "active" ]]; then ok "$unit: running"; else warn "$unit: $state"; fi
	done
	info "Folder of the vaults: ${CB_MOUNT_DIR:-?}"
	# What moves right now, in one line; nothing while all is quiet, and
	# never an error: the status must show even if rclone does not answer.
	local traffic
	traffic="$(traffic_data 2>/dev/null | format_traffic summary 2>/dev/null || true)"
	[[ -z "$traffic" ]] || info "$traffic"
}

# show_vaults — one line per vault: its name, cloud, state and check code.
show_vaults() {
	local ids id
	ids="$(vault_ids)"
	if [[ -z "$ids" ]]; then
		if [[ -f "$OLD_MOUNT_UNIT" ]]; then
			warn "This server still has the one vault of CryptBridge 0.8. Run the setup once to update it:  sudo bash setup.sh"
		else
			warn "No vault on this server yet. Add one with:  sudo cryptbridge vault add"
		fi
		return 0
	fi
	for id in $ids; do
		select_vault "$id"
		case "$(vault_state)" in
		running) ok "$CB_VAULT_NAME ($(service_title)): running, check code $CB_FINGERPRINT" ;;
		off) printf '  - %s (%s): switched off\n' "$CB_VAULT_NAME" "$(service_title)" ;;
		*) warn "$CB_VAULT_NAME ($(service_title)): not running. See: journalctl -u $(vault_unit)" ;;
		esac
	done
}

# vault_state — "off" (switched off), "running" (mounted) or "failed" for
# the selected vault.
vault_state() {
	if [[ "$CB_VAULT_STATE" == "off" ]]; then
		echo off
	elif [[ "$(systemctl is-active "$(vault_unit)" 2>/dev/null || true)" == "active" ]] && is_mounted "$(vault_dir)"; then
		echo running
	else
		echo failed
	fi
}

restart_services() {
	load_settings
	local units=() id
	for id in $(vault_ids); do
		select_vault "$id"
		if [[ "$CB_VAULT_STATE" == "on" ]]; then
			units+=("$(vault_unit)")
		fi
	done
	units+=(rclone-webdav.service)
	[[ "$CB_PLAYER" != "on" ]] || units+=(cryptbridge-player.service)
	# Switched off, Caddy stays off: it would take ports 80 and 443 back.
	[[ "$CB_STREAMING" == "off" ]] || units+=(caddy.service)
	systemctl restart "${units[@]}"
	ok "Restarted"
}

# switch_streaming on|off — Caddy alone holds ports 80 and 443 for the video
# players. Switched off, the ports are free for another web server (a test
# website, say) while the vault folder keeps working. The choice is kept in
# the settings, so it lasts through a reboot, "restart" and a new setup run.
# A web server on the ports is paused for streaming and started again when
# streaming is switched off (see pause_web_server).
switch_streaming() {
	local wanted="$1"
	require_root streaming "$wanted"
	[[ -r "$SETTINGS_FILE" ]] || die "CryptBridge is not set up yet. Run:  sudo cryptbridge setup"
	load_settings
	if [[ "$wanted" == "off" ]]; then
		systemctl disable --now caddy >>"$LOG_FILE" 2>&1 || die "Could not stop Caddy. See: journalctl -u caddy"
		CB_STREAMING="off"
		save_settings
		ok "Streaming switched off: ports 80 and 443 are free, e.g. for a website."
		resume_web_servers ask
		info "The vault folder keeps working. Switch streaming on again in the menu or with:  sudo cryptbridge streaming on"
		return
	fi
	# Without the setup's Caddyfile, Caddy would serve its own start page.
	grep -qs "^$MARKER" "$CADDYFILE" || die "HTTPS has not been set up yet. Free ports 80 and 443, then run:  sudo cryptbridge setup"
	if ! offer_to_pause_web_servers; then
		# Pausing a web server is no use while another program keeps the ports.
		resume_web_servers now
		die "Streaming stays off until ports 80 and 443 are free."
	fi
	if ! systemctl enable --now caddy >>"$LOG_FILE" 2>&1; then
		give_ports_back
		die "Caddy did not start. See: journalctl -u caddy"
	fi
	CB_STREAMING="on"
	save_settings
	ok "Streaming switched on: https://$CB_ADDRESS"
}

menu() {
	local choice streaming_item next_streaming
	while true; do
		show_status
		if [[ "$CB_STREAMING" == "off" ]]; then
			streaming_item="Switch streaming on" next_streaming="on"
		else
			streaming_item="Switch streaming off (frees ports 80 and 443, e.g. for a website)" next_streaming="off"
		fi
		printf '\n'
		info "1) Streaming settings"
		info "2) $streaming_item"
		info "3) Vaults: add, switch on/off, delete"
		info "4) Restart CryptBridge"
		info "5) Traffic: what goes up to and down from the clouds, live"
		info "6) Recent log of the vaults"
		info "7) Run the setup again (change settings)"
		info "8) Uninstall"
		info "9) Web players: your vaults in the browser (vault-player)"
		info "0) Close"
		ask choice "Choice" "0"
		case "$choice" in
		1) show_streaming_settings ;;
		# "|| true": a refusal (a port in use) is explained already and must
		# not end the menu.
		2) sudo "$SELF_INSTALLED" streaming "$next_streaming" || true ;;
		3)
			vaults_menu
			continue
			;;
		4) sudo "$SELF_INSTALLED" restart ;;
		5)
			# Live until a key is pressed, so no "Press Enter" after it.
			show_traffic
			continue
			;;
		6) journalctl -u "${VAULT_UNIT_PREFIX}*" -u rclone-webdav -u cryptbridge-player -n 40 --no-pager || sudo journalctl -u "${VAULT_UNIT_PREFIX}*" -u rclone-webdav -u cryptbridge-player -n 40 --no-pager ;;
		7) sudo "$SELF_INSTALLED" setup ;;
		8) sudo "$SELF_INSTALLED" uninstall ;;
		9) player_menu ;;
		0 | "") return ;;
		esac
		press_enter
	done
}

# vaults_menu — the list of vaults; choosing one offers what can be done
# with it. Every action runs as a command of its own (with sudo), so a
# refusal ends that command, not the menu.
vaults_menu() {
	local choice ids i
	while true; do
		mapfile -t ids < <(vault_ids)
		printf '\n%sVaults%s (one folder each in %s)\n' "$BOLD" "$RESET" "${CB_MOUNT_DIR:-?}"
		for i in "${!ids[@]}"; do
			select_vault "${ids[i]}"
			info "$((i + 1))) $CB_VAULT_NAME ($(service_title)): $(vault_state_text)"
		done
		info "a) Add a vault (paste a transfer block from the Windows program)"
		info "0) Back"
		ask choice "Choice" "0"
		case "$choice" in
		0 | "") return ;;
		a | A)
			sudo "$SELF_INSTALLED" vault add || true
			press_enter
			;;
		*)
			if [[ "$choice" =~ ^[1-9][0-9]*$ ]] && ((choice <= ${#ids[@]})); then
				select_vault "${ids[choice - 1]}"
				vault_menu
			else
				warn "Please choose a number from the list, a or 0."
			fi
			;;
		esac
	done
}

# vault_menu — what can be done with the selected vault.
vault_menu() {
	local choice switch_item next_state
	if [[ "$CB_VAULT_STATE" == "off" ]]; then
		switch_item="Switch on" next_state="on"
	else
		switch_item="Switch off (video players and the file manager no longer show it)" next_state="off"
	fi
	printf '\n%s%s%s (%s, check code %s)\n' "$BOLD" "$CB_VAULT_NAME" "$RESET" "$(service_title)" "$CB_FINGERPRINT"
	info "1) $switch_item"
	info "2) Delete from this server (your files in the cloud stay)"
	info "0) Back"
	ask choice "Choice" "0"
	case "$choice" in
	1)
		sudo "$SELF_INSTALLED" vault "$next_state" "$CB_VAULT_NAME" || true
		press_enter
		;;
	2)
		sudo "$SELF_INSTALLED" vault delete "$CB_VAULT_NAME" || true
		press_enter
		;;
	esac
}

# vault_state_text — the state of the selected vault in words.
vault_state_text() {
	case "$(vault_state)" in
	running) echo "running" ;;
	off) echo "switched off" ;;
	*) echo "not running" ;;
	esac
}

press_enter() {
	read -r -p "    Press Enter …" _ <"$TTY"
}

uninstall() {
	require_root uninstall
	load_settings
	step "Uninstall CryptBridge"
	info "Your files in the cloud are NOT touched."
	confirm "Remove the CryptBridge services from this server?" n || exit 0
	systemctl disable --now rclone-webdav.service cryptbridge-player.service >>"$LOG_FILE" 2>&1 || true
	remove_player_tools
	local id
	for id in $(vault_ids); do
		select_vault "$id"
		systemctl disable --now "$(vault_unit)" >>"$LOG_FILE" 2>&1 || true
		rm -f "$UNIT_DIR/$(vault_unit)"
		rmdir "$(vault_dir)" 2>/dev/null || true # empty once unmounted
	done
	# The one vault of CryptBridge 0.8, if the setup never updated it.
	systemctl disable --now rclone-mount.service >>"$LOG_FILE" 2>&1 || true
	rm -f "$OLD_MOUNT_UNIT" "$WEBDAV_UNIT" "$PLAYER_UNIT" "$F2B_FILTER" "$F2B_JAIL"
	systemctl daemon-reload
	systemctl reload-or-restart fail2ban >>"$LOG_FILE" 2>&1 || true
	if [[ -f "$CADDYFILE.before-cryptbridge" ]]; then
		mv "$CADDYFILE.before-cryptbridge" "$CADDYFILE"
		systemctl reload-or-restart caddy >>"$LOG_FILE" 2>&1 || true
	elif grep -qs "^$MARKER" "$CADDYFILE"; then
		systemctl disable --now caddy >>"$LOG_FILE" 2>&1 || true
	fi
	resume_web_servers ask
	# A website on the ports needs them open for its visitors.
	local close_ports=y
	if [[ -n "$(web_port_users)" ]]; then
		info "Another web server uses ports 80 and 443 (a website, say): keep them open for it."
		close_ports=n
	fi
	if confirm "Close ports 80 and 443 in the firewall?" "$close_ports"; then
		ufw delete allow 80/tcp >>"$LOG_FILE" 2>&1 || true
		ufw delete allow 443/tcp >>"$LOG_FILE" 2>&1 || true
	fi
	if [[ -n "${CB_HOME:-}" || -n "${CB_USER:-}" ]]; then
		local home
		home="$(getent passwd "${CB_USER:-}" | cut -d: -f6 || true)"
		rm -f "$home"/*/cryptbridge-vault.desktop "$home"/*/cryptbridge.desktop "$home/.config/autostart/$TRAY_AUTOSTART_NAME"
		[[ -z "${CB_USER:-}" ]] || stop_tray
	fi
	if confirm "Delete the cloud sign-in and the vault keys on this server ($CONF_DIR)?" n; then
		rm -rf "$CONF_DIR"
	fi
	if confirm "Delete the cache ($CACHE_DIR)? Files not yet uploaded would be lost." n; then
		rm -rf "$CACHE_DIR"
	fi
	if [[ -d "$WEB_DIR" ]] && confirm "Delete the web player on this server with its accounts ($WEB_DIR)?" n; then
		rm -rf "$WEB_DIR"
	fi
	rm -f "$SELF_INSTALLED" "$TRAY_FILE" "$PLAYER_FILE"
	rm -rf "$PLAYER_WORK_DIR" "$PLAYER_LOGINS_DIR" # the logins are worth nothing without the player, and secret
	rmdir "$(dirname "$TRAY_FILE")" 2>/dev/null || true
	ok "CryptBridge removed"
}

summary() {
	printf '\n%s%s CryptBridge is ready %s\n' "$BOLD" "$GREEN" "$RESET"
	info "Your vaults, one folder each in $CB_MOUNT_DIR (on the desktop: 'CryptBridge Vault'):"
	show_vaults
	info "The check code of each vault must be the same as in the Windows program."
	show_streaming_settings
	if ((HTTPS_POSSIBLE == 0)); then
		printf '\n'
		warn "No HTTPS yet: port 80 or 443 is in use by another program, so these settings do not work yet."
		warn "Free the ports, then run:  sudo cryptbridge setup"
	elif ((ADDRESS_IS_IP)); then
		printf '\n'
		warn "With an IP address, only players that ignore certificates connect. A name from duckdns.org fixes that:"
		warn "point it to this server, then run:  sudo cryptbridge setup"
	fi
	printf '\n'
	info "Later: run 'cryptbridge' (or the 'CryptBridge' icon) for status, vaults, restart and settings."
	info "Another vault: create its transfer block in the Windows program, then run:  sudo cryptbridge vault add"
	info "Moving to a new server: run this setup there, then point your host name to the new server."
}

# ==========================================================================
# Main
# ==========================================================================

setup() {
	require_root setup
	install -d -m 0750 "$(dirname "$LOG_FILE")"
	: >>"$LOG_FILE"
	printf '%sCryptBridge setup %s%s\n' "$BOLD" "$CRYPTBRIDGE_VERSION" "$RESET"
	info "Log file: $LOG_FILE"
	load_settings
	check_system
	check_web_ports
	choose_user
	install_packages
	install_rclone
	update_single_vault
	choose_vaults
	choose_cache
	choose_webdav_account
	choose_address
	install_self # the vault services call it before they mount (preflight)
	write_units
	start_services
	setup_firewall
	check_https
	setup_fail2ban
	setup_desktop
	save_settings
	summary
}

# default_command — what runs without a command: the installed "cryptbridge"
# opens the menu, as the texts and the desktop icon promise; the downloaded
# setup.sh sets up (also when it is run again to update a server).
default_command() {
	if [[ "$(readlink -f "$0" 2>/dev/null || true)" == "$SELF_INSTALLED" ]]; then
		echo menu
	else
		echo setup
	fi
}

main() {
	case "${1:-$(default_command)}" in
	setup) setup ;;
	menu) menu ;;
	status) show_status ;;
	traffic) show_traffic "${2:-}" ;;
	tray) start_tray ;;
	streaming)
		case "${2:-}" in
		"") show_streaming_settings ;;
		on | off) switch_streaming "$2" ;;
		*) die "Unknown choice '$2'. Use: cryptbridge streaming (shows the settings), or: sudo cryptbridge streaming on|off" ;;
		esac
		;;
	infuse) show_streaming_settings ;; # the name of "streaming" up to CryptBridge 0.5
	vault)
		case "${2:-}" in
		"" | list) list_vaults ;;
		add) vault_add ;;
		on | off) switch_vault "$2" "${3:-}" ;;
		delete) delete_vault "${3:-}" ;;
		*) die "Unknown choice '$2'. Use: cryptbridge vault (lists them), or: sudo cryptbridge vault add | on NAME | off NAME | delete NAME" ;;
		esac
		;;
	player) player_command "${2:-}" "${3:-}" "${4:-}" ;;
	restart)
		require_root restart
		restart_services
		;;
	uninstall) uninstall ;;
	preflight) preflight "${2:-}" ;;
	version) echo "$CRYPTBRIDGE_VERSION" ;;
	*) die "Unknown command '$1'. Use: setup, menu, status, traffic, tray, vault [add|on|off|delete], streaming [on|off], player [add|code|remove|admin|on|off|web], restart, uninstall, version" ;;
	esac
}

# Run only when executed, not when the tests read the functions in.
# (When bash reads the script from a pipe, BASH_SOURCE is empty: run too.)
if [[ "${BASH_SOURCE[0]:-$0}" == "$0" ]]; then
	main "$@"
fi
