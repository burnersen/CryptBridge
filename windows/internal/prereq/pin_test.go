// CryptBridge (https://github.com/burnersen/CryptBridge)
// Copyright (C) 2026 burnersen
// SPDX-License-Identifier: GPL-3.0-only

package prereq

import (
	"os"
	"regexp"
	"runtime"
	"testing"
)

// The Windows program and the Linux server must use the same rclone: a
// vault is tested with one version only.
func TestLinuxSetupPinsTheSameRclone(t *testing.T) {
	script, err := os.ReadFile("../../../linux/setup.sh")
	if err != nil {
		t.Fatal(err)
	}
	match := regexp.MustCompile(`(?m)^readonly RCLONE_VERSION="([^"]*)"`).FindSubmatch(script)
	if match == nil {
		t.Fatal(`linux/setup.sh has no line readonly RCLONE_VERSION="..."`)
	}
	if got := string(match[1]); got != RcloneVersion {
		t.Fatalf("linux/setup.sh pins rclone %s, the Windows program %s", got, RcloneVersion)
	}
}

// The rclone.exe the tests run is the one out of rclone's official ZIP file
// (the release workflow unpacks it and names it in CRYPTBRIDGE_TEST_RCLONE).
// If the checksum built in for rclone.exe were wrong, CryptBridge would
// refuse the rclone it has just downloaded, so this must hold before any
// release.
func TestPinnedExeChecksumFitsTheOfficialRclone(t *testing.T) {
	exe := os.Getenv("CRYPTBRIDGE_TEST_RCLONE")
	if exe == "" || runtime.GOOS != "windows" {
		t.Skip("CRYPTBRIDGE_TEST_RCLONE not set (or not on Windows)")
	}
	if err := VerifyRclone(exe); err != nil {
		t.Fatalf("the official rclone.exe is refused: %v", err)
	}
}
