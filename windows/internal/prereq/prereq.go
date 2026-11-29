// CryptBridge (https://github.com/burnersen/CryptBridge)
// Copyright (C) 2026 burnersen
// SPDX-License-Identifier: GPL-3.0-only

// Package prereq finds the two programs CryptBridge depends on: rclone
// (does the work) and WinFsp (lets Windows show a drive letter).
package prereq

import (
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"runtime"
	"strings"
)

// RcloneVersion is the one rclone CryptBridge uses: everything is tested
// with exactly this version. linux/setup.sh pins the same one
// (pin_test.go checks that).
const RcloneVersion = "1.76.0"

// rcloneZipSHA256 holds the SHA-256 of rclone's official ZIP files of
// RcloneVersion, taken from rclone's PGP-signed SHA256SUMS list. A download
// counts only if it matches, whichever server it came from.
var rcloneZipSHA256 = map[string]string{
	"windows-amd64": "8b4fd2737ade4e70c057ef4a49deb7cffe94b0fb9d7587c189d149823f21a1dc",
	"windows-arm64": "c406c8a69a5a408e50624aa990fbb0a6266b3a4e83782a94de3cb96f50f86f10",
}

// rcloneExeSHA256 holds the SHA-256 of the rclone.exe inside those ZIP
// files. CryptBridge starts an rclone.exe only if it is exactly this file:
// rclone gets the sign-ins and the vault keys, so a file that merely is
// called rclone.exe (in the download folder, on the PATH) must never run.
// windows/release-assets.ps1 checks the values against the ZIP files with
// every release.
var rcloneExeSHA256 = map[string]string{
	"windows-amd64": "acd80683e23151e93bbe0d6ffa74d26e542ec510332f630beecb9944f8d1a623",
	"windows-arm64": "666b57912d75ecc67b38960c4e28448e94b61d7977f5f709e25c0c7a3c6d7fcd",
}

// WinFspDownloadURL is the official download page of WinFsp.
const WinFspDownloadURL = "https://winfsp.dev/rel/"

// ErrRcloneNotFound means no usable rclone.exe was found.
var ErrRcloneNotFound = errors.New("rclone was not found")

// ErrRcloneOutdated means CryptBridge's own folder holds another rclone
// than RcloneVersion (or one that does not start). CryptBridge put it
// there, so it replaces it instead of using an rclone from elsewhere: the
// firewall rule of the LAN access names exactly this path.
var ErrRcloneOutdated = errors.New("CryptBridge's own rclone is not the version it needs")

// Rclone describes a usable rclone.exe.
type Rclone struct {
	Path    string `json:"path"`
	Version string `json:"version"`
}

// FindRclone looks for rclone.exe in CryptBridge's own folder for
// downloaded tools, next to CryptBridge.exe, and on the PATH, in this order.
// Only the official rclone.exe of RcloneVersion counts, recognised by its
// checksum before it is started (see VerifyRclone); no other file is ever
// run. An rclone.exe in the own folder always wins: if it is another file,
// the answer is ErrRcloneOutdated.
func FindRclone(binDir string) (Rclone, error) {
	own := filepath.Join(binDir, "rclone.exe")
	if _, err := os.Stat(own); err == nil {
		if err := VerifyRclone(own); err != nil {
			return Rclone{}, fmt.Errorf("%w: %v", ErrRcloneOutdated, err)
		}
		version, err := ReadRcloneVersion(own)
		if err != nil {
			return Rclone{}, fmt.Errorf("%w: %s does not start", ErrRcloneOutdated, own)
		}
		if version != RcloneVersion {
			return Rclone{}, fmt.Errorf("%w: %s is rclone %s", ErrRcloneOutdated, own, version)
		}
		return Rclone{Path: own, Version: version}, nil
	}

	var candidates []string
	if self, err := os.Executable(); err == nil {
		candidates = append(candidates, filepath.Join(filepath.Dir(self), "rclone.exe"))
	}
	if onPath, err := exec.LookPath("rclone"); err == nil {
		candidates = append(candidates, onPath)
	}

	var others []string
	for _, path := range candidates {
		if _, err := os.Stat(path); err != nil {
			continue
		}
		if err := VerifyRclone(path); err != nil {
			others = append(others, path)
			continue
		}
		version, err := ReadRcloneVersion(path)
		if err != nil || version != RcloneVersion {
			others = append(others, path)
			continue
		}
		return Rclone{Path: path, Version: version}, nil
	}
	if len(others) > 0 {
		return Rclone{}, fmt.Errorf("%w: %s is not the official rclone %s, so CryptBridge does not use it",
			ErrRcloneNotFound, strings.Join(others, ", "), RcloneVersion)
	}
	return Rclone{}, ErrRcloneNotFound
}

// VerifyRclone makes sure the file at path is exactly the official
// rclone.exe of RcloneVersion for this PC, by its SHA-256. It reads the
// file and never starts it. CryptBridge calls it before every start of
// rclone, so a file swapped in later is not run either.
func VerifyRclone(path string) error {
	want, ok := rcloneExeSHA256["windows-"+runtime.GOARCH]
	if !ok {
		return fmt.Errorf("CryptBridge has no rclone for this kind of processor (%s); it knows amd64 and arm64", runtime.GOARCH)
	}
	got, err := fileSHA256(path)
	if err != nil {
		return fmt.Errorf("%s cannot be read: %v", path, err)
	}
	if got != want {
		return fmt.Errorf("%s is not the rclone %s CryptBridge is tested with (its checksum differs)", path, RcloneVersion)
	}
	return nil
}

// fileSHA256 returns the SHA-256 of a file as lower-case hex.
func fileSHA256(path string) (string, error) {
	file, err := os.Open(path)
	if err != nil {
		return "", err
	}
	defer file.Close()
	hash := sha256.New()
	if _, err := io.Copy(hash, file); err != nil {
		return "", err
	}
	return hex.EncodeToString(hash.Sum(nil)), nil
}

// versionLine matches the first line of "rclone version", e.g. "rclone v1.75.1".
var versionLine = regexp.MustCompile(`rclone v(\d+\.\d+\.\d+)`)

// ReadRcloneVersion runs "rclone version" without a console window and
// returns the version, e.g. "1.75.2".
func ReadRcloneVersion(path string) (string, error) {
	cmd := exec.Command(path, "version")
	cmd.SysProcAttr = hiddenWindow()
	out, err := cmd.Output()
	if err != nil {
		return "", err
	}
	match := versionLine.FindStringSubmatch(string(out))
	if match == nil {
		return "", fmt.Errorf("unexpected version output of %s", path)
	}
	return match[1], nil
}
