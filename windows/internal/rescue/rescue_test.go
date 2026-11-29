// CryptBridge (https://github.com/burnersen/CryptBridge)
// Copyright (C) 2026 burnersen
// SPDX-License-Identifier: GPL-3.0-only

package rescue

import (
	"bytes"
	"path/filepath"
	"testing"
)

func TestPageIsThePlainSingleFile(t *testing.T) {
	page := Page()
	if len(page) < 50_000 {
		t.Fatalf("the rescue file has only %d bytes", len(page))
	}
	for _, want := range []string{
		"<!DOCTYPE html>",
		"<title>CryptBridge Rescue</title>",
		"default-src 'none'", // the page can load and send nothing
		"RcloneCrypt",
	} {
		if !bytes.Contains(page, []byte(want)) {
			t.Errorf("the rescue file lacks %q", want)
		}
	}
	// One file, complete in itself: nothing is fetched from anywhere.
	for _, bad := range []string{"<script src", "<link ", "{{", "http-equiv=\"refresh\""} {
		if bytes.Contains(page, []byte(bad)) {
			t.Errorf("the rescue file contains %q", bad)
		}
	}
	// LF only: the page allows its script and style by their checksums,
	// which a changed line end would break.
	if bytes.Contains(page, []byte("\r")) {
		t.Error("the rescue file has Windows line ends")
	}
}

func TestInside(t *testing.T) {
	vault := filepath.Join("E:", "Backup", "Vault")
	cases := []struct {
		path string
		want bool
	}{
		{filepath.Join(vault, FileName), true},
		{filepath.Join(vault, "sub", FileName), true},
		{filepath.Join("e:", "backup", "VAULT", FileName), true},
		{filepath.Join("E:", "Backup", FileName), false},
		{filepath.Join("E:", "Backup", "Vault 2", FileName), false},
		{filepath.Join("E:", "Backup", "Vaults", FileName), false},
		{filepath.Join("D:", "Other", FileName), false},
		{"", false},
	}
	for _, c := range cases {
		if got := Inside(c.path, vault); got != c.want {
			t.Errorf("Inside(%q, %q) = %v, want %v", c.path, vault, got, c.want)
		}
	}
	if Inside(filepath.Join(vault, FileName), "") {
		t.Error("an empty folder holds nothing")
	}
}
