// CryptBridge (https://github.com/burnersen/CryptBridge)
// Copyright (C) 2026 burnersen
// SPDX-License-Identifier: GPL-3.0-only

// Package rescue carries CryptBridge-Rescue.html: one file that opens a
// vault in any web browser, without CryptBridge and without rclone. With it
// and the emergency sheet, a user gets back to the files even if CryptBridge
// is gone one day.
//
// The file is built from the folder "rescue" of the repository
// (node rescue/build.mjs) and kept here ready-made, so that the Go build
// needs no other tool. A check in CI makes sure it matches its sources.
package rescue

import (
	_ "embed"
	"path/filepath"
	"strings"
)

// FileName is the name the rescue file is saved under.
const FileName = "CryptBridge-Rescue.html"

//go:embed CryptBridge-Rescue.html
var page []byte

// Page returns the rescue file.
func Page() []byte {
	return page
}

// Inside reports whether the file at path would lie inside folder. A vault
// folder holds locked files only, so the rescue file belongs next to it,
// not into it. Upper and lower case count as the same, as on Windows.
func Inside(path, folder string) bool {
	if path == "" || folder == "" {
		return false
	}
	rel, err := filepath.Rel(strings.ToLower(filepath.Clean(folder)), strings.ToLower(filepath.Clean(path)))
	if err != nil {
		return false
	}
	return rel != ".." && !strings.HasPrefix(rel, ".."+string(filepath.Separator)) && !filepath.IsAbs(rel)
}
