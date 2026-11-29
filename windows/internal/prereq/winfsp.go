// CryptBridge (https://github.com/burnersen/CryptBridge)
// Copyright (C) 2026 burnersen
// SPDX-License-Identifier: GPL-3.0-only

package prereq

import (
	"context"
	"fmt"
	"os"
	"path/filepath"
)

// WinFsp: the tested version, a stable release (never a beta, whose tags end
// in "B1", "B2" ...), from https://github.com/winfsp/winfsp/releases.
// CryptBridge can download its installer for the user; the file counts only
// if it has exactly this SHA-256, whichever server it came from.
// windows/release-assets.ps1 reads the three values from here for the backup
// copy every release keeps.
const (
	WinFspTag       = "v2.2"
	WinFspInstaller = "winfsp-2.2.26323.msi"
	winFspSHA256    = "36ce01f9eedbbe6842b7fb4bedc79d7d4f71983e8aceb6877b46a07b331c7e19"
)

// winFspSources lists where the installer is downloaded from, in this
// order: WinFsp's own release on GitHub (where its official download page
// links to), then the unchanged copy kept with CryptBridge's own release
// (only a released version has one).
func winFspSources(cryptBridgeVersion string) []string {
	urls := []string{
		fmt.Sprintf("https://github.com/winfsp/winfsp/releases/download/%s/%s", WinFspTag, WinFspInstaller),
	}
	if releaseVersion.MatchString(cryptBridgeVersion) {
		urls = append(urls, fmt.Sprintf("https://github.com/burnersen/CryptBridge/releases/download/v%s/%s",
			cryptBridgeVersion, WinFspInstaller))
	}
	return urls
}

// DownloadWinFsp fetches the WinFsp installer into dir, checks it against
// the checksum built into CryptBridge and returns its path. Nothing is kept
// if no server delivers a file with the right checksum. Installing it is
// the caller's next step (StartWinFspInstaller): Windows asks the user for
// permission there.
func DownloadWinFsp(ctx context.Context, dir, cryptBridgeVersion string, progress Progress) (string, error) {
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return "", err
	}
	target := filepath.Join(dir, WinFspInstaller)
	if sum, err := fileSHA256(target); err == nil && sum == winFspSHA256 {
		return target, nil // left from an earlier try, and intact
	}
	part := target + ".part"
	defer os.Remove(part)
	if err := fetchVerified(ctx, "WinFsp "+WinFspTag, winFspSources(cryptBridgeVersion), part, winFspSHA256, progress); err != nil {
		return "", err
	}
	_ = os.Remove(target)
	if err := os.Rename(part, target); err != nil {
		return "", fmt.Errorf("keep the WinFsp installer: %w", err)
	}
	return target, nil
}

// VerifyWinFspInstaller makes sure the file at path is exactly the pinned
// installer, right before it is started.
func VerifyWinFspInstaller(path string) error {
	sum, err := fileSHA256(path)
	if err != nil {
		return fmt.Errorf("the WinFsp installer cannot be read: %v", err)
	}
	if sum != winFspSHA256 {
		return fmt.Errorf("%s is not the WinFsp installer CryptBridge downloaded (its checksum differs)", path)
	}
	return nil
}
